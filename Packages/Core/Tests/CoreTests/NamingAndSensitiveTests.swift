import Foundation
import XCTest
@testable import Core

final class NamingAndSensitiveTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dewey-m2m5-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - Aadhaar Verhoeff Checksum

    func testAadhaarVerhoeffValidation() {
        let detector = SensitiveDetector()

        // Valid Verhoeff 12-digit Aadhaar-format number (starts with 9)
        XCTAssertTrue(detector.isValidAadhaar("9999 8888 7779"))
        XCTAssertTrue(detector.isValidAadhaar("999988887779"))

        // Single-digit mutation fails Verhoeff
        XCTAssertFalse(detector.isValidAadhaar("9999 8888 7775"))
        // Leading 0 or 1 is invalid for Aadhaar
        XCTAssertFalse(detector.isValidAadhaar("1234 5678 9012"))
        XCTAssertFalse(detector.isValidAadhaar("0234 5678 9012"))
        // Wrong length
        XCTAssertFalse(detector.isValidAadhaar("99998888777"))
    }

    // MARK: - Luhn Payment Card Check

    func testLuhnPaymentCardValidation() {
        let detector = SensitiveDetector()

        XCTAssertTrue(detector.isValidPaymentCard("4111 1111 1111 1111"))
        XCTAssertTrue(detector.isValidPaymentCard("4111111111111111"))
        XCTAssertFalse(detector.isValidPaymentCard("4111 1111 1111 1112"))
        XCTAssertFalse(detector.isValidPaymentCard("123456789012")) // Too short (<13)
    }

    // MARK: - PAN, IFSC, Medical, Legal, and Redaction

    func testPANAndIFSCDetectionAndRedaction() {
        let detector = SensitiveDetector()
        let text = "Applicant PAN: ABCDE1234F, Bank IFSC: HDFC0001234, Account: 12345678901234"
        let result = detector.detect(in: text)

        XCTAssertTrue(result.isSensitive)
        XCTAssertTrue(result.kinds.contains(.pan))
        XCTAssertTrue(result.kinds.contains(.bankAccount))
        XCTAssertFalse(result.redactedSummary.contains("ABCDE1234F"))
        XCTAssertFalse(result.redactedSummary.contains("HDFC0001234"))

        let redacted = detector.redactNumbers(in: text)
        XCTAssertFalse(redacted.contains("ABCDE1234F"))
        XCTAssertFalse(redacted.contains("HDFC0001234"))
        XCTAssertFalse(redacted.contains("12345678901234"))
    }

    // MARK: - India-first Parsing (GST, UPI, Dates, Lakh/Crore)

    func testIndiaFirstGSTInvoiceAndDateAmountParsing() async throws {
        let rules = RulesEngine()
        let detector = SensitiveDetector()
        let text = """
        TAX INVOICE
        Vendor: Airtel Business
        GSTIN: 27AABCA1234C1Z5
        Date: 15/08/2025
        CGST 9% + SGST 9%
        Total Amount: ₹1,25,000.00
        """
        let fileURL = tempRoot.appendingPathComponent("scan_001.pdf")
        let file = ScannedFile(url: fileURL, relativePath: "scan_001.pdf", fileName: "scan_001.pdf", fileExtension: "pdf")
        let content = ExtractedContent(contentHash: "abc", text: text, language: "en")
        let sensitive = detector.detect(in: text)

        let suggestion = await rules.suggest(
            for: file,
            content: content,
            sensitive: sensitive,
            options: NamingStyleOptions()
        )

        let result = try XCTUnwrap(suggestion)
        XCTAssertEqual(result.kind, .gstInvoice)
        XCTAssertEqual(result.sender, "Airtel")
        XCTAssertEqual(result.currency, "INR")
        XCTAssertEqual(result.amount, "1,25,000.00")
        XCTAssertTrue(result.suggestedFileName.hasPrefix("2025-08-15 - "))
        XCTAssertTrue(result.suggestedFileName.hasSuffix(".pdf"))
        XCTAssertTrue(result.suggestedFileName.contains("INR 1,25,000.00"))
    }

    func testIndiaFirstUPILakhCroreAndDDMonYYYY() async throws {
        let rules = RulesEngine()
        let detector = SensitiveDetector()
        let text = """
        Google Pay UPI Payment
        Paid to HDFC Bank Credit Card
        Date: 05-Jan-2026
        Amount: ₹2.5 lakh
        UTR: 600512345678
        """
        let fileURL = tempRoot.appendingPathComponent("IMG_9999.PNG")
        let file = ScannedFile(url: fileURL, relativePath: "IMG_9999.PNG", fileName: "IMG_9999.PNG", fileExtension: "PNG")
        let content = ExtractedContent(contentHash: "def", text: text, language: "en", isScreenshot: true)
        let sensitive = detector.detect(in: text)

        let suggestion = await rules.suggest(
            for: file,
            content: content,
            sensitive: sensitive,
            options: NamingStyleOptions()
        )

        let result = try XCTUnwrap(suggestion)
        XCTAssertEqual(result.kind, .upiScreenshot)
        XCTAssertEqual(result.currency, "INR")
        XCTAssertEqual(result.amount, "2.5 Lakh")
        XCTAssertTrue(result.suggestedFileName.hasPrefix("2026-01-05 - "))
        XCTAssertTrue(result.suggestedFileName.hasSuffix(".PNG"))
        XCTAssertFalse(result.suggestedFileName.contains("600512345678"))
    }

    // MARK: - Filename Sanitization

    func testFilenameSanitizationCapAndForbiddenCharsAndUnicode() {
        let detector = SensitiveDetector()
        let longTitle = String(repeating: "A", count: 140) + "/:\\\u{0000}\u{001F} e\u{0301} 🚀 \u{202E}rtl"
        let sanitized = FilenameSanitizer.sanitizeStem(longTitle, sensitiveDetector: detector)

        XCTAssertLessThanOrEqual(sanitized.count, 100)
        XCTAssertFalse(sanitized.contains("/"))
        XCTAssertFalse(sanitized.contains(":"))
        XCTAssertFalse(sanitized.contains("\0"))
        XCTAssertFalse(sanitized.contains("\u{001F}"))

        let built = FilenameSanitizer.buildFileName(
            title: longTitle,
            date: nil,
            amount: nil,
            originalExtension: "HeIc",
            options: NamingStyleOptions(titleCase: false),
            sensitiveDetector: detector
        )
        XCTAssertTrue(built.hasSuffix(".HeIc"))
        let stemPart = (built as NSString).deletingPathExtension
        XCTAssertLessThanOrEqual(stemPart.count, 100)
    }

    // MARK: - ConsensusNamingEngine Integration & Cache

    func testConsensusNamingEngineIntegrationAndCache() async throws {
        let fileURL = tempRoot.appendingPathComponent("raw_document.txt")
        let contentText = """
        Form 16 - TDS Certificate
        Income Tax Department
        PAN: ABCDE1234F
        Date: 20-Jun-2025
        """
        try Data(contentText.utf8).write(to: fileURL)

        let cache = ExtractionCache()
        let extractor = ContentExtractor(cache: cache)
        let engine = ConsensusNamingEngine(extractor: extractor)

        let scanned = ScannedFile(
            url: fileURL,
            relativePath: "raw_document.txt",
            fileName: "raw_document.txt",
            fileExtension: "txt"
        )

        let operation = try await engine.suggest(for: scanned, rootURL: tempRoot)
        XCTAssertTrue(operation.newName.hasPrefix("2025-06-20 - "))
        XCTAssertTrue(operation.newName.hasSuffix(".txt"))
        XCTAssertFalse(operation.newName.contains("ABCDE1234F"))
        XCTAssertTrue(operation.destinationFolderName.contains("Tax Documents"))

        let detailed = try await engine.suggestDetailed(for: scanned)
        XCTAssertEqual(detailed.kind, .form16)
        XCTAssertTrue(detailed.isSensitive)

        let cacheCount = await cache.count
        XCTAssertEqual(cacheCount, 1)
    }

    func testNamingResultCacheHitsAndPersistsAcrossReloads() async throws {
        let fileURL = tempRoot.appendingPathComponent("gst_cached.txt")
        try "TAX INVOICE\nGSTIN: 27AABCU9603R1ZM\nTotal Rs. 2,500.00\nDate: 15/11/2026".write(
            to: fileURL,
            atomically: true,
            encoding: .utf8
        )

        let cacheURL = tempRoot.appendingPathComponent("naming-cache.json")
        let cache1 = NamingResultCache(cacheURL: cacheURL)
        let engine1 = ConsensusNamingEngine(namingCache: cache1)
        let scanned = ScannedFile(
            url: fileURL,
            relativePath: "gst_cached.txt",
            fileName: "gst_cached.txt",
            fileExtension: "txt"
        )

        let first = try await engine1.suggestWithEngineDetails(for: scanned)
        XCTAssertEqual(first.final.kind, .gstInvoice)
        let count1 = await cache1.count
        XCTAssertEqual(count1, 1)

        // Reload from disk with a fresh cache instance
        let cache2 = NamingResultCache(cacheURL: cacheURL)
        let fastHit = await cache2.getFast(for: fileURL)
        XCTAssertNotNil(fastHit)
        XCTAssertEqual(fastHit?.final.suggestedFileName, first.final.suggestedFileName)
    }
}
