import Foundation

enum SwipeFingers {
    private(set) static var range: ClosedRange<Int>? = read()

    static var description: String {
        range.map { "\($0.lowerBound)" } ?? "off"
    }

    static func refresh() {
        for domain in domains {
            CFPreferencesAppSynchronize(domain as CFString)
        }
        range = read()
    }

    private static let domains = [
        "com.apple.AppleMultitouchTrackpad",
        "com.apple.driver.AppleBluetoothMultitouch.trackpad",
    ]
    // Value 2 in macOS trackpad prefs corresponds to "Swipe between full-screen applications".
    private static let fullScreenSwipe = 2

    static func resolve(three: Int?, four: Int?, threeFingerDrag: Int?) -> ClosedRange<Int>? {
        if three == fullScreenSwipe {
            return 3...4
        }
        if four == fullScreenSwipe {
            return 4...4
        }
        if three == nil, four == nil {
            return threeFingerDrag == 1 ? 4...4 : 3...4
        }
        return nil
    }

    private static func read() -> ClosedRange<Int>? {
        resolve(
            three: value("TrackpadThreeFingerHorizSwipeGesture"),
            four: value("TrackpadFourFingerHorizSwipeGesture"),
            threeFingerDrag: value("TrackpadThreeFingerDrag")
        )
    }

    private static func value(_ key: String) -> Int? {
        for domain in domains {
            if let number = CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber {
                return number.intValue
            }
        }
        return nil
    }
}
