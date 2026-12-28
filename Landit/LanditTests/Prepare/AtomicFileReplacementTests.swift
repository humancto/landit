import Foundation
import Testing
@testable import Landit

private func makeAtomicReplacementSandbox() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("landit-atomic-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

@Test func atomicReplacementDoesNotTouchDestinationWhenSourceIsMissing() throws {
    let directory = try makeAtomicReplacementSandbox()
    defer { try? FileManager.default.removeItem(at: directory) }

    let destination = directory.appendingPathComponent("resume.pdf")
    try Data("previous".utf8).write(to: destination)
    let missingSource = directory.appendingPathComponent("missing.pdf")

    var didThrow = false
    do {
        _ = try AtomicFileReplacement(sourceURL: missingSource, destinationURL: destination)
    } catch {
        didThrow = true
    }

    #expect(didThrow)
    #expect(String(data: try Data(contentsOf: destination), encoding: .utf8) == "previous")
}

@Test func atomicReplacementCanRollbackToPreviousContents() throws {
    let directory = try makeAtomicReplacementSandbox()
    defer { try? FileManager.default.removeItem(at: directory) }

    let source = directory.appendingPathComponent("new.txt")
    let destination = directory.appendingPathComponent("document.txt")
    try Data("new".utf8).write(to: source)
    try Data("old".utf8).write(to: destination)

    let replacement = try AtomicFileReplacement(sourceURL: source, destinationURL: destination)
    try replacement.install()
    #expect(String(data: try Data(contentsOf: destination), encoding: .utf8) == "new")

    try replacement.rollback()
    #expect(String(data: try Data(contentsOf: destination), encoding: .utf8) == "old")
}

@Test func atomicReplacementFinalizesWithoutLeavingBackupFiles() throws {
    let directory = try makeAtomicReplacementSandbox()
    defer { try? FileManager.default.removeItem(at: directory) }

    let source = directory.appendingPathComponent("new.txt")
    let destination = directory.appendingPathComponent("document.txt")
    try Data("new".utf8).write(to: source)
    try Data("old".utf8).write(to: destination)

    let replacement = try AtomicFileReplacement(sourceURL: source, destinationURL: destination)
    try replacement.install()
    replacement.finalize()

    #expect(String(data: try Data(contentsOf: destination), encoding: .utf8) == "new")
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .filter { $0.contains(".backup-") || $0.contains(".staged-") }
    #expect(leftovers.isEmpty)
}
