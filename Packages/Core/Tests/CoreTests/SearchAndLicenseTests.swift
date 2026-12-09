import Foundation
import XCTest
@testable import Core

final class SearchAndLicenseTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dewey-m4m6-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testFTS5IndexingAndSearchReturnsRankedMatches() async throws {
        let dbURL = tempRoot.appendingPathComponent("search.sqlite")
        let index = try SearchIndex(databaseURL: dbURL)

        let doc1 = SearchDocument(
            id: "doc-1",
            path: "/Users/test/Documents/2026-01-15-acme-invoice.pdf",
            fileName: "2026-01-15-acme-invoice.pdf",
            kind: "pdf",
            category: "Invoices",
            sender: "Acme Corp",
            snippet: "Monthly cloud hosting invoice from Acme Corp for January",
            isSensitive: false
        )
        let doc2 = SearchDocument(
            id: "doc-2",
            path: "/Users/test/Documents/2026-02-01-vacation-itinerary.pdf",
            fileName: "2026-02-01-vacation-itinerary.pdf",
            kind: "pdf",
            category: "Travel",
            sender: "Airline",
            snippet: "Flight confirmation and hotel reservation details",
            isSensitive: false
        )

        try await index.index(document: doc1)
        try await index.index(document: doc2)

        let count = try await index.indexedDocumentCount()
        XCTAssertEqual(count, 2)

        let results = try await index.search(query: "acme invoice")
        XCTAssertFalse(results.isEmpty)
        XCTAssertEqual(results.first?.path, doc1.path)
        XCTAssertEqual(results.first?.fileName, doc1.fileName)
        XCTAssertGreaterThan(results.first?.score ?? 0, 0)
    }

    func testSensitiveDocumentsAreNeverIndexedOrReturned() async throws {
        let dbURL = tempRoot.appendingPathComponent("search-privacy.sqlite")
        let index = try SearchIndex(databaseURL: dbURL)

        let sensitiveDoc = SearchDocument(
            id: "sensitive-1",
            path: "/Users/test/Documents/tax-return-secret.pdf",
            fileName: "tax-return-secret.pdf",
            kind: "pdf",
            category: "Tax",
            sender: "IRS",
            snippet: "Confidential passport and social security tax filing",
            isSensitive: true
        )
        let publicDoc = SearchDocument(
            id: "public-1",
            path: "/Users/test/Documents/tax-guide.pdf",
            fileName: "tax-guide.pdf",
            kind: "pdf",
            category: "Reference",
            sender: "Guide",
            snippet: "General tax filing checklist for freelancers",
            isSensitive: false
        )

        try await index.index(document: sensitiveDoc)
        try await index.index(document: publicDoc)

        let countAfterInitial = try await index.indexedDocumentCount()
        XCTAssertEqual(countAfterInitial, 1)

        let secretResults = try await index.search(query: "passport confidential")
        XCTAssertTrue(secretResults.isEmpty)

        let taxResults = try await index.search(query: "tax")
        XCTAssertEqual(taxResults.map(\.path), [publicDoc.path])

        // Re-indexing a previously public document as sensitive must remove it.
        let nowSensitive = SearchDocument(
            id: publicDoc.id,
            path: publicDoc.path,
            fileName: publicDoc.fileName,
            kind: publicDoc.kind,
            category: publicDoc.category,
            sender: publicDoc.sender,
            snippet: publicDoc.snippet,
            isSensitive: true
        )
        try await index.index(document: nowSensitive)

        let countAfterRedaction = try await index.indexedDocumentCount()
        XCTAssertEqual(countAfterRedaction, 0)
        let resultsAfterRedaction = try await index.search(query: "tax")
        XCTAssertTrue(resultsAfterRedaction.isEmpty)
    }

    func testTrialCountdownActivationOfflineGraceAndDeactivation() async throws {
        let licenseURL = tempRoot.appendingPathComponent("license.json")
        let service = try LicenseService(storageURL: licenseURL)

        let startDate = Date(timeIntervalSince1970: 1_700_000_000)

        let initial = await service.state(now: startDate)
        XCTAssertEqual(initial, .trial(remaining: 25))
        let canStart = await service.canProcessFiles(now: startDate)
        XCTAssertTrue(canStart)

        let after10 = try await service.recordProcessedFiles(count: 10, now: startDate)
        XCTAssertEqual(after10, .trial(remaining: 15))

        let after25 = try await service.recordProcessedFiles(count: 15, now: startDate)
        XCTAssertEqual(after25, .trialExpired)
        let canProcessExpired = await service.canProcessFiles(now: startDate)
        XCTAssertFalse(canProcessExpired)

        // Activate license -> 14-day offline grace period
        let activated = try await service.activate(licenseKey: "DEWEY-PRO-KEY-ABCD", now: startDate)
        let expectedGraceUntil = startDate.addingTimeInterval(14 * 24 * 60 * 60)
        XCTAssertEqual(activated, .licensed(key: "DEWEY-PRO-KEY-ABCD", offlineGraceUntil: expectedGraceUntil))
        let canProcessLicensed = await service.canProcessFiles(now: startDate.addingTimeInterval(7 * 24 * 60 * 60))
        XCTAssertTrue(canProcessLicensed)

        // Beyond 14 days -> graceExpired
        let pastGraceDate = startDate.addingTimeInterval(15 * 24 * 60 * 60)
        let expiredState = await service.state(now: pastGraceDate)
        XCTAssertEqual(expiredState, .graceExpired)
        let canProcessPastGrace = await service.canProcessFiles(now: pastGraceDate)
        XCTAssertFalse(canProcessPastGrace)

        // Deactivate for move to another Mac and verify persistence across reload
        let deactivated = try await service.deactivateForMoveToAnotherMac(now: startDate)
        XCTAssertEqual(deactivated, .trialExpired)

        let reloadedService = try LicenseService(storageURL: licenseURL)
        let reloadedState = await reloadedService.state(now: startDate)
        XCTAssertEqual(reloadedState, .trialExpired)
    }

    func testRedactedLoggerRedactsFourOrMoreDigits() {
        let input = "Processed 12 files for account 123456789 and card 4242 on port 8080"
        let redacted = RedactedLogger.redact(input)
        XCTAssertEqual(redacted, "Processed 12 files for account [REDACTED] and card [REDACTED] on port [REDACTED]")

        let logger = RedactedLogger(subsystem: "com.dewey.tests", category: "privacy")
        logger.info(input)
    }

    func testSettingsStoreSaveLoadExportAndReset() async throws {
        let settingsURL = tempRoot.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: settingsURL)

        let defaults = try await store.load()
        XCTAssertEqual(defaults, DeweySettings())

        let updated = try await store.update { settings in
            settings.autoSortModeRaw = "automatic"
            settings.quietHoursEnabled = true
            settings.quietHoursStartHour = 21
            settings.quietHoursEndHour = 8
            settings.preferredLanguage = "en"
            settings.includeAmountInNames = false
            settings.dateAtStart = false
            settings.notificationsEnabled = false
            settings.iconStyle = "monochrome"
            settings.useExistingFolders = false
            settings.analyticsOptIn = true
        }
        XCTAssertEqual(updated.autoSortModeRaw, "automatic")
        XCTAssertTrue(updated.quietHoursEnabled)
        XCTAssertTrue(updated.analyticsOptIn)

        let exportedData = try await store.exportData()
        let decodedExport = try JSONDecoder().decode(DeweySettings.self, from: exportedData)
        XCTAssertEqual(decodedExport, updated)

        try await store.resetAllData()
        let afterReset = try await store.load()
        XCTAssertEqual(afterReset, DeweySettings())
    }
}
