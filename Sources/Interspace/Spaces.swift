import AppKit
import CDockSwipe

/// The ordered spaces of one display.
struct SpaceLayout {
    let displayUUID: String
    let spaceIDs: [UInt64]
    var currentIndex: Int
    /// Normal desktops, without the spaces of full-screen apps.
    let desktopIDs: [UInt64]
    let screen: NSScreen

    var displayID: CGDirectDisplayID { screen.displayID }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static var underCursor: NSScreen? {
        let location = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(location, $0.frame, false) } ?? main ?? screens.first
    }
}

/// Read-only access to the space list through private CoreGraphics services.
enum Spaces {
    private struct ManagedSpace {
        let id: UInt64
        let isDesktop: Bool
    }

    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpacesFn = @convention(c) (Int32, CFString?) -> Unmanaged<CFArray>?

    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)

    private static let mainConnection: MainConnectionFn? = {
        guard let pointer = dlsym(rtldDefault, "CGSMainConnectionID") else { return nil }
        return unsafeBitCast(pointer, to: MainConnectionFn.self)
    }()

    private typealias CopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let copySpacesForWindows: CopySpacesForWindowsFn? = {
        guard let pointer = dlsym(rtldDefault, "CGSCopySpacesForWindows") else { return nil }
        return unsafeBitCast(pointer, to: CopySpacesForWindowsFn.self)
    }()

    /// The spaces a window is on. Empty when unknown, or when the window was never on screen.
    static func spaces(ofWindow windowNumber: Int) -> [UInt64] {
        guard windowNumber > 0, let mainConnection, let copySpacesForWindows else { return [] }
        let allSpaces: Int32 = 7
        let windows = [NSNumber(value: windowNumber)] as CFArray
        let spaces = copySpacesForWindows(mainConnection(), allSpaces, windows)?.takeRetainedValue() as? [NSNumber]
        return spaces?.map { $0.uint64Value } ?? []
    }

    private static let copyManagedDisplaySpaces: CopyManagedDisplaySpacesFn? = {
        guard let pointer = dlsym(rtldDefault, "CGSCopyManagedDisplaySpaces") else { return nil }
        return unsafeBitCast(pointer, to: CopyManagedDisplaySpacesFn.self)
    }()

    static var isAvailable: Bool {
        mainConnection != nil && copyManagedDisplaySpaces != nil
    }

    static var canJumpDirectly: Bool {
        ds_skylight_jump_available()
    }

    static func jumpToSpace(at index: Int, in layout: SpaceLayout) -> Bool {
        guard layout.spaceIDs.indices.contains(index) else { return false }
        let target = layout.spaceIDs[index]
        let others = layout.spaceIDs.filter { $0 != target }
        return layout.displayUUID.withCString { uuid in
            others.withUnsafeBufferPointer { buffer in
                ds_skylight_jump_to_space(uuid, target, buffer.baseAddress, buffer.count)
            }
        }
    }

    static func layout(for screen: NSScreen) -> SpaceLayout? {
        guard let layout = managedLayout(for: screen.displayID) else { return nil }
        return SpaceLayout(
            displayUUID: layout.displayUUID,
            spaceIDs: layout.spaces.map(\.id),
            currentIndex: layout.currentIndex,
            desktopIDs: layout.spaces.filter(\.isDesktop).map(\.id),
            screen: screen
        )
    }

    static func usesNativeInput(on displayID: CGDirectDisplayID) -> Bool {
        guard let layout = managedLayout(for: displayID) else { return true }
        let first = max(0, layout.currentIndex - 1)
        let last = min(layout.spaces.count - 1, layout.currentIndex + 1)
        return layout.spaces[first...last].contains { !$0.isDesktop }
    }

    private static func managedLayout(for displayID: CGDirectDisplayID)
        -> (displayUUID: String, spaces: [ManagedSpace], currentIndex: Int)?
    {
        guard let mainConnection, let copyManagedDisplaySpaces else { return nil }
        let connection = mainConnection()
        guard connection != 0,
              let displays = copyManagedDisplaySpaces(connection, nil)?.takeRetainedValue() as? [[String: Any]],
              !displays.isEmpty
        else { return nil }

        let uuid = displayUUID(for: displayID)
        // With "Displays have separate Spaces" off there is one entry, named "Main".
        guard let entry = displays.first(where: { ($0["Display Identifier"] as? String) == uuid })
                  ?? (displays.count == 1 ? displays.first : nil),
              let records = entry["Spaces"] as? [[String: Any]],
              let current = ((entry["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value
        else { return nil }
        let spaces = records.compactMap { record -> ManagedSpace? in
            guard let id = (record["id64"] as? NSNumber)?.uint64Value else { return nil }
            return ManagedSpace(id: id, isDesktop: (record["type"] as? NSNumber)?.intValue == 0)
        }
        guard let index = spaces.firstIndex(where: { $0.id == current }) else { return nil }

        return ((entry["Display Identifier"] as? String) ?? uuid ?? "Main", spaces, index)
    }

    private static func displayUUID(for displayID: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
