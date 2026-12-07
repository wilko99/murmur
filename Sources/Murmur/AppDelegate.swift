import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Phase: Equatable {
        case loading(String)
        case ready
        case recording
        case transcribing
        case failed(String)
    }

    private var statusItem: NSStatusItem!
    private var statusLineItem: NSMenuItem?
    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private let hotkey = HotkeyMonitor()

    private var phase: Phase = .loading("Starting…") { didSet { refreshUI() } }
    private var pressStart: Date?
    private var lastTranscript = ""
    private var lastStats = ""
    private var lastError: String?
    private var availableModels: [String] = []
    private var trustTimer: Timer?
    private var loadGeneration = 0

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        refreshUI()

        hotkey.trigger = Settings.trigger
        hotkey.onPress = { [weak self] in self?.beginRecording() }
        hotkey.onRelease = { [weak self] in self?.endRecording() }
        hotkey.onCancel = { [weak self] in self?.cancelRecording() }
        hotkey.install()

        requestMicrophoneAccess()
        ensureAccessibility()
        loadModel(Settings.model)
        refreshModelList()
    }

    // MARK: - Recording flow

    private func beginRecording() {
        guard phase == .ready else { return }
        do {
            try recorder.start()
            pressStart = Date()
            lastError = nil
            phase = .recording
            playChime()
        } catch {
            lastError = error.localizedDescription
            refreshUI()
        }
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        _ = recorder.stop()
        phase = .ready
    }

    private func endRecording() {
        guard phase == .recording, let start = pressStart else { return }
        let audio = recorder.stop()
        let held = Date().timeIntervalSince(start)

        // Quick tap of Option → not a dictation.
        guard held >= Settings.minHoldSeconds else { phase = .ready; return }

        playChime()

        let audioSeconds = Double(audio.count) / 16_000
        // Skip near-silence: Whisper tends to "hallucinate" text (e.g. "Thank you.") on empty audio.
        guard audioSeconds >= 0.2, AudioRecorder.rms(audio) > 0.0015 else { phase = .ready; return }

        phase = .transcribing
        let model = Settings.model
        let language = Settings.language
        Task {
            let t0 = Date()
            do {
                let raw = try await self.transcriber.transcribe(audio, language: language)
                self.finish(raw: raw, audioSeconds: audioSeconds,
                            elapsed: Date().timeIntervalSince(t0), model: model)
            } catch {
                self.lastError = "Transcription failed: \(error.localizedDescription)"
                self.phase = .ready
            }
        }
    }

    private func finish(raw: String, audioSeconds: Double, elapsed: Double, model: String) {
        var text = raw.replacingOccurrences(of: #"\[[A-Z_ ]+\]"#, with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        lastStats = String(format: "Last: %.1fs of speech → %.2fs to transcribe (%@)",
                           audioSeconds, elapsed, Models.shortName(model))
        let words = text.split(whereSeparator: \.isWhitespace).count
        TimingLog.append(model: model, audioSeconds: audioSeconds, transcribeSeconds: elapsed, words: words)
        phase = .ready

        guard !text.isEmpty else { return }
        lastTranscript = text
        if Settings.trailingSpace { text += " " }
        TextInserter.insert(text)
    }

    private func playChime() {
        let name = Settings.chime
        guard name != "None", let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.stop()
        sound.play()
    }

    // MARK: - Model loading

    private func loadModel(_ id: String) {
        Settings.model = id
        loadGeneration += 1
        let generation = loadGeneration
        phase = .loading("Preparing \(Models.shortName(id))…")
        Task { [self] in
            do {
                try await self.transcriber.load(model: id) { [weak self] message in
                    Task { @MainActor in
                        guard let self, self.loadGeneration == generation else { return }
                        if case .loading = self.phase { self.phase = .loading(message) }
                    }
                }
                guard self.loadGeneration == generation else { return }
                self.phase = .ready
            } catch is CancellationError {
                // A newer model was selected; ignore.
            } catch {
                guard self.loadGeneration == generation else { return }
                self.phase = .failed("Couldn't load \(Models.shortName(id)): \(error.localizedDescription)")
            }
        }
    }

    private func refreshModelList() {
        Task {
            if let list = try? await Transcriber.fetchAvailable() {
                self.availableModels = list.sorted()
            }
        }
    }

    // MARK: - Permissions

    private func requestMicrophoneAccess() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    private func ensureAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { return }
        // Poll until the user flips the switch, then re-arm the key monitor.
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard AXIsProcessTrusted() else { return }
                timer.invalidate()
                self?.hotkey.install()
                self?.refreshUI()
            }
        }
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - UI

    private var statusText: String {
        switch phase {
        case .loading(let msg): return msg
        case .ready: return "Ready — hold Option to dictate"
        case .recording: return "Recording…"
        case .transcribing: return "Transcribing…"
        case .failed(let msg): return msg
        }
    }

    private func refreshUI() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        var tint: NSColor? = nil
        switch phase {
        case .loading: symbol = "arrow.down.circle"
        case .ready: symbol = lastError == nil ? "mic" : "mic.badge.xmark"
        case .recording: symbol = "mic.fill"; tint = .systemRed
        case .transcribing: symbol = "waveform"
        case .failed: symbol = "exclamationmark.triangle"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Murmur")
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = tint
        statusLineItem?.title = statusText
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        statusLineItem = status
        menu.addItem(status)
        if let lastError {
            menu.addItem(disabled("⚠︎ \(lastError)"))
        }
        if !lastStats.isEmpty { menu.addItem(disabled(lastStats)) }
        menu.addItem(ActionItem("Copy Last Transcript", enabled: !lastTranscript.isEmpty) { [weak self] in
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.lastTranscript, forType: .string)
        })
        menu.addItem(.separator())

        // Model
        let modelMenu = NSMenu()
        modelMenu.autoenablesItems = false
        let current = Settings.model
        for choice in Models.curated {
            modelMenu.addItem(ActionItem(choice.title, checked: choice.id == current) { [weak self] in
                self?.loadModel(choice.id)
            })
        }
        let curatedIDs = Set(Models.curated.map(\.id))
        let others = availableModels.filter { !curatedIDs.contains($0) }
        let moreMenu = NSMenu()
        moreMenu.autoenablesItems = false
        if others.isEmpty {
            moreMenu.addItem(disabled("(no list yet — check your connection)"))
        } else {
            for id in others {
                moreMenu.addItem(ActionItem(Models.shortName(id), checked: id == current) { [weak self] in
                    self?.loadModel(id)
                })
            }
        }
        modelMenu.addItem(.separator())
        modelMenu.addItem(submenu("All Models", moreMenu))
        if !curatedIDs.contains(current) {
            modelMenu.addItem(disabled("Current: \(Models.shortName(current))"))
        }
        modelMenu.addItem(.separator())
        modelMenu.addItem(ActionItem("Reload Current Model") { [weak self] in self?.loadModel(Settings.model) })
        modelMenu.addItem(ActionItem("Refresh Model List") { [weak self] in self?.refreshModelList() })
        modelMenu.addItem(ActionItem("Open Models Folder") {
            try? FileManager.default.createDirectory(at: Paths.modelsDir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Paths.modelsDir)
        })
        menu.addItem(submenu("Model: \(Models.shortName(current))", modelMenu))

        // Hold key
        let keyMenu = NSMenu()
        keyMenu.autoenablesItems = false
        for key in TriggerKey.allCases {
            keyMenu.addItem(ActionItem(key.title, checked: key == Settings.trigger) { [weak self] in
                Settings.trigger = key
                self?.hotkey.trigger = key
            })
        }
        menu.addItem(submenu("Hold Key", keyMenu))

        // Chime
        let chimeMenu = NSMenu()
        chimeMenu.autoenablesItems = false
        for name in Settings.chimeOptions {
            chimeMenu.addItem(ActionItem(name, checked: name == Settings.chime) { [weak self] in
                Settings.chime = name
                self?.playChime()
            })
        }
        menu.addItem(submenu("Chime", chimeMenu))

        // Language
        let langMenu = NSMenu()
        langMenu.autoenablesItems = false
        langMenu.addItem(ActionItem("English", checked: Settings.language == "en") { Settings.language = "en" })
        langMenu.addItem(ActionItem("Auto-detect", checked: Settings.language == nil) { Settings.language = nil })
        menu.addItem(submenu("Language", langMenu))

        menu.addItem(ActionItem("Add Space After Text", checked: Settings.trailingSpace) {
            Settings.trailingSpace.toggle()
        })
        menu.addItem(.separator())

        menu.addItem(ActionItem("Open Speed Log (CSV)") {
            if FileManager.default.fileExists(atPath: Paths.timingLog.path) {
                NSWorkspace.shared.open(Paths.timingLog)
            } else {
                NSWorkspace.shared.open(Paths.support)
            }
        })

        // Permissions
        if AXIsProcessTrusted() {
            menu.addItem(disabled("✓ Accessibility access granted"))
        } else {
            menu.addItem(ActionItem("Grant Accessibility Access…") { [weak self] in
                self?.ensureAccessibility()
                self?.openPrivacyPane("Privacy_Accessibility")
            })
        }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            menu.addItem(disabled("✓ Microphone access granted"))
        } else {
            menu.addItem(ActionItem("Grant Microphone Access…") { [weak self] in
                self?.requestMicrophoneAccess()
                self?.openPrivacyPane("Privacy_Microphone")
            })
        }

        let loginEnabled = SMAppService.mainApp.status == .enabled
        menu.addItem(ActionItem("Launch at Login", checked: loginEnabled) { [weak self] in
            do {
                if loginEnabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            } catch {
                self?.lastError = "Launch at Login: \(error.localizedDescription)"
            }
        })

        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit Murmur") { NSApp.terminate(nil) })
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func submenu(_ title: String, _ sub: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }
}

/// NSMenuItem that runs a closure.
final class ActionItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, checked: Bool = false, enabled: Bool = true, _ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
        self.state = checked ? .on : .off
        self.isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @MainActor @objc private func fire() { handler() }
}
