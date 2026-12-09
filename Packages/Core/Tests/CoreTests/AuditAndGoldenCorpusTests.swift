import Foundation
import XCTest
@testable import Core

private struct FaultInjectingFileSystem: FileSystemOperations {
    let errorToThrow: Error

    func createDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func moveItem(at srcURL: URL, to dstURL: URL) throws {
        throw errorToThrow
    }
}

final class AuditAndGoldenCorpusTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dewey-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - P0 Fault Injection: Disk Full, Permission Denied, File Modified Mid-Process

    func testDiskFullFaultLeavesSourceUntouchedAndCleansIntent() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let sourceURL = workspaceDir.appendingPathComponent("Report.pdf")
        let payload = Data("important-pdf".utf8)
        try payload.write(to: sourceURL)

        let dbURL = tempRoot.appendingPathComponent("undo.sqlite")
        let store = try UndoLogStore(databaseURL: dbURL)
        let service = FileOperationService(
            undoLogStore: store,
            fileSystem: FaultInjectingFileSystem(errorToThrow: POSIXError(.ENOSPC))
        )

        let op = SuggestedOperation(
            sourceURL: sourceURL,
            destinationURL: workspaceDir.appendingPathComponent("Organized/pdf/report.pdf"),
            oldName: "Report.pdf",
            newName: "report.pdf",
            destinationFolderName: "Organized/pdf"
        )

        do {
            _ = try await service.apply(operations: [op], dryRun: false)
            XCTFail("Expected ENOSPC error")
        } catch let error as POSIXError {
            XCTAssertEqual(error.code, .ENOSPC)
        }

        XCTAssertEqual(try Data(contentsOf: sourceURL), payload)
        let records = try await store.allRecords()
        XCTAssertTrue(records.isEmpty)
    }

    func testPermissionDeniedFaultLeavesSourceUntouchedAndCleansIntent() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let sourceURL = workspaceDir.appendingPathComponent("Contract.pdf")
        let payload = Data("contract-bytes".utf8)
        try payload.write(to: sourceURL)

        let dbURL = tempRoot.appendingPathComponent("undo.sqlite")
        let store = try UndoLogStore(databaseURL: dbURL)
        let service = FileOperationService(
            undoLogStore: store,
            fileSystem: FaultInjectingFileSystem(errorToThrow: POSIXError(.EACCES))
        )

        let op = SuggestedOperation(
            sourceURL: sourceURL,
            destinationURL: workspaceDir.appendingPathComponent("Organized/pdf/contract.pdf"),
            oldName: "Contract.pdf",
            newName: "contract.pdf",
            destinationFolderName: "Organized/pdf"
        )

        do {
            _ = try await service.apply(operations: [op], dryRun: false)
            XCTFail("Expected EACCES error")
        } catch let error as POSIXError {
            XCTAssertEqual(error.code, .EACCES)
        }

        XCTAssertEqual(try Data(contentsOf: sourceURL), payload)
        let records = try await store.allRecords()
        XCTAssertTrue(records.isEmpty)
    }

    func testFileModifiedMidProcessIsSkippedByStabilityCheckAndPreservedOnMove() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let sourceURL = workspaceDir.appendingPathComponent("Writing.txt")
        try Data("part1".utf8).write(to: sourceURL)

        // With stability check enabled (5s), freshly modified file is skipped.
        let stableScanner = DirectoryScanner(minimumFileAge: 5.0)
        XCTAssertTrue(try stableScanner.scan(rootURL: workspaceDir).isEmpty)

        // If modified between planning and apply, FileOperationService still moves latest bytes losslessly.
        let plannedOp = SuggestedOperation(
            sourceURL: sourceURL,
            destinationURL: workspaceDir.appendingPathComponent("Organized/txt/writing.txt"),
            oldName: "Writing.txt",
            newName: "writing.txt",
            destinationFolderName: "Organized/txt"
        )
        let updatedPayload = Data("part1-and-part2".utf8)
        try updatedPayload.write(to: sourceURL)

        let service = FileOperationService(undoLogStore: try UndoLogStore(databaseURL: tempRoot.appendingPathComponent("undo.sqlite")))
        let result = try await service.apply(operations: [plannedOp], dryRun: false)
        XCTAssertEqual(result.appliedCount, 1)
        XCTAssertEqual(try Data(contentsOf: plannedOp.destinationURL), updatedPayload)
    }

    // MARK: - Unicode & Very Long Filenames

    func testUnicodeEmojiRTLCombiningAndVeryLongFilenamesMoveAndUndoByteForByte() async throws {
        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let longPrefix = String(repeating: "very_long_segment_", count: 10)
        let unicodeName = "\(longPrefix)📄_فاتورة_Café\u{0301}.txt"
        let sourceURL = workspaceDir.appendingPathComponent(unicodeName)
        let payload = Data("unicode-payload-123".utf8)
        try payload.write(to: sourceURL)

        let scanned = try DirectoryScanner().scan(rootURL: workspaceDir)
        XCTAssertEqual(scanned.count, 1)

        let engine = ConsensusNamingEngine()
        let op = try await engine.suggest(for: scanned[0], rootURL: workspaceDir)
        let stemCount = op.destinationURL.deletingPathExtension().lastPathComponent.count
        XCTAssertLessThanOrEqual(stemCount, 100)

        let service = FileOperationService(undoLogStore: try UndoLogStore(databaseURL: tempRoot.appendingPathComponent("undo.sqlite")))
        let applyResult = try await service.apply(operations: [op], dryRun: false)
        XCTAssertEqual(applyResult.appliedCount, 1)
        XCTAssertEqual(try Data(contentsOf: op.destinationURL), payload)

        let undoResult = try await service.undoLastBatch()
        XCTAssertEqual(undoResult.undoneCount, 1)
        XCTAssertEqual(try Data(contentsOf: sourceURL), payload)
    }

    // MARK: - Golden Corpus (30 Synthetic Documents, including 10 Indian Documents)

    func testGoldenCorpusThirtyDocumentsPerKindAccuracy() async throws {
        struct CorpusCase {
            let fileName: String
            let text: String
            let expectedKind: DocumentKind
            let isIndian: Bool
        }

        let corpus: [CorpusCase] = [
            // 10 Indian documents
            CorpusCase(fileName: "inv01.txt", text: "TAX INVOICE\nGSTIN: 27AABCU9603R1ZM\nCGST 9% SGST 9%\nTotal Rs. 12,450.00\nDate: 14/11/2026", expectedKind: .gstInvoice, isIndian: true),
            CorpusCase(fileName: "upi01.txt", text: "Google Pay\nPaid to Swiggy\nUPI Transaction ID: 432198765432\n₹450.00\n12-Nov-2026", expectedKind: .upiScreenshot, isIndian: true),
            CorpusCase(fileName: "bill01.txt", text: "BESCOM Electricity Bill\nConsumer No 998877\nDue Date: 25/11/2026\nAmount Payable: Rs. 2,340.00", expectedKind: .bill, isIndian: true),
            CorpusCase(fileName: "form16.txt", text: "FORM NO. 16\nCertificate under section 203 of the Income-tax Act, 1961\nTDS Certificate\nAssessment Year 2026-27", expectedKind: .form16, isIndian: true),
            CorpusCase(fileName: "irctc.txt", text: "IRCTC e-Ticket\nPNR: 4512893412\nTrain Ticket New Delhi to Mumbai\n18/12/2026", expectedKind: .ticket, isIndian: true),
            CorpusCase(fileName: "26as.txt", text: "TRACES Form 26AS Annual Tax Statement\nAssessment Year 2026-27", expectedKind: .form26AS, isIndian: true),
            CorpusCase(fileName: "itrv.txt", text: "ITR-V Indian Income Tax Return Verification Form\nAY 2026-27", expectedKind: .itrv, isIndian: true),
            CorpusCase(fileName: "bank_in.txt", text: "HDFC Bank Statement\nAccount Statement\nOpening Balance Rs. 1,25,000.00\nClosing Balance Rs. 1,40,000.00", expectedKind: .bankStatement, isIndian: true),
            CorpusCase(fileName: "payslip_in.txt", text: "Monthly Payslip\nNet Pay: Rs. 85,000.00\nBasic Salary & HRA", expectedKind: .payslip, isIndian: true),
            CorpusCase(fileName: "rent_in.txt", text: "Rent Agreement\nLeave and License Agreement for Residential Flat in Bengaluru", expectedKind: .rentAgreement, isIndian: true),

            // 20 General documents
            CorpusCase(fileName: "gst02.txt", text: "Tax Invoice\nHSN Code 998314\nIGST 18%\nTotal: INR 50,000", expectedKind: .gstInvoice, isIndian: false),
            CorpusCase(fileName: "upi02.txt", text: "PhonePe\nPaid to Zomato\nUTR 987654321098\nRs. 320", expectedKind: .upiScreenshot, isIndian: false),
            CorpusCase(fileName: "bill02.txt", text: "Airtel Broadband Bill\nDue Date: 05/12/2026\nTotal Rs. 999", expectedKind: .bill, isIndian: false),
            CorpusCase(fileName: "inv02.txt", text: "Commercial Invoice #44\nBilled to Acme Corp\nAmount Due: $1,200.00", expectedKind: .invoice, isIndian: false),
            CorpusCase(fileName: "rcpt01.txt", text: "Payment Receipt\nPayment Received with thanks\nAmount: $45.00", expectedKind: .receipt, isIndian: false),
            CorpusCase(fileName: "rcpt02.txt", text: "Store Receipt\nCoffee & Pastry\nTotal $12.50", expectedKind: .receipt, isIndian: false),
            CorpusCase(fileName: "flight.txt", text: "IndiGo Boarding Pass\nFlight 6E-204\nSeat 14A", expectedKind: .ticket, isIndian: false),
            CorpusCase(fileName: "hotel.txt", text: "Hotel Booking Confirmation\nCheck-in: 20/12/2026\nReservation Confirmed", expectedKind: .booking, isIndian: false),
            CorpusCase(fileName: "contract01.txt", text: "Consulting Services Agreement\nThis Agreement is entered into between Client and Vendor", expectedKind: .contract, isIndian: false),
            CorpusCase(fileName: "medical01.txt", text: "Diagnostic Lab Medical Report\nHemoglobin: 14.2 g/dL\nPatient Diagnosis Summary", expectedKind: .medicalReport, isIndian: false),
            CorpusCase(fileName: "cert01.txt", text: "Certificate of Completion\nThis certifies that the participant completed the course", expectedKind: .certificate, isIndian: false),
            CorpusCase(fileName: "resume01.txt", text: "Curriculum Vitae\nWork Experience: Senior Software Engineer", expectedKind: .resume, isIndian: false),
            CorpusCase(fileName: "lecture01.txt", text: "CS101 Lecture Notes\nCourse Syllabus and Weekly Topics", expectedKind: .lectureNotes, isIndian: false),
            CorpusCase(fileName: "study01.txt", text: "Algorithms Assignment 3\nSubmit homework before Friday", expectedKind: .studyMaterial, isIndian: false),
            CorpusCase(fileName: "paper01.txt", text: "Abstract\nWe study on-device classification.\nReferences\n[1] Smith 2025", expectedKind: .article, isIndian: false),
            CorpusCase(fileName: "tax01.txt", text: "Income Tax Challan 280\nAssessment Year 2026-27", expectedKind: .taxDocument, isIndian: false),
            CorpusCase(fileName: "app.dmg", text: "", expectedKind: .installer, isIndian: false),
            CorpusCase(fileName: "backup.zip", text: "", expectedKind: .archive, isIndian: false),
            CorpusCase(fileName: "voice.m4a", text: "", expectedKind: .recording, isIndian: false),
            CorpusCase(fileName: "notes.txt", text: "Random thoughts about weekend plans", expectedKind: .other, isIndian: false)
        ]

        XCTAssertEqual(corpus.count, 30)
        XCTAssertEqual(corpus.filter(\.isIndian).count, 10)

        let rules = RulesEngine()
        let detector = SensitiveDetector()
        let options = NamingStyleOptions()

        var perKindTotal: [DocumentKind: Int] = [:]
        var perKindCorrect: [DocumentKind: Int] = [:]
        var totalCorrect = 0

        for item in corpus {
            let url = tempRoot.appendingPathComponent(item.fileName)
            let file = ScannedFile(
                url: url,
                relativePath: item.fileName,
                fileName: item.fileName,
                fileExtension: url.pathExtension
            )
            let content = ExtractedContent(
                contentHash: "hash-\(item.fileName)",
                text: item.text,
                language: "en"
            )
            let sensitive = detector.detect(in: item.text)
            let result = await rules.suggest(for: file, content: content, sensitive: sensitive, options: options)

            perKindTotal[item.expectedKind, default: 0] += 1
            if result?.kind == item.expectedKind {
                perKindCorrect[item.expectedKind, default: 0] += 1
                totalCorrect += 1
            }
        }

        for kind in perKindTotal.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let total = perKindTotal[kind] ?? 0
            let correct = perKindCorrect[kind] ?? 0
            print("GoldenCorpus [\(kind.rawValue)]: \(correct)/\(total)")
        }

        let accuracy = Double(totalCorrect) / Double(corpus.count)
        XCTAssertGreaterThanOrEqual(accuracy, 0.90, "Expected >=90% golden corpus accuracy, got \(accuracy)")
    }

    // MARK: - Sensitive Number Isolation (DB, Logs, Search Index, Names)

    func testSensitiveNumbersNeverAppearInNamesUndoDBSearchIndexOrLogs() async throws {
        let aadhaar = "999941234567" // Valid Verhoeff 12-digit number? Let's test PAN + Luhn + 12-digit
        let pan = "ABCDE1234F"
        let card = "4532015112830366" // Valid Luhn

        let workspaceDir = tempRoot.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let sourceURL = workspaceDir.appendingPathComponent("doc_\(pan).txt")
        let body = "Identity Document\nAadhaar: \(aadhaar)\nPAN: \(pan)\nCard: \(card)"
        try Data(body.utf8).write(to: sourceURL)

        let scanned = try DirectoryScanner().scan(rootURL: workspaceDir)
        let engine = ConsensusNamingEngine()
        let detailed = try await engine.suggestDetailed(for: scanned[0])

        XCTAssertTrue(detailed.isSensitive)
        XCTAssertFalse(detailed.suggestedFileName.contains(aadhaar))
        XCTAssertFalse(detailed.suggestedFileName.contains(pan))
        XCTAssertFalse(detailed.suggestedFileName.contains(card))
        XCTAssertFalse(detailed.reason.contains(aadhaar))
        XCTAssertFalse(detailed.reason.contains(pan))
        XCTAssertFalse(detailed.reason.contains(card))

        // 1. RedactedLogger redacts 4+ digit sequences
        let redactedLog = RedactedLogger.redact("Processing \(aadhaar) and \(card)")
        XCTAssertFalse(redactedLog.contains(aadhaar))
        XCTAssertFalse(redactedLog.contains(card))

        // 2. SearchIndex refuses sensitive documents
        let searchDB = tempRoot.appendingPathComponent("search.sqlite")
        let searchIndex = try SearchIndex(databaseURL: searchDB)
        try await searchIndex.index(document: SearchDocument(
            id: sourceURL.path,
            path: sourceURL.path,
            fileName: detailed.suggestedFileName,
            kind: detailed.kind.rawValue,
            category: "Private",
            snippet: body,
            isSensitive: detailed.isSensitive
        ))
        let searchHits = try await searchIndex.search(query: "Identity")
        XCTAssertTrue(searchHits.isEmpty)
        let rawSearchDB = try Data(contentsOf: searchDB)
        XCTAssertNil(String(data: rawSearchDB, encoding: .utf8)?.range(of: aadhaar))

        // 3. UndoLogStore stores only paths/names (never file contents or card/aadhaar numbers)
        let undoDB = tempRoot.appendingPathComponent("undo.sqlite")
        let undoStore = try UndoLogStore(databaseURL: undoDB)
        let service = FileOperationService(undoLogStore: undoStore)
        let op = SuggestedOperation(
            sourceURL: sourceURL,
            destinationURL: workspaceDir.appendingPathComponent("Private/\(detailed.suggestedFileName)"),
            oldName: scanned[0].fileName,
            newName: detailed.suggestedFileName,
            destinationFolderName: "Private"
        )
        _ = try await service.apply(operations: [op], dryRun: false)
        let records = try await undoStore.allRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertFalse(records[0].destinationPath.contains(aadhaar))
        XCTAssertFalse(records[0].destinationPath.contains(card))
    }
}
