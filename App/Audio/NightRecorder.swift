import AVFoundation
import SleepCore

/// What the interface shows about the recorder. A plain value: the recorder
/// works on its own queue and hands copies of this to the main actor.
struct RecorderStatus: Sendable, Equatable {
    enum Phase: String, Sendable {
        case idle, starting, recording, interrupted, stopping
    }

    var phase: Phase = .idle
    var nightID: String?
    var audioSeconds = 0.0
    var windows = 0
    var unclassifiedWindows = 0
    var segments = 0
    var interruptions = 0
    var captureRestarts = 0
    var lastRmsDb: Double?
    var lastPeakDb: Double?
    var lastTop: [ClassScore] = []
    var input = ""
    var format = ""
    var lastError: String?
    var lastNightSummary: String?
    var recentLog: [String] = []
}

/// Runs a night: audio session, capture, level, classification, the CSV, the
/// full-night audio and the log of everything that goes wrong.
///
/// All state lives on one serial queue. The audio tap, the system
/// notifications and the interface only post work to it, and nothing ever
/// waits on it, so a slow file write cannot stall the main thread.
final class NightRecorder: @unchecked Sendable {
    static let shared = NightRecorder()

    private let queue = DispatchQueue(label: "com.misterdan100.sleeptracker.recorder", qos: .userInitiated)
    private let log = SessionLog.shared

    private let handlerLock = NSLock()
    private var statusHandler: (@Sendable (RecorderStatus) -> Void)?  // guarded by handlerLock

    // MARK: State confined to `queue`

    private var phase: RecorderStatus.Phase = .idle
    private var night: NightState?
    private var capture: CaptureEngine?
    private var stretch: Stretch?
    private let classifier: any SoundClassifier = AppleSoundClassifier()
    private var heartbeatTimer: DispatchSourceTimer?
    private var lastError: String?
    private var lastNightSummary: String?
    private var lastPublish = Date.distantPast

    /// Everything that belongs to the night in progress.
    private final class NightState {
        let folder: NightFolder
        let config: CaptureConfig
        let csv: WindowCSV
        let windows: LineFile
        let writer: SegmentedAudioWriter
        var info: NightInfo
        var counters = NightCounters()

        /// Buffers carry the token of the run that produced them; buffers of
        /// an earlier run are dropped.
        var runToken = 0
        var lastBufferAt = Date()
        var interruptedSince: Date?
        var nextResumeAttempt: Date?
        var resumeAttempts = 0

        /// False once the capture clock has proved unreliable.
        var trustCaptureClock = true
        var lastClockJumpAt = -Double.infinity
        var quickClockJumps = 0

        var classifierRunning = false
        var classifierRetryAt: Date?
        /// Wait before the next classifier start; doubles after each failure.
        var classifierRetryDelay = NightRecorder.classifierRetryBase
        var classesWritten = false
        var windowSeconds: Double

        var nextStatusLogAt: Double
        var lastRowClassified: Bool?
        var lastRmsDb: Double?
        var lastPeakDb: Double?
        var lastTop: [ClassScore] = []
        var inputDescription = ""
        var formatDescription = ""

        init(
            folder: NightFolder, config: CaptureConfig, csv: WindowCSV, windows: LineFile,
            writer: SegmentedAudioWriter, info: NightInfo
        ) {
            self.folder = folder
            self.config = config
            self.csv = csv
            self.windows = windows
            self.writer = writer
            self.info = info
            self.windowSeconds = config.windowSeconds
            self.nextStatusLogAt = config.statusLogMinutes * 60
        }
    }

    /// An unbroken piece of audio with its own time base. Frame positions
    /// count from zero; `origin` is the wall-clock time of frame zero.
    private final class Stretch {
        let sampleRate: Double
        let channelCount: AVAudioChannelCount
        let origin: Date
        let originOffset: Double
        let firstSampleTime: Int64?
        var frames: Int64 = 0
        var loggedDrift = 0.0
        var assembler: WindowAssembler

        init(format: AVAudioFormat, origin: Date, originOffset: Double, firstSampleTime: Int64?, assembler: WindowAssembler) {
            self.sampleRate = format.sampleRate
            self.channelCount = format.channelCount
            self.origin = origin
            self.originOffset = originOffset
            self.firstSampleTime = firstSampleTime
            self.assembler = assembler
        }
    }

    private init() {
        observeSystem()
    }

    // MARK: Interface (any thread)

    func setStatusHandler(_ handler: (@Sendable (RecorderStatus) -> Void)?) {
        handlerLock.withLock { statusHandler = handler }
        queue.async { self.publish(force: true) }
    }

    /// Starts a night. Call with the app in the foreground: the audio session
    /// is activated here. `micDataSource` overrides the configured microphone.
    func start(micDataSource: String?) {
        queue.async { self.startNight(micOverride: micDataSource) }
    }

    func stop(reason: String) {
        queue.async { self.stopNight(reason: reason) }
    }

    /// Reports "active", "inactive" or "background".
    func noteAppPhase(_ name: String) {
        queue.async { self.appPhaseChanged(name) }
    }

    // MARK: System notifications

    private func observeSystem() {
        let center = NotificationCenter.default

        _ = center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [self] note in
            let info = note.userInfo
            let type = info?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = info?[AVAudioSessionInterruptionOptionKey] as? UInt
            let reason = info?[AVAudioSessionInterruptionReasonKey] as? UInt
            queue.async { self.handleInterruption(type: type, options: options, reason: reason) }
        }

        _ = center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { [self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            queue.async { self.handleRouteChange(reason: reason) }
        }

        _ = center.addObserver(
            forName: AVAudioSession.mediaServicesWereLostNotification, object: nil, queue: nil
        ) { [self] _ in
            queue.async { self.log.add("audio", "media services were lost") }
        }

        _ = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil
        ) { [self] _ in
            queue.async { self.handleMediaServicesReset() }
        }

        _ = center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [self] note in
            var engineID: ObjectIdentifier?
            if let object = note.object {
                engineID = ObjectIdentifier(object as AnyObject)
            }
            let id = engineID
            queue.async { self.handleConfigurationChange(engineID: id) }
        }

        _ = center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
        ) { [self] _ in
            queue.async {
                guard self.night != nil else { return }
                self.log.add("device", "thermal state: \(DeviceInfo.thermalState)")
            }
        }
    }

    // MARK: Starting and stopping a night

    private func startNight(micOverride: String?) {
        guard phase == .idle else {
            log.add("night", "start ignored: already \(phase.rawValue)")
            return
        }
        lastError = nil
        phase = .starting
        publish(force: true)

        guard AudioSession.hasRecordPermission else {
            failStart("Sin permiso para usar el micrófono.")
            return
        }

        let loaded = NightStore.loadConfig()
        var config = loaded.config.capture
        if let micOverride {
            config.micDataSource = micOverride
        }
        config = config.sanitized()

        let startedAt = Date()
        let folder: NightFolder
        do {
            folder = try NightStore.createNight(at: startedAt)
        } catch {
            failStart("No se pudo crear la carpeta de la noche: \(describe(error))")
            return
        }
        log.openNight(at: folder.logURL)
        log.add(
            "night",
            "starting \(folder.id): app \(DeviceInfo.appVersion) (\(DeviceInfo.appBuild)), core \(SleepCore.version), "
                + "\(DeviceInfo.model), iOS \(DeviceInfo.systemVersion)")
        log.add(
            "config",
            "\(loaded.note): window \(config.windowSeconds) s, overlap \(config.overlapFactor), "
                + "top \(config.topClassCount), watch \(config.watchClasses.joined(separator: " ")), "
                + "segments \(config.audioSegmentMinutes) min, bit rates \(config.audioBitRates), "
                + "microphone \(config.micDataSource)")

        do {
            try AudioSession.configure()
            try AudioSession.activate()
        } catch {
            log.closeNight()
            failStart("No se pudo activar la sesión de audio: \(describe(error))")
            return
        }
        for line in AudioSession.describeInputs() {
            log.add("audio", line)
        }
        log.add("audio", AudioSession.selectBuiltInDataSource(config.micDataSource))

        let csv = WindowCSV(topCount: config.topClassCount, watchLabels: config.watchClasses, timeZone: .current)
        guard let windows = LineFile(url: folder.windowsURL, header: csv.header) else {
            _ = AudioSession.deactivate()
            log.closeNight()
            failStart("No se pudo crear windows.csv.")
            return
        }
        let writer = SegmentedAudioWriter(
            directory: folder.audioDirectory, indexURL: folder.segmentsURL, bitRates: config.audioBitRates,
            segmentSeconds: config.audioSegmentMinutes * 60, log: log)

        var info = NightInfo(
            id: folder.id, startedAt: startedAt, timeZone: TimeZone.current.identifier,
            appVersion: DeviceInfo.appVersion, appBuild: DeviceInfo.appBuild, deviceModel: DeviceInfo.model,
            systemVersion: DeviceInfo.systemVersion, engine: classifier.engineName, capture: config)
        let device = readDevice()
        info.deviceAtStart = device
        log.add("device", "\(device.summary), free space \(freeSpaceText())")

        let state = NightState(folder: folder, config: config, csv: csv, windows: windows, writer: writer, info: info)
        night = state

        guard startRun(reason: "night started") else {
            let message = lastError ?? "No se pudo iniciar la captura."
            finishNight(state, reason: "capture did not start")
            failStart(message)
            return
        }
        phase = .recording
        startHeartbeat()
        saveInfo()
        publish(force: true)
    }

    private func failStart(_ message: String) {
        lastError = message
        log.add("error", message)
        phase = .idle
        publish(force: true)
    }

    private func stopNight(reason: String) {
        guard let night, phase == .recording || phase == .interrupted else { return }
        phase = .stopping
        publish(force: true)
        finishNight(night, reason: reason)
        phase = .idle
        publish(force: true)
    }

    /// Closes everything that belongs to the night and writes its final state.
    private func finishNight(_ night: NightState, reason: String) {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        if let since = night.interruptedSince {
            night.counters.interruptedSeconds += Date().timeIntervalSince(since)
            night.interruptedSince = nil
        }
        stopRun(reason: "night ended")
        if let note = AudioSession.deactivate() {
            log.add("audio", note)
        }

        let device = readDevice()
        night.info.deviceAtEnd = device
        night.info.endedAt = Date()
        night.info.endReason = reason
        saveInfo()

        let c = night.counters
        log.add("device", "\(device.summary), free space \(freeSpaceText())")
        log.add(
            "night",
            "ended (\(reason)): \(Self.duration(c.audioSeconds)) of audio in \(night.writer.segmentCount) files, "
                + "\(c.windows) rows (\(c.unclassifiedWindows) without classes), \(c.interruptions) interruptions "
                + "(\(Self.duration(c.interruptedSeconds)) without audio), \(c.captureRestarts) capture restarts, "
                + "\(c.classifierFailures) classifier failures, \(c.discontinuities) clock jumps, "
                + "\(night.writer.writeErrors) audio file errors, \(night.windows.failures) CSV write errors")
        lastNightSummary =
            "\(night.folder.id): \(Self.duration(c.audioSeconds)) de audio, \(c.windows) ventanas "
            + "(\(c.unclassifiedWindows) sin clases), \(c.interruptions) interrupciones"

        night.windows.close()
        log.closeNight()
        self.night = nil
    }

    // MARK: Capture runs

    /// Starts the engine. The audio session must be active.
    private func startRun(reason: String) -> Bool {
        guard let night else { return false }
        night.runToken += 1
        let token = night.runToken
        let engine = CaptureEngine()
        do {
            let format = try engine.start { [self] box, sampleTime in
                queue.async { self.process(box.value, sampleTime: sampleTime, token: token) }
            }
            capture = engine
            night.lastBufferAt = Date()
            night.inputDescription = AudioSession.currentInputDescription()
            night.formatDescription = "\(Int(format.sampleRate)) Hz, \(format.channelCount) ch"
            night.info.input = night.inputDescription
            night.info.sampleRate = format.sampleRate
            night.info.channels = Int(format.channelCount)
            log.add("capture", "started (\(reason)): \(night.formatDescription), input \(night.inputDescription)")
            return true
        } catch {
            lastError = "No se pudo iniciar la captura: \(describe(error))"
            log.add("error", "capture did not start (\(reason)): \(describe(error))")
            return false
        }
    }

    private func stopRun(reason: String) {
        night?.runToken += 1
        if let capture {
            capture.stop()
            self.capture = nil
            log.add("capture", "stopped (\(reason))")
        }
        endStretch(reason: reason)
    }

    // MARK: Audio buffers

    private func process(_ buffer: AVAudioPCMBuffer, sampleTime: Int64?, token: Int) {
        guard phase == .recording, let night, token == night.runToken else { return }
        let frameCount = Int64(buffer.frameLength)
        let format = buffer.format
        let sampleRate = format.sampleRate
        guard frameCount > 0, sampleRate > 0 else { return }
        let now = Date()
        night.lastBufferAt = now

        // The capture clock says how many frames should have arrived. When it
        // disagrees with the frames received, audio was dropped: log it, and
        // past half a second start a new stretch so times stay true.
        if let current = stretch {
            if current.sampleRate != sampleRate || current.channelCount != format.channelCount {
                endStretch(reason: "format changed")
            } else if night.trustCaptureClock, let sampleTime, let first = current.firstSampleTime {
                let drift = Double(sampleTime - first - current.frames) / sampleRate
                if abs(drift) > 0.5 {
                    night.counters.discontinuities += 1
                    log.add(
                        "capture",
                        String(format: "capture clock jumped %.3f s at offset %.1f s", drift, offset(of: current)))
                    noteClockJump(night)
                    endStretch(reason: "clock jump")
                } else if abs(drift - current.loggedDrift) > 0.02 {
                    night.counters.discontinuities += 1
                    current.loggedDrift = drift
                    if night.counters.discontinuities <= 200 {
                        log.add(
                            "capture",
                            String(
                                format: "capture clock drifted to %.3f s at offset %.1f s", drift, offset(of: current)))
                    }
                }
            }
        }
        let stretch = self.stretch
            ?? beginStretch(format: format, firstSampleTime: sampleTime, firstFrames: frameCount, now: now, night: night)

        let position = stretch.frames
        let streamStart = Double(position) / sampleRate

        // 1. The full-night audio first: it is the one thing that cannot be
        //    recomputed later.
        night.writer.write(
            buffer, nightOffset: stretch.originOffset + streamStart,
            time: stretch.origin.addingTimeInterval(streamStart))

        // 2. Level, from the first channel.
        if buffer.stride == 1, let channels = buffer.floatChannelData {
            let samples = UnsafeBufferPointer(start: channels[0], count: Int(buffer.frameLength))
            stretch.assembler.addSamples(samples, startFrame: position)
        }

        // 3. Classification.
        if !night.classifierRunning, let retryAt = night.classifierRetryAt, now >= retryAt {
            startClassifier(format: format, night: night)
        }
        if night.classifierRunning {
            classifier.analyze(buffer, at: position)
        }

        stretch.frames += frameCount
        night.counters.audioSeconds += Double(frameCount) / sampleRate
        let streamTime = Double(stretch.frames) / sampleRate

        // 4. Rows.
        var rows = collectClassifications(into: stretch, streamTime: streamTime, night: night)
        rows += stretch.assembler.advance(to: streamTime)
        write(rows, night: night)

        if night.counters.audioSeconds >= night.nextStatusLogAt {
            night.nextStatusLogAt += night.config.statusLogMinutes * 60
            logStatus(night)
        }
        publish()
    }

    /// A clock that jumps again and again is wrong rather than reporting
    /// lost audio; restarting the stretch each time would shred the night.
    private func noteClockJump(_ night: NightState) {
        let audio = night.counters.audioSeconds
        night.quickClockJumps = audio - night.lastClockJumpAt < 60 ? night.quickClockJumps + 1 : 0
        night.lastClockJumpAt = audio
        if night.quickClockJumps >= 3 {
            night.trustCaptureClock = false
            log.add("capture", "the capture clock keeps jumping: ignoring it for the rest of the night")
        }
    }

    private func offset(of stretch: Stretch) -> Double {
        stretch.originOffset + Double(stretch.frames) / stretch.sampleRate
    }

    private func beginStretch(
        format: AVAudioFormat, firstSampleTime: Int64?, firstFrames: Int64, now: Date, night: NightState
    ) -> Stretch {
        // The buffer in hand was captured just before `now`.
        let origin = now.addingTimeInterval(-Double(firstFrames) / format.sampleRate)
        let originOffset = origin.timeIntervalSince(night.info.startedAt)
        startClassifier(format: format, night: night)
        let assembler = WindowAssembler(
            sampleRate: format.sampleRate,
            windowSeconds: night.windowSeconds,
            overlapFactor: night.config.overlapFactor,
            maxLatency: night.config.classifierMaxLatencySeconds,
            watchCount: night.config.watchClasses.count,
            origin: origin,
            originOffset: originOffset,
            engine: classifier.engineName)
        let stretch = Stretch(
            format: format, origin: origin, originOffset: originOffset, firstSampleTime: firstSampleTime,
            assembler: assembler)
        self.stretch = stretch
        log.add("capture", String(format: "audio stretch began at offset %.1f s", originOffset))
        return stretch
    }

    /// Flushes the rows and the audio file of the current stretch.
    private func endStretch(reason: String) {
        guard let stretch else { return }
        self.stretch = nil
        guard let night else { return }

        let streamTime = Double(stretch.frames) / stretch.sampleRate
        night.classifierRunning = false
        night.classifierRetryAt = nil
        classifier.stop()
        var rows: [Window] = []
        for event in classifier.drain() {
            if case .window(let classification) = event {
                rows += stretch.assembler.addClassification(classification, streamTime: streamTime)
            }
        }
        rows += stretch.assembler.finish(at: streamTime)
        write(rows, night: night)
        night.writer.closeSegment()

        var note = String(format: "audio stretch ended (%@) after %.1f s", reason, streamTime)
        if stretch.assembler.lateClassifications > 0 || stretch.assembler.rejectedClassifications > 0 {
            note += ", \(stretch.assembler.lateClassifications) late and "
                + "\(stretch.assembler.rejectedClassifications) rejected classifier results"
        }
        log.add("capture", note)
    }

    private func write(_ rows: [Window], night: NightState) {
        for row in rows {
            night.windows.append(night.csv.row(for: row))
            night.counters.windows += 1
            let classified = row.isClassified
            if !classified {
                night.counters.unclassifiedWindows += 1
            }
            if let before = night.lastRowClassified, before != classified {
                log.add(
                    "classifier",
                    String(
                        format: classified
                            ? "classes are back at offset %.1f s" : "rows without classes from offset %.1f s",
                        row.offset))
            }
            night.lastRowClassified = classified
            night.lastRmsDb = row.rmsDb
            night.lastPeakDb = row.peakDb
            if classified {
                night.lastTop = row.top
            }
        }
    }

    // MARK: Classifier

    private func startClassifier(format: AVAudioFormat, night: NightState) {
        let options = ClassifierOptions(
            windowSeconds: night.config.windowSeconds, overlapFactor: night.config.overlapFactor,
            topCount: night.config.topClassCount, watchLabels: night.config.watchClasses)
        do {
            let started = try classifier.start(format: format, options: options)
            night.classifierRunning = true
            night.classifierRetryAt = nil
            night.windowSeconds = started.windowSeconds
            if !night.classesWritten {
                night.classesWritten = true
                for note in started.notes {
                    log.add("classifier", note)
                }
                writeClassList(night)
            }
        } catch {
            night.classifierRunning = false
            night.counters.classifierFailures += 1
            let delay = scheduleClassifierRetry(night)
            log.add("classifier", "could not start: \(describe(error)); next try in \(delay) s")
        }
    }

    private func collectClassifications(into stretch: Stretch, streamTime: Double, night: NightState) -> [Window] {
        var rows: [Window] = []
        for event in classifier.drain() {
            switch event {
            case .window(let classification):
                night.classifierRetryDelay = Self.classifierRetryBase
                rows += stretch.assembler.addClassification(classification, streamTime: streamTime)
            case .failed(let message):
                classifierStopped(night, why: "failed: \(message)", stretch: stretch)
            case .completed:
                if night.classifierRunning {
                    classifierStopped(night, why: "stopped by itself", stretch: stretch)
                }
            }
        }
        return rows
    }

    private func classifierStopped(_ night: NightState, why: String, stretch: Stretch) {
        night.counters.classifierFailures += 1
        night.classifierRunning = false
        classifier.stop()
        let delay = scheduleClassifierRetry(night)
        log.add(
            "classifier",
            String(format: "%@ at offset %.1f s; next try in %d s", why, offset(of: stretch), delay))
    }

    private static let classifierRetryBase = 30.0

    /// Sets the time of the next classifier start and returns the wait in
    /// seconds. The built-in classifier fails for as long as the app is in
    /// the background, so the wait doubles after each failure, up to ten
    /// minutes, and a locked night does not fill the log. A result or the app
    /// coming back to the front brings it down again.
    private func scheduleClassifierRetry(_ night: NightState) -> Int {
        let delay = night.classifierRetryDelay
        night.classifierRetryAt = Date().addingTimeInterval(delay)
        night.classifierRetryDelay = min(delay * 2, 600)
        return Int(delay)
    }

    /// Writes the engine's class list next to the night's data and reports
    /// watched classes the engine does not know.
    private func writeClassList(_ night: NightState) {
        let labels = classifier.knownLabels
        do {
            try NightStore.write(lines: labels, to: night.folder.classesURL)
        } catch {
            log.add("error", "could not write classes.txt: \(describe(error))")
        }
        let known = Set(labels)
        let missing = night.config.watchClasses.filter { !known.contains($0) }
        if !missing.isEmpty {
            log.add("classifier", "watched classes the engine does not have: \(missing.joined(separator: ", "))")
        }
    }

    // MARK: Interruptions and recovery

    private func handleInterruption(type: UInt?, options: UInt?, reason: UInt?) {
        let kind = type.flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
        if kind == .began {
            log.add(
                "interruption",
                "began, reason \(AudioSession.interruptionReasonName(reason)), recorder \(phase.rawValue)")
            guard let night, phase == .recording else { return }
            night.counters.interruptions += 1
            suspendCapture(reason: "interruption")
            // Whoever interrupted (a call, an alarm) still has the audio.
            // Wait for the end of the interruption or for the app to come
            // back; retry blindly only after a long while.
            night.nextResumeAttempt = Date().addingTimeInterval(night.config.interruptionRetryMinutes * 60)
        } else if kind == .ended {
            let shouldResume = options.map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) }
            log.add(
                "interruption",
                "ended, should resume \(shouldResume.map { "\($0)" } ?? "unknown"), recorder \(phase.rawValue)")
            tryResume(trigger: "interruption ended")
        } else {
            log.add("interruption", "of unknown type \(type.map { "\($0)" } ?? "nil")")
        }
    }

    private func handleRouteChange(reason: UInt?) {
        guard night != nil else { return }
        log.add(
            "audio",
            "route changed, reason \(AudioSession.routeChangeReasonName(reason)), input \(AudioSession.currentInputDescription())")
    }

    private func handleConfigurationChange(engineID: ObjectIdentifier?) {
        guard let night, phase == .recording, let capture, capture.engineID == engineID else { return }
        night.counters.captureRestarts += 1
        log.add("capture", "the engine configuration changed: restarting capture")
        stopRun(reason: "configuration change")
        if !startRun(reason: "configuration change") {
            suspendCapture(reason: "capture did not restart")
        }
    }

    private func handleMediaServicesReset() {
        log.add("audio", "media services were reset")
        guard let night, phase == .recording || phase == .interrupted else { return }
        if phase == .recording {
            night.counters.captureRestarts += 1
            suspendCapture(reason: "media services reset")
        }
        tryResume(trigger: "media services reset")
    }

    private func appPhaseChanged(_ name: String) {
        guard let night else { return }
        log.add("app", "scene is \(name)")
        if name == "background" {
            night.counters.backgroundTransitions += 1
        }
        if name == "active", phase == .interrupted {
            tryResume(trigger: "app became active")
        } else if name == "active", phase == .recording, !night.classifierRunning, night.classifierRetryAt != nil {
            // The next buffer starts the classifier again.
            night.classifierRetryAt = Date()
            night.classifierRetryDelay = Self.classifierRetryBase
            log.add("classifier", "the app is active: trying again now")
        }
    }

    /// Stops capture but keeps the night open; `tryResume` picks it up again.
    private func suspendCapture(reason: String) {
        guard let night else { return }
        stopRun(reason: reason)
        phase = .interrupted
        if night.interruptedSince == nil {
            night.interruptedSince = Date()
        }
        night.resumeAttempts = 0
        night.nextResumeAttempt = Date().addingTimeInterval(5)
        saveInfo()
        publish(force: true)
    }

    private func tryResume(trigger: String) {
        guard let night, phase == .interrupted else { return }
        night.resumeAttempts += 1
        // Reactivation fails while a call is in progress and may fail in the
        // background: keep trying, less often each time.
        let delay = min(60.0, 5.0 * pow(2.0, Double(min(night.resumeAttempts, 5) - 1)))
        night.nextResumeAttempt = Date().addingTimeInterval(delay)
        do {
            try AudioSession.configure()
            try AudioSession.activate()
        } catch {
            log.add(
                "audio",
                "the session did not reactivate (\(trigger), attempt \(night.resumeAttempts)): \(describe(error)); "
                    + "next try in \(Int(delay)) s")
            return
        }
        if night.config.micDataSource != "auto" {
            log.add("audio", AudioSession.selectBuiltInDataSource(night.config.micDataSource))
        }
        guard startRun(reason: trigger) else { return }

        let gap = night.interruptedSince.map { Date().timeIntervalSince($0) } ?? 0
        night.counters.interruptedSeconds += gap
        night.interruptedSince = nil
        night.nextResumeAttempt = nil
        phase = .recording
        log.add("audio", String(format: "capture resumed (%@) after %.1f s without audio", trigger, gap))
        saveInfo()
        publish(force: true)
    }

    private func startHeartbeat() {
        heartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5.0, leeway: .seconds(1))
        timer.setEventHandler { [self] in
            heartbeat()
        }
        timer.resume()
        heartbeatTimer = timer
    }

    /// Catches what no notification reports: an engine that went quiet, and
    /// interruptions that never end.
    private func heartbeat() {
        guard let night else { return }
        let now = Date()
        if phase == .recording {
            let quiet = now.timeIntervalSince(night.lastBufferAt)
            if quiet > 5 {
                night.counters.captureRestarts += 1
                log.add("capture", String(format: "no audio for %.0f s: restarting capture", quiet))
                night.interruptedSince = night.lastBufferAt
                suspendCapture(reason: "stalled")
                tryResume(trigger: "stall")
            }
        } else if phase == .interrupted {
            if let next = night.nextResumeAttempt, now >= next {
                tryResume(trigger: "retry")
            }
        }
    }

    // MARK: Status and files

    private func logStatus(_ night: NightState) {
        let c = night.counters
        log.add(
            "status",
            "\(readDevice().summary), free space \(freeSpaceText()), \(Self.duration(c.audioSeconds)) of audio, "
                + "\(c.windows) rows (\(c.unclassifiedWindows) without classes), "
                + "\(night.writer.segmentCount) audio files")
        saveInfo()
    }

    private func saveInfo() {
        guard let night else { return }
        night.counters.audioSegments = night.writer.segmentCount
        night.counters.audioWriteErrors = night.writer.writeErrors
        night.info.counters = night.counters
        night.info.windowSeconds = night.windowSeconds
        night.info.updatedAt = Date()
        do {
            try NightStore.write(night.info, to: night.folder)
        } catch {
            log.add("error", "could not write night.json: \(describe(error))")
        }
    }

    /// Reads battery and temperature on the main thread. Safe because the
    /// main thread never waits on this queue.
    private func readDevice() -> DeviceReading {
        DispatchQueue.main.sync {
            MainActor.assumeIsolated { DeviceProbe.read() }
        }
    }

    private func freeSpaceText() -> String {
        guard let bytes = NightStore.freeBytes else { return "unknown" }
        return String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    private func publish(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastPublish) >= 0.5 else { return }
        lastPublish = now

        var status = RecorderStatus()
        status.phase = phase
        status.lastError = lastError
        status.lastNightSummary = lastNightSummary
        status.recentLog = log.recentLines(30)
        if let night {
            status.nightID = night.folder.id
            status.audioSeconds = night.counters.audioSeconds
            status.windows = night.counters.windows
            status.unclassifiedWindows = night.counters.unclassifiedWindows
            status.segments = night.writer.segmentCount
            status.interruptions = night.counters.interruptions
            status.captureRestarts = night.counters.captureRestarts
            status.lastRmsDb = night.lastRmsDb
            status.lastPeakDb = night.lastPeakDb
            status.lastTop = night.lastTop
            status.input = night.inputDescription
            status.format = night.formatDescription
        }
        let handler = handlerLock.withLock { statusHandler }
        handler?(status)
    }

    private static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
}
