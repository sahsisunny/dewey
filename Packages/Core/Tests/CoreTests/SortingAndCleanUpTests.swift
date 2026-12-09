import Foundation
import XCTest
@testable import Core

final class SortingAndCleanUpTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dewey-m3-m4-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeDate(year: Int, month: Int, day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        return calendar.date(from: components)!
    }

    func testIndianFinancialYearMarchVsApril() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let march2026 = makeDate(year: 2026, month: 3, day: 31)
        let april2026 = makeDate(year: 2026, month: 4, day: 1)
        let jan2025 = makeDate(year: 2025, month: 1, day: 15)

        XCTAssertEqual(
            DestinationTemplateResolver.indianFinancialYear(for: march2026, calendar: calendar),
            "FY 2025-26"
        )
        XCTAssertEqual(
            DestinationTemplateResolver.indianFinancialYear(for: april2026, calendar: calendar),
            "FY 2026-27"
        )
        XCTAssertEqual(
            DestinationTemplateResolver.indianFinancialYear(for: jan2025, calendar: calendar),
            "FY 2024-25"
        )
    }

    func testDestinationTemplateResolverSupportsAllPlaceholders() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let resolver = DestinationTemplateResolver()
        let date = makeDate(year: 2026, month: 3, day: 18)
        let context = DestinationContext(
            category: .financeInvoices,
            date: date,
            sender: "Acme Corp",
            project: "Dewey App",
            calendar: calendar
        )

        let resolved = resolver.resolve(
            template: "{category}/{financial-year}/{year}/{month}/{sender}/{project}",
            context: context
        )
        XCTAssertEqual(resolved, "Finance/Invoices/FY 2025-26/2026/03/Acme Corp/Dewey App")
    }

    func testPlainWordRuleParser() {
        let parser = PlainWordRuleParser()

        let bankRule = parser.parse("Bank statements go in Finance, by year")
        XCTAssertNotNil(bankRule)
        XCTAssertEqual(bankRule?.kindFilter, .financeStatements)
        XCTAssertNil(bankRule?.senderFilter)
        XCTAssertEqual(bankRule?.destinationTemplate, "Finance/{year}")
        XCTAssertTrue(bankRule?.enabled ?? false)

        let senderRule = parser.parse("Invoices from HDFC Bank go in Finance/Invoices, by financial year, by sender")
        XCTAssertNotNil(senderRule)
        XCTAssertEqual(senderRule?.kindFilter, .financeInvoices)
        XCTAssertEqual(senderRule?.senderFilter, "HDFC Bank")
        XCTAssertEqual(senderRule?.destinationTemplate, "Finance/Invoices/{financial-year}/{sender}")
    }

    func testCorrectionLearnerRecordsAndFallsBack() async {
        let learner = CorrectionLearner()
        await learner.recordOverride(kind: .financeBills, sender: nil, destinationFolder: "Finance/Utilities")
        await learner.recordOverride(kind: .financeBills, sender: "Airtel", destinationFolder: "Finance/Telecom")

        let exact = await learner.preferredDestination(for: .financeBills, sender: "  airtel ")
        XCTAssertEqual(exact, "Finance/Telecom")

        let fallback = await learner.preferredDestination(for: .financeBills, sender: "BESCOM")
        XCTAssertEqual(fallback, "Finance/Utilities")

        let missing = await learner.preferredDestination(for: .travel, sender: "IndiGo")
        XCTAssertNil(missing)
    }

    func testFolderWatcherQuietHoursAndPartialDownloads() async {
        let quiet = QuietHours(startHour: 22, endHour: 7)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let nightDate = calendar.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 23))!
        let dayDate = calendar.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 14))!
        XCTAssertTrue(quiet.isQuiet(at: nightDate, calendar: calendar))
        XCTAssertFalse(quiet.isQuiet(at: dayDate, calendar: calendar))

        let partial = tempRoot.appendingPathComponent("movie.crdownload")
        XCTAssertTrue(FolderWatcher.isPartialOrIgnored(partial))

        let watcher = FolderWatcher(watchedURL: tempRoot, mode: .confidentOnly, quietHours: quiet) { _ in }
        await watcher.pause()
        let paused = await watcher.isPaused
        XCTAssertTrue(paused)
        await watcher.resume()
        let resumed = await watcher.isPaused
        XCTAssertFalse(resumed)
    }

    func testCleanUpServiceDetectsDuplicatesAndMovesToDuplicatesViaFileOperationService() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let olderFile = workspaceDir.appendingPathComponent("statement.pdf")
        let duplicateFile = workspaceDir.appendingPathComponent("statement-copy.pdf")
        let uniqueFile = workspaceDir.appendingPathComponent("notes.txt")

        let payload = Data("identical-statement-bytes-12345".utf8)
        try payload.write(to: olderFile)
        try payload.write(to: duplicateFile)
        try Data("different-file".utf8).write(to: uniqueFile)

        // Make `olderFile` unambiguously older so it is preserved as the original
        let olderDate = Date().addingTimeInterval(-3600)
        try FileManager.default.setAttributes([.modificationDate: olderDate], ofItemAtPath: olderFile.path)

        let cleanUp = CleanUpService()
        let duplicates = try await cleanUp.findExactDuplicates(in: workspaceDir)
        XCTAssertEqual(duplicates.count, 1)
        XCTAssertEqual(duplicates.first?.fileURL.standardizedFileURL, duplicateFile.standardizedFileURL)

        let plannedMoves = try await cleanUp.planDuplicateMoves(in: workspaceDir, rootURL: workspaceDir)
        XCTAssertEqual(plannedMoves.count, 1)
        XCTAssertEqual(plannedMoves.first?.destinationFolderName, "Duplicates")

        let dbURL = tempRoot.appendingPathComponent("undo.sqlite")
        let fileOpService = FileOperationService(undoLogStore: try UndoLogStore(databaseURL: dbURL))
        let result = try await fileOpService.apply(operations: plannedMoves, dryRun: false)

        XCTAssertEqual(result.appliedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: olderFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: uniqueFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: duplicateFile.path))

        let movedPath = workspaceDir.appendingPathComponent("Duplicates/statement-copy.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedPath.path))

        // Verify undo restores the duplicate back to its original path
        let undoResult = try await fileOpService.undoLastBatch()
        XCTAssertEqual(undoResult.undoneCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: duplicateFile.path))
    }

    func testCleanUpServiceInstallersAndOldScreenshots() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("downloads", isDirectory: true)
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)

        // Fake installed app bundle
        let slackApp = appsDir.appendingPathComponent("Slack.app", isDirectory: true)
        try FileManager.default.createDirectory(at: slackApp, withIntermediateDirectories: true)

        let slackDmg = workspaceDir.appendingPathComponent("Slack-4.38.0.dmg")
        let otherDmg = workspaceDir.appendingPathComponent("UninstalledApp.dmg")
        try Data("dmg-bytes".utf8).write(to: slackDmg)
        try Data("other-dmg".utf8).write(to: otherDmg)

        let oldShot = workspaceDir.appendingPathComponent("Screenshot 2025-01-01.png")
        let newShot = workspaceDir.appendingPathComponent("Screenshot 2026-12-01.png")
        try Data("png-old".utf8).write(to: oldShot)
        try Data("png-new".utf8).write(to: newShot)

        let referenceDate = makeDate(year: 2026, month: 12, day: 9)
        let oldDate = makeDate(year: 2026, month: 1, day: 1)
        let recentDate = makeDate(year: 2026, month: 12, day: 1)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldShot.path)
        try FileManager.default.setAttributes([.modificationDate: recentDate], ofItemAtPath: newShot.path)

        let cleanUp = CleanUpService()
        let installers = try await cleanUp.scanInstallers(in: workspaceDir, applicationsDirectoryURL: appsDir)
        XCTAssertEqual(installers.map(\.fileURL.lastPathComponent), ["Slack-4.38.0.dmg"])

        let oldShots = try await cleanUp.scanOldScreenshots(
            in: workspaceDir,
            olderThanDays: 90,
            referenceDate: referenceDate
        )
        XCTAssertEqual(oldShots.map(\.fileURL.lastPathComponent), ["Screenshot 2025-01-01.png"])
    }

    func testReceiptsBundleServiceCreatesZipWithoutModifyingOriginals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let sourceDir = tempRoot.appendingPathComponent("organized", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

        let receiptInFY = sourceDir.appendingPathComponent("acme-receipt-may.pdf")
        let invoiceInMarch = sourceDir.appendingPathComponent("cloud-invoice-mar.pdf")
        let receiptOutsideFY = sourceDir.appendingPathComponent("old-receipt-2024.pdf")
        let nonReceiptInFY = sourceDir.appendingPathComponent("holiday-photo.jpg")

        try Data("receipt-may".utf8).write(to: receiptInFY)
        try Data("invoice-mar".utf8).write(to: invoiceInMarch)
        try Data("receipt-2024".utf8).write(to: receiptOutsideFY)
        try Data("photo".utf8).write(to: nonReceiptInFY)

        try FileManager.default.setAttributes(
            [.modificationDate: makeDate(year: 2025, month: 5, day: 10)],
            ofItemAtPath: receiptInFY.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: makeDate(year: 2026, month: 3, day: 20)],
            ofItemAtPath: invoiceInMarch.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: makeDate(year: 2024, month: 11, day: 5)],
            ofItemAtPath: receiptOutsideFY.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: makeDate(year: 2025, month: 6, day: 1)],
            ofItemAtPath: nonReceiptInFY.path
        )

        let bundler = ReceiptsBundleService()
        let result = try bundler.createBundle(
            from: sourceDir,
            period: .indianFinancialYear(startYear: 2025),
            destinationDirectoryURL: destDir,
            calendar: calendar
        )

        XCTAssertEqual(result.periodLabel, "FY 2025-26")
        XCTAssertEqual(
            Set(result.includedFiles.map(\.lastPathComponent)),
            Set(["acme-receipt-may.pdf", "cloud-invoice-mar.pdf"])
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.archiveURL.path))

        // Originals must remain untouched
        XCTAssertTrue(FileManager.default.fileExists(atPath: receiptInFY.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: invoiceInMarch.path))

        // Verify zip contents via /usr/bin/unzip -l
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-l", result.archiveURL.path]
        let outPipe = Pipe()
        unzip.standardOutput = outPipe
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)

        let listing = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(listing.contains("acme-receipt-may.pdf"))
        XCTAssertTrue(listing.contains("cloud-invoice-mar.pdf"))
        XCTAssertFalse(listing.contains("old-receipt-2024.pdf"))
        XCTAssertFalse(listing.contains("holiday-photo.jpg"))
    }

    func testReceiptsBundleExcludesSensitiveDocuments() throws {
        let sourceDir = tempRoot.appendingPathComponent("ReceiptsSource", isDirectory: true)
        let outDir = tempRoot.appendingPathComponent("BundlesOut", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

        let calendar = Calendar(identifier: .gregorian)
        let novDate = calendar.date(from: DateComponents(year: 2025, month: 11, day: 15, hour: 10))!

        let normalReceipt = sourceDir.appendingPathComponent("coffee-receipt.txt")
        let sensitiveReceipt = sourceDir.appendingPathComponent("medical-receipt.txt")
        try Data("Coffee Shop Receipt Rs. 250".utf8).write(to: normalReceipt)
        try Data("Clinic Receipt\nPAN: ABCDE1234F\nDiagnosis: Blood Test".utf8).write(to: sensitiveReceipt)

        try FileManager.default.setAttributes([.modificationDate: novDate], ofItemAtPath: normalReceipt.path)
        try FileManager.default.setAttributes([.modificationDate: novDate], ofItemAtPath: sensitiveReceipt.path)

        let service = ReceiptsBundleService()
        let result = try service.createBundle(
            from: sourceDir,
            period: .indianFinancialYear(startYear: 2025),
            destinationDirectoryURL: outDir,
            calendar: calendar
        )

        XCTAssertEqual(result.includedFiles.map(\.lastPathComponent), ["coffee-receipt.txt"])
    }
}
