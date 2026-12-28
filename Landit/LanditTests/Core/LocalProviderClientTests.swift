import Foundation
import Testing
@testable import Landit

/// KIN-35: deterministic fixtures for OllamaClient / LMStudioClient discovery
/// calls, including malformed payloads. Reuses the shared URLProtocol stub in
/// LocalAIStub.swift; nested in `LocalAIStubTests` so it never runs in
/// parallel with LocalAIProbeTests against the same global routing table.
extension LocalAIStubTests {
    @Suite(.serialized)
    struct LocalProviderClientTests {

        private func reset() { LocalAIStub.routes.reset() }

        // MARK: Ollama listModels

        @Test func ollamaListModelsParsesNames() async {
            reset(); defer { reset() }
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(200, LocalAIStub.ollamaTags(["llama3.2:latest", "qwen3:4b"])) }
            #expect(await OllamaClient.listModels(session: LocalAIStub.session()) == ["llama3.2:latest", "qwen3:4b"])
        }

        @Test func ollamaListModelsMalformedPayloadsReturnEmpty() async {
            reset(); defer { reset() }
            let bodies: [(Int, String)] = [
                (200, ""),                          // empty body
                (200, "not json"),                  // invalid JSON
                (200, "{}"),                        // missing "models"
                (200, #"{"models":"nope"}"#),       // wrong type
                (200, #"{"models":[{"size":1}]}"#), // entries without "name"
                (500, LocalAIStub.ollamaTags(["llama3.2"])),    // HTTP 500 with valid body
            ]
            for (status, body) in bodies {
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(status, body) }
                #expect(await OllamaClient.listModels(session: LocalAIStub.session()) == [], "status \(status) body \(body)")
            }
        }

        @Test func ollamaListModelsSkipsEntriesMissingName() async {
            reset(); defer { reset() }
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(200, #"{"models":[{"size":1},{"name":"ok:1b"}]}"#) }
            #expect(await OllamaClient.listModels(session: LocalAIStub.session()) == ["ok:1b"])
        }

        @Test func ollamaListModelsConnectionFailureReturnsEmpty() async {
            reset(); defer { reset() }
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .failure(.cannotConnectToHost) }
            #expect(await OllamaClient.listModels(session: LocalAIStub.session()) == [])
        }

        @Test func ollamaIsAvailableOnlyOn200() async {
            reset(); defer { reset() }
            let versionPath = "/api/version"
            LocalAIStub.routes.on(versionPath) { _, _ in .http(200, #"{"version":"0.5.0"}"#) }
            #expect(await OllamaClient.isAvailable(session: LocalAIStub.session()))
            LocalAIStub.routes.on(versionPath) { _, _ in .http(500, "") }
            #expect(await OllamaClient.isAvailable(session: LocalAIStub.session()) == false)
            LocalAIStub.routes.on(versionPath) { _, _ in .failure(.timedOut) }
            #expect(await OllamaClient.isAvailable(session: LocalAIStub.session()) == false)
        }

        // MARK: LM Studio listModels

        @Test func lmStudioListModelsParsesIDs() async {
            reset(); defer { reset() }
            LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .http(200, LocalAIStub.lmStudioModels(["qwen2.5-7b", "llama-3.2-3b"])) }
            #expect(await LMStudioClient.listModels(session: LocalAIStub.session()) == ["qwen2.5-7b", "llama-3.2-3b"])
        }

        @Test func lmStudioListModelsMalformedPayloadsReturnEmpty() async {
            reset(); defer { reset() }
            let bodies: [(Int, String)] = [
                (200, ""),
                (200, "<html>nope</html>"),
                (200, "{}"),                         // missing "data"
                (200, #"{"data":{"id":"x"}}"#),      // wrong type
                (200, #"{"data":[{"object":"model"}]}"#), // entries without "id"
                (500, LocalAIStub.lmStudioModels(["qwen2.5-7b"])),
            ]
            for (status, body) in bodies {
                LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .http(status, body) }
                #expect(await LMStudioClient.listModels(session: LocalAIStub.session()) == [], "status \(status) body \(body)")
            }
        }

        @Test func lmStudioListModelsConnectionFailureReturnsEmpty() async {
            reset(); defer { reset() }
            LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .failure(.cannotConnectToHost) }
            #expect(await LMStudioClient.listModels(session: LocalAIStub.session()) == [])
        }

        @Test func lmStudioIsAvailableOnlyOn200() async {
            reset(); defer { reset() }
            LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .http(200, LocalAIStub.lmStudioModels([])) }
            #expect(await LMStudioClient.isAvailable(session: LocalAIStub.session()))
            LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .http(500, "") }
            #expect(await LMStudioClient.isAvailable(session: LocalAIStub.session()) == false)
            LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .failure(.cannotConnectToHost) }
            #expect(await LMStudioClient.isAvailable(session: LocalAIStub.session()) == false)
        }

        // MARK: complete() through the OpenAI-compatible path

        private static let completion = #"{"choices":[{"message":{"role":"assistant","content":"hello"}}]}"#

        @Test func ollamaCompleteReturnsContentAndHitsLocalEndpoint() async throws {
            reset(); defer { reset() }
            LocalAIStub.routes.on("/v1/chat/completions") { _, _ in .http(200, Self.completion) }
            let text = try await OllamaClient(session: LocalAIStub.session()).complete(prompt: "hi")
            #expect(text == "hello")
            #expect(LocalAIStub.routes.requests.first?.url?.port == 11434)
            #expect(LocalAIStub.routes.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
        }

        @Test func lmStudioCompleteReturnsContentAndHitsLocalEndpoint() async throws {
            reset(); defer { reset() }
            LocalAIStub.routes.on("/v1/chat/completions") { _, _ in .http(200, Self.completion) }
            let text = try await LMStudioClient(session: LocalAIStub.session()).complete(prompt: "hi")
            #expect(text == "hello")
            #expect(LocalAIStub.routes.requests.first?.url?.port == 1234)
            #expect(LocalAIStub.routes.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
        }

        @Test func completeThrowsOnMalformedOrErrorResponses() async {
            reset(); defer { reset() }
            let bodies: [(Int, String)] = [
                (200, ""), (200, "not json"), (200, "{}"), (200, #"{"choices":[]}"#), (500, "{}"),
            ]
            for (status, body) in bodies {
                LocalAIStub.routes.on("/v1/chat/completions") { _, _ in .http(status, body) }
                await #expect(throws: (any Error).self, "ollama \(status) \(body)") {
                    _ = try await OllamaClient(session: LocalAIStub.session()).complete(prompt: "hi")
                }
                await #expect(throws: (any Error).self, "lmstudio \(status) \(body)") {
                    _ = try await LMStudioClient(session: LocalAIStub.session()).complete(prompt: "hi")
                }
            }
        }
    }
}
