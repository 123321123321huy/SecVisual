import Foundation

struct TouchContact {
    let id: Int
    let point: (Double, Double)?
}

// Delay the left press so another finger can form a right tap or a scroll.
struct TouchGestureState {
    private struct TwoFingerTap {
        let startedAt: TimeInterval
        let start: [Int: (Double, Double)]
        var latest: [Int: (Double, Double)]
        var ended = Set<Int>()
    }

    private var first: TouchContact?
    private var firstAt: TimeInterval = 0
    private var lastPoint: (Double, Double)?
    private var dragging = false
    private var suppressing = false
    private var twoFinger: TwoFingerTap?

    mutating func began(active: [TouchContact], at time: TimeInterval) -> [InputMessage] {
        guard !suppressing else { return [] }
        if active.count == 1, first == nil, twoFinger == nil {
            first = active[0]
            firstAt = time
            lastPoint = active[0].point
            return []
        }
        guard active.count == 2, twoFinger == nil, !dragging,
              (first == nil || time - firstAt <= 0.20),
              active.allSatisfy({ valid($0.point) }),
              first == nil || active.contains(where: { $0.id == first?.id }) else {
            return suppressForMultipleTouches()
        }
        let points = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0.point!) })
        twoFinger = TwoFingerTap(startedAt: time, start: points, latest: points)
        first = nil
        lastPoint = nil
        return []
    }

    mutating func moved(active: [TouchContact], at time: TimeInterval) -> [InputMessage] {
        _ = time
        guard !suppressing else { return [] }
        if var tap = twoFinger {
            guard active.count <= 2, active.allSatisfy({ tap.start[$0.id] != nil && valid($0.point) }) else {
                return suppressForMultipleTouches()
            }
            for contact in active { tap.latest[contact.id] = contact.point! }
            guard withinTapDistance(tap) else { return suppressForMultipleTouches() }
            twoFinger = tap
            return []
        }
        guard active.count == 1, let first, active[0].id == first.id,
              let point = active[0].point, valid(point), let origin = first.point else {
            return suppressForMultipleTouches()
        }
        lastPoint = point
        if !dragging {
            guard distance(point, origin) >= 0.008 else { return [] }
            dragging = true
            return [InputMessage(kind: "down", x: origin.0, y: origin.1),
                    InputMessage(kind: "pointer", x: point.0, y: point.1)]
        }
        return [InputMessage(kind: "pointer", x: point.0, y: point.1)]
    }

    mutating func ended(active: [TouchContact], ended: [TouchContact], at time: TimeInterval) -> [InputMessage] {
        if suppressing {
            if active.isEmpty { reset() }
            return []
        }
        if var tap = twoFinger {
            guard active.count + ended.count <= 2,
                  (active + ended).allSatisfy({ tap.start[$0.id] != nil && valid($0.point) }) else {
                reset()
                return []
            }
            for contact in active + ended { tap.latest[contact.id] = contact.point! }
            tap.ended.formUnion(ended.map(\.id))
            guard withinTapDistance(tap) else {
                if active.isEmpty { reset() } else { twoFinger = nil; suppressing = true }
                return []
            }
            twoFinger = tap
            guard active.isEmpty else { return [] }
            defer { reset() }
            guard tap.ended.count == 2, time - tap.startedAt <= 0.35,
                  let a = tap.latest.values.first, let b = tap.latest.values.dropFirst().first else { return [] }
            return [InputMessage(kind: "rightClick", x: (a.0 + b.0) / 2, y: (a.1 + b.1) / 2)]
        }
        guard active.isEmpty, let first, ended.count == 1,
              ended[0].id == first.id else {
            if active.isEmpty { reset() }
            else { return suppressForMultipleTouches() }
            return []
        }
        let point = dragging ? (ended[0].point ?? lastPoint ?? first.point) : ended[0].point
        defer { reset() }
        guard valid(point), let point else { return [] }
        return dragging
            ? [InputMessage(kind: "up", x: point.0, y: point.1)]
            : [InputMessage(kind: "down", x: point.0, y: point.1),
               InputMessage(kind: "up", x: point.0, y: point.1)]
    }

    mutating func suppressForMultipleTouches() -> [InputMessage] {
        let release = dragging ? lastPoint.map { [InputMessage(kind: "up", x: $0.0, y: $0.1)] } ?? [] : []
        first = nil
        twoFinger = nil
        dragging = false
        suppressing = true
        return release
    }

    mutating func cancelled() -> [InputMessage] {
        let release = dragging ? suppressForMultipleTouches() : []
        reset()
        return release
    }

    private func valid(_ point: (Double, Double)?) -> Bool {
        guard let point else { return false }
        return point.0.isFinite && point.1.isFinite && (0...1).contains(point.0) && (0...1).contains(point.1)
    }

    private func distance(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        hypot(a.0 - b.0, a.1 - b.1)
    }

    private func withinTapDistance(_ tap: TwoFingerTap) -> Bool {
        tap.start.allSatisfy { id, origin in
            guard let current = tap.latest[id] else { return false }
            return distance(current, origin) <= 0.025
        }
    }

    private mutating func reset() {
        first = nil
        lastPoint = nil
        dragging = false
        suppressing = false
        twoFinger = nil
    }
}
