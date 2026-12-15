import AppKit

enum MissionControl {
    struct WindowSurface {
        let layer: Int
        let bounds: CGRect
    }

    static var isVisible: Bool {
        let usesWindowManager: Bool
        let bundleID: String
        if #available(macOS 27, *) {
            usesWindowManager = true
            bundleID = "com.apple.WindowManager"
        } else {
            usesWindowManager = false
            bundleID = "com.apple.dock"
        }

        let owners = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        let pids = Set(owners.map(\.processIdentifier))
        guard !pids.isEmpty,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return false }

        let displays = activeDisplayBounds()
        guard !displays.isEmpty else { return false }

        let surfaces: [WindowSurface] = windows.compactMap { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t,
                  pids.contains(owner),
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            var bounds = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds) else { return nil }
            return WindowSurface(layer: layer, bounds: bounds)
        }

        return isVisible(surfaces: surfaces, displays: displays, usesWindowManager: usesWindowManager)
    }

    static func isVisible(surfaces: [WindowSurface], displays: [CGRect], usesWindowManager: Bool) -> Bool {
        guard !displays.isEmpty else { return false }
        if usesWindowManager {
            // macOS 27+: Mission Control pairs a display-sized ExposeShieldWindow (layer 19) with an on-display Spaces Bar (layer 14).
            var hasDisplayShield = false
            var hasSpacesBar = false
            for surface in surfaces {
                if surface.layer == 19, coversAnyDisplay(surface.bounds, displays: displays) {
                    hasDisplayShield = true
                } else if surface.layer == 14, intersectsAnyDisplay(surface.bounds, displays: displays) {
                    hasSpacesBar = true
                }
            }
            return hasDisplayShield && hasSpacesBar
        } else {
            // macOS 14–26: Mission Control adds extra Dock layer-20 Space bar windows alongside the display-sized layer-18 surface.
            var layer18Count = 0
            var displaySizedLayer18Count = 0
            var layer20Count = 0
            for surface in surfaces {
                if surface.layer == 18 {
                    layer18Count += 1
                    if coversAnyDisplay(surface.bounds, displays: displays) {
                        displaySizedLayer18Count += 1
                    }
                } else if surface.layer == 20 {
                    layer20Count += 1
                }
            }
            return displaySizedLayer18Count > 0 && layer20Count > layer18Count
        }
    }

    private static func coversAnyDisplay(_ bounds: CGRect, displays: [CGRect]) -> Bool {
        guard !bounds.isNull, !bounds.isEmpty else { return false }
        return displays.contains { display in
            bounds.intersects(display) && bounds.width >= display.width && bounds.height >= display.height
        }
    }

    private static func intersectsAnyDisplay(_ bounds: CGRect, displays: [CGRect]) -> Bool {
        guard !bounds.isNull, !bounds.isEmpty else { return false }
        return displays.contains { bounds.intersects($0) }
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
