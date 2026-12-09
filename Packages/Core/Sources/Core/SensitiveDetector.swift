import Foundation

/// Categories of sensitive or personally identifiable information detected in document content.
public enum SensitiveKind: String, Codable, Hashable, CaseIterable, Sendable {
    case aadhaar
    case pan
    case passport
    case drivingLicence
    case bankAccount
    case paymentCard
    case ssnLike
    case medical
    case legal
}

/// Result of scanning text and filename for sensitive identifiers and protected categories.
public struct SensitiveDetectionResult: Equatable, Hashable, Sendable {
    public let isSensitive: Bool
    public let kinds: [SensitiveKind]
    public let redactedSummary: String

    public init(isSensitive: Bool, kinds: [SensitiveKind], redactedSummary: String) {
        self.isSensitive = isSensitive
        self.kinds = kinds
        self.redactedSummary = redactedSummary
    }
}

/// Detects Indian and international sensitive identifiers, validates checksums, and redacts numbers.
public struct SensitiveDetector: Sendable {
    public init() {}

    public func detect(in text: String, fileName: String = "") -> SensitiveDetectionResult {
        let combined = fileName.isEmpty ? text : "\(fileName)\n\(text)"
        let lower = combined.lowercased()
        var detected: [SensitiveKind] = []

        func add(_ kind: SensitiveKind) {
            if !detected.contains(kind) {
                detected.append(kind)
            }
        }

        // 1. Aadhaar (12-digit Verhoeff-validated, cannot start with 0 or 1)
        if containsValidAadhaar(in: combined) {
            add(.aadhaar)
        }

        // 2. Payment card (13-19 digit Luhn-validated)
        if containsValidPaymentCard(in: combined) {
            add(.paymentCard)
        }

        // 3. PAN ([A-Z]{5}[0-9]{4}[A-Z])
        if matchesRegex(#"\b[A-Z]{5}[0-9]{4}[A-Z]\b"#, in: combined) {
            add(.pan)
        }

        // 4. IFSC ([A-Z]{4}0[A-Z0-9]{6}) or bank account signals
        let hasIFSC = matchesRegex(#"\b[A-Z]{4}0[A-Z0-9]{6}\b"#, in: combined)
        let hasBankKeyword = Self.bankAccountKeywords.contains { lower.contains($0) }
        if hasIFSC || (hasBankKeyword && matchesRegex(#"\b\d{9,18}\b"#, in: combined)) {
            add(.bankAccount)
        }

        // 5. Passport (Indian passport format + passport context, or MRZ)
        let hasPassportKeyword = Self.passportKeywords.contains { lower.contains($0) }
        if hasPassportKeyword && (matchesRegex(#"\b[A-Z][0-9]{7}\b"#, in: combined) || lower.contains("p<ind")) {
            add(.passport)
        } else if lower.contains("passport") && lower.contains("republic of india") {
            add(.passport)
        }

        // 6. Driving Licence
        let hasDLKeyword = Self.drivingLicenceKeywords.contains { lower.contains($0) }
        if matchesRegex(#"\b[A-Z]{2}[-\s]?[0-9]{2}[-\s]?[0-9]{4}[-\s]?[0-9]{7}\b"#, in: combined)
            || (hasDLKeyword && matchesRegex(#"\b[A-Z]{2}[0-9]{2}[A-Z0-9]{7,13}\b"#, in: combined)) {
            add(.drivingLicence)
        }

        // 7. SSN-like (XXX-XX-XXXX, excluding invalid prefixes 000, 666, 9XX)
        if matchesRegex(#"\b(?!000|666|9\d{2})\d{3}-\d{2}-\d{4}\b"#, in: combined) {
            add(.ssnLike)
        }

        // 8. Medical
        let strongMedical = Self.strongMedicalKeywords.contains { lower.contains($0) }
        let medicalHits = Self.medicalKeywords.filter { lower.contains($0) }.count
        if strongMedical || medicalHits >= 2 {
            add(.medical)
        }

        // 9. Legal
        let strongLegal = Self.strongLegalKeywords.contains { lower.contains($0) }
        let legalHits = Self.legalKeywords.filter { lower.contains($0) }.count
        if strongLegal || legalHits >= 2 {
            add(.legal)
        }

        let isSensitive = !detected.isEmpty
        let summary: String
        if isSensitive {
            let names = detected.map(\.rawValue).joined(separator: ", ")
            summary = "Sensitive content detected: \(names)"
        } else {
            summary = "No sensitive content detected"
        }

        return SensitiveDetectionResult(
            isSensitive: isSensitive,
            kinds: detected,
            redactedSummary: summary
        )
    }

    /// Redacts sensitive identifiers and long digit sequences so they are never placed in filenames.
    public func redactNumbers(in text: String) -> String {
        var result = text

        let patterns = [
            // Aadhaar-like 12-digit groups
            #"\b[2-9]\d{3}[\s-]?\d{4}[\s-]?\d{4}\b"#,
            // Payment card 13-19 digits with optional spaces/hyphens
            #"\b(?:\d[\s-]?){13,19}\b"#,
            // PAN
            #"\b[A-Z]{5}[0-9]{4}[A-Z]\b"#,
            // IFSC
            #"\b[A-Z]{4}0[A-Z0-9]{6}\b"#,
            // SSN-like
            #"\b\d{3}-\d{2}-\d{4}\b"#,
            // Indian DL
            #"\b[A-Z]{2}[-\s]?[0-9]{2}[-\s]?[0-9]{4}[-\s]?[0-9]{7}\b"#,
            // Indian Passport
            #"\b[A-Z][0-9]{7}\b"#,
            // Any remaining long digit sequence (account numbers, reference numbers, phone numbers >= 6 digits)
            #"\b\d{6,}\b"#
        ]

        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "[REDACTED]")
            }
        }

        return result
    }

    // MARK: - Checksum Validators

    public func isValidAadhaar(_ candidate: String) -> Bool {
        let digitsOnly = candidate.filter(\.isNumber)
        guard digitsOnly.count == 12,
              let first = digitsOnly.first,
              first != "0",
              first != "1" else {
            return false
        }
        return Self.verhoeffCheck(digitsOnly)
    }

    public func isValidPaymentCard(_ candidate: String) -> Bool {
        let digitsOnly = candidate.filter(\.isNumber)
        guard (13...19).contains(digitsOnly.count) else {
            return false
        }
        return Self.luhnCheck(digitsOnly)
    }

    /// Verhoeff checksum validation for 12-digit Aadhaar numbers.
    public static func verhoeffCheck(_ number: String) -> Bool {
        let digits = number.compactMap { Int(String($0)) }
        guard digits.count == number.count, !digits.isEmpty else { return false }

        var c = 0
        for (index, digit) in digits.reversed().enumerated() {
            c = verhoeffD[c][verhoeffP[index % 8][digit]]
        }
        return c == 0
    }

    /// Luhn mod-10 checksum validation for payment card numbers.
    public static func luhnCheck(_ number: String) -> Bool {
        let digits = number.compactMap { Int(String($0)) }
        guard digits.count == number.count, !digits.isEmpty else { return false }

        var sum = 0
        for (index, digit) in digits.reversed().enumerated() {
            if index % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    // MARK: - Private Helpers

    private func containsValidAadhaar(in text: String) -> Bool {
        let pattern = #"\b[2-9]\d{3}[\s-]?\d{4}[\s-]?\d{4}\b"#
        for match in allMatches(for: pattern, in: text) {
            if isValidAadhaar(match) {
                return true
            }
        }
        return false
    }

    private func containsValidPaymentCard(in text: String) -> Bool {
        let pattern = #"\b(?:\d[\s-]?){13,19}\b"#
        for match in allMatches(for: pattern, in: text) {
            if isValidPaymentCard(match) {
                return true
            }
        }
        return false
    }

    private func matchesRegex(_ pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private func allMatches(for pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            guard let swiftRange = Range(match.range, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }

    // MARK: - Verhoeff Tables

    private static let verhoeffD: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
        [1, 2, 3, 4, 0, 6, 7, 8, 9, 5],
        [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
        [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
        [4, 0, 1, 2, 3, 9, 5, 6, 7, 8],
        [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
        [6, 5, 9, 8, 7, 1, 0, 4, 3, 2],
        [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
        [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
        [9, 8, 7, 6, 5, 4, 3, 2, 1, 0]
    ]

    private static let verhoeffP: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
        [1, 5, 7, 6, 2, 8, 3, 0, 9, 4],
        [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
        [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
        [9, 4, 5, 3, 1, 2, 6, 8, 7, 0],
        [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
        [2, 7, 9, 3, 8, 0, 6, 4, 1, 5],
        [7, 0, 4, 6, 9, 1, 3, 2, 5, 8]
    ]

    // MARK: - Keyword Lists

    private static let bankAccountKeywords = [
        "account no", "a/c no", "acct no", "account number", "ifsc", "micr", "iban",
        "bank statement", "passbook", "neft", "rtgs"
    ]

    private static let passportKeywords = [
        "passport", "republic of india", "mrz", "p<ind"
    ]

    private static let drivingLicenceKeywords = [
        "driving licence", "driving license", "driver's license", "dl no", "parivahan", "sarathi"
    ]

    private static let strongMedicalKeywords = [
        "discharge summary", "pathology report", "lab report", "medical report",
        "prescription", "radiology", "uhid"
    ]

    private static let medicalKeywords = [
        "diagnosis", "patient", "blood group", "hemoglobin", "x-ray", "mri",
        "ct scan", "hospital", "clinic", "opd", "ipd", "dosage", "symptoms"
    ]

    private static let strongLegalKeywords = [
        "affidavit", "vakalatnama", "subpoena", "summons", "legal notice",
        "power of attorney", "will and testament", "non-disclosure"
    ]

    private static let legalKeywords = [
        "court", "petition", "plaintiff", "defendant", "arbitration",
        "notary", "judgment", "judgement", "tribunal", "fir", "chargesheet"
    ]
}
