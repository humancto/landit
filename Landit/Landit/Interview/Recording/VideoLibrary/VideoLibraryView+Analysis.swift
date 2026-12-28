import SwiftUI

extension VideoLibraryView {
    // MARK: - Analysis Section

    @ViewBuilder
    func analysisSection(_ recording: VideoRecording) -> some View {
        let analysis = recording.decodedAnalysis
        let isThisAnalyzing = vm.analyzingRecordingID == recording.id

        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextTertiary)
                Text("AI Analysis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
            }

            if isThisAnalyzing {
                HStack(spacing: LanditSpacing.sm) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("Analyzing...")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .padding(LanditSpacing.md)
            } else if let analysis {
                // Confidence score
                HStack(spacing: LanditSpacing.sm) {
                    Text("Confidence")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                    ScoreBadge(score: analysis.confidenceRating)
                }

                // Pacing
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "speedometer")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.landitTextTertiary)
                        Text("\(Int(analysis.wordsPerMinute)) WPM")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.landitTextPrimary)
                    }
                    Text(analysis.pacingAssessment)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextSecondary)
                }

                // Filler words
                if analysis.fillerWordCount > 0 {
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        Text("Filler Words (\(analysis.fillerWordCount))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.landitTextPrimary)

                        FlowLayout(spacing: LanditSpacing.xs) {
                            ForEach(analysis.fillerWords.sorted(by: { $0.value > $1.value }), id: \.key) { word, count in
                                Text("\(word): \(count)")
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, LanditSpacing.xs)
                                    .padding(.vertical, 2)
                                    .background(Color.landitOrange.opacity(0.1))
                                    .foregroundStyle(Color.landitOrange)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }

                // Content feedback
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Content Feedback")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text(analysis.contentFeedback)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Improvements
                if !analysis.improvements.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        Text("Suggestions")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.landitTextPrimary)
                        ForEach(analysis.improvements, id: \.self) { item in
                            HStack(alignment: .top, spacing: LanditSpacing.xs) {
                                Text("\u{2022}")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.landitBlue)
                                Text(item)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.landitTextSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                // Re-analyze button
                Button {
                    Task { await vm.analyzeRecording(recording) }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "arrow.clockwise")
                        Text("Re-analyze")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .padding(.top, LanditSpacing.xs)
            } else {
                // No analysis yet
                VStack(spacing: LanditSpacing.sm) {
                    Text("No analysis available")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                    HStack(spacing: LanditSpacing.sm) {
                        Button {
                            Task { await vm.analyzeRecording(recording) }
                        } label: {
                            HStack(spacing: LanditSpacing.xs) {
                                Image(systemName: "sparkles")
                                Text("Analyze")
                            }
                            .font(.landitBody)
                        }
                        .buttonStyle(LanditSecondaryButtonStyle())

                        AIModelPicker(feature: .analyzer)
                    }
                }
                .padding(LanditSpacing.sm)
            }
        }
    }
}
