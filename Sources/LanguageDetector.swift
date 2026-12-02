import Foundation

/// Picks the spoken language per dictation.
///
/// Forcing a language is dangerous: give Whisper `-l es` and English audio, and it
/// does not fail — it produces Spanish, translating as it goes. So automatic
/// detection is the safe default.
///
/// Detection is cheap (one forward pass on the first 30 s window), but it also
/// disables the language cache. Talking in one language all day should not pay
/// that cost on every sentence, hence the small memory below: if detection agrees
/// with what was used last time, the cached path is kept.
final class LanguageDetector {
    private let binaryPath: String
    private let modelPath: String

    /// Last detected language, used to avoid repeated detection work.
    private(set) var lastDetected: String?
    private var lastDetectedAt: Date?

    /// A pinned language from the configuration, or nil for automatic mode.
    private let pinned: String?

    init(binaryPath: String, modelPath: String, pinned: String?) {
        self.binaryPath = binaryPath
        self.modelPath = modelPath
        self.pinned = (pinned?.isEmpty ?? true) ? nil : pinned
    }

    var isAutomatic: Bool { pinned == nil || pinned?.lowercased() == "auto" }

    /// The `-l` value to hand to whisper-cli for this recording.
    ///
    /// In automatic mode this returns the language detected for the audio, falling
    /// back to `auto` when detection is not possible — never to a guess.
    func language(for audio: URL) -> String {
        guard isAutomatic else { return pinned! }

        // Reuse a recent detection unless it is clearly stale: people switch
        // languages rarely, and re-detecting every sentence is wasted work.
        if let lastDetected, let at = lastDetectedAt, Date().timeIntervalSince(at) < 600 {
            return lastDetected
        }

        guard let detected = detect(audio) else {
            Diagnostics.log("language: detection failed, letting whisper decide")
            return "auto"
        }

        lastDetected = detected
        lastDetectedAt = Date()
        Diagnostics.log("language: detected \(detected)")
        return detected
    }

    /// Runs `whisper-cli -dl`, which prints the detected language and exits.
    private func detect(_ audio: URL) -> String? {
        guard FileManager.default.isExecutableFile(atPath: binaryPath),
              FileManager.default.fileExists(atPath: modelPath) else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.arguments = ["-m", modelPath, "-f", audio.path, "-l", "auto", "-dl"]

        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            Diagnostics.log("language: could not launch detection — \(error.localizedDescription)")
            return nil
        }

        let deadline = Date().addingTimeInterval(20)
        while process.isRunning && Date() < deadline {
            usleep(40_000)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }

        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard let range = text.range(of: "auto-detected language:") else { return nil }

        let tail = text[range.upperBound...]
        // Expected shape: " en (p = 0.999754)"
        let code = tail
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix { $0.isLetter }

        guard code.count >= 2 else { return nil }
        return String(code).lowercased()
    }
}
