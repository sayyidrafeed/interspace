import CoreGraphics

struct InstantStepper {
    static let backMargin: CGFloat = 0.15

    private(set) var origin = 0
    private(set) var direction = 0
    private(set) var steps = 0
    private(set) var fired = false

    mutating func reset(origin: Int) {
        self.origin = origin
        self.direction = 0
        self.steps = 0
        self.fired = false
    }

    mutating func begin(origin: Int, spaceCount: Int, initialTravel: CGFloat) -> Int? {
        reset(origin: origin)
        guard initialTravel != 0, spaceCount > 0 else { return nil }
        fired = true
        direction = initialTravel > 0 ? 1 : -1
        let wanted = Self.clamp(origin + direction, count: spaceCount)
        steps = wanted - origin
        return wanted == origin ? nil : wanted
    }

    mutating func update(travel: CGFloat, spaceCount: Int, currentBase: Int) -> Int? {
        guard spaceCount > 0 else { return nil }
        if !fired {
            guard travel != 0 else { return nil }
            fired = true
            direction = travel > 0 ? 1 : -1
        }
        let forward = travel * CGFloat(direction) + 1
        var signedSteps = steps * direction
        while forward >= CGFloat(signedSteps + 1) { signedSteps += 1 }
        while forward < CGFloat(signedSteps) - Self.backMargin { signedSteps -= 1 }

        let wanted = Self.clamp(origin + signedSteps * direction, count: spaceCount)
        steps = wanted - origin
        return wanted == currentBase ? nil : wanted
    }

    static func clamp(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index, 0), count - 1)
    }
}
