//
//  NotchMascotModel.swift
//  boringNotch
//
//  Decides which mood the notch mascot is in, from live data:
//  Claude activity, CPU load and battery state.
//

import AppKit
import Combine
import CoreAudio
import Defaults
import Foundation

enum MascotMood: String, CaseIterable {
    case idle        // awake, blinking, looking around
    case sleeping    // nothing happening for a while
    case working     // Claude is running something
    case celebrating // Claude just finished
    case sweating    // CPU is under heavy load
    case tired       // battery is low and unplugged
    case charged     // charger was just plugged in
    case focusing    // a Pomodoro focus round is running
    case waving      // the screen just woke up: hello!
    case grooving    // headphones were just connected
    case proud       // the battery just reached 100%
    case tickled     // the cursor wiggled right next to it (picked by the view, not the model)
    case loud        // volume turned all the way up: covers its ears
    case shush       // sound muted
    case stuffed     // a running Claude session has almost no context left
    case needsYou    // Claude is waiting on the user: hand up!
    case meetingSoon // a calendar event starts within a minute
    case levelUp     // earned enough XP for the next level
    // Game-only poses (Claude Run), never picked by the model:
    case running
    case dizzy

    /// Moods that call for the user's attention.
    var needsAttention: Bool {
        switch self {
        case .working, .celebrating, .sweating, .tired, .charged: return true
        case .idle, .sleeping, .focusing, .running, .dizzy: return false
        case .waving, .grooving, .proud: return true
        case .tickled: return false
        case .loud, .shush, .stuffed, .needsYou, .meetingSoon, .levelUp: return true
        }
    }

    /// Redraw rate for the mood's animation. Quiet moods redraw less often to save energy.
    var frameInterval: Double {
        switch self {
        case .sleeping: return 1.0 / 8
        case .idle, .tired, .focusing: return 1.0 / 15
        case .working, .celebrating, .sweating, .charged, .running, .dizzy, .waving, .grooving, .proud, .tickled,
            .loud, .shush, .stuffed, .needsYou, .meetingSoon, .levelUp:
            return 1.0 / 30
        }
    }
}

@MainActor
final class NotchMascotModel: ObservableObject {
    static let shared = NotchMascotModel()

    @Published private(set) var mood: MascotMood = .idle
    /// The event the mascot is reminding about (shown in its tooltip).
    @Published private(set) var upcomingMeeting: EventModel?

    // Tuning
    private let celebrateDuration: TimeInterval = 6
    private let minRunTimeToCelebrate: TimeInterval = 8
    private let sleepAfter: TimeInterval = 90
    private let sweatThreshold = 0.80
    private let lowBatteryLevel: Float = 15
    /// A running session with less than this much context left makes the mascot "stuffed".
    private let lowContext = 0.15
    private let eventDuration: TimeInterval = 4
    /// The cursor coming this close (points) wakes the mascot up.
    private let wakeDistance: CGFloat = 180

    private let claude = ClaudeActivityManager.shared
    private let stats = SystemStatsManager.shared
    private let battery = BatteryStatusViewModel.shared
    private let pomodoro = PomodoroManager.shared
    private let volume = VolumeManager.shared
    private var lastVolume: Float?
    private var wasMuted: Bool?

    private var cancellables = Set<AnyCancellable>()
    private var clock: Timer?
    private var consumers = 0

    private var claudeRunningSince: Date?
    private var wasNeedingYou = false
    private var celebrateUntil: Date = .distantPast
    /// A short reaction to something that just happened (charger, headphones, wake, full battery).
    private var event: (mood: MascotMood, until: Date)?
    private var wasPluggedIn: Bool?
    private var lastBatteryLevel: Float?
    private let audio = AudioOutputWatcher()
    private var wakeObserver: NSObjectProtocol?
    private var meetingClock: Timer?
    private var remindedEventIDs: Set<String> = []
    private var lastExcitement: Date = Date()
    private var recentCPU: [Double] = []

    private init() {}

    // MARK: Lifecycle

    /// Reference-counted: the notch calls this while the mascot is on screen.
    func start() {
        consumers += 1
        guard consumers == 1 else { return }

        claude.start()
        stats.start()

        claude.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.claudeChanged() }
            .store(in: &cancellables)

        stats.$cpuUsage
            .receive(on: RunLoop.main)
            .sink { [weak self] cpu in self?.cpuChanged(cpu) }
            .store(in: &cancellables)

        battery.$isPluggedIn
            .receive(on: RunLoop.main)
            .sink { [weak self] plugged in self?.pluggedChanged(plugged) }
            .store(in: &cancellables)

        pomodoro.$isRunning.combineLatest(pomodoro.$phase)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.evaluate() }
            .store(in: &cancellables)

        battery.$levelBattery
            .receive(on: RunLoop.main)
            .sink { [weak self] level in self?.batteryLevelChanged(level) }
            .store(in: &cancellables)

        volume.$rawVolume
            .receive(on: RunLoop.main)
            .sink { [weak self] level in self?.volumeChanged(level) }
            .store(in: &cancellables)

        volume.$isMuted
            .receive(on: RunLoop.main)
            .sink { [weak self] muted in self?.muteChanged(muted) }
            .store(in: &cancellables)

        audio.onHeadphonesConnected = { [weak self] in self?.react(.grooving, duration: 6) }
        audio.start()

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.react(.waving, duration: 4) }
        }

        // Meetings: look a minute ahead every 20 seconds.
        let m = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkMeetings() }
        }
        m.tolerance = 5
        RunLoop.main.add(m, forMode: .common)
        meetingClock = m
        Task { await checkMeetings() }

        // Re-evaluate on a slow clock so sleep / celebration timeouts fire without new data.
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluate() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        clock = t

        lastExcitement = Date()
        evaluate()
    }

    func stop() {
        consumers = max(0, consumers - 1)
        guard consumers == 0 else { return }
        cancellables.removeAll()
        wasPluggedIn = nil
        lastBatteryLevel = nil
        lastVolume = nil
        wasMuted = nil
        audio.stop()
        meetingClock?.invalidate()
        meetingClock = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        clock?.invalidate()
        clock = nil
        claude.stop()
        stats.stop()
    }

    // MARK: Inputs

    private func claudeChanged() {
        let running = claude.runningCount > 0
        let now = Date()

        let needsYou = claude.needsYouCount > 0
        if needsYou && !wasNeedingYou {
            lastExcitement = now  // visual only, no sound (user's choice)
        }
        wasNeedingYou = needsYou
        // Waiting on the user is not "finished": don't celebrate when it pauses for permission.
        if needsYou { claudeRunningSince = claudeRunningSince ?? now }

        if running {
            if claudeRunningSince == nil { claudeRunningSince = now }
            lastExcitement = now
        } else if !needsYou, let since = claudeRunningSince {
            // Claude just stopped. Celebrate only if it actually worked for a while.
            claudeRunningSince = nil
            if now.timeIntervalSince(since) >= minRunTimeToCelebrate {
                celebrateUntil = now.addingTimeInterval(celebrateDuration)
                lastExcitement = now
                if Defaults[.mascotSound] { NSSound(named: "Glass")?.play() }
                MascotProgress.shared.award(2)  // a finished Claude turn
            }
        }
        evaluate()
    }

    private func pluggedChanged(_ plugged: Bool) {
        defer { wasPluggedIn = plugged }
        // Only a real change counts, not the first value after start().
        guard let was = wasPluggedIn, !was, plugged else { return }
        react(.charged, duration: eventDuration)
    }

    private func batteryLevelChanged(_ level: Float) {
        defer { lastBatteryLevel = level }
        // Crossing into 100% while plugged in (not the first reading after start()).
        guard let last = lastBatteryLevel, last < 100, level >= 100, battery.isPluggedIn else { return }
        react(.proud, duration: 5)
    }

    private func volumeChanged(_ level: Float) {
        defer { lastVolume = level }
        guard let last = lastVolume else { return }
        if last < 0.99 && level >= 0.99 {
            react(.loud, duration: 3)
        } else if last > 0 && level <= 0.001 {
            react(.shush, duration: 3)
        }
    }

    private func muteChanged(_ muted: Bool) {
        defer { wasMuted = muted }
        guard let was = wasMuted, !was, muted else { return }
        react(.shush, duration: 3)
    }

    private func checkMeetings() async {
        let soon = await CalendarManager.shared.eventsStarting(within: 60)
        if let next = soon.sorted(by: { $0.start < $1.start }).first, !remindedEventIDs.contains(next.id) {
            remindedEventIDs.insert(next.id)
            upcomingMeeting = next
            // Remind until shortly after it starts.
            event = (.meetingSoon, next.start.addingTimeInterval(30))
            lastExcitement = Date()
            evaluate()
        } else if let current = upcomingMeeting, current.start.addingTimeInterval(30) < Date() {
            upcomingMeeting = nil
        }
    }

    /// Called by `MascotProgress` when a new level is reached.
    func celebrateLevelUp() {
        react(.levelUp, duration: 5)
    }

    /// Show a reaction for a few seconds, with an optional sound.
    private func react(_ reaction: MascotMood, duration: TimeInterval) {
        let now = Date()
        event = (reaction, now.addingTimeInterval(duration))
        lastExcitement = now
        if Defaults[.mascotSound] {
            NSSound(named: reaction == .proud ? "Hero" : "Pop")?.play()
        }
        evaluate()
    }

    private func cpuChanged(_ cpu: Double) {
        recentCPU.append(cpu)
        if recentCPU.count > 5 { recentCPU.removeFirst() }
        evaluate()
    }

    // MARK: Mood

    private func evaluate() {
        let now = Date()
        let averageCPU = recentCPU.isEmpty ? 0 : recentCPU.reduce(0, +) / Double(recentCPU.count)

        if MascotGeometry.cursorDistance() < wakeDistance {
            lastExcitement = now  // someone is nearby: stay awake
        }

        let next: MascotMood
        if claude.needsYouCount > 0 {
            lastExcitement = now
            next = .needsYou
        } else if now < celebrateUntil {
            next = .celebrating
        } else if let event, now < event.until {
            next = event.mood
        } else if claude.sessions.contains(where: { $0.isRunning && $0.remainingFraction < lowContext }) {
            next = .stuffed
        } else if claude.runningCount > 0 {
            next = .working
        } else if pomodoro.isRunning && pomodoro.phase == .focus {
            lastExcitement = now
            next = .focusing
        } else if battery.levelBattery <= lowBatteryLevel && !battery.isPluggedIn && battery.levelBattery > 0 {
            next = .tired
        } else if averageCPU > sweatThreshold && recentCPU.count >= 3 {
            lastExcitement = now
            next = .sweating
        } else if now.timeIntervalSince(lastExcitement) > sleepAfter {
            next = .sleeping
        } else {
            next = .idle
        }

        if next != mood {
            mood = next
        }
    }
}


// MARK: - Headphones

/// Watches the default audio output and reports when it switches to headphones
/// (Bluetooth / AirPods, or the built-in headphone jack). Event driven, no polling.
final class AudioOutputWatcher {
    var onHeadphonesConnected: (@MainActor () -> Void)?

    private var listener: AudioObjectPropertyListenerBlock?
    private var wasHeadphones = false
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    func start() {
        guard listener == nil else { return }
        wasHeadphones = Self.defaultOutputIsHeadphones()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            let now = Self.defaultOutputIsHeadphones()
            if now && !self.wasHeadphones, let callback = self.onHeadphonesConnected {
                Task { @MainActor in callback() }
            }
            self.wasHeadphones = now
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
    }

    func stop() {
        guard let listener else { return }
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        self.listener = nil
    }

    private static func defaultOutputIsHeadphones() -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr
        else { return false }

        var transport = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyTransportType
        if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &transport) == noErr,
            transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        {
            return true
        }

        // Built-in output: the data source says "hdpn" when something is in the headphone jack.
        var source = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyDataSource
        addr.mScope = kAudioDevicePropertyScopeOutput
        if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &source) == noErr {
            return source == 0x6864_706E  // 'hdpn'
        }
        return false
    }
}

// MARK: - XP and levels

/// The mascot grows with you: XP for finished Claude turns, Pomodoro focus rounds and
/// Claude Run records. Levels unlock accessories (bow tie at 3, sunglasses at 5, crown at 10).
/// Stored in UserDefaults on this Mac.
@MainActor
final class MascotProgress: ObservableObject {
    static let shared = MascotProgress()

    @Published private(set) var xp: Int

    private static let storageKey = "mascotXP"

    private init() {
        xp = UserDefaults.standard.integer(forKey: Self.storageKey)
    }

    /// XP needed to go from `level` to `level + 1`: 10, 15, 20, …
    nonisolated static func cost(of level: Int) -> Int { 10 + 5 * (level - 1) }

    nonisolated static func level(for xp: Int) -> (level: Int, into: Int, needed: Int) {
        var level = 1
        var left = xp
        while left >= cost(of: level) {
            left -= cost(of: level)
            level += 1
        }
        return (level, left, cost(of: level))
    }

    var level: Int { Self.level(for: xp).level }
    var progressText: String {
        let p = Self.level(for: xp)
        return "Lv \(p.level) · \(p.into)/\(p.needed) XP"
    }

    func award(_ points: Int) {
        let before = level
        xp += points
        UserDefaults.standard.set(xp, forKey: Self.storageKey)
        if level > before {
            NotchMascotModel.shared.celebrateLevelUp()
        }
    }
}
