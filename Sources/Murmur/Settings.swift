import Foundation

enum TriggerKey: String, CaseIterable {
    case either, left, right

    var title: String {
        switch self {
        case .either: return "Either Option Key"
        case .left: return "Left Option Only"
        case .right: return "Right Option Only"
        }
    }
}

struct ModelChoice {
    let id: String
    let title: String
}

enum Models {
    static let repo = "argmaxinc/whisperkit-coreml"

    /// Curated for a 16 GB Apple Silicon laptop. Sizes are approximate download sizes.
    static let curated: [ModelChoice] = [
        ModelChoice(id: "openai_whisper-large-v3-v20240930_turbo", title: "Large v3 Turbo — most accurate (~1.6 GB)"),
        ModelChoice(id: "openai_whisper-large-v3-v20240930_626MB", title: "Large v3 Turbo, compressed — balanced (~0.6 GB)"),
        ModelChoice(id: "openai_whisper-small.en", title: "Small (English) — faster (~0.5 GB)"),
        ModelChoice(id: "openai_whisper-base.en", title: "Base (English) — fastest (~0.15 GB)"),
    ]

    static let defaultID = curated[0].id

    static func shortName(_ id: String) -> String {
        id.replacingOccurrences(of: "openai_whisper-", with: "")
            .replacingOccurrences(of: "distil-whisper_", with: "")
    }
}

enum Settings {
    private static let d = UserDefaults.standard

    static var model: String {
        get { d.string(forKey: "model") ?? Models.defaultID }
        set { d.set(newValue, forKey: "model") }
    }

    static var trigger: TriggerKey {
        get { TriggerKey(rawValue: d.string(forKey: "trigger") ?? "") ?? .either }
        set { d.set(newValue.rawValue, forKey: "trigger") }
    }

    /// Name of a macOS system sound, or "None".
    static var chime: String {
        get { d.string(forKey: "chime") ?? "Tink" }
        set { d.set(newValue, forKey: "chime") }
    }

    /// "en" by default; nil means auto-detect.
    static var language: String? {
        get {
            let v = d.string(forKey: "language") ?? "en"
            return v == "auto" ? nil : v
        }
        set { d.set(newValue ?? "auto", forKey: "language") }
    }

    static var trailingSpace: Bool {
        get { d.object(forKey: "trailingSpace") as? Bool ?? true }
        set { d.set(newValue, forKey: "trailingSpace") }
    }

    /// Holds shorter than this are treated as an accidental tap and ignored.
    static var minHoldSeconds: Double {
        get { d.object(forKey: "minHold") as? Double ?? 0.3 }
        set { d.set(newValue, forKey: "minHold") }
    }

    static let chimeOptions = ["Tink", "Pop", "Glass", "Morse", "Purr", "Bottle", "None"]
}

enum Paths {
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Murmur", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Kept out of ~/Documents (WhisperKit's default) to avoid an extra privacy prompt.
    static var modelsDir: URL { support.appendingPathComponent("huggingface", isDirectory: true) }

    static var timingLog: URL { support.appendingPathComponent("timings.csv") }
}

enum TimingLog {
    /// Logs timing only (no transcript text) so models can be compared.
    static func append(model: String, audioSeconds: Double, transcribeSeconds: Double, words: Int) {
        let url = Paths.timingLog
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? "date,model,audio_seconds,transcribe_seconds,realtime_factor,words\n"
                .write(to: url, atomically: true, encoding: .utf8)
        }
        let rtf = audioSeconds > 0 ? transcribeSeconds / audioSeconds : 0
        let line = String(format: "%@,%@,%.2f,%.3f,%.3f,%d\n",
                          ISO8601DateFormatter().string(from: Date()), model,
                          audioSeconds, transcribeSeconds, rtf, words)
        if let h = try? FileHandle(forWritingTo: url), let data = line.data(using: .utf8) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        }
    }
}
