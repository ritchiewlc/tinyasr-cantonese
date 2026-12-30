import Cocoa
import AVFoundation
import ApplicationServices
import Carbon.HIToolbox

// MARK: - Logging & Persistent History

enum AppPaths {
    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("TinyASR-Cantonese", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let historyURL = supportDir.appendingPathComponent("history.json")
    static let logURL = supportDir.appendingPathComponent("debug.log")
}

func appLog(_ message: String) {
    let df = ISO8601DateFormatter()
    let line = "[\(df.string(from: Date()))] \(message)\n"
    guard let data = line.data(using: .utf8) else { return }
    let url = AppPaths.logURL
    if FileManager.default.fileExists(atPath: url.path),
       let fh = try? FileHandle(forWritingTo: url) {
        fh.seekToEndOfFile()
        fh.write(data)
        try? fh.close()
    } else {
        try? data.write(to: url)
    }
}

struct TranscriptEntry: Codable {
    let text: String
    let mode: String
    let timestamp: TimeInterval

    var timeLabel: String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: Date(timeIntervalSince1970: timestamp))
    }
}

final class HistoryStore {
    private(set) var entries: [TranscriptEntry] = []
    private let maxEntries = 100

    init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: AppPaths.historyURL),
              let decoded = try? JSONDecoder().decode([TranscriptEntry].self, from: data) else {
            entries = []
            return
        }
        entries = decoded
    }

    func append(text: String, mode: String) {
        let entry = TranscriptEntry(text: text, mode: mode, timestamp: Date().timeIntervalSince1970)
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: AppPaths.historyURL, options: .atomic)
        }
    }
}

// MARK: - Trigger Key Configuration

enum TriggerKey: String, CaseIterable {
    case leftCmdOpt = "leftCmdOpt"
    case rightCmdOpt = "rightCmdOpt"
    case rightOption = "rightOption"
    case rightCommand = "rightCommand"
    case function = "function"
    case none = "none"

    var title: String {
        switch self {
        case .leftCmdOpt: return "Left Command + Option (⌘ + ⌥)"
        case .rightCmdOpt: return "Right Command + Option (⌘ + ⌥)"
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .function: return "Function (fn)"
        case .none: return "Disabled"
        }
    }

    var shortLabel: String {
        switch self {
        case .leftCmdOpt: return "Left ⌘+⌥"
        case .rightCmdOpt: return "Right ⌘+⌥"
        case .rightOption: return "Right ⌥"
        case .rightCommand: return "Right ⌘"
        case .function: return "fn"
        case .none: return "Off"
        }
    }

    func isPressed(event: NSEvent) -> Bool {
        let raw = event.modifierFlags.rawValue
        let leftCmd  = (raw & 0x00000008) != 0
        let leftOpt  = (raw & 0x00000020) != 0
        let rightCmd = (raw & 0x00000010) != 0
        let rightOpt = (raw & 0x00000040) != 0
        switch self {
        case .leftCmdOpt:
            return leftCmd && leftOpt
        case .rightCmdOpt:
            return rightCmd && rightOpt
        case .rightOption:
            return rightOpt && !rightCmd
        case .rightCommand:
            return rightCmd && !rightOpt
        case .function:
            return event.modifierFlags.contains(.function)
        case .none:
            return false
        }
    }

    func matchesKeyCode(_ keyCode: UInt16) -> Bool {
        switch self {
        case .leftCmdOpt: return keyCode == 55 || keyCode == 58
        case .rightCmdOpt: return keyCode == 54 || keyCode == 61
        case .rightOption: return keyCode == 61
        case .rightCommand: return keyCode == 54
        case .function: return keyCode == 63
        case .none: return false
        }
    }
}

enum DictationMode: String {
    case yueHybrid = "yue"
    case english = "en"

    var modelFile: String {
        switch self {
        case .yueHybrid: return "models/yue.tzf"
        case .english: return "models/en-ru-uk.tzf"
        }
    }

    var langCode: String { rawValue }
}

// MARK: - TinyASR JSON Models

struct ASRWord: Decodable {
    let text: String
    let start: Double?
    let end: Double?
}

struct ASREvent: Decodable {
    let type: String
    let words: [ASRWord]?
    let open: [ASRWord]?
    let tail: [ASRWord]?
}

// MARK: - Minimal Floating Caption Pill (Zero Clutter)

final class FloatingPillController {
    private let panel: NSPanel
    private let dotView: NSView
    private let label: NSTextField
    private var hideWorkItem: DispatchWorkItem?

    init() {
        let width: CGFloat = 460
        let height: CGFloat = 40

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let visual = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        visual.material = .hudWindow
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 20
        visual.layer?.masksToBounds = true
        visual.layer?.borderWidth = 0.75
        visual.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

        dotView = NSView(frame: NSRect(x: 16, y: (height - 9) / 2, width: 9, height: 9))
        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 4.5
        dotView.layer?.backgroundColor = NSColor.systemRed.cgColor

        label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingHead
        label.maximumNumberOfLines = 1
        label.frame = NSRect(x: 34, y: (height - 19) / 2, width: width - 50, height: 19)

        visual.addSubview(dotView)
        visual.addSubview(label)
        panel.contentView = visual
    }

    private func reposition() {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let s = screen else { return }
        let frame = s.visibleFrame
        let x = frame.midX - panel.frame.width / 2
        let y = frame.maxY - panel.frame.height - 12
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func showRecording(text: String) {
        hideWorkItem?.cancel()
        dotView.layer?.backgroundColor = NSColor.systemRed.cgColor
        label.stringValue = text.isEmpty ? "Listening..." : text
        reposition()
        panel.orderFrontRegardless()
    }

    func showTranscribing(text: String) {
        hideWorkItem?.cancel()
        dotView.layer?.backgroundColor = NSColor.systemOrange.cgColor
        label.stringValue = text.isEmpty ? "Finishing..." : text
        reposition()
        panel.orderFrontRegardless()
    }

    func flashResult(_ text: String, color: NSColor = .systemGreen, duration: TimeInterval = 0.8) {
        hideWorkItem?.cancel()
        dotView.layer?.backgroundColor = color.cgColor
        label.stringValue = text
        reposition()
        panel.orderFrontRegardless()

        let item = DispatchWorkItem { [weak self] in
            self?.panel.orderOut(nil)
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    func hide() {
        hideWorkItem?.cancel()
        panel.orderOut(nil)
    }
}

// MARK: - tinyasr Subprocess Session (Pre-Warmable + Paragraph Formatting)

final class TinyASRSession {
    let mode: DictationMode
    let liveEnabled: Bool

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let writeQueue = DispatchQueue(label: "tinyasr.stdin")
    private var readBuffer = Data()
    private var committed: [ASRWord] = []
    private var pending: [ASRWord] = []
    private var finalWords: [ASRWord] = []
    private var stderrData = Data()
    private let stateLock = NSLock()
    private var onLive: ((String) -> Void)?
    private var finished = false
    private(set) var bytesPushed: Int = 0

    var isAlive: Bool {
        process.isRunning && !finished
    }

    init(binURL: URL, modelURL: URL, vadURL: URL, mode: DictationMode, live: Bool) throws {
        self.mode = mode
        self.liveEnabled = live
        process.executableURL = binURL
        var args = [modelURL.path, vadURL.path, mode.langCode]
        if live { args.append("live") }
        process.arguments = args
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.consumeStdout(data)
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.stateLock.lock()
            self?.stderrData.append(data)
            self?.stateLock.unlock()
        }

        try process.run()
    }

    func attachLiveHandler(_ handler: ((String) -> Void)?) {
        stateLock.lock()
        onLive = handler
        stateLock.unlock()
    }

    func push(pcmFloat32: Data) {
        writeQueue.async { [weak self] in
            guard let self = self, !self.finished else { return }
            do {
                try self.stdinPipe.fileHandleForWriting.write(contentsOf: pcmFloat32)
                self.bytesPushed += pcmFloat32.count
            } catch {
                // Reported in finish()
            }
        }
    }

    func finish(autoParagraphs: Bool, completion: @escaping (Result<String, Error>, Int, TimeInterval) -> Void) {
        let stopT0 = ProcessInfo.processInfo.systemUptime
        writeQueue.async { [weak self] in
            guard let self = self else { return }
            self.finished = true
            let pushed = self.bytesPushed
            try? self.stdinPipe.fileHandleForWriting.close()
            self.process.waitUntilExit()

            self.stdoutPipe.fileHandleForReading.readabilityHandler = nil
            let tailOut = self.stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            if !tailOut.isEmpty {
                self.consumeStdout(tailOut)
            }
            self.stderrPipe.fileHandleForReading.readabilityHandler = nil
            let tailErr = self.stderrPipe.fileHandleForReading.readDataToEndOfFile()

            self.stateLock.lock()
            if !tailErr.isEmpty { self.stderrData.append(tailErr) }
            let code = self.process.terminationStatus
            let errText = String(data: self.stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resultWords = self.finalWords
            let fallbackWords = self.committed + self.pending
            self.stateLock.unlock()

            let elapsed = ProcessInfo.processInfo.systemUptime - stopT0
            DispatchQueue.main.async {
                if code != 0 {
                    let msg = errText.isEmpty ? "tasr-bin exited with code \(code)" : errText
                    completion(.failure(NSError(domain: "TinyASR", code: Int(code), userInfo: [NSLocalizedDescriptionKey: msg])), pushed, elapsed)
                } else {
                    let chosen = resultWords.isEmpty ? fallbackWords : resultWords
                    let formatted = Self.formatWords(chosen, autoParagraphs: autoParagraphs)
                    completion(.success(formatted), pushed, elapsed)
                }
            }
        }
    }

    func abort() {
        writeQueue.async { [weak self] in
            guard let self = self else { return }
            self.finished = true
            self.stdoutPipe.fileHandleForReading.readabilityHandler = nil
            self.stderrPipe.fileHandleForReading.readabilityHandler = nil
            try? self.stdinPipe.fileHandleForWriting.close()
            if self.process.isRunning {
                self.process.terminate()
            }
        }
    }

    private func consumeStdout(_ chunk: Data) {
        stateLock.lock()
        readBuffer.append(chunk)
        var liveUpdate: String?

        while let newlineIndex = readBuffer.firstIndex(of: 0x0A) {
            let lineData = readBuffer.subdata(in: readBuffer.startIndex..<newlineIndex)
            readBuffer.removeSubrange(readBuffer.startIndex...newlineIndex)
            guard !lineData.isEmpty else { continue }

            if lineData.count >= 2 && lineData[0] == 0x4C && lineData[1] == 0x20 { // "L "
                let payload = lineData.subdata(in: 2..<lineData.count)
                if let events = try? JSONDecoder().decode([ASREvent].self, from: payload) {
                    for e in events {
                        switch e.type {
                        case "commit":
                            if let w = e.words { committed.append(contentsOf: w) }
                            pending.removeAll()
                        case "replace":
                            if let w = e.words { committed = w }
                            pending.removeAll()
                        case "partial":
                            var next: [ASRWord] = []
                            if let o = e.open { next.append(contentsOf: o) }
                            if let t = e.tail { next.append(contentsOf: t) }
                            pending = next
                        default:
                            break
                        }
                    }
                    liveUpdate = Self.formatWords(committed + pending, autoParagraphs: false)
                }
            } else {
                if let words = try? JSONDecoder().decode([ASRWord].self, from: lineData) {
                    finalWords.append(contentsOf: words)
                }
            }
        }
        let cb = onLive
        stateLock.unlock()

        if let text = liveUpdate, let cb = cb {
            DispatchQueue.main.async { cb(text) }
        }
    }

    static func formatWords(_ words: [ASRWord], autoParagraphs: Bool) -> String {
        var paragraphs: [String] = []
        var current = ""
        var prevEnd: Double? = nil

        for w in words {
            let t = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }

            if autoParagraphs, !current.isEmpty {
                let endsSentence = isSentenceEnd(current)
                let pauseGap: Double
                if let s = w.start, let pe = prevEnd {
                    pauseGap = s - pe
                } else {
                    pauseGap = 0
                }
                // Break paragraph on a clear breath pause after a sentence (>= 1.2s, >= 35 chars)
                // or once a paragraph grows long (>= 130 chars) at a natural sentence boundary.
                if endsSentence && ((pauseGap >= 1.2 && current.count >= 35) || current.count >= 130) {
                    paragraphs.append(current)
                    current = t
                    prevEnd = w.end ?? prevEnd
                    continue
                }
            }

            if current.isEmpty {
                current = t
            } else {
                let prev = current.unicodeScalars.last!
                let next = t.unicodeScalars.first!
                let isLeadingPunct = "，。？！：；、,.?!:;)]}」』》".unicodeScalars.contains(next)
                let isBothCJK = isCJK(prev) && isCJK(next)
                if isLeadingPunct || isBothCJK {
                    current += t
                } else {
                    current += " " + t
                }
            }
            if let e = w.end { prevEnd = e }
        }

        if !current.isEmpty {
            paragraphs.append(current)
        }
        return paragraphs.joined(separator: "\n\n")
    }

    private static func isSentenceEnd(_ s: String) -> Bool {
        guard let last = s.unicodeScalars.last else { return false }
        return "。？！.?!".unicodeScalars.contains(last)
    }

    private static func isCJK(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v)
            || (0x3400...0x4DBF).contains(v)
            || (0x3000...0x303F).contains(v)
            || (0xFF00...0xFFEF).contains(v)
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let pill = FloatingPillController()
    private let menu = NSMenu()
    private let history = HistoryStore()

    private let audioEngine = AVAudioEngine()
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var audioConverter: AVAudioConverter?
    private let audioQueue = DispatchQueue(label: "tinyasr.audio")
    private var session: TinyASRSession?
    private var warmSession: TinyASRSession?
    private var activeMode: DictationMode = .yueHybrid
    private var isRecording = false
    private var isFinishing = false
    private var comboWasDown = false
    private var lastLiveDraft = ""
    private var targetAppName: String = "unknown"

    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private let defaults = UserDefaults.standard

    private var yueTriggerKey: TriggerKey {
        get { TriggerKey(rawValue: defaults.string(forKey: "yueTriggerKey") ?? "") ?? .leftCmdOpt }
        set { defaults.set(newValue.rawValue, forKey: "yueTriggerKey"); rebuildMenu() }
    }

    private var enTriggerKey: TriggerKey {
        get { TriggerKey(rawValue: defaults.string(forKey: "enTriggerKey") ?? "") ?? .none }
        set { defaults.set(newValue.rawValue, forKey: "enTriggerKey"); rebuildMenu() }
    }

    private var livePreviewEnabled: Bool {
        get { defaults.object(forKey: "livePreviewEnabled") == nil ? true : defaults.bool(forKey: "livePreviewEnabled") }
        set {
            defaults.set(newValue, forKey: "livePreviewEnabled")
            resetWarmSession()
            rebuildMenu()
        }
    }

    private var autoParagraphs: Bool {
        get { defaults.object(forKey: "autoParagraphs") == nil ? true : defaults.bool(forKey: "autoParagraphs") }
        set { defaults.set(newValue, forKey: "autoParagraphs"); rebuildMenu() }
    }

    private var soundEffectsEnabled: Bool {
        get { defaults.object(forKey: "soundEffectsEnabled") == nil ? true : defaults.bool(forKey: "soundEffectsEnabled") }
        set { defaults.set(newValue, forKey: "soundEffectsEnabled"); rebuildMenu() }
    }

    private var keepInClipboard: Bool {
        get { defaults.object(forKey: "keepInClipboard") == nil ? true : defaults.bool(forKey: "keepInClipboard") }
        set { defaults.set(newValue, forKey: "keepInClipboard"); rebuildMenu() }
    }

    private var resourcesURL: URL { Bundle.main.resourceURL! }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setMenuBarIcon(state: .idle)
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()

        let mic = AVCaptureDevice.authorizationStatus(for: .audio).rawValue
        let ax = AXIsProcessTrusted()
        let postOK = CGPreflightPostEventAccess()
        appLog("LAUNCH bundle=\(Bundle.main.bundlePath) micStatus=\(mic) axTrusted=\(ax) postEvent=\(postOK) yueKey=\(yueTriggerKey.rawValue) live=\(livePreviewEnabled) para=\(autoParagraphs)")

        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            appLog("MIC_PROMPT granted=\(granted)")
            DispatchQueue.main.async { self?.rebuildMenu() }
        }
        if !postOK {
            _ = CGRequestPostEventAccess()
        }
        if !ax {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            AXIsProcessTrustedWithOptions(opts)
        }

        installMonitors()
        prewarmSession(mode: .yueHybrid)
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = globalKeyMonitor { NSEvent.removeMonitor(m) }
        stopAudioTap()
        session?.abort()
        warmSession?.abort()
    }

    // MARK: - Pre-warming & Sound Feedback

    private func prewarmSession(mode: DictationMode) {
        let binURL = resourcesURL.appendingPathComponent("tasr-bin")
        let modelURL = resourcesURL.appendingPathComponent(mode.modelFile)
        let vadURL = resourcesURL.appendingPathComponent("models/silero_vad.onnx")
        let useLive = livePreviewEnabled

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            if let existing = self.warmSession, existing.isAlive, existing.mode == mode, existing.liveEnabled == useLive {
                return
            }
            self.warmSession?.abort()
            let fresh = try? TinyASRSession(binURL: binURL, modelURL: modelURL, vadURL: vadURL, mode: mode, live: useLive)
            DispatchQueue.main.async {
                if self.warmSession == nil || !(self.warmSession?.isAlive ?? false) {
                    self.warmSession = fresh
                } else {
                    fresh?.abort()
                }
            }
        }
    }

    private func resetWarmSession() {
        warmSession?.abort()
        warmSession = nil
        prewarmSession(mode: .yueHybrid)
    }

    private func playChime(_ name: String) {
        guard soundEffectsEnabled else { return }
        if let s = NSSound(named: NSSound.Name(name)) {
            s.volume = 0.35
            s.play()
        }
    }

    // MARK: - Status Icon & Menu

    private enum IconState { case idle, recording, busy }

    private func setMenuBarIcon(state: IconState) {
        guard let button = statusItem.button else { return }
        let symbolName: String
        let tint: NSColor?
        switch state {
        case .idle: symbolName = "waveform"; tint = nil
        case .recording: symbolName = "waveform.circle.fill"; tint = .systemRed
        case .busy: symbolName = "ellipsis.circle"; tint = .systemOrange
        }
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "TinyASR")
        if let tint = tint {
            let cfg = NSImage.SymbolConfiguration(paletteColors: [tint])
            button.image = img?.withSymbolConfiguration(cfg)
            button.image?.isTemplate = false
        } else {
            img?.isTemplate = true
            button.image = img
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let axOK = AXIsProcessTrusted()
        let postOK = CGPreflightPostEventAccess()

        let statusLine: String
        if isRecording {
            statusLine = "Listening... (press \(yueTriggerKey.shortLabel) to stop)"
        } else if isFinishing {
            statusLine = "Finishing..."
        } else {
            statusLine = "Ready - Press \(yueTriggerKey.shortLabel) to start / stop"
        }
        let header = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let toggleDictItem = NSMenuItem(
            title: isRecording ? "Stop & Paste" : "Start Dictation",
            action: #selector(toggleFromMenu),
            keyEquivalent: ""
        )
        toggleDictItem.target = self
        menu.addItem(toggleDictItem)

        let permLine = NSMenuItem(
            title: "Mic: \(micOK ? "OK" : "Missing") | Paste: \(postOK ? "OK" : "Check") | AX: \(axOK ? "OK" : "No")",
            action: nil,
            keyEquivalent: ""
        )
        permLine.isEnabled = false
        menu.addItem(permLine)

        menu.addItem(.separator())

        let yueParent = NSMenuItem(title: "Shortcut: \(yueTriggerKey.shortLabel)", action: nil, keyEquivalent: "")
        let yueSub = NSMenu()
        for key in TriggerKey.allCases {
            let item = NSMenuItem(title: key.title, action: #selector(selectYueKey(_:)), keyEquivalent: "")
            item.representedObject = key.rawValue
            item.target = self
            item.state = (key == yueTriggerKey) ? .on : .off
            yueSub.addItem(item)
        }
        yueParent.submenu = yueSub
        menu.addItem(yueParent)

        let enParent = NSMenuItem(title: "English-Only Shortcut: \(enTriggerKey.shortLabel)", action: nil, keyEquivalent: "")
        let enSub = NSMenu()
        for key in TriggerKey.allCases {
            let item = NSMenuItem(title: key.title, action: #selector(selectEnKey(_:)), keyEquivalent: "")
            item.representedObject = key.rawValue
            item.target = self
            item.state = (key == enTriggerKey) ? .on : .off
            enSub.addItem(item)
        }
        enParent.submenu = enSub
        menu.addItem(enParent)

        let liveItem = NSMenuItem(title: "Live Captions (turn off for fastest ~200ms paste)", action: #selector(toggleLivePreview), keyEquivalent: "")
        liveItem.target = self
        liveItem.state = livePreviewEnabled ? .on : .off
        menu.addItem(liveItem)

        let paraItem = NSMenuItem(title: "Auto Paragraph Breaks", action: #selector(toggleAutoParagraphs), keyEquivalent: "")
        paraItem.target = self
        paraItem.state = autoParagraphs ? .on : .off
        menu.addItem(paraItem)

        let soundItem = NSMenuItem(title: "Start / Stop Sound", action: #selector(toggleSoundEffects), keyEquivalent: "")
        soundItem.target = self
        soundItem.state = soundEffectsEnabled ? .on : .off
        menu.addItem(soundItem)

        let keepItem = NSMenuItem(title: "Keep Copy in Clipboard (Auto-Backup)", action: #selector(toggleKeepClipboard), keyEquivalent: "")
        keepItem.target = self
        keepItem.state = keepInClipboard ? .on : .off
        menu.addItem(keepItem)

        menu.addItem(.separator())

        if !history.entries.isEmpty {
            let copyLast = NSMenuItem(title: "Copy Last Transcript", action: #selector(copyRecent(_:)), keyEquivalent: "")
            copyLast.tag = 0
            copyLast.target = self
            menu.addItem(copyLast)

            let rTitle = NSMenuItem(title: "History (click to copy)", action: nil, keyEquivalent: "")
            rTitle.isEnabled = false
            menu.addItem(rTitle)
            for (idx, entry) in history.entries.prefix(8).enumerated() {
                let singleLine = entry.text.replacingOccurrences(of: "\n", with: " ")
                let preview = singleLine.count > 42 ? String(singleLine.prefix(42)) + "..." : singleLine
                let item = NSMenuItem(title: "[\(entry.timeLabel)] \(preview)", action: #selector(copyRecent(_:)), keyEquivalent: "")
                item.tag = idx
                item.target = self
                menu.addItem(item)
            }
        } else {
            let empty = NSMenuItem(title: "History: empty", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }

        let openHist = NSMenuItem(title: "Open History Folder...", action: #selector(openHistoryFolder), keyEquivalent: "")
        openHist.target = self
        menu.addItem(openHist)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit TinyASR Cantonese", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func selectYueKey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let k = TriggerKey(rawValue: raw) else { return }
        yueTriggerKey = k
    }

    @objc private func selectEnKey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let k = TriggerKey(rawValue: raw) else { return }
        enTriggerKey = k
    }

    @objc private func toggleLivePreview() { livePreviewEnabled = !livePreviewEnabled }
    @objc private func toggleAutoParagraphs() { autoParagraphs = !autoParagraphs }
    @objc private func toggleSoundEffects() { soundEffectsEnabled = !soundEffectsEnabled }
    @objc private func toggleKeepClipboard() { keepInClipboard = !keepInClipboard }

    @objc private func toggleFromMenu() {
        if isRecording {
            stopAndTranscribe()
        } else if !isFinishing {
            startDictation(mode: .yueHybrid)
        }
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < history.entries.count else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(history.entries[idx].text, forType: .string)
        pill.flashResult("Copied", color: .systemGreen, duration: 0.8)
    }

    @objc private func openHistoryFolder() {
        NSWorkspace.shared.open(AppPaths.supportDir)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Global Hotkey Monitoring (Pure Toggle: Press Once to Start, Press Again to Stop)

    private func installMonitors() {
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                DispatchQueue.main.async { self?.cancelDictation() }
            }
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let yKey = yueTriggerKey
        let eKey = enTriggerKey

        let matchedMode: DictationMode?
        let isDown: Bool
        if yKey.matchesKeyCode(event.keyCode) {
            matchedMode = .yueHybrid
            isDown = yKey.isPressed(event: event)
        } else if eKey.matchesKeyCode(event.keyCode) {
            matchedMode = .english
            isDown = eKey.isPressed(event: event)
        } else {
            return
        }

        guard let mode = matchedMode else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let wasDown = self.comboWasDown
            self.comboWasDown = isDown
            // Pure toggle on rising edge only: never stops accidentally on key release.
            guard isDown && !wasDown else { return }

            if self.isRecording {
                self.stopAndTranscribe()
            } else if !self.isFinishing {
                self.startDictation(mode: mode)
            }
        }
    }

    // MARK: - Dictation Lifecycle

    private func startDictation(mode: DictationMode) {
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        guard micStatus == .authorized else {
            appLog("START_ABORT mic_not_authorized status=\(micStatus.rawValue)")
            pill.flashResult("Allow Microphone in System Settings", color: .systemRed, duration: 2.2)
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async { self?.rebuildMenu() }
            }
            return
        }

        let binURL = resourcesURL.appendingPathComponent("tasr-bin")
        let modelURL = resourcesURL.appendingPathComponent(mode.modelFile)
        let vadURL = resourcesURL.appendingPathComponent("models/silero_vad.onnx")

        activeMode = mode
        lastLiveDraft = ""
        targetAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown"
        let useLive = livePreviewEnabled

        do {
            let active: TinyASRSession
            let usedWarm: Bool
            if let warm = warmSession, warm.isAlive, warm.mode == mode, warm.liveEnabled == useLive {
                active = warm
                warmSession = nil
                usedWarm = true
            } else {
                active = try TinyASRSession(binURL: binURL, modelURL: modelURL, vadURL: vadURL, mode: mode, live: useLive)
                usedWarm = false
            }

            if useLive {
                active.attachLiveHandler { [weak self] draft in
                    guard let self = self, self.isRecording else { return }
                    self.lastLiveDraft = draft
                    self.pill.showRecording(text: draft)
                }
            }

            session = active
            try startAudioTap()
            isRecording = true
            setMenuBarIcon(state: .recording)
            rebuildMenu()
            playChime("Tink")
            pill.showRecording(text: "")
            appLog("START mode=\(mode.rawValue) warm=\(usedWarm) live=\(useLive) target=\(targetAppName)")
        } catch {
            appLog("START_ERROR \(error.localizedDescription)")
            session?.abort()
            session = nil
            stopAudioTap()
            isRecording = false
            setMenuBarIcon(state: .idle)
            rebuildMenu()
            pill.flashResult("Error: \(error.localizedDescription)", color: .systemRed, duration: 2.2)
        }
    }

    private func stopAndTranscribe() {
        guard isRecording, let active = session else { return }
        let mode = activeMode
        isRecording = false
        isFinishing = true
        stopAudioTap()
        setMenuBarIcon(state: .busy)
        rebuildMenu()
        playChime("Pop")
        pill.showTranscribing(text: lastLiveDraft)

        let doPara = autoParagraphs
        active.finish(autoParagraphs: doPara) { [weak self] result, bytesPushed, finishSec in
            guard let self = self else { return }
            self.session = nil
            self.isFinishing = false
            self.setMenuBarIcon(state: .idle)
            self.rebuildMenu()
            // Immediately warm next session in background so next start is instant
            self.prewarmSession(mode: .yueHybrid)

            let audioSec = Double(bytesPushed) / 4.0 / 16000.0
            switch result {
            case .success(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                appLog("FINISH ok mode=\(mode.rawValue) audioSec=\(String(format: "%.2f", audioSec)) finishMs=\(Int(finishSec * 1000)) chars=\(trimmed.count) target=\(self.targetAppName)")
                if trimmed.isEmpty {
                    self.pill.hide()
                    return
                }
                self.history.append(text: trimmed, mode: mode.rawValue)
                self.rebuildMenu()
                self.pasteText(trimmed)
            case .failure(let err):
                appLog("FINISH_ERROR mode=\(mode.rawValue) err=\(err.localizedDescription)")
                self.pill.flashResult("Error: \(err.localizedDescription)", color: .systemRed, duration: 2.2)
            }
        }
    }

    private func cancelDictation() {
        guard isRecording else { return }
        isRecording = false
        stopAudioTap()
        session?.abort()
        session = nil
        setMenuBarIcon(state: .idle)
        rebuildMenu()
        prewarmSession(mode: .yueHybrid)
        appLog("CANCEL")
        pill.flashResult("Cancelled", color: .systemGray, duration: 0.7)
    }

    // MARK: - Audio Capture (16 kHz Mono Float32)

    private func startAudioTap() throws {
        audioEngine.reset()
        let input = audioEngine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            throw NSError(domain: "TinyASR", code: -1, userInfo: [NSLocalizedDescriptionKey: "No microphone input detected"])
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw NSError(domain: "TinyASR", code: -2, userInfo: [NSLocalizedDescriptionKey: "Audio converter init failed"])
        }
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        converter.reset()
        audioConverter = converter

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self, let s = self.session, let conv = self.audioConverter else { return }
            self.audioQueue.async {
                let ratio = self.targetFormat.sampleRate / inputFormat.sampleRate
                let outFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio) + 64)
                guard let outBuf = AVAudioPCMBuffer(pcmFormat: self.targetFormat, frameCapacity: outFrames) else { return }

                var consumed = false
                var convErr: NSError?
                let status = conv.convert(to: outBuf, error: &convErr) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return buffer
                }

                if status != .error, convErr == nil, outBuf.frameLength > 0,
                   let ch = outBuf.floatChannelData?[0] {
                    let byteCount = Int(outBuf.frameLength) * MemoryLayout<Float>.size
                    s.push(pcmFloat32: Data(bytes: ch, count: byteCount))
                }
            }
        }

        audioEngine.prepare()
        try audioEngine.start()
    }

    private func stopAudioTap() {
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        if let conv = audioConverter, let s = session {
            audioQueue.sync {
                guard let outBuf = AVAudioPCMBuffer(pcmFormat: self.targetFormat, frameCapacity: 4096) else { return }
                var convErr: NSError?
                let status = conv.convert(to: outBuf, error: &convErr) { _, outStatus in
                    outStatus.pointee = .endOfStream
                    return nil
                }
                if status != .error, convErr == nil, outBuf.frameLength > 0,
                   let ch = outBuf.floatChannelData?[0] {
                    let byteCount = Int(outBuf.frameLength) * MemoryLayout<Float>.size
                    s.push(pcmFloat32: Data(bytes: ch, count: byteCount))
                }
            }
        }
        audioConverter = nil
    }

    // MARK: - Paste Into Focused App (Fast Release Polling + Auto-Backup)

    private func pasteText(_ text: String) {
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)

        pb.clearContents()
        pb.setString(text, forType: .string)
        let savedChangeCount = pb.changeCount

        let axTrusted = AXIsProcessTrusted()
        let postOK = CGPreflightPostEventAccess()
        let keep = keepInClipboard

        func sendWhenReleased(attemptsLeft: Int) {
            let flags = NSEvent.modifierFlags
            let held = flags.contains(.command) || flags.contains(.option) || flags.contains(.control)
            if held && attemptsLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                    sendWhenReleased(attemptsLeft: attemptsLeft - 1)
                }
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { [weak self] in
                guard let source = CGEventSource(stateID: .combinedSessionState),
                      let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
                    appLog("PASTE_ERROR reason=cgevent_create_failed")
                    self?.pill.flashResult("Saved to Clipboard", color: .systemOrange, duration: 1.5)
                    return
                }

                down.flags = .maskCommand
                up.flags = .maskCommand
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
                appLog("PASTE_DISPATCHED target=\(self?.targetAppName ?? "unknown") ax=\(axTrusted) postEvent=\(postOK) chars=\(text.count)")
                self?.pill.hide()

                if !keep, let prev = previous {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        if pb.changeCount == savedChangeCount {
                            pb.clearContents()
                            pb.setString(prev, forType: .string)
                        }
                    }
                }
            }
        }

        sendWhenReleased(attemptsLeft: 35)
    }
}

// MARK: - Entry Point

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
