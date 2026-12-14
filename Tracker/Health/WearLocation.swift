import Foundation

/// Where the band is worn. The sensors behave differently on the upper arm:
/// - Heart rate is more reliable (better perfusion, less motion artefact than the wrist).
/// - Orientation changes less for the same activity (typing and gestures move the forearm, not the upper arm),
///   so movement is rescaled to wrist-equivalent values before any engine sees it.
/// - The upper arm hangs roughly vertical whenever you sit, stand or walk and lies roughly horizontal in bed,
///   so its angle is a posture signal a wrist cannot give.
enum WearLocation: String, Codable, CaseIterable, Identifiable {
    case wrist, bicep
    var id: String { rawValue }
    var title: String { self == .wrist ? "Wrist" : "Bicep" }

    /// Multiply raw movement by this to get wrist-equivalent movement.
    /// A starting estimate: upper-arm orientation changes are smaller than the wrist's for everyday movement.
    var motionToWrist: Double { self == .wrist ? 1 : 1 / HealthConstants.upperArmMotionScale }
}

/// Every change of wear location, so past minutes are read with the location worn at the time.
struct WearHistory: Codable, Equatable {
    struct Change: Codable, Equatable {
        var since: Date
        var location: WearLocation
    }
    /// Oldest first. Before the first change the band is assumed to be on the wrist.
    var changes: [Change] = []

    static let defaultsKey = "wearHistory"

    func location(at date: Date) -> WearLocation {
        changes.last { $0.since <= date }?.location ?? .wrist
    }
    var current: WearLocation { location(at: Date()) }
    var lastChange: Date? { changes.last?.since }

    /// True when any part of `[from, to)` was worn on the upper arm.
    func includesUpperArm(from: Date, to: Date) -> Bool {
        if location(at: from) == .bicep { return true }
        return changes.contains { $0.since >= from && $0.since < to && $0.location == .bicep }
    }

    mutating func set(_ location: WearLocation, since: Date) {
        changes.removeAll { $0.since >= since }
        guard self.location(at: since) != location else { return }
        changes.append(Change(since: since, location: location))
        changes.sort { $0.since < $1.since }
    }

    static func load(_ defaults: UserDefaults = .standard) -> WearHistory {
        guard let data = defaults.data(forKey: defaultsKey), let value = try? JSONDecoder().decode(WearHistory.self, from: data) else { return WearHistory() }
        return value
    }
    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// Upper-arm posture from the band's gravity direction.
///
/// The band can be strapped on either way round, so "arm hanging down" is learned rather than assumed:
/// while walking the upper arm hangs and swings around vertical, so the average gravity direction over
/// walking minutes is the arm's down axis in the band's own frame. The angle between each minute's gravity
/// and that axis is then about 0° sitting or standing and about 90° lying down.
enum Posture {
    static let axisKey = "upperArmDownAxis"

    /// Learns the down axis from upper-arm minutes that look like walking. `nil` when there is too little
    /// walking or the direction is inconsistent (the band was moved mid-window).
    static func learnAxis(_ minutes: [(gravity: [Double], motion: Double?, bpm: Double)]) -> [Double]? {
        let bpms = minutes.map(\.bpm).sorted()
        guard !bpms.isEmpty else { return nil }
        let medianBPM = bpms[bpms.count / 2]
        let walking = minutes.filter { ($0.motion ?? 0) >= HealthConstants.postureLearnMotion && $0.bpm >= medianBPM }
        guard walking.count >= HealthConstants.postureLearnMinutes else { return nil }
        var sum = [0.0, 0.0, 0.0]
        for minute in walking {
            guard let unit = normalized(minute.gravity) else { continue }
            for axis in 0..<3 { sum[axis] += unit[axis] }
        }
        let length = (sum.map { $0 * $0 }.reduce(0, +)).squareRoot() / Double(walking.count)
        // Consistent direction: the mean of unit vectors stays long when they agree.
        guard length >= HealthConstants.postureAxisConsistency else { return nil }
        return normalized(sum)
    }

    /// Degrees between the arm's down axis and this minute's gravity: ~0 upright, ~90 lying.
    static func angle(_ gravity: [Double], axis: [Double]) -> Double? {
        guard let unit = normalized(gravity), axis.count == 3 else { return nil }
        let dot = max(-1, min(1, zip(unit, axis).map(*).reduce(0, +)))
        return acos(dot) * 180 / .pi
    }

    static func normalized(_ vector: [Double]) -> [Double]? {
        guard vector.count == 3, vector.allSatisfy({ $0.isFinite }) else { return nil }
        let length = (vector.map { $0 * $0 }.reduce(0, +)).squareRoot()
        return length > 0.2 ? vector.map { $0 / length } : nil
    }

    static func storedAxis(_ defaults: UserDefaults = .standard) -> [Double]? {
        guard let value = defaults.array(forKey: axisKey) as? [Double], value.count == 3 else { return nil }
        return value
    }
    static func storeAxis(_ axis: [Double], _ defaults: UserDefaults = .standard) { defaults.set(axis, forKey: axisKey) }

    /// Fills `armAngle` on upper-arm minutes. The axis comes from walking in this window, or the last one learned.
    static func annotate(_ series: inout [MinuteHR?], gravity: [Int64: [Double]], wear: WearHistory, defaults: UserDefaults = .standard) {
        let upperArm = series.indices.filter { series[$0].map { wear.location(at: Date(timeIntervalSince1970: Double($0.minute) * 60)) == .bicep } ?? false }
        guard !upperArm.isEmpty else { return }
        for index in upperArm { series[index]?.onUpperArm = true }
        let samples: [(gravity: [Double], motion: Double?, bpm: Double)] = upperArm.compactMap { index in
            guard let minute = series[index], let g = gravity[minute.minute] else { return nil }
            return (g, minute.motion, minute.average)
        }
        var axis = learnAxis(samples)
        if let axis { storeAxis(axis, defaults) } else { axis = storedAxis(defaults) }
        guard let axis else { return }
        for index in upperArm {
            guard let minute = series[index], let g = gravity[minute.minute] else { continue }
            series[index]?.armAngle = angle(g, axis: axis)
        }
    }
}
