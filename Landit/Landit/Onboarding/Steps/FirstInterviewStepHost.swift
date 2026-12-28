import SwiftUI

// MARK: - Step 5: First interview

/// Creates (or keeps) the warm-up view model on appear and cancels any call
/// in flight when the step goes away (Back). The pending answer goes back
/// into the editor, so returning and resubmitting is clean.
struct FirstInterviewStepHost: View {
    @Bindable var vm: OnboardingViewModel

    var body: some View {
        Group {
            if let interview = vm.firstInterview {
                FirstInterviewView(vm: interview, onboarding: vm)
            } else {
                Color.clear
            }
        }
        .disabled(vm.isSaving)
        .onAppear { vm.ensureFirstInterview() }
        .onDisappear { vm.firstInterview?.cancel() }
    }
}
