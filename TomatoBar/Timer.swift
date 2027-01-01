import Combine
import KeyboardShortcuts
import SwiftState
import SwiftUI

/// Keys used by `UserDefaults`. Keeping the original names means existing
/// installations keep their preferences after the redesign.
enum TBPreferences {
    static let stopAfterBreak = "stopAfterBreak"
    static let showTimerInMenuBar = "showTimerInMenuBar"
    static let workIntervalLength = "workIntervalLength"
    static let shortRestIntervalLength = "shortRestIntervalLength"
    static let longRestIntervalLength = "longRestIntervalLength"
    static let workIntervalsInSet = "workIntervalsInSet"
    static let overrunTimeLimit = "overrunTimeLimit"
    static let focusTags = "focusTags"
    static let selectedFocusTag = "selectedFocusTag"

    static let windupVolume = "windupVolume"
    static let dingVolume = "dingVolume"
    static let tickingVolume = "tickingVolume"
}

final class TBTimer: NSObject, ObservableObject {
    static let workIntervalRange = 1 ... (Int.max / 60)
    static let shortRestIntervalRange = 1 ... 60
    static let longRestIntervalRange = 1 ... 60
    static let workIntervalsInSetRange = 1 ... 10

    // MARK: - Preferences

    @Published var stopAfterBreak: Bool {
        didSet {
            defaults.set(stopAfterBreak, forKey: TBPreferences.stopAfterBreak)
        }
    }

    /// Whether a new focus interval starts automatically when a break ends.
    /// This is stored as the inverse of the legacy `stopAfterBreak` preference
    /// so existing installations retain their current behavior.
    var automaticallyStartAfterBreak: Bool {
        get { !stopAfterBreak }
        set { stopAfterBreak = !newValue }
    }

    @Published var showTimerInMenuBar: Bool {
        didSet {
            defaults.set(showTimerInMenuBar, forKey: TBPreferences.showTimerInMenuBar)
            updateMenuBarTitle()
        }
    }

    @Published var workIntervalLength: Int {
        didSet {
            defaults.set(workIntervalLength, forKey: TBPreferences.workIntervalLength)
        }
    }

    @Published var shortRestIntervalLength: Int {
        didSet {
            defaults.set(shortRestIntervalLength, forKey: TBPreferences.shortRestIntervalLength)
        }
    }

    @Published var longRestIntervalLength: Int {
        didSet {
            defaults.set(longRestIntervalLength, forKey: TBPreferences.longRestIntervalLength)
        }
    }

    @Published var workIntervalsInSet: Int {
        didSet {
            defaults.set(workIntervalsInSet, forKey: TBPreferences.workIntervalsInSet)
        }
    }

    // MARK: - Published state

    @Published private(set) var phase: TBStateMachineStates = .idle
    @Published private(set) var timeLeft: TimeInterval = 0
    @Published private(set) var totalDuration: TimeInterval = 0
    @Published private(set) var completedWorkIntervals = 0
    @Published private(set) var isLongRest = false
    @Published private(set) var isPaused = false
    @Published private(set) var focusTags: [String]
    @Published var selectedFocusTag: String? {
        didSet {
            if let selectedFocusTag {
                defaults.set(selectedFocusTag, forKey: TBPreferences.selectedFocusTag)
            } else {
                defaults.removeObject(forKey: TBPreferences.selectedFocusTag)
            }
            if oldValue != selectedFocusTag, phase == .work, !isPaused {
                logger.append(event: TBLogEventTag(tag: selectedFocusTag))
            }
        }
    }

    /// Set by the status item while the popover is visible. When the popover
    /// is closed, there is no reason to publish a timestamp every second: only
    /// the menu bar title needs the current value.
    var isPopoverVisible = false

    // MARK: - Dependencies

    let player: TBPlayer

    private let defaults: UserDefaults
    private let stateMachine = TBStateMachine(state: .idle)
    private let notificationCenter = TBNotificationCenter()
    private let overrunTimeLimit: TimeInterval

    // MARK: - Timer

    private var finishTime: Date?
    private var timer: DispatchSourceTimer?
    private var pausedPhase: TBStateMachineStates?
    private var isStandaloneRest = false
    private var wakeObserver: NSObjectProtocol?
    private var lastMenuBarTitle: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        workIntervalLength = Self.clamp(
            defaults.object(forKey: TBPreferences.workIntervalLength) as? Int ?? 25,
            to: Self.workIntervalRange
        )
        shortRestIntervalLength = Self.clamp(
            defaults.object(forKey: TBPreferences.shortRestIntervalLength) as? Int ?? 5,
            to: Self.shortRestIntervalRange
        )
        longRestIntervalLength = Self.clamp(
            defaults.object(forKey: TBPreferences.longRestIntervalLength) as? Int ?? 15,
            to: Self.longRestIntervalRange
        )
        workIntervalsInSet = Self.clamp(
            defaults.object(forKey: TBPreferences.workIntervalsInSet) as? Int ?? 4,
            to: Self.workIntervalsInSetRange
        )
        let savedTags = defaults.stringArray(forKey: TBPreferences.focusTags) ?? []
        focusTags = savedTags
        if let savedTag = defaults.string(forKey: TBPreferences.selectedFocusTag),
           savedTags.contains(savedTag)
        {
            selectedFocusTag = savedTag
        } else {
            selectedFocusTag = nil
        }
        stopAfterBreak = defaults.object(forKey: TBPreferences.stopAfterBreak) as? Bool ?? false
        showTimerInMenuBar = defaults.object(forKey: TBPreferences.showTimerInMenuBar) as? Bool ?? true
        let overrunLimit = defaults.object(forKey: TBPreferences.overrunTimeLimit) as? Double ?? -60
        overrunTimeLimit = min(overrunLimit, -1)

        player = TBPlayer(defaults: defaults)

        super.init()

        configureStateMachine()

        KeyboardShortcuts.onKeyUp(for: .startStopTimer) { [weak self] in
            self?.startStop()
        }
        notificationCenter.setActionHandler { [weak self] action in
            self?.handleNotificationAction(action)
        }

        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )

        // `DispatchSourceTimer` does not fire while the Mac is asleep. Catch up
        // as soon as the machine wakes instead of waiting for the next tick.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onTimerTick()
        }
    }

    deinit {
        timer?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    // MARK: - Derived values

    var isRunning: Bool {
        phase != .idle && !isPaused
    }

    var progress: Double {
        guard phase != .idle, totalDuration > 0 else {
            return 0
        }
        return min(max(1 - timeLeft / totalDuration, 0), 1)
    }

    var timeString: String {
        let seconds: Int
        switch phase {
        case .idle:
            seconds = workIntervalLength * 60
        case .work, .rest, .paused:
            let remaining = finishTime.map { max($0.timeIntervalSinceNow, 0) } ?? max(timeLeft, 0)
            seconds = Int(ceil(remaining))
        }
        return Self.format(seconds: seconds)
    }

    var sessionNumber: Int {
        let setLength = max(workIntervalsInSet, 1)
        switch phase {
        case .idle:
            return 0
        case .work:
            return min(completedWorkIntervals + 1, setLength)
        case .rest, .paused:
            return min(max(completedWorkIntervals, 1), setLength)
        }
    }

    // MARK: - Public actions

    func startStop() {
        if isPaused {
            stateMachine <-! .discardPause
        } else {
            stateMachine <-! .startStop
        }
    }

    /// Start a focus interval immediately using one of the supplied quick-start durations.
    /// The upper bound keeps conversion from minutes to seconds within Int.
    func startFocus(minutes: Int) {
        guard phase == .idle, Self.workIntervalRange.contains(minutes) else {
            return
        }
        workIntervalLength = minutes
        startStop()
    }

    /// Start a standalone short break using the configured short-break duration.
    func startShortBreak() {
        guard phase == .idle else { return }
        stateMachine <-! .startShortBreak
    }

    /// Start a standalone long break using the configured long-break duration.
    func startLongBreak() {
        guard phase == .idle else { return }
        stateMachine <-! .startLongBreak
    }

    /// Pause or resume the current focus or break interval without losing its remaining time.
    func togglePause() {
        guard phase != .idle else { return }
        if isPaused {
            guard timeLeft > 0 else { return }
            stateMachine <-! .resume
        } else {
            guard let finishTime else { return }
            guard finishTime.timeIntervalSinceNow > 0 else {
                onTimerTick()
                return
            }
            stateMachine <-! .pause
        }
    }

    func skipRest() {
        stateMachine <-! .skipRest
    }

    func addFocusTag(_ rawTag: String) {
        let cleaned = rawTag.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = String(cleaned.prefix(32))
        guard !tag.isEmpty,
              !focusTags.contains(where: { $0.localizedCaseInsensitiveCompare(tag) == .orderedSame })
        else {
            return
        }
        focusTags.append(tag)
        defaults.set(focusTags, forKey: TBPreferences.focusTags)
        selectedFocusTag = tag
    }

    func removeFocusTag(_ tag: String) {
        focusTags.removeAll { $0.localizedCaseInsensitiveCompare(tag) == .orderedSame }
        defaults.set(focusTags, forKey: TBPreferences.focusTags)
        if selectedFocusTag?.localizedCaseInsensitiveCompare(tag) == .orderedSame {
            selectedFocusTag = nil
        }
    }

    /// Persist the active focus or break interval before normal app termination.
    func finishActiveInterval() {
        guard phase != .idle else { return }
        startStop()
    }

    /// Bring the published countdown up to date when the popover becomes
    /// visible again. While it is closed, `timeLeft` is intentionally not
    /// updated on every tick.
    func refreshTimeLeft() {
        guard phase != .idle, let finishTime else {
            return
        }
        timeLeft = max(finishTime.timeIntervalSinceNow, 0)
    }

    func shutdown() {
        stopTimer()
        player.stopAll()
        updateMenuBarTitle()
    }

    // MARK: - URL scheme

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor,
                                         withReplyEvent _: NSAppleEventDescriptor)
    {
        guard let urlString = event.forKeyword(AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString),
              url.scheme?.caseInsensitiveCompare("tomatobar") == .orderedSame,
              let command = url.host?.lowercased()
        else {
            print("url handling error: cannot parse url")
            return
        }

        switch command {
        case "startstop":
            startStop()
        case "skiprest":
            skipRest()
        case "show":
            TBStatusItem.shared?.showPopover(nil)
        case "hide":
            TBStatusItem.shared?.closePopover(nil)
        default:
            print("url handling error: unknown command \(command)")
        }
    }

    // MARK: - State machine

    private func configureStateMachine() {
        /*
         * State diagram
         *
         *                 start/stop
         *       +--------------+-------------+
         *       |              |             |
         *       |  start/stop  |  timerFired |
         *       V    |         |    |        |
         * +--------+ |  +--------+  | +--------+
         * | idle   |--->| work   |--->| rest   |
         * +--------+    +--------+    +--------+
         *   A                  A        |    |
         *   |                  |        |    |
         *   |                  +--------+    |
         *   |  timerFired (!stopAfterBreak)  |
         *   |             skipRest           |
         *   |                                |
         *   +--------------------------------+
         *      timerFired (stopAfterBreak)
         *
         */
        stateMachine.addRoutes(event: .startStop, transitions: [
            .idle => .work, .work => .idle, .rest => .idle,
        ])
        stateMachine.addRoutes(event: .startShortBreak, transitions: [.idle => .rest])
        stateMachine.addRoutes(event: .startLongBreak, transitions: [.idle => .rest])
        stateMachine.addRoutes(event: .pause, transitions: [
            .work => .paused, .rest => .paused,
        ])
        stateMachine.addRoutes(event: .resume, transitions: [.paused => .work]) { [weak self] _ in
            self?.pausedPhase == .work
        }
        stateMachine.addRoutes(event: .resume, transitions: [.paused => .rest]) { [weak self] _ in
            self?.pausedPhase == .rest
        }
        stateMachine.addRoutes(event: .discardPause, transitions: [.paused => .idle])
        stateMachine.addRoutes(event: .skipRest, transitions: [.paused => .work]) { [weak self] _ in
            self?.pausedPhase == .rest && !(self?.isStandaloneRest ?? false)
        }
        stateMachine.addRoutes(event: .skipRest, transitions: [.paused => .idle]) { [weak self] _ in
            self?.pausedPhase == .rest && (self?.isStandaloneRest ?? false)
        }
        stateMachine.addRoutes(event: .timerFired, transitions: [.work => .rest])
        stateMachine.addRoutes(event: .timerFired, transitions: [.rest => .idle]) { [weak self] _ in
            !(self?.automaticallyStartAfterBreak ?? false) || (self?.isStandaloneRest ?? false)
        }
        stateMachine.addRoutes(event: .timerFired, transitions: [.rest => .work]) { [weak self] _ in
            (self?.automaticallyStartAfterBreak ?? false) && !(self?.isStandaloneRest ?? false)
        }
        stateMachine.addRoutes(event: .skipRest, transitions: [.rest => .work]) { [weak self] _ in
            !(self?.isStandaloneRest ?? false)
        }
        stateMachine.addRoutes(event: .skipRest, transitions: [.rest => .idle]) { [weak self] _ in
            self?.isStandaloneRest ?? false
        }

        /*
         * "Finish" handlers are called when a time interval ends.
         * "End" handlers are called when a time interval ends or is cancelled.
         *
         * Orders are explicit here: the work-finish handler must increment the
         * interval counter before the rest-start handler picks a long break.
         */
        stateMachine.addAnyHandler(.any => .work, order: 1) { [weak self] context in
            guard let self else { return }
            if context.fromState == .paused, context.event == .resume {
                self.onResume()
            } else {
                self.onWorkStart()
            }
        }
        stateMachine.addAnyHandler(.work => .rest, order: 0) { [weak self] _ in
            self?.onWorkFinish()
        }
        stateMachine.addAnyHandler(.work => .any, order: 2) { [weak self] _ in
            self?.onWorkEnd()
        }
        stateMachine.addAnyHandler(.any => .rest, order: 3) { [weak self] context in
            guard let self else { return }
            if context.fromState == .paused, context.event == .resume {
                self.onResume()
            } else {
                self.onRestStart(context: context)
            }
        }
        stateMachine.addAnyHandler(.any => .paused, order: 3) { [weak self] _ in
            self?.onPause()
        }
        stateMachine.addAnyHandler(.rest => .work, order: 0) { [weak self] context in
            self?.onRestFinish(context: context)
        }
        stateMachine.addAnyHandler(.rest => .idle, order: 0) { [weak self] context in
            guard context.event == .timerFired, self?.isStandaloneRest == true else { return }
            self?.onRestFinish(context: context)
        }
        stateMachine.addAnyHandler(.any => .idle, order: 3) { [weak self] _ in
            self?.onIdleStart()
        }
        stateMachine.addAnyHandler(.any => .any, order: 200) { [weak self] context in
            let tag = context.toState == .work ? self?.selectedFocusTag : nil
            logger.append(event: TBLogEventTransition(fromContext: context, tag: tag))
        }

        stateMachine.addErrorHandler { context in
            let event = context.event.map { "\($0)" } ?? "none"
            print("state transition ignored: \(event) (\(context.fromState) -> \(context.toState))")
        }
    }

    private func onWorkStart() {
        promptForFocusTag()

        isPaused = false
        pausedPhase = nil
        isStandaloneRest = false
        if isLongRest {
            completedWorkIntervals = 0
            isLongRest = false
        }

        phase = .work
        TBStatusItem.shared?.setIcon(name: .work)
        player.playWindup()
        player.startTicking()
        startTimer(seconds: max(workIntervalLength, 1) * 60)
    }

    /// Ask for a tag on every new focus interval. The editable combo box
    /// supports existing tags, creating a new tag by typing, and no tag.
    private func promptForFocusTag() {
        let noTagTitle = NSLocalizedString("TBPopoverView.tag.none", comment: "No focus tag")
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("TBTimer.tagPrompt.title", comment: "Focus tag prompt title")
        alert.informativeText = NSLocalizedString("TBTimer.tagPrompt.message", comment: "Focus tag prompt instructions")
        alert.alertStyle = .informational

        let picker = NSComboBox(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        picker.isEditable = true
        picker.addItems(withObjectValues: [noTagTitle] + focusTags)
        picker.stringValue = selectedFocusTag ?? noTagTitle
        alert.accessoryView = picker
        alert.addButton(withTitle: NSLocalizedString("TBTimer.tagPrompt.start", comment: "Start focus button"))

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            selectedFocusTag = nil
            return
        }

        let cleaned = picker.stringValue.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.caseInsensitiveCompare(noTagTitle) != .orderedSame else {
            selectedFocusTag = nil
            return
        }

        let tag = String(cleaned.prefix(32))
        if let existingTag = focusTags.first(where: {
            $0.localizedCaseInsensitiveCompare(tag) == .orderedSame
        }) {
            selectedFocusTag = existingTag
        } else {
            addFocusTag(tag)
        }
    }

    private func onWorkFinish() {
        completedWorkIntervals += 1
        player.playDing()
    }

    private func onWorkEnd() {
        player.stopTicking()
    }

    private func onRestStart(context: TBStateMachine.Context) {
        isPaused = false
        pausedPhase = nil

        let isManualShortBreak = context.event == .startShortBreak
        let isManualLongBreak = context.event == .startLongBreak
        isStandaloneRest = isManualShortBreak || isManualLongBreak

        let isLong: Bool
        if isManualLongBreak {
            isLong = true
        } else if isManualShortBreak {
            isLong = false
        } else {
            isLong = completedWorkIntervals >= max(workIntervalsInSet, 1)
        }
        isLongRest = isLong

        let length = isLong ? longRestIntervalLength : shortRestIntervalLength
        let body = NSLocalizedString(
            isLong ? "TBTimer.onRestStart.long.body" : "TBTimer.onRestStart.short.body",
            comment: "Break body"
        )

        phase = .rest
        TBStatusItem.shared?.setIcon(name: isLong ? .longRest : .shortRest)
        if !isStandaloneRest {
            notificationCenter.send(
                title: NSLocalizedString("TBTimer.onRestStart.title", comment: "Time's up title"),
                body: body,
                category: .restStarted
            )
        }
        startTimer(seconds: max(length, 1) * 60)
    }

    private func onRestFinish(context: TBStateMachine.Context) {
        guard context.event != .skipRest else {
            return
        }
        notificationCenter.send(
            title: NSLocalizedString("TBTimer.onRestFinish.title", comment: "Break is over title"),
            body: NSLocalizedString("TBTimer.onRestFinish.body", comment: "Break is over body"),
            category: .restFinished
        )
    }

    private func onIdleStart() {
        phase = .idle
        isPaused = false
        pausedPhase = nil
        isStandaloneRest = false
        stopTimer()
        player.stopTicking()
        completedWorkIntervals = 0
        isLongRest = false
        TBStatusItem.shared?.setIcon(name: .idle)
        updateMenuBarTitle()
    }

    private func handleNotificationAction(_ action: TBNotification.Action) {
        guard action == .skipRest, phase == .rest else {
            return
        }
        skipRest()
    }

    private func onPause() {
        guard phase != .idle, let finishTime else { return }
        pausedPhase = phase
        timeLeft = max(finishTime.timeIntervalSinceNow, 0)
        self.finishTime = nil
        timer?.cancel()
        timer = nil
        isPaused = true
        updateMenuBarTitle()
    }

    private func onResume() {
        guard isPaused, pausedPhase != nil, timeLeft > 0 else { return }
        isPaused = false
        finishTime = Date().addingTimeInterval(timeLeft)
        scheduleTimer()
        if phase == .work {
            player.startTicking()
        }
        updateMenuBarTitle()
    }

    // MARK: - Countdown

    private func startTimer(seconds: Int) {
        stopTimer()
        guard seconds > 0 else {
            return
        }

        let duration = TimeInterval(seconds)
        totalDuration = duration
        timeLeft = duration
        finishTime = Date().addingTimeInterval(duration)
        scheduleTimer()
        updateMenuBarTitle()
    }

    private func scheduleTimer() {
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(
            deadline: .now() + .seconds(1),
            repeating: .seconds(1),
            leeway: .milliseconds(250)
        )
        source.setEventHandler { [weak self] in
            self?.onTimerTick()
        }
        timer = source
        source.resume()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
        finishTime = nil
        timeLeft = 0
        totalDuration = 0
        isPaused = false
        pausedPhase = nil
    }

    private func onTimerTick() {
        guard let finishTime else {
            return
        }

        let remaining = finishTime.timeIntervalSinceNow

        // While the popover is closed, do not publish a new time value every
        // second. The menu bar title below is updated directly in AppKit and
        // the SwiftUI view is refreshed by `refreshTimeLeft()` on show.
        if isPopoverVisible {
            timeLeft = max(remaining, 0)
        }

        if showTimerInMenuBar {
            updateMenuBarTitle()
        }

        guard remaining <= 0 else {
            return
        }

        // Cancel before changing state. A new timer is created by the state
        // handler for the next interval; keeping the old source alive would
        // create duplicate ticks (and duplicate transitions).
        stopTimer()

        if remaining < overrunTimeLimit {
            /*
             Ticks can be missed while the Mac sleeps. If an interval has been
             overrun by more than the limit, stop instead of starting a break
             that should have finished long ago.
             */
            stateMachine <-! .startStop
        } else {
            stateMachine <-! .timerFired
        }
    }

    private func updateMenuBarTitle() {
        let title: String? = (phase == .idle || !showTimerInMenuBar) ? nil : timeString
        guard title != lastMenuBarTitle else {
            return
        }
        lastMenuBarTitle = title
        TBStatusItem.shared?.setTitle(title: title)
    }

    // MARK: - Helpers

    static func format(seconds: Int) -> String {
        let value = max(seconds, 0)
        return String(format: "%02lld:%02d", Int64(value / 60), Int32(value % 60))
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
