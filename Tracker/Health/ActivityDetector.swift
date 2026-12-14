import Foundation

/// Heart-rate-only workout detection over a per-minute series. Works the same on live
/// minutes and on synced history; re-running over the same data gives the same windows.
enum ActivityDetector {
    struct Candidate: Equatable {
        /// Minute index (Unix seconds / 60) of the first and last working minute.
        var startMinute: Int64
        var endMinute: Int64
        var average: Double
        var maximum: Int
        var guessedType: String
        var confidence: Double
        /// The series ended while the effort was still going.
        var isOpen: Bool
        var start: Date { Date(timeIntervalSince1970: Double(startMinute) * 60) }
        /// End of the last working minute.
        var end: Date { Date(timeIntervalSince1970: Double(endMinute + 1) * 60) }
        var minutes: Int { Int(endMinute - startMinute) + 1 }
    }

    /// The heart rate a minute must reach to count as work.
    ///
    /// - Without personal data: 60% of max HR.
    /// - With a measured resting rate: 40% of heart-rate reserve (zone 1), which tracks fitness.
    /// - With a quiet-awake rate: at least that plus a margin, so someone who sits at 90–100 bpm is not
    ///   "exercising" after a coffee. `sensitivity` raises the bar after dismissed detections.
    static func threshold(maxHR: Int, restingHR: Double? = nil, quietHR: Double? = nil, sensitivity: Double = 0) -> Double {
        let maximum = Double(maxHR)
        var value = HealthConstants.detectionThreshold * maximum
        if let restingHR, restingHR > 30, restingHR < maximum - 30 {
            value = restingHR + HealthConstants.detectionReserveShare * (maximum - restingHR)
        }
        if let quietHR, quietHR > 30 { value = max(value, quietHR + HealthConstants.detectionQuietMargin) }
        value += max(0, sensitivity)
        return min(max(value, 0.5 * maximum), 0.75 * maximum)
    }

    /// - Parameter walks: also report brisk walks (sustained movement, modestly raised heart rate). Calorie
    ///   accounting passes `false` and counts those minutes as everyday movement instead.
    static func detect(_ series: [MinuteHR?], firstMinute: Int64, maxHR: Int, restingHR: Double? = nil, quietHR: Double? = nil,
                       sensitivity: Double = 0, walks: Bool = true) -> [Candidate] {
        guard maxHR > 0, !series.isEmpty else { return [] }
        let threshold = threshold(maxHR: maxHR, restingHR: restingHR, quietHR: quietHR, sensitivity: sensitivity)
        let stillOverride = HealthConstants.detectionStillOverride * Double(maxHR)
        let walkFloor = quietHR.map { $0 + HealthConstants.detectionWalkMargin } ?? 0.5 * Double(maxHR)
        /// Raised heart rate with a moving wrist, or brisk walking (sustained movement, modestly raised heart rate).
        /// A raised heart rate with a perfectly still wrist is stress, heat or caffeine unless it is very high.
        func cardio(_ index: Int) -> Bool {
            guard let minute = series[index], minute.average >= threshold else { return false }
            // On the upper arm a steady effort (cycling, rowing, stepper) can leave the arm still, so the override is lower there.
            let override = minute.onUpperArm == true ? HealthConstants.detectionStillOverrideUpperArm * Double(maxHR) : stillOverride
            if let motion = minute.motion, motion < HealthConstants.detectionStillMotion, minute.average < override { return false }
            return true
        }
        func walking(_ index: Int) -> Bool {
            guard walks, let minute = series[index], let motion = minute.motion else { return false }
            return motion >= HealthConstants.detectionWalkMotion && minute.average >= walkFloor
        }
        func working(_ index: Int) -> Bool { cardio(index) || walking(index) }

        var ranges: [(from: Int, to: Int, open: Bool)] = []
        var start: Int?, lastWorking = 0, belowRun = 0, idleRun = 0
        func close(open: Bool) {
            guard let from = start else { return }
            ranges.append((from, lastWorking, open))
            start = nil
        }
        for index in series.indices {
            if start == nil {
                let lower = max(0, index - HealthConstants.detectionStartWindow + 1)
                let window = lower...index
                guard working(index), window.filter(working).count >= HealthConstants.detectionStartHits else { continue }
                var first = window.first(where: working) ?? index
                // The warm-up: include the minutes just before where heart rate was already climbing with a moving wrist.
                var steps = 0
                while steps < HealthConstants.detectionBacktrackMinutes, first > 0, let previous = series[first - 1], let current = series[first],
                      previous.average >= threshold - HealthConstants.detectionBacktrackBPM, previous.average <= current.average,
                      (previous.motion ?? HealthConstants.detectionWalkMotion) >= HealthConstants.detectionStillMotion {
                    first -= 1; steps += 1
                }
                start = first; lastWorking = index; belowRun = 0; idleRun = 0
            } else if working(index) {
                lastWorking = index; belowRun = 0; idleRun = 0
            } else {
                idleRun += 1
                if series[index] != nil { belowRun += 1 }
                if belowRun >= HealthConstants.detectionEndBelowMinutes || idleRun >= HealthConstants.detectionEndGapMinutes { close(open: false) }
            }
        }
        close(open: true)

        // Rest between sets or intervals: short breaks join one session.
        var merged: [(from: Int, to: Int, open: Bool)] = []
        for range in ranges {
            if let last = merged.last, range.from - last.to - 1 <= HealthConstants.detectionMergeGapMinutes {
                merged[merged.count - 1] = (last.from, range.to, range.open)
            } else { merged.append(range) }
        }
        return merged.compactMap { range in
            let minutes = range.to - range.from + 1
            guard minutes >= HealthConstants.detectionMinimumMinutes else { return nil }
            // A session carried by walking alone needs longer: ten minutes of pottering about is not a workout.
            let cardioShare = Double((range.from...range.to).filter(cardio).count) / Double(minutes)
            guard cardioShare >= 0.5 || minutes >= HealthConstants.detectionWalkMinimumMinutes else { return nil }
            return candidate(series, from: range.from, to: range.to, firstMinute: firstMinute, maxHR: maxHR, open: range.open)
        }
    }

    /// Activity type from intensity, heart-rate swings and, where recorded, wrist movement.
    /// Movement limits are in mean gravity change (milli-g); walking measured about 400. Untuned beyond that.
    static func classify(average: Double, variability: Double, motion: Double?, maxHR: Int) -> (type: String, confidence: Double) {
        let ratio = average / Double(maxHR)
        if let motion {
            if variability >= 8 && motion < 400 { return ("Strength", 0.6) }
            if motion >= 550 && ratio >= 0.68 { return ("Running", min(0.9, 0.7 + (ratio - 0.68) * 2)) }
            if motion >= 200 { return ratio >= 0.75 ? ("Running", 0.55) : ("Walking", 0.75) }
            if motion < 120 && ratio >= 0.6 && variability < 6 { return ("Cycling", 0.55) }
            return ("Other", 0.4)
        }
        if variability >= 8 { return ("Strength", 0.5) }
        if ratio >= 0.70 { return ("Running", min(0.9, 0.55 + (ratio - 0.70) * 2)) }
        if ratio < 0.65 { return ("Walking", 0.5) }
        return ("Other", 0.3)
    }

    private static func candidate(_ series: [MinuteHR?], from: Int, to: Int, firstMinute: Int64, maxHR: Int, open: Bool) -> Candidate {
        let minutes = series[from...to].compactMap { $0 }
        let averages = minutes.map(\.average)
        let average = Stats.mean(averages) ?? 0
        // Mean minute-to-minute change: steady efforts are low, interval-like efforts are high.
        let variability = Stats.mean(zip(averages, averages.dropFirst()).map { abs($1 - $0) }) ?? 0
        let motions = minutes.compactMap(\.motion)
        let motion = Double(motions.count) >= 0.6 * Double(max(1, minutes.count)) ? Stats.median(motions) : nil
        var (type, confidence) = classify(average: average, variability: variability, motion: motion, maxHR: maxHR)
        // Longer sessions are more certain; measured movement agreeing with the heart rate adds a little.
        confidence = min(0.95, confidence + min(0.1, Double(max(0, minutes.count - 10)) / 200) + (motion == nil ? 0 : 0.05))
        return Candidate(startMinute: firstMinute + Int64(from), endMinute: firstMinute + Int64(to), average: average,
                         maximum: minutes.map(\.maximum).max() ?? 0, guessedType: type, confidence: confidence, isOpen: open)
    }

    /// Share of `a` covered by `b`, 0...1.
    static func overlapShare(_ aStart: Date, _ aEnd: Date, _ bStart: Date, _ bEnd: Date) -> Double {
        let length = aEnd.timeIntervalSince(aStart)
        guard length > 0 else { return 0 }
        return max(0, min(aEnd, bEnd).timeIntervalSince(max(aStart, bStart))) / length
    }

    /// Merge fresh candidates into what is already stored.
    /// - A candidate mostly covered by a saved workout is dropped.
    /// - A candidate overlapping a stored detection updates it only while that one is pending; confirmed and
    ///   dismissed windows are never re-detected.
    /// Returns the detections to insert or update.
    static func reconcile(_ candidates: [Candidate], existing: [DetectedActivity], workouts: [(start: Date, end: Date)]) -> [DetectedActivity] {
        var changes: [DetectedActivity] = []
        for candidate in candidates {
            if workouts.contains(where: { overlapShare(candidate.start, candidate.end, $0.start, $0.end) > HealthConstants.detectionOverlapShare }) { continue }
            if let match = existing.first(where: { overlapShare(candidate.start, candidate.end, $0.start, $0.end) > 0 || overlapShare($0.start, $0.end, candidate.start, candidate.end) > 0 }) {
                guard match.status == .pending, match.start != candidate.start || match.end != candidate.end || match.isOpen != candidate.isOpen else { continue }
                var updated = match
                updated.start = min(match.start, candidate.start); updated.end = max(match.end, candidate.end)
                updated.isOpen = candidate.isOpen; updated.guessedType = candidate.guessedType; updated.confidence = candidate.confidence
                changes.append(updated)
            } else {
                changes.append(DetectedActivity(id: "det-\(candidate.startMinute)", start: candidate.start, end: candidate.end,
                                                guessedType: candidate.guessedType, confidence: candidate.confidence, status: .pending, isOpen: candidate.isOpen))
            }
        }
        return changes
    }
}
