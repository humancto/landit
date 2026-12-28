import Foundation
import Testing
@testable import Landit

@Suite struct LocalModelFilterTests {

    // MARK: - Non-chat models

    @Test func dropsEmbeddingAndRerankModels() {
        let ids = ["nomic-embed-text", "bge-m3", "all-minilm:l6-v2", "mxbai-embed-large", "llama3.2:latest"]
        #expect(LocalModelFilter.filterChat(ids) == ["llama3.2:latest"])
        #expect(LocalModelFilter.filterChat(["text-embedding-nomic", "qwen3-4b"]) == ["qwen3-4b"])
        #expect(LocalModelFilter.filterChat(["bge3-small", "BAAI/bge-reranker", "phi4-mini"]) == ["phi4-mini"])
    }

    // MARK: - Cloud-proxied Ollama models

    @Test func dropsOllamaCloudModels() {
        #expect(LocalModelFilter.filterChat(["gpt-oss:120b-cloud", "llama3.2:latest"]) == ["llama3.2:latest"])
        #expect(LocalModelFilter.filterChat(["qwen3-coder:480b-cloud", "deepseek-v3.1:671b-cloud"]).isEmpty)
        #expect(!LocalModelFilter.isChatCapable("kimi-k2:cloud"))
    }

    @Test func filterPreservesOrder() {
        #expect(LocalModelFilter.filterChat(["b:7b", "nomic-embed-text", "a:7b"]) == ["b:7b", "a:7b"])
    }

    // MARK: - best

    @Test func bestPrefersKnownFamilies() {
        #expect(LocalModelFilter.best(["mistral:7b", "llama3.2:latest"]) == "llama3.2:latest")
        #expect(LocalModelFilter.best(["gemma3:4b", "qwen3:4b"]) == "qwen3:4b")
    }

    @Test func bestSkipsVisionAndTinyModels() {
        #expect(LocalModelFilter.best(["llama3.2-vision:11b", "llama3.2:1b", "llama3.2:3b"]) == "llama3.2:3b")
        #expect(LocalModelFilter.best(["gemma3:270m", "gemma3:4b"]) == "gemma3:4b")
        #expect(LocalModelFilter.best(["qwen3:1.7b", "deepseek-r1:1.5b", "mistral:7b"]) == "mistral:7b")
    }

    @Test func bestFallsBackToFirstWhenEverythingIsExcluded() {
        #expect(LocalModelFilter.best(["llama3.2:1b"]) == "llama3.2:1b")
        #expect(LocalModelFilter.best([]) == nil)
    }

    @Test func sizeTokensAreComparedWhole() {
        #expect(LocalModelFilter.sizeInBillions("11b") == 11)
        #expect(LocalModelFilter.sizeInBillions("270m") == 0.27)
        #expect(LocalModelFilter.sizeInBillions("1.7b") == 1.7)
        #expect(LocalModelFilter.sizeInBillions("latest") == nil)
        #expect(LocalModelFilter.sizeInBillions("b") == nil)
        #expect(!LocalModelFilter.Parts("foo:11b").isExcluded)
        #expect(LocalModelFilter.best(["foo:11b"]) == "foo:11b")
    }

    @Test func bestHandlesLMStudioIds() {
        #expect(LocalModelFilter.best([
            "lmstudio-community/Mistral-7B-GGUF",
            "lmstudio-community/Qwen3-4B-GGUF",
        ]) == "lmstudio-community/Qwen3-4B-GGUF")
        #expect(LocalModelFilter.best([
            "lmstudio-community/Qwen3-1.7B-GGUF",
            "lmstudio-community/Mistral-7B-GGUF",
        ]) == "lmstudio-community/Mistral-7B-GGUF")
        #expect(LocalModelFilter.best(["mistral-7b-instruct", "llama-3.2-3b-instruct"]) == "llama-3.2-3b-instruct")
        #expect(LocalModelFilter.best(["mistral-7b", "phi-4-mini-instruct"]) == "phi-4-mini-instruct")
    }

    @Test func familyMatchNeedsSizeOrEndAfterPrefix() {
        // qwen3-coder is not the qwen3 general model; it only wins as fallback.
        #expect(LocalModelFilter.best(["qwen3-coder:30b", "gemma3:4b"]) == "gemma3:4b")
        #expect(LocalModelFilter.best(["qwen3-coder:30b"]) == "qwen3-coder:30b")
    }
}
