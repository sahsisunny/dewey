import Foundation
import XCTest
@testable import Core

final class CoreTests: XCTestCase {
    private var tempRoot: URL!
    private var lockedFileURLs: [URL] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dewey-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        lockedFileURLs = []
    }

    override func tearDownWithError() throws {
        for url in lockedFileURLs {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
        }
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testDryRunProducesExactPlanThatApplyExecutesWithCollisions() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        let existingOrganizedDir = workspaceDir.appendingPathComponent("Organized/txt", isDirectory: true)
        try FileManager.default.createDirectory(at: existingOrganizedDir, withIntermediateDirectories: true)

        // Pre-existing file at destination to trigger " (2)" and " (3)"
        let existingDest = existingOrganizedDir.appendingPathComponent("report.txt")
        try Data("existing".utf8).write(to: existingDest)

        let fileA = workspaceDir.appendingPathComponent("Report.txt")
        let fileB = workspaceDir.appendingPathComponent("Report!.txt")
        try Data("alpha".utf8).write(to: fileA)
        try Data("beta".utf8).write(to: fileB)

        let dbURL = tempRoot.appendingPathComponent("undo.sqlite")
        let service = FileOperationService(undoLogStore: try UndoLogStore(databaseURL: dbURL))

        let scanned = try DirectoryScanner().scan(rootURL: workspaceDir)
            .filter { !$0.relativePath.hasPrefix("Organized/") }
        let suggester = StubNameSuggester()
        var rawOps: [SuggestedOperation] = []
        for file in scanned {
            rawOps.append(try await suggester.suggest(for: file, rootURL: workspaceDir))
        }

        let dryRunResult = try await service.apply(operations: rawOps, dryRun: true)
        XCTAssertTrue(dryRunResult.isDryRun)
        XCTAssertEqual(dryRunResult.appliedCount, 0)
        XCTAssertEqual(dryRunResult.plannedOperations.map(\.newName), ["report (2).txt", "report (3).txt"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileB.path))
        let canUndoAfterDryRun = try await service.canUndo()
        XCTAssertFalse(canUndoAfterDryRun)

        let applyResult = try await service.apply(operations: rawOps, dryRun: false)
        XCTAssertFalse(applyResult.isDryRun)
        XCTAssertEqual(applyResult.appliedCount, 2)
        XCTAssertEqual(
            applyResult.plannedOperations.map(\.destinationURL),
            dryRunResult.plannedOperations.map(\.destinationURL)
        )
        XCTAssertEqual(
            applyResult.plannedOperations.map(\.newName),
            dryRunResult.plannedOperations.map(\.newName)
        )
        XCTAssertEqual(try Data(contentsOf: existingDest), Data("existing".utf8))
    }

    func testApplyPreservesBytesAndUndoRestoresByteForByte() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let payload = Data((0..<256).map { UInt8($0) })
        let sourceURL = workspaceDir.appendingPathComponent("Binary Scan_01.pdf")
        try payload.write(to: sourceURL)

        let dbURL = tempRoot.appendingPathComponent("db/undo.sqlite")
        let service1 = FileOperationService(undoLogStore: try UndoLogStore(databaseURL: dbURL))

        let scanned = try DirectoryScanner().scan(rootURL: workspaceDir)
        let suggestion = try await StubNameSuggester().suggest(for: scanned[0], rootURL: workspaceDir)

        let applyResult = try await service1.apply(operations: [suggestion], dryRun: false)
        XCTAssertEqual(applyResult.appliedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertEqual(try Data(contentsOf: suggestion.destinationURL), payload)

        // Simulate app relaunch with new store & service instances.
        let service2 = FileOperationService(undoLogStore: try UndoLogStore(databaseURL: dbURL))
        let undoResult = try await service2.undoLastBatch()
        XCTAssertEqual(undoResult.undoneCount, 1)
        XCTAssertTrue(undoResult.conflicts.isEmpty)
        XCTAssertEqual(try Data(contentsOf: sourceURL), payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: suggestion.destinationURL.path))
    }

    func testCrashBetweenIntentAndCompletionReconcilesOnLaunch() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let sourceURL = workspaceDir.appendingPathComponent("Statement.pdf")
        let payload = Data("statement-data".utf8)
        try payload.write(to: sourceURL)

        let dbURL = tempRoot.appendingPathComponent("undo.sqlite")
        let store1 = try UndoLogStore(databaseURL: dbURL)
        let service1 = FileOperationService(undoLogStore: store1)

        let scanned = try DirectoryScanner().scan(rootURL: workspaceDir)
        let suggestion = try await StubNameSuggester().suggest(for: scanned[0], rootURL: workspaceDir)

        struct SimulatedCrash: Error {}
        do {
            _ = try await service1.apply(operations: [suggestion], dryRun: false) { _ in
                throw SimulatedCrash()
            }
            XCTFail("Expected simulated crash")
        } catch is SimulatedCrash {
            // Expected
        }

        // File moved on disk, but status is still 'intent' in SQLite.
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: suggestion.destinationURL.path))
        let unfinished = try await store1.unfinishedIntents()
        XCTAssertEqual(unfinished.count, 1)
        let canUndoBeforeReconcile = try await service1.canUndo()
        XCTAssertFalse(canUndoBeforeReconcile)

        // Relaunch: reconcile unfinished intents.
        let store2 = try UndoLogStore(databaseURL: dbURL)
        let service2 = FileOperationService(undoLogStore: store2)
        let report = try await service2.reconcileUnfinishedIntents()
        XCTAssertEqual(report.completedRecoveredCount, 1)
        XCTAssertEqual(report.unstartedCleanedCount, 0)

        let canUndoAfterReconcile = try await service2.canUndo()
        XCTAssertTrue(canUndoAfterReconcile)

        let undoResult = try await service2.undoLastBatch()
        XCTAssertEqual(undoResult.undoneCount, 1)
        XCTAssertEqual(try Data(contentsOf: sourceURL), payload)
    }

    func testReconcileCleansUpUnstartedIntent() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let sourceURL = workspaceDir.appendingPathComponent("Unmoved.txt")
        try Data("ok".utf8).write(to: sourceURL)
        let destURL = workspaceDir.appendingPathComponent("Organized/txt/unmoved.txt")

        let dbURL = tempRoot.appendingPathComponent("undo.sqlite")
        let store = try UndoLogStore(databaseURL: dbURL)
        try await store.recordIntent(
            id: UUID(),
            batchID: UUID(),
            sequence: 0,
            sourcePath: sourceURL.path,
            destinationPath: destURL.path,
            originalName: "Unmoved.txt"
        )

        let service = FileOperationService(undoLogStore: store)
        let report = try await service.reconcileUnfinishedIntents()
        XCTAssertEqual(report.completedRecoveredCount, 0)
        XCTAssertEqual(report.unstartedCleanedCount, 1)
        let remaining = try await store.allRecords()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testUndoConflictResolutionNumberedNameAndSkip() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let sourceURL = workspaceDir.appendingPathComponent("Note.txt")
        try Data("original".utf8).write(to: sourceURL)

        let dbURL = tempRoot.appendingPathComponent("undo.sqlite")
        let service = FileOperationService(undoLogStore: try UndoLogStore(databaseURL: dbURL))
        let scanned = try DirectoryScanner().scan(rootURL: workspaceDir)
        let suggestion = try await StubNameSuggester().suggest(for: scanned[0], rootURL: workspaceDir)

        _ = try await service.apply(operations: [suggestion], dryRun: false)

        // Occupy original path
        try Data("new-occupant".utf8).write(to: sourceURL)

        let firstUndo = try await service.undoLastBatch()
        XCTAssertEqual(firstUndo.undoneCount, 0)
        XCTAssertEqual(firstUndo.conflicts.count, 1)
        XCTAssertEqual(firstUndo.conflicts[0].reason, .destinationOccupied)

        let conflictID = firstUndo.conflicts[0].id
        let resolvedUndo = try await service.undoLastBatch(resolutions: [conflictID: .restoreWithNumberedName])
        XCTAssertEqual(resolvedUndo.undoneCount, 1)
        XCTAssertTrue(resolvedUndo.conflicts.isEmpty)

        let numberedURL = workspaceDir.appendingPathComponent("Note (2).txt")
        XCTAssertEqual(try Data(contentsOf: sourceURL), Data("new-occupant".utf8))
        XCTAssertEqual(try Data(contentsOf: numberedURL), Data("original".utf8))
    }

    func testScannerSkipsAllF1ExcludedItems() throws {
        let validFile = tempRoot.appendingPathComponent("Valid Invoice.pdf")
        try Data("ok".utf8).write(to: validFile)

        // Code projects: .git, package.json, Package.swift, *.xcodeproj, Cargo.toml, go.mod
        for (folder, marker) in [
            ("GitRepo", ".git/HEAD"),
            ("NodeRepo", "package.json"),
            ("SwiftRepo", "Package.swift"),
            ("XcodeRepo", "App.xcodeproj/project.pbxproj"),
            ("RustRepo", "Cargo.toml"),
            ("GoRepo", "go.mod")
        ] {
            let dir = tempRoot.appendingPathComponent(folder, isDirectory: true)
            let markerURL = dir.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: markerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("m".utf8).write(to: markerURL)
            try Data("code".utf8).write(to: dir.appendingPathComponent("source.txt"))
        }

        // App bundle
        let appContents = tempRoot.appendingPathComponent("Tool.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: appContents, withIntermediateDirectories: true)
        try Data("<plist/>".utf8).write(to: appContents.appendingPathComponent("Info.plist"))

        // Symlink
        let symlinkURL = tempRoot.appendingPathComponent("link.pdf")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: validFile)

        // Hidden file & iCloud placeholder
        try Data("hidden".utf8).write(to: tempRoot.appendingPathComponent(".secret.txt"))
        try Data().write(to: tempRoot.appendingPathComponent(".Cloud.pdf.icloud"))

        // Partial downloads
        for ext in ["crdownload", "download", "part", "tmp"] {
            try Data("partial".utf8).write(to: tempRoot.appendingPathComponent("file.\(ext)"))
        }

        // Locked / immutable file
        let lockedURL = tempRoot.appendingPathComponent("Locked.txt")
        try Data("locked".utf8).write(to: lockedURL)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: lockedURL.path)
        lockedFileURLs.append(lockedURL)

        let scanned = try DirectoryScanner().scan(rootURL: tempRoot)
        XCTAssertEqual(scanned.map(\.fileName), ["Valid Invoice.pdf"])

        // Still-changing check: with minimumFileAge = 10s, the just-created file is skipped.
        let stableScanned = try DirectoryScanner(minimumFileAge: 10).scan(rootURL: tempRoot)
        XCTAssertTrue(stableScanned.isEmpty)
    }
}
