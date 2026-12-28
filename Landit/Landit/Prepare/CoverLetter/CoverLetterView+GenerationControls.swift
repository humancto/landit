import SwiftUI

extension CoverLetterView {
    // MARK: - Config panel (left column)

    var configPanel: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.lg) {
            panelHeader("Job Details", icon: "briefcase.fill", tint: .landitBlue)

            // Job source picker
            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("SOURCE")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color.landitTextTertiary)
                Picker("Source", selection: $viewModel.jobSource) {
                    ForEach(CoverLetterViewModel.JobSource.allCases, id: \.self) { source in
                        Text(source.rawValue).tag(source)
                    }
                }
                .pickerStyle(.segmented)
            }

            if viewModel.jobSource == .pipeline {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("SELECT JOB")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Color.landitTextTertiary)
                    if viewModel.applications.isEmpty {
                        HStack(spacing: LanditSpacing.sm) {
                            Image(systemName: "tray")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.landitTextTertiary)
                            Text("No eligible jobs yet. Example jobs and Himalayas listings are excluded from AI letters.")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.landitTextSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(LanditSpacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.landitInput)
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                        .overlay(RoundedRectangle(cornerRadius: LanditRadius.sm).stroke(Color.landitBorder, lineWidth: 1))
                    } else {
                        Menu {
                            ForEach(viewModel.applications) { app in
                                Button {
                                    viewModel.selectedAppId = app.id
                                } label: {
                                    Text("\(app.title) — \(app.company)")
                                }
                            }
                        } label: {
                            HStack {
                                if let app = viewModel.selectedApp {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Color.landitTextPrimary)
                                            .lineLimit(1)
                                        Text(app.company)
                                            .font(.system(size: 10))
                                            .foregroundStyle(Color.landitTextTertiary)
                                    }
                                } else {
                                    Text("Pick a job…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.landitTextSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color.landitTextTertiary)
                            }
                            .padding(.horizontal, LanditSpacing.md)
                            .padding(.vertical, 10)
                            .background(Color.landitInput)
                            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                            .overlay(RoundedRectangle(cornerRadius: LanditRadius.sm).stroke(Color.landitBorder, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                    }
                }
            } else {
                HStack(spacing: LanditSpacing.sm) {
                    studioField(label: "COMPANY", icon: "building.2", placeholder: "e.g. Google", text: $viewModel.customCompany)
                    studioField(label: "ROLE", icon: "person.text.rectangle", placeholder: "e.g. Senior Engineer", text: $viewModel.customRole)
                }

                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("JOB DESCRIPTION")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Color.landitTextTertiary)
                    ZStack(alignment: .topLeading) {
                        if viewModel.customJobDescription.isEmpty {
                            Text("Paste the job description, responsibilities, requirements…")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.landitTextTertiary.opacity(0.7))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $viewModel.customJobDescription)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.landitTextPrimary)
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .frame(height: 160)
                    }
                    .background(Color.landitInput)
                    .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                    .overlay(RoundedRectangle(cornerRadius: LanditRadius.sm).stroke(Color.landitBorder, lineWidth: 1))
                }
            }

            // Resume status line
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.resumeMissing || viewModel.resumeTooShort ? Color.landitYellow : Color.landitGreen)
                    .frame(width: 6, height: 6)
                if viewModel.resumeMissing {
                    Text("No resume loaded")
                } else if viewModel.resumeTooShort {
                    Text("Resume: \(viewModel.resumeText.count) chars (too short)")
                } else {
                    Text("Resume: \(viewModel.resumeText.count) chars loaded")
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(Color.landitTextTertiary)

            Spacer(minLength: 0)

            // Primary CTA — big, gradient, unmissable
            primaryCTA
        }
        .padding(LanditSpacing.lg)
        .background(Color.landitCard)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }

    func panelHeader(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(tint.opacity(0.15))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
        }
    }

    private func studioField(label: String, icon: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Color.landitTextTertiary)
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitTextTertiary)
                TextField(placeholder, text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextPrimary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.landitInput)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
            .overlay(RoundedRectangle(cornerRadius: LanditRadius.sm).stroke(Color.landitBorder, lineWidth: 1))
        }
    }

    // MARK: - Primary CTA

    @ViewBuilder
    private var primaryCTA: some View {
        let isBusy = viewModel.isGenerating || viewModel.isScoring
        let canProceed: Bool = {
            if viewModel.resumeMissing || viewModel.resumeTooShort { return false }
            if viewModel.mode == .generate { return viewModel.canGenerate }
            return !viewModel.existingText.trimmingCharacters(in: .whitespaces).isEmpty
        }()
        let label = viewModel.mode == .generate
            ? (viewModel.isGenerating ? "Drafting…" : "Generate Cover Letter")
            : (viewModel.isScoring ? "Scoring…" : "Score Cover Letter")

        Button {
            Task {
                if viewModel.mode == .generate {
                    await viewModel.generate()
                } else {
                    await viewModel.scoreCoverLetter()
                }
            }
        } label: {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: viewModel.mode == .generate ? "sparkles" : "chart.bar.fill")
                        .font(.system(size: 14, weight: .bold))
                }
                Text(label)
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                LinearGradient(
                    colors: canProceed
                        ? [Color.landitBlue, Color.landitPurple]
                        : [Color.landitTextTertiary.opacity(0.4), Color.landitTextTertiary.opacity(0.3)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
            .shadow(color: canProceed ? Color.landitBlue.opacity(0.4) : .clear, radius: 12, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canProceed || isBusy)

        HStack {
            AIModelPicker(feature: viewModel.mode == .generate ? .coverLetter : .coverLetterScoring)
            Spacer()
        }
    }
}
