import Foundation
import WhisperKit

/// Owns the loaded WhisperKit pipeline. Only one model is kept in memory at a time.
actor Transcriber {
    private var pipe: WhisperKit?
    private var requested: String?

    struct NotLoaded: LocalizedError {
        var errorDescription: String? { "Model isn't loaded yet." }
    }

    static func fetchAvailable() async throws -> [String] {
        try await WhisperKit.fetchAvailableModels()
    }

    /// Downloads (if needed), loads, and warms up a model. `status` receives human-readable progress.
    func load(model: String, status: @escaping @Sendable (String) -> Void) async throws {
        requested = model
        if let old = pipe {
            pipe = nil
            await old.unloadModels() // free RAM before loading the next model
        }

        let base = Paths.modelsDir
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        // Use the local copy if it's already there (works offline); otherwise download.
        let localFolder = base.appendingPathComponent("models/\(Models.repo)/\(model)", isDirectory: true)
        let folder: URL
        if FileManager.default.fileExists(atPath: localFolder.appendingPathComponent("AudioEncoder.mlmodelc").path) {
            folder = localFolder
        } else {
            status("Downloading model…")
            folder = try await WhisperKit.download(variant: model, downloadBase: base, progressCallback: { progress in
                status("Downloading model… \(Int(progress.fractionCompleted * 100))%")
            })
        }
        guard requested == model else { throw CancellationError() }

        status("Loading model (first load compiles for the Neural Engine — can take a few minutes)…")
        let config = WhisperKitConfig(
            model: model,
            downloadBase: base,
            modelFolder: folder.path,
            tokenizerFolder: base,
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        guard requested == model else { throw CancellationError() }

        status("Warming up…")
        _ = try? await kit.transcribe(audioArray: [Float](repeating: 0, count: 16_000),
                                      decodeOptions: Self.options(language: "en"))
        guard requested == model else { throw CancellationError() }
        pipe = kit
    }

    func transcribe(_ audio: [Float], language: String?) async throws -> String {
        guard let pipe else { throw NotLoaded() }
        let results = try await pipe.transcribe(audioArray: audio, decodeOptions: Self.options(language: language))
        return results.map(\.text).joined(separator: " ")
    }

    static func options(language: String?) -> DecodingOptions {
        var o = DecodingOptions()
        o.task = .transcribe
        o.language = language
        o.usePrefillPrompt = language != nil // nil language → let the model detect it
        o.temperature = 0
        o.withoutTimestamps = true
        o.skipSpecialTokens = true
        return o
    }
}
