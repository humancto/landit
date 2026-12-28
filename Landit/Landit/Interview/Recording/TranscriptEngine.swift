import Foundation
import Speech
import os

/// On-device speech-to-text transcription using Apple's SFSpeechRecognizer.
/// Prefers on-device recognition for privacy; falls back to server-based
/// recognition when on-device models are unavailable.
actor TranscriptEngine {
    private let logger = Logger(subsystem: "com.landit.app", category: "TranscriptEngine")

    // MARK: - Public API

    /// Transcribes an audio file into an array of `TranscriptSegment` objects
    /// sorted by start time. Speaker diarisation is heuristic: alternating
    /// segments are assigned user/AI based on position and silence gaps.
    ///
    /// - Parameter audioURL: Local file URL of the recorded audio (.m4a).
    /// - Returns: Array of transcript segments sorted by `startTime`.
    func transcribe(audioURL: URL) async throws -> [TranscriptSegment] {
        // Validate local input before requesting system permission. A missing
        // file is a deterministic caller error and should never trigger a
        // speech-recognition permission prompt.
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            throw TranscriptError.fileNotFound(audioURL)
        }

        let authorized = await requestAuthorization()
        guard authorized else {
            throw TranscriptError.notAuthorized
        }

        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let recognizer else {
            throw TranscriptError.recognizerUnavailable
        }

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        // Prefer on-device recognition for privacy
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        logger.info("TranscriptEngine: starting transcription of \(audioURL.lastPathComponent)")

        // Wrap the callback-based API in a continuation. SFSpeechRecognitionResult
        // is a class (non-Sendable), so we box it to cross the actor boundary safely.
        typealias ResultBox = UncheckedSendableBox<SFSpeechRecognitionResult>
        let resultBox = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ResultBox, Error>) in
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let result, result.isFinal else { return }
                continuation.resume(returning: UncheckedSendableBox(result))
            }
        }

        let segments = buildSegments(from: resultBox.value)
        logger.info("TranscriptEngine: produced \(segments.count) segments")
        return segments
    }

    // MARK: - Private

    /// Requests SFSpeechRecognizer authorization and returns whether it was granted.
    private func requestAuthorization() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { newStatus in
                    continuation.resume(returning: newStatus == .authorized)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    /// Converts SFSpeechRecognitionResult segments into our domain model.
    /// Uses timing gaps > 1.5 s to detect speaker changes and alternate
    /// between user and AI speaker labels.
    private func buildSegments(from result: SFSpeechRecognitionResult) -> [TranscriptSegment] {
        let transcription = result.bestTranscription
        let segments = transcription.segments

        guard !segments.isEmpty else {
            // No segments — wrap entire transcript in one segment
            guard !transcription.formattedString.isEmpty else { return [] }
            return [
                TranscriptSegment(
                    startTime: 0,
                    endTime: 1,
                    text: transcription.formattedString,
                    speaker: .user,
                    confidence: 0.5
                )
            ]
        }

        // Group consecutive tokens into phrase segments separated by pauses.
        var phraseGroups: [(tokens: [SFTranscriptionSegment], speaker: TranscriptSegment.Speaker)] = []
        var currentTokens: [SFTranscriptionSegment] = []
        var currentSpeaker: TranscriptSegment.Speaker = .user
        let pauseThreshold: TimeInterval = 1.5

        for (index, token) in segments.enumerated() {
            if index == 0 {
                currentTokens = [token]
                continue
            }
            let prev = segments[index - 1]
            let gap = token.timestamp - (prev.timestamp + prev.duration)

            if gap > pauseThreshold {
                // Flush current group
                phraseGroups.append((tokens: currentTokens, speaker: currentSpeaker))
                // Alternate speaker on significant pause
                currentSpeaker = currentSpeaker == .user ? .ai : .user
                currentTokens = [token]
            } else {
                currentTokens.append(token)
            }
        }
        if !currentTokens.isEmpty {
            phraseGroups.append((tokens: currentTokens, speaker: currentSpeaker))
        }

        // Build TranscriptSegment from each phrase group
        var result: [TranscriptSegment] = []
        for group in phraseGroups {
            guard let first = group.tokens.first, let last = group.tokens.last else { continue }
            let text = group.tokens.map { $0.substring }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }

            let avgConfidence = group.tokens.reduce(0) { $0 + $1.confidence } / Float(group.tokens.count)
            result.append(TranscriptSegment(
                startTime: first.timestamp,
                endTime: last.timestamp + last.duration,
                text: text,
                speaker: group.speaker,
                confidence: avgConfidence
            ))
        }

        return result.sorted { $0.startTime < $1.startTime }
    }
}

// MARK: - Errors

enum TranscriptError: Error, LocalizedError {
    case notAuthorized
    case recognizerUnavailable
    case fileNotFound(URL)
    case recognitionFailed(Error)

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return "Speech recognition permission was denied — enable it in System Settings > Privacy"
        case .recognizerUnavailable:
            return "Speech recognizer is not available on this device or locale"
        case .fileNotFound(let url):
            return "Audio file not found: \(url.lastPathComponent)"
        case .recognitionFailed(let error):
            return "Transcription failed: \(error.localizedDescription)"
        }
    }
}
