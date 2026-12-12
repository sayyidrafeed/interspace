import AppKit

enum MissionControl {
    static var isVisible: Bool {
        // macOS 27 moved the Exposé surface from Dock layer 18 to WindowManager layer 19.
        let surface = if #available(macOS 27, *) {
            (owner: "com.apple.WindowManager", layer: 19)
        } else {
            (owner: "com.apple.dock", layer: 18)
        }
        let owners = NSRunningApplication.runningApplications(withBundleIdentifier: surface.owner)
        let pids = Set(owners.map(\.processIdentifier))
        guard !pids.isEmpty,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return false }

        return windows.contains { window in
            guard (window[kCGWindowLayer as String] as? Int) == surface.layer,
                  let owner = window[kCGWindowOwnerPID as String] as? pid_t
            else { return false }
            return pids.contains(owner)
        }
    }
}
