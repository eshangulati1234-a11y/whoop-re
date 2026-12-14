import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var band: BandManager
    @EnvironmentObject private var store: DisplayStore
    @EnvironmentObject private var router: Router
    @State private var editingActivities = false
    @State private var pickedDay: DayPick?
    @State private var showCalendar = false
    @StateObject private var history = DayHistory()
    @AppStorage("developerMode") private var developerMode = false

    private var todaysWorkouts: [Workout] {
        let calendar = Calendar.current
        return band.workouts.filter { calendar.isDateInToday($0.start) }.sorted { $0.start > $1.start }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                header
                developerStatus
                orbitHero
                Card(padding: 18, radius: 22) {
                    LoadBar(strain: store.day.strain, target: LoadBar.target(for: store.day.recovery))
                }
                calibrationSection
                chips
                activities
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .screenBackground()
        
        .task { history.refresh(store) }
        .onChange(of: band.syncing) { _, _ in history.refresh(store) }
        .sheet(isPresented: $showCalendar) {
            CalendarSheet(history: history) { day in showCalendar = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pickedDay = DayPick(date: day) } }
        }
        .sheet(item: $pickedDay) { pick in
            DayDetailSheet(date: pick.date)
                .environmentObject(store).environmentObject(band).environmentObject(router)
                .presentationDetents([.large])
        }
    }

    @ViewBuilder private var calibrationSection: some View {
        switch store.calibration.phase {
        case .setup: SetupCard(setup: store.calibration.setup)
        case .calibrating, .early: CalibrationCard(state: store.calibration)
        case .calibrated:
            EmptyView()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(Typo.label(15, weight: .semibold)).foregroundStyle(Palette.secondary)
            Spacer()
            statusPill
            batteryChip
            Button { showCalendar = true } label: {
                Image(systemName: "calendar").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.secondary)
                    .frame(width: 32, height: 32).background(Palette.raised, in: Circle())
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel("Earlier days")
        }
    }

    // MARK: Orbit

    private var liveBPM: Int? {
        guard let current = store.current, Date().timeIntervalSince(current.date) < 15 else { return nil }
        return current.bpm
    }

    private var orbitArcs: [OrbitArc] {
        let since = Date().addingTimeInterval(-86400)
        var arcs = band.workouts.filter { ($0.end ?? Date()) > since }.map { OrbitArc(start: $0.start, end: $0.end ?? Date(), color: Palette.strain) }
        if let active = band.activeWorkout { arcs.append(OrbitArc(start: active.start, end: Date(), color: Palette.heart)) }
        arcs += store.detections.filter { $0.end > since }.map { OrbitArc(start: $0.start, end: $0.end, color: Palette.calories) }
        return arcs
    }

    private var orbitHero: some View {
        let day = store.day
        let headline = Headline.text(recovery: day.recovery, calibratingNights: day.recoveryCalibratingNights, hasSleep: store.lastSleep != nil)
        let tint = day.recovery?.band.color ?? Palette.strain
        return VStack(spacing: 10) {
            ZStack {
                HeartbeatAura(color: tint, bpm: liveBPM).padding(-24)
                OrbitDial(trace: store.dayTrace, sleep: store.lastSleep, arcs: orbitArcs, maxHR: ZoneConfig.maxHR, tint: tint) {
                    Button { router.tab = .sleep } label: {
                        VStack(spacing: 0) {
                            HStack(alignment: .firstTextBaseline, spacing: 1) {
                                Text(day.recovery.map { String($0.score) } ?? "—").font(Typo.number(68)).foregroundStyle(day.recovery == nil ? Palette.muted : Palette.text)
                                if day.recovery != nil { Text("%").font(Typo.number(22)).foregroundStyle(Palette.secondary) }
                            }
                            Text(headline.word.uppercased()).font(Typo.label(12, weight: .bold)).tracking(2.4).foregroundStyle(tint)
                        }
                    }
                    .buttonStyle(CardPressStyle())
                    .accessibilityLabel(day.recovery.map { "Recovery \($0.score) percent, \(headline.word)" } ?? headline.title)
                }
            }
            .frame(maxWidth: 380)
            .padding(.vertical, 8)
            Text(headline.title).font(Typo.label(22, weight: .bold)).foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Chips

    private var chips: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            Button { router.tab = .sleep } label: {
                MetricChip(label: "Sleep", value: store.lastSleep.map { Format.hoursMinutes($0.asleep) } ?? "—", color: Palette.sleep)
            }.buttonStyle(CardPressStyle())
            Button { router.tab = .heart } label: {
                MetricChip(label: liveBPM == nil ? "Heart" : "Live", value: liveBPM.map { "\($0) bpm" } ?? "—", color: Palette.heart, live: liveBPM != nil)
            }.buttonStyle(CardPressStyle())
            NavigationLink { CaloriesView() } label: {
                MetricChip(label: "Calories", value: store.day.calories.map { Format.kcal($0.total) } ?? "—", color: Palette.calories)
            }.buttonStyle(CardPressStyle())
            if StepService.isAvailable {
                MetricChip(label: "Steps", value: store.stepsToday.map { $0.formatted() } ?? "—", color: Palette.green)
            } else {
                MetricChip(label: "Strain", value: store.day.strain.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—", color: Palette.strain)
            }
        }
    }

    /// One word instead of a sentence: the full Bluetooth status lives in Device (and in Developer mode here).
    @ViewBuilder private var statusPill: some View {
        if band.syncing || (band.hasSavedBand && !band.ready) {
            let offline = !band.syncing
            let bluetoothOff = band.status.hasPrefix("Bluetooth")
            Button { router.tab = .device } label: {
                HStack(spacing: 6) {
                    if offline { Circle().fill(Palette.muted).frame(width: 7, height: 7) }
                    else { ProgressView().controlSize(.mini).tint(Palette.strain) }
                    Text(offline ? (bluetoothOff ? "Bluetooth off" : "Offline") : "Syncing")
                        .font(Typo.label(13, weight: .semibold)).foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 12).frame(height: 32)
                .background(Palette.raised, in: Capsule())
            }
            .buttonStyle(CardPressStyle())
            .accessibilityHint("Opens Device")
        }
    }

    @ViewBuilder private var developerStatus: some View {
        if developerMode {
            Text(band.status + (band.lastSync.map { " · synced \($0.formatted(.relative(presentation: .named)))" } ?? ""))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var batteryChip: some View {
        if let percent = band.batteryPercent, band.ready || band.batteryDate.map({ Date().timeIntervalSince($0) < 3600 }) ?? false {
            let charging = band.charging == true
            let symbol = charging ? "battery.100.bolt" : percent < 20 ? "battery.25" : percent < 60 ? "battery.50" : "battery.100"
            Button { router.tab = .device } label: {
                HStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(percent < 20 && !charging ? Palette.red : Palette.green)
                    Text("\(Int(percent.rounded()))%").font(Typo.number(15)).contentTransition(.numericText())
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Palette.raised, in: Capsule())
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel("Band battery \(Int(percent.rounded())) percent" + (charging ? ", charging" : ""))
        }
    }

    // MARK: Activities

    private var todaysDetections: [DisplayDetection] { store.detections.filter { Calendar.current.isDateInToday($0.start) } }

    private var activities: some View {
        let detections = todaysDetections
        let count = todaysWorkouts.count + detections.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Moments").font(Typo.label(18, weight: .bold))
                Spacer()
                if count > 0 {
                    Button(editingActivities ? "Done" : "Edit") { withAnimation(.snappy) { editingActivities.toggle() } }
                        .font(Typo.body(14, weight: .semibold)).frame(minWidth: 44, minHeight: 44)
                }
            }
            ForEach(detections) { detection in
                HStack(spacing: 10) {
                    if editingActivities { removeButton("Remove detected \(detection.guessedType)") { store.dismissDetection?(detection) } }
                    Button { router.presented = .detected(detection.id) } label: {
                        ActivityRow(
                            symbol: ActivityKind.symbol(for: detection.guessedType),
                            title: detection.guessedType,
                            subtitle: "\(Format.time(detection.start)) – \(Format.time(detection.end)) · \(Int(detection.duration / 60)) min",
                            strain: detection.strain,
                            stats: [.avgHR(detection.avgHR), .maxHR(detection.maxHR)]
                                + (detection.calories.map { [ActivityStat.kcal($0)] } ?? []),
                            badge: "Auto-detected", highlight: true, trailingHint: "Review")
                    }
                    .buttonStyle(CardPressStyle())
                }
                .contextMenu { Button(role: .destructive) { store.dismissDetection?(detection) } label: { Label("Not a workout", systemImage: "xmark") } }
            }
            ForEach(todaysWorkouts) { workout in
                HStack(spacing: 10) {
                    if editingActivities, workout.end != nil { removeButton("Remove \(workout.type) workout") { band.removeWorkout(id: workout.id) } }
                    Button { router.presented = .summary(workout.id) } label: { WorkoutListRow(workout: workout) }
                        .buttonStyle(CardPressStyle())
                }
                .contextMenu { if workout.end != nil { Button(role: .destructive) { band.removeWorkout(id: workout.id) } label: { Label("Remove", systemImage: "trash") } } }
            }
            if count == 0 {
                EmptyStateCard(
                    symbol: "figure.run", title: "No activity yet today",
                    message: "Workouts appear here automatically.",
                    tint: Palette.strain, actionTitle: "Workouts") { router.presented = .workouts }
            }
        }
        .onChange(of: count) { _, new in if new == 0 { editingActivities = false } }
    }

    private func removeButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); withAnimation(.snappy) { action() } } label: {
            Image(systemName: "minus.circle.fill").font(.system(size: 24)).foregroundStyle(Palette.heart).frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
        .transition(.move(edge: .leading).combined(with: .opacity))
    }

}

struct ProgressTrack: View {
    var progress: Double
    var color: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule().fill(color).frame(width: geo.size.width * max(0, min(1, progress)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}


struct DayPick: Identifiable { let date: Date; var id: Date { date } }

/// One earlier day: strain, calories, sleep and workouts.
struct DayDetailSheet: View {
    @State var date: Date
    @EnvironmentObject private var store: DisplayStore
    @Environment(\.dismiss) private var dismiss
    @State private var summary: DisplayDaySummary?
    @State private var steps: Int?

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Previous day")
                        Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).font(Typo.number(26)).lineLimit(1).minimumScaleFactor(0.7)
                        Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                            .disabled(!canMoveForward).accessibilityLabel("Next day")
                        Spacer()
                        Button("Done") { dismiss() }.font(Typo.body(15, weight: .semibold)).frame(minWidth: 44, minHeight: 44)
                    }
                    if let summary {
                        if !summary.hasHeartRate && summary.asleep == nil && summary.sleep == nil && summary.workouts.isEmpty {
                            EmptyStateCard(symbol: "calendar", title: "No data for this day", message: "Your band didn't record anything, or it hasn't synced that day yet.")
                        } else {
                            Card {
                                HStack(alignment: .top) {
                                    stat("Strain", summary.strain.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—", Palette.strain)
                                    stat("Calories", summary.calories.map { Format.kcal($0) } ?? "—", Palette.calories)
                                    stat("Sleep", summary.asleep.map { Format.hoursMinutes($0) } ?? "—", Palette.sleep)
                                }
                            }
                            if let steps {
                                Text("\(steps.formatted()) steps").font(Typo.body(13)).foregroundStyle(Palette.muted)
                            }
                            if let sleep = summary.sleep {
                                Text("Sleep").sectionLabel(size: 12, tracking: 1.8).padding(.top, 8)
                                SleepDetailSections(sleep: sleep, historical: true)
                            } else if let performance = summary.sleepPerformance {
                                Text("Sleep performance \(Int((performance * 100).rounded()))%").font(Typo.body(13)).foregroundStyle(Palette.muted)
                            }
                            Text("Workouts").sectionLabel(size: 12, tracking: 1.8).padding(.top, 8)
                            if summary.workouts.isEmpty {
                                Text("No workouts this day.").font(Typo.body(13)).foregroundStyle(Palette.muted)
                            }
                            ForEach(summary.workouts) { workout in
                                WorkoutDetailSections(workout: workout)
                                if workout.id != summary.workouts.last?.id { Hairline().padding(.vertical, 4) }
                            }
                        }
                    } else { ProgressView().tint(Palette.text).frame(maxWidth: .infinity).padding(.top, 40) }
                }
                .padding(20)
            }
        }
        
        .task(id: date) { summary = nil; steps = nil; summary = store.loadDay?(date); steps = await store.steps.steps(on: date) }
        .gesture(DragGesture(minimumDistance: 40).onEnded { value in
            if value.translation.width > 80 { move(-1) } else if value.translation.width < -80, canMoveForward { move(1) }
        })
    }

    private var canMoveForward: Bool {
        let cal = Calendar.current
        guard let next = cal.date(byAdding: .day, value: 1, to: date) else { return false }
        return next < cal.startOfDay(for: Date())
    }

    private func move(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: delta, to: date) else { return }
        if delta > 0 && !canMoveForward { return }
        Haptics.select(); date = next
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 6) {
            Text(value).font(Typo.number(30)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).sectionLabel(size: 11, tracking: 1.4)
        }
        .frame(maxWidth: .infinity)
    }
}
