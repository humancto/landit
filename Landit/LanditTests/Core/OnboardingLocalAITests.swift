import Foundation
import Testing
@testable import Landit

@Suite @MainActor
struct OnboardingLocalAITests {

    @Test func localSelectionCountsAsAI() {
        let vm = OnboardingViewModel()
        #expect(!vm.hasAnyAI)
        vm.localAISelection = LocalAIDetectionChoice(provider: .ollama, modelID: "llama3.2:latest")
        #expect(vm.hasAnyAI)
        #expect(!vm.hasAtLeastOneKey)
    }

    @Test func contractAnalysisStaysLocalWithoutCloudKey() {
        #expect(OnboardingViewModel.contractAnalysisOverride(keyedProviders: []) == nil)
        let vm = OnboardingViewModel()
        #expect(vm.contractAnalysisCloudProvider == nil)
    }

    @Test func contractAnalysisUsesFirstKeyedCloudProvider() {
        let override = OnboardingViewModel.contractAnalysisOverride(keyedProviders: [.openai, .anthropic])
        #expect(override == CloudOverride(provider: .openai,
                                          modelID: AIProvider.openai.defaultModel(for: .smart)!.id))

        let vm = OnboardingViewModel()
        vm.apiKeys[.anthropic] = "sk-ant-test"
        vm.apiKeys[.groq] = "  "
        #expect(vm.keyedCloudProviders == [.anthropic])
        #expect(vm.contractAnalysisCloudProvider == .anthropic)
    }
}
