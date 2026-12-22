import AppKit
import ApplicationServices
import CoreGraphics

// Inspect only the installed test process on the disposable hosted desktop.
let env = ProcessInfo.processInfo.environment
let args = CommandLine.arguments
let stages = ["before-go-to-folder", "after-go-to-folder", "verify-entered-path", "before-final-return"]
guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
      (args.count == 3 || args.count == 4), let pid = Int32(args[1]), pid > 1, stages.contains(args[2]),
      let target = NSRunningApplication(processIdentifier: pid) else {
    fatalError("Expected the disposable hosted runner and an exact test PID")
}
let stage = args[2]
if stage == stages[0] && NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
    _ = target.activate(options: [.activateIgnoringOtherApps])
    let deadline = Date().addingTimeInterval(2)
    while NSWorkspace.shared.frontmostApplication?.processIdentifier != pid && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.05)
    }
}
guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
    fatalError("Picker input refused: test PID is not frontmost at \(stage)")
}
guard CGPreflightPostEventAccess() else {
    fatalError("Picker input refused: runner cannot post events at \(stage)")
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                        kCGNullWindowID) as? [[String: Any]] ?? []
let ownedWindows = windows.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }
guard !ownedWindows.isEmpty else {
    fatalError("Picker input refused: no visible window belongs to test PID at \(stage)")
}

func focusRole(_ attribute: String) -> String {
    let app = AXUIElementCreateApplication(pid)
    var item: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(app, attribute as CFString, &item)
    guard status == .success, let item = item, CFGetTypeID(item) == AXUIElementGetTypeID() else {
        return "unavailable(\(status.rawValue))"
    }
    let element = item as! AXUIElement
    var role: CFTypeRef?
    let roleStatus = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
    return (role as? String) ?? "unavailable(\(roleStatus.rawValue))"
}

print("Picker focus \(stage): exact PID frontmost, visible windows=\(ownedWindows.count), "
    + "AX window=\(focusRole(kAXFocusedWindowAttribute)), AX element=\(focusRole(kAXFocusedUIElementAttribute))")

if stage == "verify-entered-path" {
    guard args.count == 4 else { fatalError("Expected the synthetic fixture path") }
    let expected = URL(fileURLWithPath: args[3]).resolvingSymlinksInPath().path
    let app = AXUIElementCreateApplication(pid)
    _ = AXUIElementSetMessagingTimeout(app, 0.25)

    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success
            ? result : nil
    }

    var nodes = (attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? [])
        .prefix(4).map { ($0, 0) }
    if let current = attribute(app, kAXFocusedUIElementAttribute),
       CFGetTypeID(current) == AXUIElementGetTypeID() {
        nodes.insert((current as! AXUIElement, 0), at: 0)
    }
    var visited = 0
    var candidates = 0
    var exactMatch = false
    while !nodes.isEmpty && visited < 60 && !exactMatch {
        let (element, depth) = nodes.removeFirst()
        visited += 1
        let role = attribute(element, kAXRoleAttribute) as? String ?? ""
        if role == "AXTextField" || role == "AXComboBox" {
            candidates += 1
            if let value = attribute(element, kAXValueAttribute) as? String,
               value.hasPrefix("/"),
               URL(fileURLWithPath: value).resolvingSymlinksInPath().path == expected {
                exactMatch = true
            }
        }
        if depth < 6, role != "AXList", role != "AXTable", role != "AXOutline",
           let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
            nodes.append(contentsOf: children.prefix(16).map { ($0, depth + 1) })
        }
    }
    guard exactMatch else {
        fatalError("No matching synthetic path in native fields; candidates=\(candidates), visited=\(visited)")
    }
    print("Picker input: exact synthetic path read back from a native text field")
}
