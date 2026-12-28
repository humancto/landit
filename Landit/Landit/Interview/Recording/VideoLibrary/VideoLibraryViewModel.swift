import SwiftUI
import AVFoundation
import os

// MARK: - ViewModel

/// Manages video library state. Singleton so selection survives navigation.
@MainActor @Observable
final class VideoLibraryViewModel {
    static let shared = VideoLibraryViewModel()

    private let logger = Logger(subsystem: "com.landit.app", category: "VideoLibrary")

    var recordings: [VideoRecording] = []
    var selectedRecording: VideoRecording?
    var searchQuery: String = ""
    var isLoading = false
    var isTranscribing = false
    var analyzingRecordingID: String?
    var recordingPendingDeletion: VideoRecording?
    /// Set by transcript row tap; observed by VideoPlayerContainer to seek.
    var seekTarget: TimeInterval?

    var isAnalyzing: Bool { analyzingRecordingID != nil }

    var filteredRecordings: [VideoRecording] {
        var result = recordings
        if let appId = filterApplicationId {
            result = result.filter { $0.applicationId == appId }
        }
        if !searchQuery.isEmpty {
            let q = searchQuery.lowercased()
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(searchQuery) ||
                $0.decodedTranscript.contains { $0.text.lowercased().contains(q) }
            }
        }
        return result
    }

    func loadRecordings() async {
        isLoading = true
        defer { isLoading = false }
        do {
            var fetched = try await VideoRecordingStore.shared.fetchAll()
            // Clean up orphan statuses from interrupted sessions
            for i in fetched.indices where fetched[i].recordingStatus == .transcribing {
                fetched[i].status = VideoRecordingStatus.saved.rawValue
                do { try await VideoRecordingStore.shared.save(fetched[i]) } catch {
                    logger.error("Failed to reset orphan transcribing status: \(error.localizedDescription)")
                }
            }
            for i in fetched.indices where fetched[i].recordingStatus == .analyzing {
                fetched[i].status = VideoRecordingStatus.transcribed.rawValue
                do { try await VideoRecordingStore.shared.save(fetched[i]) } catch {
                    logger.error("Failed to reset orphan analyzing status: \(error.localizedDescription)")
                }
            }
            recordings = fetched
        } catch {
            logger.error("Failed to load recordings: \(error.localizedDescription)")
            ToastManager.shared.show("Failed to load recordings", style: .error)
        }
    }

    func deleteRecording(_ recording: VideoRecording) async {
        do {
            try await VideoRecordingStore.shared.deleteWithFile(id: recording.id)
            recordings.removeAll { $0.id == recording.id }
            if selectedRecording?.id == recording.id {
                selectedRecording = nil
            }
            logger.info("Deleted recording: \(recording.id)")
        } catch {
            logger.error("Failed to delete recording: \(error.localizedDescription)")
            ToastManager.shared.show("Failed to delete recording", style: .error)
        }
        recordingPendingDeletion = nil
    }

    // MARK: - Transcription

    func generateTranscript(for recording: VideoRecording) async {
        guard !isTranscribing else { return }
        guard let videoURL = recording.videoURL else {
            ToastManager.shared.show("Video file not found", style: .error)
            return
        }

        isTranscribing = true
        var updated = recording
        updated.status = VideoRecordingStatus.transcribing.rawValue
        do { try await VideoRecordingStore.shared.save(updated) } catch {
            ToastManager.shared.show("Couldn't update recording status", style: .error)
        }
        updateLocalRecording(updated)

        do {
            let engine = TranscriptEngine()
            // SFSpeechURLRecognitionRequest expects an audio file. A .mov
            // recording may contain an audio track, but passing the container
            // directly is rejected on some macOS releases. Export a temporary
            // m4a and always remove it after recognition.
            let audioURL = try await exportAudioTrack(from: videoURL)
            defer { try? FileManager.default.removeItem(at: audioURL) }
            let segments = try await engine.transcribe(audioURL: audioURL)
            let json = try JSONEncoder().encode(segments)
            updated.transcriptJSON = String(data: json, encoding: .utf8) ?? "[]"
            updated.status = VideoRecordingStatus.transcribed.rawValue
            try await VideoRecordingStore.shared.save(updated)
            updateLocalRecording(updated)
            logger.info("Transcript generated: \(recording.id), \(segments.count) segments")
            ToastManager.shared.show("Transcript generated (\(segments.count) segments)", style: .success)
        } catch {
            logger.error("Transcription failed: \(error.localizedDescription)")
            // Show actionable message for permission denial
            if let transcriptError = error as? TranscriptError, case .notAuthorized = transcriptError {
                ToastManager.shared.show("Speech recognition is not enabled. Open System Settings > Privacy & Security > Speech Recognition.", style: .error, duration: 6.0)
            } else {
                ToastManager.shared.show("Transcription failed: \(error.localizedDescription)", style: .error)
            }
            updated.status = VideoRecordingStatus.saved.rawValue
            // Restore original transcript to avoid data loss on regeneration failure
            updated.transcriptJSON = recording.transcriptJSON
            do { try await VideoRecordingStore.shared.save(updated) } catch {
                logger.error("Failed to save transcription rollback: \(error.localizedDescription)")
            }
            updateLocalRecording(updated)
        }

        isTranscribing = false
    }

    private func exportAudioTrack(from videoURL: URL) async throws -> URL {
        let asset = AVAsset(url: videoURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw VideoTranscriptionError.noAudioTrack
        }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw VideoTranscriptionError.exportUnavailable
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("landit-transcription-\(UUID().uuidString).m4a")
        nonisolated(unsafe) let unsafeExporter = exporter
        return try await withCheckedThrowingContinuation { continuation in
            unsafeExporter.outputURL = outputURL
            unsafeExporter.outputFileType = .m4a
            unsafeExporter.shouldOptimizeForNetworkUse = false
            unsafeExporter.exportAsynchronously {
                switch unsafeExporter.status {
                case .completed:
                    continuation.resume(returning: outputURL)
                case .failed, .cancelled:
                    continuation.resume(throwing: VideoTranscriptionError.exportFailed(
                        unsafeExporter.error?.localizedDescription ?? "Unknown export error"
                    ))
                default:
                    continuation.resume(throwing: VideoTranscriptionError.exportFailed("Audio export did not complete"))
                }
            }
        }
    }

    // MARK: - Analysis

    func analyzeRecording(_ recording: VideoRecording) async {
        guard analyzingRecordingID == nil else { return }
        let segments = recording.decodedTranscript
        guard !segments.isEmpty else {
            ToastManager.shared.show("Generate a transcript first", style: .warning)
            return
        }

        analyzingRecordingID = recording.id
        defer { analyzingRecordingID = nil }

        let originalAnalysisJSON = recording.analysisJSON
        var updated = recording
        updated.status = VideoRecordingStatus.analyzing.rawValue
        do { try await VideoRecordingStore.shared.save(updated) } catch {
            ToastManager.shared.show("Couldn't update recording status", style: .error)
        }
        updateLocalRecording(updated)

        guard let (client, modelID) = AIClientFactory.client(for: .analyzer) else {
            ToastManager.shared.show("No AI provider configured", style: .error)
            updated.status = VideoRecordingStatus.transcribed.rawValue
            do { try await VideoRecordingStore.shared.save(updated) } catch {
                logger.error("Failed to rollback analysis status: \(error.localizedDescription)")
            }
            updateLocalRecording(updated)
            return
        }

        do {
            let rawJSON = try await client.complete(
                prompt: buildAnalysisPrompt(segments: segments, duration: recording.duration),
                systemPrompt: analysisSystemPrompt,
                model: modelID,
                timeout: 120
            )
            let cleanJSON = rawJSON.extractJSON()
            let data = Data(cleanJSON.utf8)
            let analysis = try JSONDecoder().decode(VideoAnalysis.self, from: data)
            let json = try JSONEncoder().encode(analysis)
            updated.analysisJSON = String(data: json, encoding: .utf8) ?? "{}"
            updated.status = VideoRecordingStatus.analyzed.rawValue
            do { try await VideoRecordingStore.shared.save(updated) } catch {
                ToastManager.shared.show("Analysis complete but couldn't save results", style: .error)
            }
            updateLocalRecording(updated)
            logger.info("Analysis complete: \(recording.id)")
            ToastManager.shared.show("Analysis complete", style: .success)
        } catch {
            logger.error("Analysis failed: \(error.localizedDescription)")
            updated.analysisJSON = originalAnalysisJSON
            updated.status = VideoRecordingStatus.transcribed.rawValue
            do { try await VideoRecordingStore.shared.save(updated) } catch {
                logger.error("Failed to rollback analysis status: \(error.localizedDescription)")
            }
            updateLocalRecording(updated)
            ToastManager.shared.show("Analysis failed: \(error.localizedDescription)", style: .error)
        }
    }

    private var analysisSystemPrompt: String {
        """
        You are an expert speech coach and communication analyst. Analyze the provided transcript \
        of a practice recording and return a structured assessment. Return ONLY a valid JSON object \
        with no markdown fences or extra text.
        """
    }

    private func buildAnalysisPrompt(segments: [TranscriptSegment], duration: TimeInterval) -> String {
        let transcriptText = segments.map { segment in
            "\(segment.formattedTimestamp) \(segment.text)"
        }.joined(separator: "\n")

        let totalWords = segments.reduce(0) { $0 + $1.text.split(separator: " ").count }
        let durationMins = max(duration / 60.0, 0.1)
        let approxWPM = Int(Double(totalWords) / durationMins)

        return """
        Analyze this practice recording transcript (\(String(format: "%.0f", duration)) seconds, ~\(approxWPM) WPM):

        \(transcriptText)

        Return a JSON object with exactly these fields and types:
        {
            "fillerWordCount": <Int — total count of filler words>,
            "fillerWords": <Object — breakdown e.g. {"um": 5, "uh": 3, "like": 8, "you know": 2, "so": 4}>,
            "wordsPerMinute": <Double — calculated words per minute>,
            "pacingAssessment": <String — brief assessment of speaking pace>,
            "contentFeedback": <String — feedback on content structure and clarity>,
            "confidenceRating": <Int — 0 to 100 score for confidence/energy>,
            "improvements": <Array of String — 3-5 specific actionable suggestions>
        }

        Count these as filler words: um, uh, like (when used as filler), you know, so (when used as filler), \
        basically, actually, literally, right, I mean.
        """
    }


    // MARK: - Export & Share

    var isExporting = false

    func exportAsMP4(_ recording: VideoRecording) async {
        guard !isExporting else { return }
        guard let videoURL = recording.videoURL else {
            ToastManager.shared.show("Video file not found", style: .error)
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        let safeName = recording.title
            .replacingOccurrences(of: "[/\\\\:*?\"<>|]", with: "-", options: .regularExpression)
        panel.nameFieldStringValue = "\(safeName).mp4"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        // AVAssetExportSession requires destination to not exist
        try? FileManager.default.removeItem(at: destURL)

        let asset = AVURLAsset(url: videoURL)
        // Try passthrough first, fall back to re-encode
        let presets = [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality]
        var session: AVAssetExportSession?
        for preset in presets {
            if let s = AVAssetExportSession(asset: asset, presetName: preset),
               s.supportedFileTypes.contains(.mp4) {
                session = s
                break
            }
        }
        guard let session else {
            ToastManager.shared.show("Export failed: unsupported format", style: .error)
            return
        }

        isExporting = true
        defer { isExporting = false }

        session.outputURL = destURL
        session.outputFileType = .mp4

        await session.export()
        if session.status == .completed {
            ToastManager.shared.show("Exported successfully", style: .success)
            logger.info("Exported recording \(recording.id) to \(destURL.lastPathComponent)")
        } else {
            ToastManager.shared.show("Export failed: \(session.error?.localizedDescription ?? "unknown error")", style: .error)
            logger.error("Export failed: \(session.error?.localizedDescription ?? "unknown")")
        }
    }

    func copyTranscript(_ recording: VideoRecording) {
        let segments = recording.decodedTranscript
        guard !segments.isEmpty else {
            ToastManager.shared.show("No transcript to copy", style: .warning)
            return
        }
        let lines: [String] = segments.map { segment in
            "\(segment.formattedTimestamp) \(segment.text)"
        }
        let text: String = lines.joined(separator: "\n")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: NSPasteboard.PasteboardType(rawValue: "public.utf8-plain-text"))
        ToastManager.shared.show("Transcript copied to clipboard", style: .success)
    }

    // MARK: - Application Linking

    var applicationSearchQuery = ""
    var applicationSearchResults: [Application] = []
    var showApplicationPicker = false
    var filterApplicationId: String?
    /// Cache of applicationId → "Company — Title" for display
    private var applicationNameCache: [String: String] = [:]
    private var applicationSearchTask: Task<Void, Never>?

    func searchApplications() {
        applicationSearchTask?.cancel()
        let query = applicationSearchQuery
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            applicationSearchResults = []
            return
        }
        applicationSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            do {
                applicationSearchResults = try await ApplicationStore.shared
                    .fetchAll(search: query, limit: 10)
            } catch {
                if !Task.isCancelled { applicationSearchResults = [] }
            }
        }
    }

    func linkApplication(_ appId: String, to recording: VideoRecording) async {
        var updated = recording
        updated.applicationId = appId
        do {
            try await VideoRecordingStore.shared.save(updated)
            updateLocalRecording(updated)
            showApplicationPicker = false
            applicationSearchQuery = ""
            applicationSearchResults = []
            logger.info("Linked recording \(recording.id) to application \(appId)")
        } catch {
            logger.error("Failed to link application: \(error.localizedDescription)")
            ToastManager.shared.show("Failed to link application", style: .error)
        }
    }

    func unlinkApplication(from recording: VideoRecording) async {
        var updated = recording
        updated.applicationId = nil
        do {
            try await VideoRecordingStore.shared.save(updated)
            updateLocalRecording(updated)
            logger.info("Unlinked recording \(recording.id) from application")
        } catch {
            logger.error("Failed to unlink application: \(error.localizedDescription)")
            ToastManager.shared.show("Failed to unlink application", style: .error)
        }
    }

    func resolvedApplicationName(for appId: String) async -> String? {
        if let cached = applicationNameCache[appId] { return cached }
        let app = try? await ApplicationStore.shared.fetch(id: appId)
        let name = app.map { "\($0.company) — \($0.title)" }
        if let name { applicationNameCache[appId] = name }
        return name
    }

    func clearApplicationFilter() {
        filterApplicationId = nil
    }

    private func updateLocalRecording(_ recording: VideoRecording) {
        if let idx = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings[idx] = recording
        }
        if selectedRecording?.id == recording.id {
            selectedRecording = recording
        }
    }
}

private enum VideoTranscriptionError: LocalizedError {
    case noAudioTrack
    case exportUnavailable
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "This recording does not contain an audio track"
        case .exportUnavailable:
            return "Audio export is unavailable on this Mac"
        case .exportFailed(let message):
            return "Could not prepare audio for transcription: \(message)"
        }
    }
}
