import Foundation
import Testing
@testable import Landit

@MainActor
private final class FakeQuiescer: RestoreQuiescing {
    var quiesceCalls = 0
    var resumeCalls = 0
    var quiesceError: (any Error)?

    func quiesceForRestore(timeout: Duration) async throws {
        quiesceCalls += 1
        if let quiesceError { throw quiesceError }
    }

    func resumeAfterRestore() async {
        resumeCalls += 1
    }
}

@MainActor
private final class FakeFinisher: RestoreFinishing {
    var messages: [String] = []
    func finish(message: String, outcome: RestoreOutcome) {
        messages.append(message)
    }
}

@MainActor
private final class FakeBusy: RestoreBusyProviding {
    var busyReason: String?
}

/// Drives the coordinator without a database.
private struct FakeRunner: RestoreRunning {
    enum Step: Sendable {
        case throwBeforeQuiesce(RestoreError)
        case throwAfterQuiesce(RestoreError)
        case commit(RestoreOutcome)
    }
    let step: Step
    let calls: Recorder<Int>

    func restore(_ backup: BackupInfo, quiesce: @escaping @Sendable () async throws -> Void) async throws -> RestoreOutcome {
        calls.update { $0 += 1 }
        switch step {
        case let .throwBeforeQuiesce(error):
            throw error
        case let .throwAfterQuiesce(error):
            try await quiesce()
            throw error
        case let .commit(outcome):
            try await quiesce()
            return outcome
        }
    }
}

private let sampleBackup = BackupInfo.parse(url: URL(fileURLWithPath: "/tmp/landit-manual-20260101-000000.sqlite"))!
private let safetyBackup = BackupInfo.parse(url: URL(fileURLWithPath: "/tmp/landit-preRestore-20260102-000000.sqlite"))!

@MainActor
private func makeCoordinator(
    _ step: FakeRunner.Step,
    quiescer: FakeQuiescer = FakeQuiescer(),
    busy: FakeBusy = FakeBusy(),
    finisher: FakeFinisher = FakeFinisher(),
    calls: Recorder<Int> = Recorder(0)
) -> RestoreCoordinator {
    RestoreCoordinator(
        quiescer: quiescer,
        busy: busy,
        finisher: finisher,
        makeRunner: { FakeRunner(step: step, calls: calls) }
    )
}

@MainActor
@Test func coordinatorResumesAfterPreCommitFailure() async {
    let quiescer = FakeQuiescer()
    let finisher = FakeFinisher()
    let coordinator = makeCoordinator(.throwAfterQuiesce(.migrationFailed("boom")), quiescer: quiescer, finisher: finisher)

    await coordinator.restore(sampleBackup)

    #expect(quiescer.quiesceCalls == 1)
    #expect(quiescer.resumeCalls == 1)
    #expect(!coordinator.isRestoring)
    #expect(finisher.messages.isEmpty)
    #expect(coordinator.lastError?.contains("unchanged") == true)
    #expect(coordinator.completionMessage == nil)
}

@MainActor
@Test func coordinatorValidationFailureNeverQuiescesOrResumes() async {
    let quiescer = FakeQuiescer()
    let coordinator = makeCoordinator(.throwBeforeQuiesce(.corruptBackup("bad")), quiescer: quiescer)

    await coordinator.restore(sampleBackup)

    #expect(quiescer.quiesceCalls == 0)
    #expect(quiescer.resumeCalls == 0)
    #expect(!coordinator.isRestoring)
    #expect(coordinator.lastError?.contains("unchanged") == true)
}

@MainActor
@Test func coordinatorCommitWithWarningsAlwaysQuits() async {
    let quiescer = FakeQuiescer()
    let finisher = FakeFinisher()
    let outcome = RestoreOutcome.committed(safetyBackup: safetyBackup, postCommitWarnings: ["quick_check: row 3 missing"])
    let coordinator = makeCoordinator(.commit(outcome), quiescer: quiescer, finisher: finisher)

    await coordinator.restore(sampleBackup)

    #expect(finisher.messages.count == 1)
    #expect(quiescer.resumeCalls == 0)
    #expect(coordinator.isRestoring)
    #expect(coordinator.lastError == nil)
    let message = finisher.messages.first ?? ""
    #expect(message.contains("quick_check: row 3 missing"))
    #expect(message.contains(safetyBackup.fileName))
    #expect(!message.contains("unchanged"))
    #expect(coordinator.busyReason == "A restore is in progress")
}

@MainActor
@Test func coordinatorCommitFailureNamesSafetyBackup() async {
    let quiescer = FakeQuiescer()
    let coordinator = makeCoordinator(.throwAfterQuiesce(.commitFailed("page size", safetyBackup: safetyBackup)), quiescer: quiescer)

    await coordinator.restore(sampleBackup)

    #expect(quiescer.resumeCalls == 1)
    #expect(!coordinator.isRestoring)
    #expect(coordinator.lastError?.contains(safetyBackup.fileName) == true)
    #expect(coordinator.lastError?.contains("unchanged") == true)
}

@MainActor
@Test(arguments: ["AI scoring is running", "Close the Assist Apply window first"])
func coordinatorBusyRecheckAbortsBeforeRunner(reason: String) async {
    let busy = FakeBusy()
    busy.busyReason = reason
    let calls = Recorder(0)
    let quiescer = FakeQuiescer()
    let coordinator = makeCoordinator(.commit(.committed(safetyBackup: safetyBackup, postCommitWarnings: [])),
                                      quiescer: quiescer, busy: busy, calls: calls)

    #expect(coordinator.busyReason == reason)
    await coordinator.restore(sampleBackup)

    #expect(calls.value == 0)
    #expect(quiescer.quiesceCalls == 0)
    #expect(!coordinator.isRestoring)
    #expect(coordinator.lastError?.contains(reason) == true)
}

@MainActor
@Test func coordinatorQuiesceTimeoutDoesNotResume() async {
    // The scheduler restarts itself when its own quiesce fails.
    let quiescer = FakeQuiescer()
    quiescer.quiesceError = RestoreError.busy("background tasks")
    let coordinator = makeCoordinator(.commit(.committed(safetyBackup: safetyBackup, postCommitWarnings: [])), quiescer: quiescer)

    await coordinator.restore(sampleBackup)

    #expect(quiescer.quiesceCalls == 1)
    #expect(quiescer.resumeCalls == 0)
    #expect(!coordinator.isRestoring)
    #expect(coordinator.lastError?.contains("background tasks") == true)
}

@Test func backupCardRestoreDisabledReasons() {
    var state = DataBackupSectionState(backups: [sampleBackup])
    #expect(state.restoreDisabledReason == "Select a backup to restore")

    state.selectedID = sampleBackup.id
    #expect(state.restoreDisabledReason == "Checking the backup…")

    state.status[sampleBackup.id] = .invalid("damaged")
    #expect(state.restoreDisabledReason?.contains("damaged") == true)

    state.status[sampleBackup.id] = .valid(needsUpgrade: true)
    #expect(state.restoreDisabledReason == nil)

    state.busyReason = "Discovery is running"
    #expect(state.restoreDisabledReason == "Discovery is running")
}
