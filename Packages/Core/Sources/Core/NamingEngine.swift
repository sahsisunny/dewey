import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Semantic document categories with India-first support.
public enum DocumentKind: String, Codable, Hashable, CaseIterable, Sendable {
    case bill
    case invoice
    case gstInvoice
    case receipt
    case upiScreenshot
    case bankStatement
    case taxDocument
    case form16
    case form26AS
    case itrv
    case payslip
    case ticket
    case booking
    case contract
    case idDocument
    case medicalReport
    case certificate
    case resume
    case lectureNotes
    case studyMaterial
    case article
    case screenshot
    case photo
    case recording
    case installer
    case archive
    case rentAgreement
    case other

    public var folderName: String {
        switch self {
        case .bill: return "Bills"
        case .invoice: return "Invoices"
        case .gstInvoice: return "GST Invoices"
        case .receipt: return "Receipts"
        case .upiScreenshot: return "UPI"
        case .bankStatement: return "Bank Statements"
        case .taxDocument, .form16, .form26AS, .itrv: return "Tax Documents"
        case .payslip: return "Payslips"
        case .ticket, .booking: return "Travel"
        case .contract, .rentAgreement: return "Contracts"
        case .idDocument: return "Identity"
        case .medicalReport: return "Medical"
        case .certificate: return "Certificates"
        case .resume: return "Resumes"
        case .lectureNotes, .studyMaterial: return "Study"
        case .article: return "Articles"
        case .screenshot: return "Screenshots"
        case .photo: return "Photos"
        case .recording: return "Recordings"
        case .installer: return "Installers"
        case .archive: return "Archives"
        case .other: return "Other"
        }
    }

    public var displayTitle: String {
        switch self {
        case .bill: return "Utility Bill"
        case .invoice: return "Invoice"
        case .gstInvoice: return "GST Tax Invoice"
        case .receipt: return "Receipt"
        case .upiScreenshot: return "UPI Payment"
        case .bankStatement: return "Bank Statement"
        case .taxDocument: return "Tax Document"
        case .form16: return "Form 16"
        case .form26AS: return "Form 26AS"
        case .itrv: return "ITR-V"
        case .payslip: return "Payslip"
        case .ticket: return "Ticket"
        case .booking: return "Booking"
        case .contract: return "Contract"
        case .idDocument: return "Identity Document"
        case .medicalReport: return "Medical Report"
        case .certificate: return "Certificate"
        case .resume: return "Resume"
        case .lectureNotes: return "Lecture Notes"
        case .studyMaterial: return "Study Material"
        case .article: return "Article"
        case .screenshot: return "Screenshot"
        case .photo: return "Photo"
        case .recording: return "Recording"
        case .installer: return "Installer"
        case .archive: return "Archive"
        case .rentAgreement: return "Rent Agreement"
        case .other: return "Document"
        }
    }
}

/// User-configurable formatting options for generated filenames.
public struct NamingStyleOptions: Codable, Hashable, Sendable {
    public var dateAtStart: Bool
    public var includeAmount: Bool
    public var titleCase: Bool
    public var separator: String
    public var renameAll: Bool

    public init(
        dateAtStart: Bool = true,
        includeAmount: Bool = true,
        titleCase: Bool = true,
        separator: String = " - ",
        renameAll: Bool = false
    ) {
        self.dateAtStart = dateAtStart
        self.includeAmount = includeAmount
        self.titleCase = titleCase
        self.separator = separator
        self.renameAll = renameAll
    }
}

/// Structured naming suggestion produced by an engine or consensus pipeline.
public struct NameSuggestionResult: Codable, Equatable, Hashable, Sendable {
    public let kind: DocumentKind
    public let title: String
    public let sender: String?
    public let amount: String?
    public let currency: String?
    public let documentDate: Date?
    public let language: String
    public let confidence: Double
    public let reason: String
    public let isSensitive: Bool
    public let suggestedFileName: String
    public let engineName: String

    public init(
        kind: DocumentKind,
        title: String,
        sender: String? = nil,
        amount: String? = nil,
        currency: String? = nil,
        documentDate: Date? = nil,
        language: String = "en",
        confidence: Double,
        reason: String,
        isSensitive: Bool,
        suggestedFileName: String,
        engineName: String
    ) {
        self.kind = kind
        self.title = title
        self.sender = sender
        self.amount = amount
        self.currency = currency
        self.documentDate = documentDate
        self.language = language
        self.confidence = confidence
        self.reason = reason
        self.isSensitive = isSensitive
        self.suggestedFileName = suggestedFileName
        self.engineName = engineName
    }
}

/// Common interface for individual naming engines.
public protocol NamingSubEngine: Sendable {
    var name: String { get }
    func suggest(
        for file: ScannedFile,
        content: ExtractedContent,
        sensitive: SensitiveDetectionResult,
        options: NamingStyleOptions
    ) async -> NameSuggestionResult?
}

// MARK: - RulesEngine (Deterministic + India-first)

public struct RulesEngine: NamingSubEngine {
    public let name = "RulesEngine"
    private let sensitiveDetector = SensitiveDetector()

    public init() {}

    public func suggest(
        for file: ScannedFile,
        content: ExtractedContent,
        sensitive: SensitiveDetectionResult,
        options: NamingStyleOptions
    ) async -> NameSuggestionResult? {
        let combined = "\(file.fileName)\n\(content.text)"
        let lower = combined.lowercased()
        let ext = file.fileExtension.lowercased()

        let (kind, kindConfidence, reason) = classify(
            ext: ext,
            text: combined,
            lower: lower,
            content: content,
            sensitive: sensitive
        )

        let sender = extractSender(from: lower)
        let parsedAmount = parseAmount(from: combined)
        let documentDate = parseDate(from: combined) ?? content.exifDate

        let baseTitle: String
        if let sender {
            baseTitle = "\(sender) \(kind.displayTitle)"
        } else if kind == .other || kind == .article {
            let stem = file.url.deletingPathExtension().lastPathComponent
            let cleanedStem = sensitiveDetector.redactNumbers(in: stem)
                .replacingOccurrences(of: "[REDACTED]", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            baseTitle = cleanedStem.isEmpty ? kind.displayTitle : cleanedStem
        } else {
            baseTitle = kind.displayTitle
        }

        let safeTitle = FilenameSanitizer.cleanSegment(baseTitle, titleCase: options.titleCase)
        let suggestedName = FilenameSanitizer.buildFileName(
            title: safeTitle.isEmpty ? kind.displayTitle : safeTitle,
            date: documentDate,
            amount: options.includeAmount ? parsedAmount?.formatted : nil,
            originalExtension: file.fileExtension,
            options: options,
            sensitiveDetector: sensitiveDetector
        )

        return NameSuggestionResult(
            kind: kind,
            title: safeTitle.isEmpty ? kind.displayTitle : safeTitle,
            sender: sender,
            amount: parsedAmount?.value,
            currency: parsedAmount?.currency,
            documentDate: documentDate,
            language: content.language,
            confidence: kindConfidence,
            reason: reason,
            isSensitive: sensitive.isSensitive,
            suggestedFileName: suggestedName,
            engineName: name
        )
    }

    // MARK: - Classification

    private func classify(
        ext: String,
        text: String,
        lower: String,
        content: ExtractedContent,
        sensitive: SensitiveDetectionResult
    ) -> (DocumentKind, Double, String) {
        if Self.archiveExtensions.contains(ext) {
            return (.archive, 0.95, "Archive file extension")
        }
        if Self.installerExtensions.contains(ext) {
            return (.installer, 0.95, "Installer package extension")
        }
        if Self.mediaExtensions.contains(ext) {
            return (.recording, 0.85, "Audio/video media extension")
        }

        // Sensitive ID / Medical priority (check Aadhaar/Passport/DL before tax forms; PAN can appear on tax forms)
        if sensitive.kinds.contains(.aadhaar) || sensitive.kinds.contains(.passport) || sensitive.kinds.contains(.drivingLicence) {
            return (.idDocument, 0.94, "Detected identity document signals")
        }
        if sensitive.kinds.contains(.medical) {
            return (.medicalReport, 0.90, "Detected medical report keywords")
        }

        // India-first tax forms
        if lower.contains("itr-v") || lower.contains("itr v") || lower.contains("indian income tax return verification") {
            return (.itrv, 0.95, "Matched ITR-V verification form")
        }
        if lower.contains("form 26as") || lower.contains("form no. 26as") || (lower.contains("26as") && lower.contains("traces")) {
            return (.form26AS, 0.95, "Matched Form 26AS tax statement")
        }
        if lower.contains("form 16") || lower.contains("form no. 16") || lower.contains("tds certificate") {
            return (.form16, 0.95, "Matched Form 16 TDS certificate")
        }
        if sensitive.kinds.contains(.pan) && !lower.contains("income tax") && !lower.contains("gstin") && !lower.contains("bank") && !lower.contains("salary") {
            return (.idDocument, 0.90, "Detected PAN card")
        }
        if lower.contains("income tax") || lower.contains("assessment year") || lower.contains("challan 280") {
            return (.taxDocument, 0.88, "Matched income tax keywords")
        }

        // UPI & GST (use word boundaries for short tokens like upi/utr/hsn)
        if Self.containsWord("upi", in: lower) || Self.containsWord("utr", in: lower) || lower.contains("gpay") || lower.contains("google pay")
            || lower.contains("phonepe") || lower.contains("paytm") || Self.containsWord("bhim", in: lower)
            || lower.contains("paid to") {
            return (.upiScreenshot, 0.92, "Matched UPI transaction indicators")
        }
        if lower.contains("gstin") || Self.containsWord("cgst", in: lower) || Self.containsWord("sgst", in: lower) || Self.containsWord("igst", in: lower)
            || lower.contains("tax invoice") || Self.containsWord("hsn", in: lower) {
            return (.gstInvoice, 0.93, "Matched GST invoice fields")
        }

        // Bank statement & Payslip (check payslip/resume before bank/tax so TDS/account lines don't override)
        if lower.contains("payslip") || lower.contains("pay slip") || lower.contains("salary slip")
            || lower.contains("net pay") || lower.contains("वेतन") {
            return (.payslip, 0.91, "Matched payslip fields")
        }
        if lower.contains("curriculum vitae") || Self.containsWord("resume", in: lower) || lower.contains("work experience") {
            return (.resume, 0.88, "Matched resume sections")
        }
        if lower.contains("bank statement") || lower.contains("account statement")
            || lower.contains("opening balance") || lower.contains("closing balance")
            || lower.contains("passbook") || lower.contains("बैंक") || sensitive.kinds.contains(.bankAccount) {
            return (.bankStatement, 0.90, "Matched bank statement signals")
        }

        // Travel & Bookings
        if lower.contains("irctc") || Self.containsWord("pnr", in: lower) || lower.contains("boarding pass")
            || lower.contains("e-ticket") || lower.contains("train ticket") || lower.contains("टिकट") {
            return (.ticket, 0.90, "Matched ticket/boarding pass signals")
        }
        if lower.contains("booking confirmation") || lower.contains("hotel reservation") || lower.contains("flight reservation") {
            return (.booking, 0.85, "Matched booking confirmation")
        }

        // Rent & Contracts
        if lower.contains("rent agreement") || lower.contains("lease agreement")
            || lower.contains("leave and license") || lower.contains("किराया") {
            return (.rentAgreement, 0.91, "Matched rent/lease agreement")
        }
        if sensitive.kinds.contains(.legal) || lower.contains("agreement") || lower.contains("contract") {
            return (.contract, 0.85, "Matched contract/legal keywords")
        }

        // Bills, Invoices, Receipts (English + Hindi)
        if lower.contains("electricity bill") || lower.contains("water bill") || lower.contains("gas bill")
            || lower.contains("broadband") || lower.contains("postpaid") || lower.contains("due date")
            || lower.contains("बिल") {
            return (.bill, 0.87, "Matched utility bill signals")
        }
        if lower.contains("invoice") {
            return (.invoice, 0.85, "Matched invoice keyword")
        }
        if lower.contains("receipt") || lower.contains("payment received") || lower.contains("रसीद") {
            return (.receipt, 0.84, "Matched receipt keyword")
        }

        // Career, Education, Certificates
        if lower.contains("curriculum vitae") || lower.contains("resume") || lower.contains("work experience") {
            return (.resume, 0.86, "Matched resume sections")
        }
        if lower.contains("certificate of") || lower.contains("certifies that") || lower.contains("marksheet") {
            return (.certificate, 0.85, "Matched certificate/marksheet text")
        }
        if lower.contains("lecture") || lower.contains("syllabus") {
            return (.lectureNotes, 0.82, "Matched lecture notes")
        }
        if lower.contains("assignment") || lower.contains("homework") || lower.contains("question paper") {
            return (.studyMaterial, 0.80, "Matched study material")
        }

        // Screenshots & Photos
        if content.isScreenshot {
            return (.screenshot, 0.90, "Detected screenshot metadata or filename")
        }
        if content.exifDate != nil || content.exifDevice != nil {
            return (.photo, 0.85, "Detected camera EXIF metadata")
        }

        if lower.contains("abstract") && lower.contains("references") {
            return (.article, 0.78, "Matched academic article structure")
        }

        return (.other, 0.55, "Fallback deterministic classification")
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        let pattern = "(?i)\\b\(escaped)\\b"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: - Sender Extraction

    private func extractSender(from lower: String) -> String? {
        for (keyword, display) in Self.knownIndianSenders {
            if lower.contains(keyword) {
                return display
            }
        }
        return nil
    }

    // MARK: - India-first Amount Parsing

    public struct ParsedAmount: Equatable, Sendable {
        public let value: String
        public let currency: String
        public let formatted: String
    }

    public func parseAmount(from text: String) -> ParsedAmount? {
        // 1. Lakh / Crore patterns: e.g. ₹2.5 lakh, Rs. 1.25 crore, INR 45 lac, ₹ 3 cr
        let lakhCrorePattern = #"(?:₹|Rs\.?|INR)\s*([0-9]+(?:\.[0-9]+)?)\s*(lakhs?|lacs?|crores?|cr)\b"#
        if let match = firstRegexMatch(lakhCrorePattern, in: text, options: [.caseInsensitive]),
           match.count >= 3 {
            let num = match[1]
            let rawUnit = match[2].lowercased()
            let unit = rawUnit.hasPrefix("cr") ? "Crore" : "Lakh"
            let val = "\(num) \(unit)"
            return ParsedAmount(value: val, currency: "INR", formatted: "INR \(val)")
        }

        // 2. Standard INR / ₹ / Rs amounts including Indian comma grouping (1,25,000.00)
        let inrPattern = #"(?:₹|Rs\.?|INR)\s*([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)"#
        if let match = firstRegexMatch(inrPattern, in: text, options: [.caseInsensitive]),
           match.count >= 2 {
            let num = match[1]
            return ParsedAmount(value: num, currency: "INR", formatted: "INR \(num)")
        }

        // 3. USD / EUR / GBP fallback
        let fxPattern = #"(\$|USD|€|EUR|£|GBP)\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)"#
        if let match = firstRegexMatch(fxPattern, in: text, options: [.caseInsensitive]),
           match.count >= 3 {
            let symbol = match[1].uppercased()
            let currency: String
            switch symbol {
            case "$", "USD": currency = "USD"
            case "€", "EUR": currency = "EUR"
            case "£", "GBP": currency = "GBP"
            default: currency = symbol
            }
            let num = match[2]
            return ParsedAmount(value: num, currency: currency, formatted: "\(currency) \(num)")
        }

        return nil
    }

    // MARK: - India-first Date Parsing

    public func parseDate(from text: String) -> Date? {
        // 1. DD/MM/YYYY, DD-MM-YYYY, DD.MM.YYYY (Indian day-first)
        if let match = firstRegexMatch(#"\b(0?[1-9]|[12][0-9]|3[01])[\/\-\.](0?[1-9]|1[0-2])[\/\-\.]((?:19|20)\d{2})\b"#, in: text),
           match.count >= 4 {
            let day = Int(match[1]) ?? 1
            let month = Int(match[2]) ?? 1
            let year = Int(match[3]) ?? 2025
            if let date = makeDate(year: year, month: month, day: day) {
                return date
            }
        }

        // 2. DD-Mon-YYYY or DD Mon YYYY (e.g. 15-Aug-2025, 05 Jan 2026)
        if let match = firstRegexMatch(#"\b(0?[1-9]|[12][0-9]|3[01])[-\s](Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec)[a-z]*[-\s,]+((?:19|20)\d{2})\b"#, in: text, options: [.caseInsensitive]),
           match.count >= 4 {
            let day = Int(match[1]) ?? 1
            let monKey = String(match[2].prefix(3)).lowercased()
            let year = Int(match[3]) ?? 2025
            if let month = Self.monthMap[monKey],
               let date = makeDate(year: year, month: month, day: day) {
                return date
            }
        }

        // 3. YYYY-MM-DD (ISO)
        if let match = firstRegexMatch(#"\b((?:19|20)\d{2})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])\b"#, in: text),
           match.count >= 4 {
            let year = Int(match[1]) ?? 2025
            let month = Int(match[2]) ?? 1
            let day = Int(match[3]) ?? 1
            if let date = makeDate(year: year, month: month, day: day) {
                return date
            }
        }

        return nil
    }

    private func makeDate(year: Int, month: Int, day: Int) -> Date? {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return components.date
    }

    private func firstRegexMatch(
        _ pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { idx in
            let r = match.range(at: idx)
            guard let swiftRange = Range(r, in: text) else { return "" }
            return String(text[swiftRange])
        }
    }

    private static let monthMap: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
        "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12
    ]

    private static let knownIndianSenders: [(String, String)] = [
        ("hdfc", "HDFC Bank"),
        ("icici", "ICICI Bank"),
        ("state bank of india", "SBI"),
        ("sbi", "SBI"),
        ("axis bank", "Axis Bank"),
        ("kotak", "Kotak Bank"),
        ("airtel", "Airtel"),
        ("jio", "Jio"),
        ("bsnl", "BSNL"),
        ("bescom", "BESCOM"),
        ("tata power", "Tata Power"),
        ("adani electricity", "Adani Electricity"),
        ("irctc", "IRCTC"),
        ("indigo", "IndiGo"),
        ("air india", "Air India"),
        ("zerodha", "Zerodha"),
        ("groww", "Groww"),
        ("swiggy", "Swiggy"),
        ("zomato", "Zomato"),
        ("amazon", "Amazon"),
        ("flipkart", "Flipkart"),
        ("uidai", "UIDAI"),
        ("income tax department", "Income Tax Dept")
    ]

    private static let archiveExtensions: Set<String> = ["zip", "tar", "gz", "tgz", "7z", "rar"]
    private static let installerExtensions: Set<String> = ["dmg", "pkg", "iso", "app"]
    private static let mediaExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "flac", "ogg", "mp4", "mov", "m4v", "mkv", "avi"]
}

// MARK: - FoundationModelsEngine

/// Apple Intelligence on-device FoundationModels engine (macOS 26.0+).
/// Gracefully returns `nil` when Apple Intelligence or macOS 26.0 is unavailable.
public struct FoundationModelsEngine: NamingSubEngine {
    public let name = "FoundationModelsEngine"

    public init() {}

    public var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    public func suggest(
        for file: ScannedFile,
        content: ExtractedContent,
        sensitive: SensitiveDetectionResult,
        options: NamingStyleOptions
    ) async -> NameSuggestionResult? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else {
                return nil
            }
            let snippet = String(content.text.prefix(1500))
            let prompt = """
            Classify this document and suggest a concise title (no account or ID numbers).
            Filename: \(file.fileName)
            Sensitive: \(sensitive.isSensitive)
            Text: \(snippet)
            Reply with a single short title line only.
            """
            do {
                let session = LanguageModelSession()
                let response = try await session.respond(to: prompt)
                let rawTitle = Self.cleanLLMTitle(response.content)
                guard !rawTitle.isEmpty else { return nil }

                let detector = SensitiveDetector()
                let safeTitle = FilenameSanitizer.cleanSegment(rawTitle, titleCase: options.titleCase)
                let finalFileName = FilenameSanitizer.buildFileName(
                    title: safeTitle,
                    date: content.exifDate,
                    amount: nil,
                    originalExtension: file.fileExtension,
                    options: options,
                    sensitiveDetector: detector
                )

                return NameSuggestionResult(
                    kind: .other,
                    title: safeTitle,
                    sender: nil,
                    amount: nil,
                    currency: nil,
                    documentDate: content.exifDate,
                    language: content.language,
                    confidence: 0.78,
                    reason: "Generated by Apple FoundationModels",
                    isSensitive: sensitive.isSensitive,
                    suggestedFileName: finalFileName,
                    engineName: name
                )
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    private static func cleanLLMTitle(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""

        for prefix in ["Title:", "Suggested Title:", "Document Type:", "Name:"] {
            if let range = text.range(of: prefix, options: [.caseInsensitive, .anchored]) {
                text.removeSubrange(range)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }
}

// MARK: - LocalModelEngine

/// Protocol for an optional local/offline LLM naming provider.
public protocol LocalModelProvider: Sendable {
    var providerName: String { get }
    var isAvailable: Bool { get }
    func suggest(
        for file: ScannedFile,
        content: ExtractedContent,
        sensitive: SensitiveDetectionResult,
        options: NamingStyleOptions
    ) async -> NameSuggestionResult?
}

/// Default stub implementation reporting availability as `false`.
public struct StubLocalModelEngine: LocalModelProvider, NamingSubEngine {
    public let name = "LocalModelEngine"
    public var providerName: String { name }
    public var isAvailable: Bool { false }

    public init() {}

    public func suggest(
        for file: ScannedFile,
        content: ExtractedContent,
        sensitive: SensitiveDetectionResult,
        options: NamingStyleOptions
    ) async -> NameSuggestionResult? {
        return nil
    }

    private static func cleanLLMTitle(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""

        for prefix in ["Title:", "Suggested Title:", "Document Type:", "Name:"] {
            if let range = text.range(of: prefix, options: [.caseInsensitive, .anchored]) {
                text.removeSubrange(range)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }
}

// MARK: - FilenameSanitizer

public enum FilenameSanitizer {
    public static let maxStemLength = 100

    public static func cleanSegment(_ raw: String, titleCase: Bool) -> String {
        let normalized = raw.precomposedStringWithCanonicalMapping
        let stripped = stripForbiddenCharacters(normalized)
        let collapsed = stripped
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-_ "))

        guard titleCase else { return collapsed }
        return applyTitleCase(collapsed)
    }

    public static func buildFileName(
        title: String,
        date: Date?,
        amount: String?,
        originalExtension: String,
        options: NamingStyleOptions,
        sensitiveDetector: SensitiveDetector
    ) -> String {
        var parts: [String] = []

        if let date, options.dateAtStart {
            parts.append(formatDate(date))
        }

        parts.append(title)

        if let date, !options.dateAtStart {
            parts.append(formatDate(date))
        }

        if let amount, !amount.isEmpty {
            parts.append(amount)
        }

        let sep = stripForbiddenCharacters(options.separator)
        let joined = parts
            .filter { !$0.isEmpty }
            .joined(separator: sep.isEmpty ? " - " : sep)

        let sanitizedStem = sanitizeStem(joined, sensitiveDetector: sensitiveDetector)
        let ext = stripForbiddenCharacters(originalExtension)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if ext.isEmpty {
            return sanitizedStem
        }
        return "\(sanitizedStem).\(ext)"
    }

    public static func sanitizeStem(_ rawStem: String, sensitiveDetector: SensitiveDetector) -> String {
        let redacted = sensitiveDetector.redactNumbers(in: rawStem)
            .replacingOccurrences(of: "[REDACTED]", with: "")
        let normalized = redacted.precomposedStringWithCanonicalMapping
        let withoutForbidden = stripForbiddenCharacters(normalized)

        let collapsed = withoutForbidden
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-_ "))

        let capped: String
        if collapsed.count > maxStemLength {
            capped = String(collapsed.prefix(maxStemLength))
                .trimmingCharacters(in: CharacterSet(charactersIn: ".-_ "))
        } else {
            capped = collapsed
        }

        return capped.isEmpty ? "Untitled" : capped
    }

    private static func stripForbiddenCharacters(_ text: String) -> String {
        let forbiddenScalars = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\\0"))
        let filtered = text.unicodeScalars.filter { !forbiddenScalars.contains($0) }
        return String(String.UnicodeScalarView(filtered))
    }

    private static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func applyTitleCase(_ text: String) -> String {
        let acronyms: Set<String> = ["GST", "UPI", "INR", "USD", "EUR", "GBP", "PAN", "IFSC", "ITR-V", "26AS", "IRCTC", "SBI", "HDFC", "ICICI", "UIDAI", "BESCOM", "BSNL"]
        return text
            .split(separator: " ")
            .map { word -> String in
                let upper = word.uppercased()
                if acronyms.contains(upper) {
                    return upper
                }
                if word.count <= 1 {
                    return upper
                }
                return word.prefix(1).uppercased() + word.dropFirst()
            }
            .joined(separator: " ")
    }
}

// MARK: - NamingResultCache

/// Persistent cache of naming outcomes keyed by file metadata (fast path) and SHA-256 content hash.
public actor NamingResultCache {
    private struct PersistedData: Codable {
        var byContentKey: [String: ConsensusNamingEngine.ConsensusOutcome] = [:]
        var fastKeyToContentKey: [String: String] = [:]
    }

    private var data = PersistedData()
    private let cacheURL: URL?
    private var isLoaded = false

    public init(cacheURL: URL? = nil) {
        self.cacheURL = cacheURL
    }

    public func getFast(for url: URL) -> ConsensusNamingEngine.ConsensusOutcome? {
        loadIfNeeded()
        guard let fastKey = Self.fastKey(for: url),
              let contentKey = data.fastKeyToContentKey[fastKey] else {
            return nil
        }
        return data.byContentKey[contentKey]
    }

    public func get(contentHash: String, fileName: String) -> ConsensusNamingEngine.ConsensusOutcome? {
        loadIfNeeded()
        return data.byContentKey["\(contentHash)|\(fileName)"]
    }

    public func set(
        _ outcome: ConsensusNamingEngine.ConsensusOutcome,
        contentHash: String,
        fileURL: URL
    ) {
        loadIfNeeded()
        let contentKey = "\(contentHash)|\(fileURL.lastPathComponent)"
        data.byContentKey[contentKey] = outcome
        if let fastKey = Self.fastKey(for: fileURL) {
            data.fastKeyToContentKey[fastKey] = contentKey
        }
        persistIfNeeded()
    }

    public func removeAll() {
        data = PersistedData()
        isLoaded = true
        if let cacheURL {
            try? FileManager.default.removeItem(at: cacheURL)
        }
    }

    public var count: Int {
        loadIfNeeded()
        return data.byContentKey.count
    }

    private static func fastKey(for url: URL) -> String? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let size = values?.fileSize, let mtime = values?.contentModificationDate else {
            return nil
        }
        return "\(url.standardizedFileURL.path)|\(size)|\(Int64(mtime.timeIntervalSince1970))"
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let cacheURL,
              let raw = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode(PersistedData.self, from: raw) else {
            return
        }
        self.data = decoded
    }

    private func persistIfNeeded() {
        guard let cacheURL else { return }
        let parent = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(data) {
            try? encoded.write(to: cacheURL, options: .atomic)
        }
    }
}

// MARK: - ConsensusNamingEngine

/// Combines deterministic rules, Apple FoundationModels, and optional local models
/// with agreement + contradiction checks, sensitive redaction, and strict filename sanitization.
public struct ConsensusNamingEngine: NameSuggester {
    private let extractor: ContentExtractor
    private let sensitiveDetector: SensitiveDetector
    private let rulesEngine: RulesEngine
    private let foundationModelsEngine: FoundationModelsEngine
    private let localModelEngine: any LocalModelProvider
    private let namingCache: NamingResultCache?
    private let options: NamingStyleOptions

    public init(
        extractor: ContentExtractor = ContentExtractor(),
        sensitiveDetector: SensitiveDetector = SensitiveDetector(),
        rulesEngine: RulesEngine = RulesEngine(),
        foundationModelsEngine: FoundationModelsEngine = FoundationModelsEngine(),
        localModelEngine: any LocalModelProvider = StubLocalModelEngine(),
        namingCache: NamingResultCache? = nil,
        options: NamingStyleOptions = NamingStyleOptions()
    ) {
        self.extractor = extractor
        self.sensitiveDetector = sensitiveDetector
        self.rulesEngine = rulesEngine
        self.foundationModelsEngine = foundationModelsEngine
        self.localModelEngine = localModelEngine
        self.namingCache = namingCache
        self.options = options
    }

    public func suggest(for file: ScannedFile, rootURL: URL) async throws -> SuggestedOperation {
        let detailed = try await suggestDetailed(for: file)
        let folderName = detailed.isSensitive && (detailed.kind == .idDocument || detailed.kind == .medicalReport || detailed.kind == .bankStatement)
            ? "Sensitive/\(detailed.kind.folderName)"
            : detailed.kind.folderName

        let destinationFolderURL = rootURL
            .appendingPathComponent("Organized", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
        let destinationURL = destinationFolderURL.appendingPathComponent(detailed.suggestedFileName, isDirectory: false)

        return SuggestedOperation(
            sourceURL: file.url,
            destinationURL: destinationURL,
            oldName: file.fileName,
            newName: detailed.suggestedFileName,
            destinationFolderName: "Organized/\(folderName)"
        )
    }

    public struct ConsensusOutcome: Codable, Sendable {
        public let final: NameSuggestionResult
        public let engineCandidates: [NameSuggestionResult]
        public let isNotSure: Bool
        public let enginesDisagreed: Bool

        public init(
            final: NameSuggestionResult,
            engineCandidates: [NameSuggestionResult],
            isNotSure: Bool,
            enginesDisagreed: Bool
        ) {
            self.final = final
            self.engineCandidates = engineCandidates
            self.isNotSure = isNotSure
            self.enginesDisagreed = enginesDisagreed
        }
    }

    public func suggestDetailed(for file: ScannedFile) async throws -> NameSuggestionResult {
        try await suggestWithEngineDetails(for: file).final
    }

    public func suggestWithEngineDetails(for file: ScannedFile) async throws -> ConsensusOutcome {
        if let namingCache, let fastHit = await namingCache.getFast(for: file.url) {
            return fastHit
        }

        let content = try await extractor.extract(from: file.url)
        if let namingCache, let hashHit = await namingCache.get(contentHash: content.contentHash, fileName: file.fileName) {
            await namingCache.set(hashHit, contentHash: content.contentHash, fileURL: file.url)
            return hashHit
        }

        let sensitive = sensitiveDetector.detect(in: content.text, fileName: file.fileName)

        async let rulesCandidate = rulesEngine.suggest(
            for: file,
            content: content,
            sensitive: sensitive,
            options: options
        )
        async let fmCandidate = foundationModelsEngine.suggest(
            for: file,
            content: content,
            sensitive: sensitive,
            options: options
        )
        async let localCandidate: NameSuggestionResult? = localModelEngine.isAvailable
            ? localModelEngine.suggest(for: file, content: content, sensitive: sensitive, options: options)
            : nil

        let candidates = await [rulesCandidate, fmCandidate, localCandidate].compactMap { $0 }
        let final = resolveConsensus(
            candidates: candidates,
            file: file,
            content: content,
            sensitive: sensitive
        )
        let distinctKinds = Set(candidates.map(\.kind))
        let distinctNames = Set(candidates.map(\.suggestedFileName))
        let disagreed = candidates.count > 1 && (distinctKinds.count > 1 || distinctNames.count > 1)
        let isNotSure = final.confidence < 0.8 || disagreed || final.kind == .other

        let outcome = ConsensusOutcome(
            final: final,
            engineCandidates: candidates,
            isNotSure: isNotSure,
            enginesDisagreed: disagreed
        )
        if let namingCache {
            await namingCache.set(outcome, contentHash: content.contentHash, fileURL: file.url)
        }
        return outcome
    }

    // MARK: - Agreement & Contradiction Checker

    private func resolveConsensus(
        candidates: [NameSuggestionResult],
        file: ScannedFile,
        content: ExtractedContent,
        sensitive: SensitiveDetectionResult
    ) -> NameSuggestionResult {
        guard let primary = candidates.first else {
            let fallbackName = FilenameSanitizer.buildFileName(
                title: "Document",
                date: content.exifDate,
                amount: nil,
                originalExtension: file.fileExtension,
                options: options,
                sensitiveDetector: sensitiveDetector
            )
            return NameSuggestionResult(
                kind: .other,
                title: "Document",
                language: content.language,
                confidence: 0.5,
                reason: "Default fallback",
                isSensitive: sensitive.isSensitive,
                suggestedFileName: fallbackName,
                engineName: "ConsensusNamingEngine"
            )
        }

        // Check agreement across engines
        let secondaryCandidates = Array(candidates.dropFirst())
        var chosen = primary
        var adjustedConfidence = primary.confidence
        var notes: [String] = [primary.reason]

        for secondary in secondaryCandidates {
            if secondary.kind == primary.kind {
                adjustedConfidence = min(0.99, adjustedConfidence + 0.05)
                notes.append("Agreed with \(secondary.engineName)")
            } else if primary.kind == .other && secondary.kind != .other && secondary.confidence > primary.confidence {
                // Only defer to AI engine if deterministic rules fell back to `.other`
                // and there is no contradiction with sensitive detection.
                if !hasContradiction(secondary, sensitive: sensitive) {
                    chosen = secondary
                    adjustedConfidence = secondary.confidence
                    notes.append("Adopted \(secondary.engineName) over generic fallback")
                }
            } else {
                // Contradiction check: prefer deterministic high-confidence rules
                notes.append("Contradiction with \(secondary.engineName) resolved in favor of \(primary.engineName)")
            }
        }

        // Final sanitize pass to guarantee invariants (<= 100 char stem, no /, :, control chars, no sensitive numbers)
        let stem = (chosen.suggestedFileName as NSString).deletingPathExtension
        let safeStem = FilenameSanitizer.sanitizeStem(stem, sensitiveDetector: sensitiveDetector)
        let ext = file.fileExtension
        let finalFileName = ext.isEmpty ? safeStem : "\(safeStem).\(ext)"

        return NameSuggestionResult(
            kind: chosen.kind,
            title: chosen.title,
            sender: chosen.sender,
            amount: chosen.amount,
            currency: chosen.currency,
            documentDate: chosen.documentDate,
            language: chosen.language,
            confidence: adjustedConfidence,
            reason: notes.joined(separator: "; "),
            isSensitive: sensitive.isSensitive,
            suggestedFileName: finalFileName,
            engineName: "ConsensusNamingEngine(\(chosen.engineName))"
        )
    }

    private func hasContradiction(_ candidate: NameSuggestionResult, sensitive: SensitiveDetectionResult) -> Bool {
        if sensitive.isSensitive && !candidate.isSensitive {
            return true
        }
        return false
    }
}
