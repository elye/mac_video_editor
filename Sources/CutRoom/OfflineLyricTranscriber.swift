import AVFoundation
import Speech
import CutRoomCore

@MainActor
final class OfflineLyricTranscriber {
    private var recognition: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<[LyricCue], Error>?
    private var timeout: Task<Void, Never>?
    private var export: AVAssetExportSession?
    private var requestID: UUID?

    static let languages: [Locale] = SFSpeechRecognizer.supportedLocales().sorted { $0.identifier < $1.identifier }
    static func supports(_ language: String) -> Bool {
        guard languages.contains(where: { $0.identifier == language }) else { return false }
        return SFSpeechRecognizer(locale: Locale(identifier: language))?.supportsOnDeviceRecognition == true
    }

    func cancel() {
        export?.cancelExport()
        finish(.failure(CancellationError()))
    }

    func transcribe(url: URL, source: LyricSource, language: String, progress: (Double) -> Void) async throws -> [LyricCue] {
        guard Self.supports(language), let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else {
            throw ProjectError.invalid("No installed on-device speech model for this language. Nothing was uploaded. Choose an available language, import a local LRC file, or enter timed lyrics.")
        }
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else {
            throw ProjectError.invalid("Open the packaged CutRoom.app to grant Speech Recognition permission.")
        }
        let authorization = await withCheckedContinuation { result in SFSpeechRecognizer.requestAuthorization { result.resume(returning: $0) } }
        try Task.checkCancellation()
        guard authorization == .authorized else { throw ProjectError.invalid("Speech Recognition permission is required for automatic lyrics. You can still import or edit lyrics locally.") }
        let asset = AVURLAsset(url: url)
        guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else { throw ProjectError.invalid("This clip has no audio to transcribe.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CutRoom-lyrics-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory); export = nil }
        var words: [LyricCue] = []
        var cursor = source.sourceIn
        while cursor < source.sourceOut {
            try Task.checkCancellation()
            guard recognizer.supportsOnDeviceRecognition else { throw ProjectError.invalid("The offline speech model became unavailable. Recognition stopped without using a server.") }
            let length = min(40, source.sourceOut - cursor)
            let chunk = directory.appendingPathComponent("\(UUID().uuidString).m4a")
            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw ProjectError.invalid("Cannot prepare local audio for recognition.") }
            export = session
            session.outputURL = chunk
            session.outputFileType = .m4a
            session.timeRange = CMTimeRange(start: CMTime(seconds: cursor, preferredTimescale: 600), duration: CMTime(seconds: length, preferredTimescale: 600))
            await session.export()
            try Task.checkCancellation()
            guard session.status == .completed else { throw session.error ?? ProjectError.invalid("Local audio preparation failed.") }
            export = nil
            do {
                let recognized = try await recognize(chunk, using: recognizer)
                words += recognized.compactMap { word in
                    let start = cursor + max(0, word.start)
                    let end = min(cursor + length, cursor + word.end)
                    return end > start ? LyricCue(start: start, end: end, text: word.text) : nil
                }
            } catch let error as NSError where error.domain == "kAFAssistantErrorDomain" && error.code == 1110 {
            }
            try? FileManager.default.removeItem(at: chunk)
            cursor += length
            progress((cursor - source.sourceIn) / (source.sourceOut - source.sourceIn))
        }
        try Task.checkCancellation()
        let cues = LyricText.groupWords(words)
        guard !cues.isEmpty else { throw ProjectError.invalid("No words were recognized. Singing and instrumental mixes may not transcribe reliably. Existing lyrics were kept; import an LRC file or enter lines manually.") }
        return cues
    }

    private func recognize(_ url: URL, using recognizer: SFSpeechRecognizer) async throws -> [LyricCue] {
        try Task.checkCancellation()
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        let identifier = UUID()
        requestID = identifier
        return try await withCheckedThrowingContinuation { result in
            continuation = result
            recognition = recognizer.recognitionTask(with: request) { [weak self] response, error in
                let words = response?.isFinal == true ? response?.bestTranscription.segments.map {
                    LyricCue(start: $0.timestamp, end: $0.timestamp + max(0.1, $0.duration), text: $0.substring)
                } : nil
                Task { @MainActor in
                    guard self?.requestID == identifier else { return }
                    if let words { self?.finish(.success(words)) }
                    else if let error { self?.finish(.failure(error)) }
                }
            }
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
                self?.finish(.failure(ProjectError.invalid("On-device recognition timed out. Existing lyrics were kept.")))
            }
        }
    }

    private func finish(_ result: Result<[LyricCue], Error>) {
        guard let pending = continuation else { return }
        continuation = nil
        requestID = nil
        timeout?.cancel()
        timeout = nil
        recognition?.cancel()
        recognition = nil
        pending.resume(with: result)
    }
}