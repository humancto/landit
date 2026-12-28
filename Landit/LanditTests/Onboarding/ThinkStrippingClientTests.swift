import Foundation
import Testing
@testable import Landit

@Suite("Onboarding: ThinkStrippingClient")
struct ThinkStrippingClientTests {

    @Test func stripsClosedAndUnterminatedThinkBlocks() {
        #expect(ThinkStrippingClient.stripThinking("<think>\nplan\n</think>\nHello") == "Hello")
        #expect(ThinkStrippingClient.stripThinking("<THINK>a</THINK>x<think>b</think> y") == "x y")
        #expect(ThinkStrippingClient.stripThinking("Answer <think> never closed") == "Answer")
        #expect(ThinkStrippingClient.stripThinking("<think>only reasoning") == "")
        #expect(ThinkStrippingClient.stripThinking("  plain  ") == "plain")
    }

    @Test func noThinkOnlyForLocalQwen3() {
        #expect(ThinkStrippingClient.wantsNoThink(provider: .ollama, modelID: "qwen3:4b"))
        #expect(ThinkStrippingClient.wantsNoThink(provider: .lmStudio, modelID: "Qwen3-8B"))
        #expect(!ThinkStrippingClient.wantsNoThink(provider: .ollama, modelID: "llama3.2:3b"))
        #expect(!ThinkStrippingClient.wantsNoThink(provider: .groq, modelID: "qwen3-32b"))
    }

    @Test func appendsSwitchAndStripsReply() async throws {
        let stub = ScriptedAIClient(provider: .ollama, [.reply("<think>hmm</think> Q?"), .reply("A")])
        let on = ThinkStrippingClient(inner: stub, noThink: true)
        #expect(try await on.complete(prompt: "p", systemPrompt: nil, model: nil, timeout: 5) == "Q?")
        #expect(stub.prompts.last?.hasSuffix("/no_think") == true)
        #expect(on.provider == .ollama)

        let off = ThinkStrippingClient(inner: stub, noThink: false)
        _ = try await off.complete(prompt: "p", systemPrompt: nil, model: nil, timeout: 5)
        #expect(stub.prompts.last == "p")
    }
}
