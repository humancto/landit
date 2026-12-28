import Foundation
import os
@testable import Landit

/// Scripted `AIClientProtocol` for the onboarding warm-up tests. No network.
///
/// Each `complete` call takes the next `Step`. `.suspend(id:)` parks the call
/// until the test calls `resume(id:with:)`, which lets a test act while a
/// request is in flight. All state lives in one lock; continuations are always
/// resumed after the lock is released.
final class ScriptedAIClient: AIClientProtocol, Sendable {
    enum Step: Sendable {
        case reply(String)
        case fail(any Error)
        case suspend(id: Int)
    }

    struct Exhausted: Error {}

    private struct State: Sendable {
        var queue: [Step]
        var prompts: [String] = []
        var parked: [Int: CheckedContinuation<String, any Error>] = [:]
        var earlyResumes: [Int: Result<String, any Error>] = [:]
        var callWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    }

    let provider: AIProvider
    private let state: OSAllocatedUnfairLock<State>

    init(provider: AIProvider = .anthropic, _ steps: [Step] = []) {
        self.provider = provider
        self.state = OSAllocatedUnfairLock(initialState: State(queue: steps))
    }

    var prompts: [String] { state.withLock { $0.prompts } }
    var callCount: Int { state.withLock { $0.prompts.count } }

    func enqueue(_ steps: Step...) {
        state.withLock { $0.queue.append(contentsOf: steps) }
    }

    /// Returns once at least `n` calls have arrived.
    func waitForCalls(_ n: Int) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let ready = state.withLock { s -> Bool in
                if s.prompts.count >= n { return true }
                s.callWaiters.append((n, c))
                return false
            }
            if ready { c.resume() }
        }
    }

    func resume(id: Int, with result: Result<String, any Error>) {
        let parked = state.withLock { s -> CheckedContinuation<String, any Error>? in
            if let c = s.parked.removeValue(forKey: id) { return c }
            s.earlyResumes[id] = result
            return nil
        }
        parked?.resume(with: result)
    }

    func resume(id: Int, reply: String) {
        resume(id: id, with: .success(reply))
    }

    func complete(prompt: String, systemPrompt: String?, model: String?, timeout: TimeInterval) async throws -> String {
        let (step, ready) = state.withLock { s -> (Step, [CheckedContinuation<Void, Never>]) in
            s.prompts.append(prompt)
            let step: Step = s.queue.isEmpty ? .fail(Exhausted()) : s.queue.removeFirst()
            let count = s.prompts.count
            let ready = s.callWaiters.filter { $0.count <= count }.map(\.continuation)
            s.callWaiters.removeAll { $0.count <= count }
            return (step, ready)
        }
        ready.forEach { $0.resume() }

        switch step {
        case .reply(let text):
            return text
        case .fail(let error):
            throw error
        case .suspend(let id):
            return try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, any Error>) in
                let early = state.withLock { s -> Result<String, any Error>? in
                    if let r = s.earlyResumes.removeValue(forKey: id) { return r }
                    s.parked[id] = c
                    return nil
                }
                if let early { c.resume(with: early) }
            }
        }
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String?, model: String?, type: T.Type) async throws -> T {
        let text = try await complete(prompt: prompt, systemPrompt: systemPrompt, model: model, timeout: 60)
        return try JSONDecoder().decode(T.self, from: Data(text.utf8))
    }

    func stream(prompt: String, systemPrompt: String?, model: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    /// A FeedbackGenerator reply that parses into a real (shareable) score.
    static func feedbackJSON(_ score: Int) -> String {
        """
        {"overall_score":\(score),
         "categories":[{"name":"Technical","score":\(score),"feedback":"Solid."},
                       {"name":"Communication","score":\(score),"feedback":"Clear."}],
         "strengths":["Concrete examples"],
         "weaknesses":["Quantify impact"],
         "suggested_answers":[],
         "summary":"Clear, structured answers."}
        """
    }
}
