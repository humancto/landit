import Foundation
import GRDB
import Testing
@testable import Landit

/// A closed, DELETE-mode database with enough rows to span many pages.
private func makeClosedDatabase(in dir: URL) throws -> String {
    let path = dir.appendingPathComponent("landit.sqlite").path
    let queue = try DatabaseQueue(path: path, configuration: AppDatabase.makeConfiguration())
    try AppDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false).migrate(queue)
    try queue.write { db in
        for n in 0..<500 {
            try db.execute(
                sql: "INSERT INTO contacts (id, name, notes) VALUES (?, ?, ?)",
                arguments: ["c\(n)", "Name \(n)", String(repeating: "x", count: 200)]
            )
        }
    }
    try queue.close()
    return path
}

private func quickCheck(path: String) -> [String]? {
    DataSafetyMonitor.evaluate {
        let queue = try DatabaseQueue(path: path)
        defer { try? queue.close() }
        return try queue.read { try AppDatabase.quickCheckRows($0) }
    }
}

@Test func launchCheckPassesHealthyDatabase() throws {
    let dir = try MigrationFixture.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = try makeClosedDatabase(in: dir)
    #expect(quickCheck(path: path) == nil)
}

@Test func launchCheckFlagsOverwrittenPage() throws {
    let dir = try MigrationFixture.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = try makeClosedDatabase(in: dir)

    let handle = try #require(FileHandle(forUpdatingAtPath: path))
    try handle.seek(toOffset: 4096)
    try handle.write(contentsOf: Data(repeating: 0xA5, count: 4096))
    try handle.close()

    let issues = quickCheck(path: path)
    #expect(issues != nil)
    #expect(issues?.isEmpty == false)
}

@Test func launchCheckFlagsTruncatedAndHeaderlessFiles() throws {
    let dir = try MigrationFixture.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let truncated = try makeClosedDatabase(in: dir)
    let data = try Data(contentsOf: URL(fileURLWithPath: truncated))
    try data.prefix(1000).write(to: URL(fileURLWithPath: truncated))
    #expect(quickCheck(path: truncated) != nil)

    let other = dir.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    let headerless = try makeClosedDatabase(in: other)
    let handle = try #require(FileHandle(forUpdatingAtPath: headerless))
    try handle.write(contentsOf: Data(repeating: 0, count: 100))
    try handle.close()
    #expect(quickCheck(path: headerless) != nil)
}

@Test func evaluateMapsRowsAndErrors() {
    #expect(DataSafetyMonitor.evaluate { ["ok"] } == nil)
    #expect(DataSafetyMonitor.evaluate { ["row 1 missing", "ok"] } == ["row 1 missing"])
    #expect(DataSafetyMonitor.evaluate { [] } != nil)
    struct Boom: Error, LocalizedError { var errorDescription: String? { "file is not a database" } }
    #expect(DataSafetyMonitor.evaluate { throw Boom() } == ["file is not a database"])
}

@MainActor
@Test func launchCheckRunsOnceAndRaisesAlert() async {
    let monitor = DataSafetyMonitor()
    let calls = Recorder(0)
    await monitor.runLaunchCheck(probe: {
        calls.update { $0 += 1 }
        return LaunchProbe(recovery: nil, integrityIssues: ["page 3: btreeInitPage() error"])
    })
    await monitor.runLaunchCheck(probe: {
        calls.update { $0 += 1 }
        return LaunchProbe()
    })
    #expect(calls.value == 1)
    #expect(monitor.showIntegrityAlert)
    #expect(monitor.needsAttention)
    #expect(monitor.alertMessage.contains("btreeInitPage"))
}

@MainActor
@Test func launchCheckSurfacesRecoveryEvenWhenQuickCheckIsOK() async {
    let monitor = DataSafetyMonitor()
    let recovery = RecoveryInfo(directory: URL(fileURLWithPath: "/tmp/Recovery-1234"), error: "migration failed")
    await monitor.runLaunchCheck(probe: { LaunchProbe(recovery: recovery, integrityIssues: nil) })
    #expect(monitor.showIntegrityAlert)
    #expect(monitor.alertMessage.contains("Recovery-1234"))
    #expect(monitor.alertMessage.contains("empty database"))
}

@MainActor
@Test func launchCheckStaysQuietWhenHealthy() async {
    let monitor = DataSafetyMonitor()
    await monitor.runLaunchCheck(probe: { LaunchProbe() })
    #expect(!monitor.showIntegrityAlert)
    #expect(!monitor.needsAttention)
}
