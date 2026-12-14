import SwiftUI

// "Orbit": the last 24 hours as one object instead of three rings and a stack of tiles.
//
// The dial is a 24-hour clock with noon at the top and midnight at the bottom, like the sun's path, so
// night (and sleep) always sits low and the day rises over the top. Heart rate is drawn as radial spikes,
// last night's sleep as a band inside them, workouts as arcs on the rim, and "now" as a comet. Older data
// fades, so the newest part of the day reads first.

/// Clockwise angle from the top for a time of day: midnight at the bottom, noon at the top.
private func orbitAngle(_ date: Date, calendar: Calendar = .current) -> Double {
    let start = calendar.startOfDay(for: date)
    let minutes = date.timeIntervalSince(start) / 60
    return .pi + minutes / 1440 * 2 * .pi
}
private func orbitPoint(_ center: CGPoint, _ radius: CGFloat, _ angle: Double) -> CGPoint {
    CGPoint(x: center.x + radius * CGFloat(sin(angle)), y: center.y - radius * CGFloat(cos(angle)))
}

struct OrbitArc: Equatable {
    var start: Date
    var end: Date
    var color: Color
}

struct OrbitDial<Center: View>: View {
    var trace: [HRPoint]
    var sleep: DisplaySleep?
    var arcs: [OrbitArc]
    var maxHR: Int
    var tint: Color
    @ViewBuilder var center: Center

    var body: some View {
        // The heavy drawing depends only on the data; the comet is a separate layer that moves once a minute.
        ZStack {
            OrbitCanvas(trace: trace, sleep: sleep, arcs: arcs, maxHR: maxHR)
                .equatable()
            TimelineView(.everyMinute) { context in
                OrbitNow(date: context.date, tint: tint)
            }
            center
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .contain)
    }
}

private struct OrbitCanvas: View, Equatable {
    var trace: [HRPoint]
    var sleep: DisplaySleep?
    var arcs: [OrbitArc]
    var maxHR: Int

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = side / 2 - 10
            let spikeBase = outer * 0.70
            let spikeRoom = outer * 0.26
            let sleepRadius = outer * 0.62
            let now = Date()

            // Hour ticks: a soft ring of 24 dots, brighter every six hours.
            for hour in 0..<24 {
                let angle = .pi + Double(hour) / 24 * 2 * .pi
                let point = orbitPoint(center, outer + 2, angle)
                let major = hour % 6 == 0
                let dot = CGRect(x: point.x - (major ? 2 : 1), y: point.y - (major ? 2 : 1), width: major ? 4 : 2, height: major ? 4 : 2)
                context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(major ? 0.35 : 0.14)))
            }

            // Baseline circle the spikes grow from.
            context.stroke(Path(ellipseIn: CGRect(x: center.x - spikeBase, y: center.y - spikeBase, width: spikeBase * 2, height: spikeBase * 2)),
                           with: .color(.white.opacity(0.06)), lineWidth: 1)

            // Heart-rate spikes, coloured by zone, fading with age.
            let floor = 40.0, ceiling = Double(max(maxHR, 120))
            for point in trace {
                let age = now.timeIntervalSince(point.date)
                guard age >= 0, age <= 86400 else { continue }
                let level = min(1, max(0.04, (Double(point.bpm) - floor) / (ceiling - floor)))
                let angle = orbitAngle(point.date)
                let start = orbitPoint(center, spikeBase, angle)
                let end = orbitPoint(center, spikeBase + spikeRoom * CGFloat(level), angle)
                var path = Path(); path.move(to: start); path.addLine(to: end)
                let fade = 1 - 0.65 * age / 86400
                if let zone = ZoneBand.band(for: point.bpm, maxHR: maxHR) {
                    context.stroke(path, with: .color(zone.color.opacity(0.95 * fade)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                } else {
                    // Everyday heart rate: fine and quiet, so effort stands out.
                    context.stroke(path, with: .color(Color.white.opacity((0.10 + 0.45 * level) * fade)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                }
            }

            // Sleep: a band coloured by stage, or one violet arc when stages are unknown.
            if let sleep {
                func arc(_ from: Date, _ to: Date, _ color: Color, width: CGFloat) {
                    let a = orbitAngle(from), b0 = orbitAngle(to)
                    let b = b0 < a ? b0 + 2 * .pi : b0
                    var path = Path()
                    path.addArc(center: center, radius: sleepRadius, startAngle: .radians(a - .pi / 2), endAngle: .radians(b - .pi / 2), clockwise: false)
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .butt))
                }
                arc(sleep.start, sleep.end, Palette.sleep.opacity(0.18), width: 14)
                if let segments = sleep.segments, !segments.isEmpty {
                    for segment in segments { arc(segment.start, segment.end, segment.stage.orbitColor, width: segment.stage == .awake ? 4 : 10) }
                } else {
                    arc(sleep.start, sleep.end, Palette.sleep, width: 10)
                }
            }

            // Workouts and detected efforts on the rim.
            for item in arcs where item.end > now.addingTimeInterval(-86400) {
                let a = orbitAngle(max(item.start, now.addingTimeInterval(-86400)))
                let b0 = orbitAngle(item.end)
                let b = b0 < a ? b0 + 2 * .pi : b0
                var path = Path()
                path.addArc(center: center, radius: outer - 6, startAngle: .radians(a - .pi / 2), endAngle: .radians(max(b, a + 0.03) - .pi / 2), clockwise: false)
                context.stroke(path, with: .color(item.color.opacity(0.25)), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                context.stroke(path, with: .color(item.color), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }

    static func == (a: Self, b: Self) -> Bool { a.trace == b.trace && a.sleep == b.sleep && a.arcs == b.arcs && a.maxHR == b.maxHR }
}

private extension SleepStage {
    var orbitColor: Color {
        switch self {
        case .awake: Palette.awake
        case .light: Palette.sleep
        case .deep: Palette.deep
        case .rem: Palette.rem
        }
    }
}

/// "Now": a comet head on the rim with a short tail behind it.
private struct OrbitNow: View {
    var date: Date
    var tint: Color
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let radius = side / 2 - 10
            let angle = orbitAngle(date)
            let head = orbitPoint(center, radius - 6, angle)
            ZStack {
                Path { path in
                    path.addArc(center: center, radius: radius - 6, startAngle: .radians(angle - 0.35 - .pi / 2), endAngle: .radians(angle - .pi / 2), clockwise: false)
                }
                .stroke(AngularGradient(colors: [tint.opacity(0), tint.opacity(0.9)], center: .center,
                                        startAngle: .radians(angle - 0.35 - .pi / 2), endAngle: .radians(angle - .pi / 2)),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().fill(tint.opacity(0.3)).frame(width: 22, height: 22).position(head)
                Circle().fill(Color.white).frame(width: 9, height: 9).position(head)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A soft glow behind the dial, tinted by recovery, beating with the live heart rate.
/// Driven by a repeating Core Animation transform, so it costs no per-frame work on the CPU.
struct HeartbeatAura: View {
    var color: Color
    var bpm: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var beat = false

    var body: some View {
        // Restart the animation only when the pace changes meaningfully.
        let bucket = (bpm ?? 60) / 4
        Circle()
            .fill(RadialGradient(colors: [color.opacity(0.32), color.opacity(0.08), .clear], center: .center, startRadius: 10, endRadius: 220))
            .scaleEffect(beat && !reduceMotion && bpm != nil ? 1.07 : 0.97)
            .opacity(beat && !reduceMotion && bpm != nil ? 1 : 0.8)
            .animation(reduceMotion || bpm == nil ? nil : .easeInOut(duration: 30 / Double(max(40, min(200, bpm ?? 60)))).repeatForever(autoreverses: true), value: beat)
            .id(bucket)
            .onAppear { beat = true }
            .accessibilityHidden(true)
    }
}

/// Today's strain against the band your recovery suggests: how much room is left, at a glance.
struct LoadBar: View {
    var strain: Double?
    var target: ClosedRange<Double>?
    private static func x(_ value: Double, _ width: CGFloat) -> CGFloat { width * CGFloat(min(21, max(0, value)) / 21) }
    private var strainText: String {
        guard let strain else { return "—" }
        return String(format: "%.1f", strain)
    }
    private var aimText: String? {
        guard let target else { return nil }
        return "Aim \(Int(target.lowerBound))–\(Int(target.upperBound))"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Load").font(Typo.label(13, weight: .semibold)).foregroundStyle(Palette.secondary)
                Text(strainText).font(Typo.number(17)).foregroundStyle(Palette.text)
                Spacer()
                if let aimText {
                    Text(aimText).font(Typo.label(13, weight: .semibold)).foregroundStyle(Palette.muted)
                }
            }
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    if let target {
                        Capsule().fill(Palette.strain.opacity(0.22))
                            .frame(width: max(6, Self.x(target.upperBound, width) - Self.x(target.lowerBound, width)))
                            .offset(x: Self.x(target.lowerBound, width))
                    }
                    if let strain {
                        Capsule().fill(LinearGradient(colors: [Palette.strain, Palette.strainEnd], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, Self.x(strain, width)))
                    }
                }
            }
            .frame(height: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Load \(strainText) of 21. \(aimText ?? "")")
    }

    /// WHOOP-style guidance by recovery band: recovered days have room for more.
    static func target(for recovery: DisplayRecovery?) -> ClosedRange<Double>? {
        switch recovery?.band {
        case .green?: 14...18
        case .yellow?: 10...14
        case .red?: 4...10
        case nil: nil
        }
    }
}

/// A compact metric: coloured dot, value, short label. No sentences.
struct MetricChip: View {
    var label: String
    var value: String
    var color: Color
    var live = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7).opacity(live ? 1 : 0.9)
                Text(label).font(Typo.label(12, weight: .semibold)).foregroundStyle(Palette.muted)
            }
            Text(value).font(Typo.number(22)).foregroundStyle(value == "—" ? Palette.muted : Palette.text)
                .lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Palette.hairline, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
    }
}

enum Headline {
    /// One line in place of captions. Says what the numbers mean for today.
    static func text(recovery: DisplayRecovery?, calibratingNights: Int?, hasSleep: Bool) -> (title: String, word: String) {
        switch recovery?.band {
        case .green?: return ("Charged. Go for it.", "Charged")
        case .yellow?: return ("Steady. Train smart.", "Steady")
        case .red?: return ("Recover today.", "Recover")
        case nil:
            if let nights = calibratingNights { return ("Learning you · \(nights)/4 nights", "Learning") }
            return (hasSleep ? "Recovery soon." : "Wear it tonight.", "—")
        }
    }
}

// MARK: - Night dial

/// The night as a horseshoe: time runs clockwise from bedtime (lower left) over the top to waking (lower right).
/// Each stage sits at its own depth, so deep sleep sinks toward the centre and waking rises to the rim:
/// a hypnogram bent into a circle. A thin outer rim fills with hours slept against hours needed.
struct NightDial<Center: View>: View {
    var sleep: DisplaySleep
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            NightCanvas(sleep: sleep).equatable()
            center
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

private struct NightCanvas: View, Equatable {
    var sleep: DisplaySleep
    static let span = 250.0 * .pi / 180

    static func == (a: Self, b: Self) -> Bool { a.sleep == b.sleep }

    private static func depth(_ stage: SleepStage) -> CGFloat {
        switch stage {
        case .awake: 0.92
        case .rem: 0.80
        case .light: 0.68
        case .deep: 0.56
        }
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = side / 2 - 8
            let startAngle = -Self.span / 2   // from the top, clockwise
            let total = max(60, sleep.end.timeIntervalSince(sleep.start))
            func angle(_ date: Date) -> Double { startAngle + Self.span * min(1, max(0, date.timeIntervalSince(sleep.start) / total)) }
            func arc(_ radius: CGFloat, _ a: Double, _ b: Double) -> Path {
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: .radians(a - .pi / 2), endAngle: .radians(b - .pi / 2), clockwise: false)
                return path
            }

            // Depth guides.
            for stage in [SleepStage.awake, .rem, .light, .deep] {
                context.stroke(arc(outer * Self.depth(stage), startAngle, startAngle + Self.span),
                               with: .color(.white.opacity(0.05)), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            }

            // Hours slept against need, on the rim.
            let fill = min(1, sleep.asleep / max(1, sleep.need))
            context.stroke(arc(outer, startAngle, startAngle + Self.span), with: .color(.white.opacity(0.07)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            context.stroke(arc(outer, startAngle, startAngle + Self.span * fill),
                           with: .linearGradient(Gradient(colors: [Palette.sleep, Palette.sleepEnd]), startPoint: CGPoint(x: 0, y: size.height), endPoint: CGPoint(x: size.width, y: 0)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round))

            guard let segments = sleep.segments, !segments.isEmpty else {
                context.stroke(arc(outer * Self.depth(.light), startAngle, startAngle + Self.span), with: .color(Palette.sleep), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                return
            }
            // Risers between stages, then the stage arcs on top.
            for (previous, next) in zip(segments, segments.dropFirst()) {
                let a = angle(next.start)
                var riser = Path()
                riser.move(to: orbitPoint(center, outer * Self.depth(previous.stage), a))
                riser.addLine(to: orbitPoint(center, outer * Self.depth(next.stage), a))
                context.stroke(riser, with: .color(.white.opacity(0.18)), lineWidth: 1)
            }
            for segment in segments {
                let a = angle(segment.start), b = max(angle(segment.end), a + 0.004)
                let path = arc(outer * Self.depth(segment.stage), a, b)
                let color = segment.stage.orbitColor
                if segment.stage == .deep {
                    context.stroke(path, with: .color(color.opacity(0.3)), style: StrokeStyle(lineWidth: 16, lineCap: .butt))
                }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 8, lineCap: .butt))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Live orbit

/// The live trace wrapped around the current heart rate: oldest at the top, running clockwise to now.
struct LiveOrbit<Center: View>: View {
    var points: [HRPoint]
    var maxHR: Int
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            LiveOrbitCanvas(points: points, maxHR: maxHR).equatable()
            center
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

private struct LiveOrbitCanvas: View, Equatable {
    var points: [HRPoint]
    var maxHR: Int
    static func == (a: Self, b: Self) -> Bool { a.points == b.points && a.maxHR == b.maxHR }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = side / 2 - 6
            let base = outer * 0.68
            let room = outer * 0.30
            context.stroke(Path(ellipseIn: CGRect(x: center.x - base, y: center.y - base, width: base * 2, height: base * 2)),
                           with: .color(.white.opacity(0.07)), lineWidth: 1)
            let recent = Array(points.suffix(180))
            guard recent.count > 1 else { return }
            let values = recent.map(\.bpm)
            let lo = Double(max(35, (values.min() ?? 60) - 10)), hi = Double(max((values.max() ?? 100) + 10, Int(lo) + 40))
            // Fixed slots: the newest beat sits just left of the top and older ones trail anticlockwise.
            let slots = 180.0
            let step = 2 * .pi * 0.94 / (slots - 1)
            func slotAngle(_ index: Int) -> Double { (slots - 1 - Double(recent.count - 1 - index)) * step }
            for (index, point) in recent.enumerated() {
                let angle = slotAngle(index)
                let level = CGFloat((Double(point.bpm) - lo) / (hi - lo))
                var path = Path()
                path.move(to: orbitPoint(center, base, angle))
                path.addLine(to: orbitPoint(center, base + room * max(0.05, level), angle))
                let zone = ZoneBand.band(for: point.bpm, maxHR: maxHR)
                let age = Double(recent.count - 1 - index) / Double(recent.count)
                let color = zone?.color ?? Palette.heart
                context.stroke(path, with: .color(color.opacity(0.35 + 0.65 * (1 - age))), style: StrokeStyle(lineWidth: zone == nil ? 2 : 2.6, lineCap: .round))
            }
            // The newest beat gets a bright head.
            if let last = recent.last {
                let angle = slotAngle(recent.count - 1)
                let level = CGFloat((Double(last.bpm) - lo) / (hi - lo))
                let head = orbitPoint(center, base + room * max(0.05, level), angle)
                context.fill(Path(ellipseIn: CGRect(x: head.x - 9, y: head.y - 9, width: 18, height: 18)), with: .color(Palette.heart.opacity(0.3)))
                context.fill(Path(ellipseIn: CGRect(x: head.x - 4, y: head.y - 4, width: 8, height: 8)), with: .color(.white))
            }
        }
        .accessibilityHidden(true)
    }
}
