import AppKit

enum MissionControl {
    struct WindowSurface {
        let layer: Int
        let bounds: CGRect
    }

    static var isVisible: Bool { isVisible(on: nil) }

    static func isVisible(on display: CGDirectDisplayID?) -> Bool {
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

        let displays = display.map { [CGDisplayBounds($0)] } ?? activeDisplayBounds()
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
        let shieldLayer = usesWindowManager ? 19 : 18
        let barLayer = usesWindowManager ? 14 : 20
        return displays.contains { display in
            let shields = surfaces.filter { $0.layer == shieldLayer }
            guard shields.contains(where: { shield in
                let overlap = shield.bounds.intersection(display)
                return overlap.width >= display.width * 0.9 && overlap.height >= display.height * 0.9
            }) else { return false }

            let bars = surfaces.filter { $0.layer == barLayer }
            if usesWindowManager {
                return bars.contains { bar in
                    let overlap = bar.bounds.intersection(display)
                    return overlap.width >= display.width * 0.75 && overlap.height >= 24
                }
            }

            let dockShields = shields.filter { substantiallyOverlaps($0.bounds, display) }
            let dockBars = bars.filter { substantiallyOverlaps($0.bounds, display) }
            return dockBars.count > dockShields.count
        }
    }

    private static func substantiallyOverlaps(_ surface: CGRect, _ display: CGRect) -> Bool {
        let overlap = surface.intersection(display)
        return overlap.width >= 16 && overlap.height >= 16
            && overlap.width > surface.width * 0.5 && overlap.height > surface.height * 0.5
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
