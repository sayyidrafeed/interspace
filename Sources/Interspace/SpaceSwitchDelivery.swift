import Foundation

final class SpaceSwitchDelivery {
    private static let jumpTimeout: TimeInterval = 0.25
    private static let dockTimeout: TimeInterval = 1
    private static let shortcutLimit = 8

    private struct Flight {
        let origin: UInt64
        let target: UInt64
        let deadline: TimeInterval
    }

    private struct DesktopPost {
        let layout: SpaceLayout
        let flight: Flight
    }

    private struct Swipe {
        var stepper: InstantStepper
        var target: UInt64
    }

    private enum Intent {
        case none
        case swipe(Swipe)
        case releasedSwipe(UInt64)
        case shortcuts([UInt64])
    }

    private struct Mission {
        let layout: SpaceLayout
        var observed: UInt64
        var intent: Intent = .none
        var flight: Flight?

        var inputAnchor: UInt64 {
            guard let flight, flight.origin == observed else { return observed }
            return flight.target
        }
    }

    private let now: () -> TimeInterval
    private let read: (SpaceLayout) -> SpaceLayout?
    private let isOnMissionControlDisplay: (SpaceLayout) -> Bool
    private let jump: (UInt64, SpaceLayout) -> Bool
    private let postDock: (Int) -> Bool

    private var desktopPosts: [String: DesktopPost] = [:]
    private var mission: Mission?

    init(
        now: @escaping () -> TimeInterval,
        read: @escaping (SpaceLayout) -> SpaceLayout?,
        isOnMissionControlDisplay: @escaping (SpaceLayout) -> Bool,
        jump: @escaping (UInt64, SpaceLayout) -> Bool,
        postDock: @escaping (Int) -> Bool
    ) {
        self.now = now
        self.read = read
        self.isOnMissionControlDisplay = isOnMissionControlDisplay
        self.jump = jump
        self.postDock = postDock
    }

    var blocksDesktop: Bool { mission != nil }

    func postDesktop(from: Int, to: Int, in layout: SpaceLayout, prepare: () -> Void) -> Bool {
        guard !blocksDesktop, layout.spaceIDs.indices.contains(from), layout.spaceIDs.indices.contains(to),
              abs(to - from) == 1, matchingLayout(layout) != nil
        else { return false }
        prepare()
        guard postDock(to - from) else { return false }
        let time = now()
        desktopPosts = desktopPosts.filter { $0.value.flight.deadline > time }
        desktopPosts[layout.displayUUID] = DesktopPost(layout: layout, flight: Flight(
            origin: layout.spaceIDs[from], target: layout.spaceIDs[to], deadline: time + Self.dockTimeout
        ))
        return true
    }

    @discardableResult
    func settleDesktopPost(in live: SpaceLayout) -> Bool {
        guard let post = desktopPosts[live.displayUUID], live.spaceIDs.indices.contains(live.currentIndex)
        else { return false }
        let actual = live.spaceIDs[live.currentIndex]
        if live.spaceIDs != post.layout.spaceIDs {
            desktopPosts[live.displayUUID] = nil
            return false
        }
        if actual != post.flight.origin {
            desktopPosts[live.displayUUID] = nil
        }
        return actual == post.flight.target
    }

    func beginSwipe(in layout: SpaceLayout, travel: CGFloat) {
        advance(on: layout) { mission, live in
            var stepper = InstantStepper()
            guard let origin = live.spaceIDs.firstIndex(of: mission.inputAnchor) else { return }
            let index = stepper.begin(origin: origin, spaceCount: live.spaceIDs.count, initialTravel: travel)
            mission.intent = .swipe(Swipe(stepper: stepper, target: live.spaceIDs[index ?? origin]))
        }
    }

    func moveSwipe(travel: CGFloat) {
        advance { mission, live in
            guard case .swipe(var swipe) = mission.intent,
                  let previous = live.spaceIDs.firstIndex(of: swipe.target)
            else { return }
            if let index = swipe.stepper.update(travel: travel, spaceCount: live.spaceIDs.count, currentBase: previous) {
                swipe.target = live.spaceIDs[index]
            }
            mission.intent = .swipe(swipe)
        }
    }

    func endSwipe(cancelled: Bool) {
        if let mission, case .swipe(let swipe) = mission.intent {
            self.mission?.intent = cancelled ? .none : .releasedSwipe(swipe.target)
        }
        advance()
    }

    func key(_ direction: Int, in layout: SpaceLayout) {
        advance(on: layout) { mission, live in
            var targets: [UInt64]
            if case .shortcuts(let queued) = mission.intent {
                targets = queued
            } else {
                targets = []
            }
            guard targets.count < Self.shortcutLimit else { return }
            let previous = targets.last ?? mission.inputAnchor
            guard let index = live.spaceIDs.firstIndex(of: previous),
                  live.spaceIDs.indices.contains(index + direction)
            else { return }
            targets.append(live.spaceIDs[index + direction])
            mission.intent = .shortcuts(targets)
        }
    }

    func cancelMissionInput() {
        mission?.intent = .none
        advance()
    }

    func tick() { advance() }

    private func matchingLayout(_ layout: SpaceLayout) -> SpaceLayout? {
        guard let live = read(layout), live.displayUUID == layout.displayUUID,
              live.spaceIDs == layout.spaceIDs, live.spaceIDs.indices.contains(live.currentIndex)
        else { return nil }
        return live
    }

    private func advance(
        on requested: SpaceLayout? = nil,
        update: (inout Mission, SpaceLayout) -> Void = { _, _ in }
    ) {
        let time = now()
        var active = mission
        var live = active.flatMap { matchingLayout($0.layout) }
        if var previous = active {
            let desktop = observeDesktopPost(on: previous.layout, live: live, at: time)
            observe(&previous, live: live, desktopArrived: desktop.arrived, at: time)
            if desktop.timedOut {
                previous.intent = .none
            }
            if let requested,
               requested.displayUUID != previous.layout.displayUUID || requested.spaceIDs != previous.layout.spaceIDs {
                previous.intent = .none
                mission = previous
                guard previous.flight == nil else { return }
                active = nil
            } else {
                active = previous
            }
        }
        if active == nil, let requested, let observed = matchingLayout(requested) {
            _ = observeDesktopPost(on: requested, live: observed, at: time)
            live = observed
            active = Mission(layout: observed, observed: observed.spaceIDs[observed.currentIndex])
        }

        guard let live, var next = active else {
            mission = active?.flight == nil ? nil : active
            return
        }
        update(&next, live)
        if next.flight == nil, desktopPosts[live.displayUUID] == nil {
            deliver(&next, live: live)
        }
        if case .none = next.intent, next.flight == nil {
            mission = nil
        } else {
            mission = next
        }
    }

    private func observe(_ mission: inout Mission, live: SpaceLayout?, desktopArrived: Bool, at time: TimeInterval) {
        if let live {
            let actual = live.spaceIDs[live.currentIndex]
            if mission.flight?.target == actual {
                mission.flight = nil
            } else if actual != mission.observed, !desktopArrived {
                mission.intent = .none
            }
            mission.observed = actual
        } else {
            mission.intent = .none
        }
        if let flight = mission.flight, time >= flight.deadline {
            // An unconfirmed request may still land. Drop its intent without sending another switch.
            mission.intent = .none
            mission.flight = nil
        }
    }

    private func observeDesktopPost(
        on layout: SpaceLayout, live: SpaceLayout?, at time: TimeInterval
    ) -> (arrived: Bool, timedOut: Bool) {
        let display = layout.displayUUID
        guard let post = desktopPosts[display] else { return (false, false) }
        let observed = live ?? read(post.layout)
        let arrived = observed.flatMap { $0.displayUUID == display ? settleDesktopPost(in: $0) : nil } ?? false
        guard desktopPosts[display] != nil, time >= post.flight.deadline else { return (arrived, false) }
        desktopPosts[display] = nil
        return (false, true)
    }

    private func deliver(_ mission: inout Mission, live: SpaceLayout) {
        let actual = live.spaceIDs[live.currentIndex]
        let target: UInt64
        switch mission.intent {
        case .none:
            return
        case .swipe(let swipe):
            guard swipe.target != actual else { return }
            target = swipe.target
        case .releasedSwipe(let released):
            guard released != actual else {
                mission.intent = .none
                return
            }
            target = released
        case .shortcuts(let queued):
            let remaining = Array(queued.drop(while: { $0 == actual }))
            guard let first = remaining.first else {
                mission.intent = .none
                return
            }
            mission.intent = .shortcuts(remaining)
            target = first
        }
        guard isOnMissionControlDisplay(live), let index = live.spaceIDs.firstIndex(of: target) else {
            mission.intent = .none
            return
        }

        if jump(target, live) {
            mission.flight = Flight(origin: actual, target: target, deadline: now() + Self.jumpTimeout)
            return
        }

        let direction = index > live.currentIndex ? 1 : -1
        guard let current = matchingLayout(live), current.currentIndex == live.currentIndex, postDock(direction) else {
            mission.intent = .none
            return
        }
        let adjacent = live.spaceIDs[live.currentIndex + direction]
        mission.flight = Flight(origin: actual, target: adjacent, deadline: now() + Self.dockTimeout)
    }
}
