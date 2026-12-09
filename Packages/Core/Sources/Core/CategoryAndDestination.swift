import Foundation

/// Default taxonomy of organization categories in Dewey.
public enum DeweyCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case financeBills
    case financeInvoices
    case financeReceipts
    case financeStatements
    case financeTax
    case travel
    case work
    case study
    case screenshots
    case photos
    case audio
    case video
    case installers
    case archives
    case privateFolder
    case other

    /// Default relative folder path under the organized root.
    public var defaultRelativePath: String {
        switch self {
        case .financeBills:
            return "Finance/Bills"
        case .financeInvoices:
            return "Finance/Invoices"
        case .financeReceipts:
            return "Finance/Receipts"
        case .financeStatements:
            return "Finance/Statements"
        case .financeTax:
            return "Finance/Tax"
        case .travel:
            return "Travel"
        case .work:
            return "Work"
        case .study:
            return "Study"
        case .screenshots:
            return "Screenshots"
        case .photos:
            return "Photos"
        case .audio:
            return "Audio"
        case .video:
            return "Video"
        case .installers:
            return "Installers"
        case .archives:
            return "Archives"
        case .privateFolder:
            return "Private"
        case .other:
            return "Other"
        }
    }
}

/// Context values used to resolve a destination path template.
public struct DestinationContext: Hashable, Sendable {
    public let category: DeweyCategory
    public let date: Date
    public let sender: String?
    public let project: String?
    public let calendar: Calendar

    public init(
        category: DeweyCategory,
        date: Date = Date(),
        sender: String? = nil,
        project: String? = nil,
        calendar: Calendar = .current
    ) {
        self.category = category
        self.date = date
        self.sender = sender
        self.project = project
        self.calendar = calendar
    }
}

/// Resolves destination path templates containing placeholders such as:
/// `{category}`, `{year}`, `{month}`, `{sender}`, `{financial-year}`, and `{project}`.
public struct DestinationTemplateResolver: Sendable {
    public init() {}

    /// Computes the Indian financial year (April to March) for a given date, e.g. `FY 2025-26`.
    public static func indianFinancialYear(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1

        let startYear = month >= 4 ? year : (year - 1)
        let endYearShort = (startYear + 1) % 100
        return String(format: "FY %04d-%02d", startYear, endYearShort)
    }

    /// Resolves `template` into a sanitized relative folder path using `context`.
    public func resolve(template: String, context: DestinationContext) -> String {
        let components = context.calendar.dateComponents([.year, .month], from: context.date)
        let yearString = String(format: "%04d", components.year ?? 1970)
        let monthString = String(format: "%02d", components.month ?? 1)
        let financialYearString = Self.indianFinancialYear(for: context.date, calendar: context.calendar)
        let senderString = Self.sanitizeComponent(context.sender, fallback: "Unknown")
        let projectString = Self.sanitizeComponent(context.project, fallback: "General")

        var resolved = template
        resolved = resolved.replacingOccurrences(of: "{category}", with: context.category.defaultRelativePath)
        resolved = resolved.replacingOccurrences(of: "{year}", with: yearString)
        resolved = resolved.replacingOccurrences(of: "{month}", with: monthString)
        resolved = resolved.replacingOccurrences(of: "{sender}", with: senderString)
        resolved = resolved.replacingOccurrences(of: "{financial-year}", with: financialYearString)
        resolved = resolved.replacingOccurrences(of: "{project}", with: projectString)

        let cleanComponents = resolved
            .split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }

        return cleanComponents.isEmpty ? context.category.defaultRelativePath : cleanComponents.joined(separator: "/")
    }

    private static func sanitizeComponent(_ raw: String?, fallback: String) -> String {
        guard let raw else { return fallback }
        let replaced = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if replaced.isEmpty || replaced == "." || replaced == ".." {
            return fallback
        }
        return replaced
    }
}

/// A user-defined or parsed rule that maps matching files to a destination template.
public struct SortRule: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let plainText: String
    public let kindFilter: DeweyCategory?
    public let senderFilter: String?
    public let destinationTemplate: String
    public let enabled: Bool

    public init(
        id: UUID = UUID(),
        plainText: String,
        kindFilter: DeweyCategory? = nil,
        senderFilter: String? = nil,
        destinationTemplate: String,
        enabled: Bool = true
    ) {
        self.id = id
        self.plainText = plainText
        self.kindFilter = kindFilter
        self.senderFilter = senderFilter
        self.destinationTemplate = destinationTemplate
        self.enabled = enabled
    }
}

/// Parses simple English sorting sentences (e.g. "Bank statements go in Finance, by year") into `SortRule`.
public struct PlainWordRuleParser: Sendable {
    public init() {}

    public func parse(_ sentence: String) -> SortRule? {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowered = trimmed.lowercased()
        let detectedCategory = Self.detectCategory(in: lowered)
        let detectedSender = Self.detectSender(in: trimmed)
        let baseDestination = Self.detectBaseDestination(in: trimmed, fallbackCategory: detectedCategory)

        var templateParts: [String] = []
        if let baseDestination {
            templateParts.append(baseDestination)
        } else if let detectedCategory {
            templateParts.append(detectedCategory.defaultRelativePath)
        } else {
            templateParts.append("{category}")
        }

        let groupingTokens = Self.detectGroupingTokens(in: lowered)
        templateParts.append(contentsOf: groupingTokens)

        let template = templateParts
            .filter { !$0.isEmpty }
            .joined(separator: "/")

        return SortRule(
            plainText: trimmed,
            kindFilter: detectedCategory,
            senderFilter: detectedSender,
            destinationTemplate: template,
            enabled: true
        )
    }

    private static func detectCategory(in lowered: String) -> DeweyCategory? {
        let keywordMap: [(keywords: [String], category: DeweyCategory)] = [
            (["statement", "statements", "bank statement", "bank statements"], .financeStatements),
            (["invoice", "invoices"], .financeInvoices),
            (["receipt", "receipts"], .financeReceipts),
            (["bill", "bills", "utility"], .financeBills),
            (["tax", "taxes", "itr", "gst", "tds"], .financeTax),
            (["screenshot", "screenshots"], .screenshots),
            (["photo", "photos", "picture", "pictures", "image", "images"], .photos),
            (["audio", "music", "podcast", "podcasts", "recording", "recordings"], .audio),
            (["video", "videos", "movie", "movies", "clip", "clips"], .video),
            (["installer", "installers", "dmg", "pkg"], .installers),
            (["archive", "archives", "zip", "tar"], .archives),
            (["travel", "ticket", "tickets", "boarding", "hotel", "flight"], .travel),
            (["study", "course", "lecture", "notes", "homework", "assignment"], .study),
            (["private", "personal", "confidential", "id", "passport"], .privateFolder),
            (["work", "office", "client", "project"], .work)
        ]

        for entry in keywordMap {
            if entry.keywords.contains(where: { lowered.contains($0) }) {
                return entry.category
            }
        }
        return nil
    }

    private static func detectSender(in sentence: String) -> String? {
        let pattern = #"(?i)\bfrom\s+([A-Za-z0-9&._-]+(?:\s+[A-Za-z0-9&._-]+)?)(?=\s+(?:go|goes|in|into|to|,|$))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(sentence.startIndex..<sentence.endIndex, in: sentence)
        guard let match = regex.firstMatch(in: sentence, range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: sentence) else {
            return nil
        }
        let sender = String(sentence[captureRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return sender.isEmpty ? nil : sender
    }

    private static func detectBaseDestination(in sentence: String, fallbackCategory: DeweyCategory?) -> String? {
        let pattern = #"(?i)\b(?:go\s+in|goes\s+in|put\s+in|move\s+to|save\s+in|into|in)\s+([A-Za-z0-9 _/-]+?)(?=\s*(?:,|\bby\b|$))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(sentence.startIndex..<sentence.endIndex, in: sentence)
        guard let match = regex.firstMatch(in: sentence, range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: sentence) else {
            return nil
        }

        let rawFolder = String(sentence[captureRange])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawFolder.isEmpty else { return nil }

        // If the sentence specifies a broad top-level folder like "Finance" and we also
        // detected a specific finance sub-category like "Statements", preserve the explicit folder
        // when the user named it directly.
        if let fallbackCategory,
           rawFolder.caseInsensitiveCompare(fallbackCategory.defaultRelativePath) == .orderedSame {
            return fallbackCategory.defaultRelativePath
        }
        return rawFolder
    }

    private static func detectGroupingTokens(in lowered: String) -> [String] {
        var tokens: [String] = []
        if lowered.contains("by financial year") || lowered.contains("by financial-year") || lowered.contains("by fy") {
            tokens.append("{financial-year}")
        } else if lowered.contains("by year") {
            tokens.append("{year}")
        }
        if lowered.contains("by month") {
            if !tokens.contains("{year}") && !tokens.contains("{financial-year}") {
                tokens.append("{year}")
            }
            tokens.append("{month}")
        }
        if lowered.contains("by sender") {
            tokens.append("{sender}")
        }
        if lowered.contains("by project") {
            tokens.append("{project}")
        }
        return tokens
    }
}

/// Records user folder overrides by `(kind, sender)` and returns learned destination preferences.
public actor CorrectionLearner {
    public struct Key: Hashable, Codable, Sendable {
        public let kind: DeweyCategory
        public let normalizedSender: String?

        public init(kind: DeweyCategory, sender: String?) {
            self.kind = kind
            let trimmed = sender?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.normalizedSender = (trimmed?.isEmpty == false) ? trimmed : nil
        }
    }

    private var overrides: [Key: String] = [:]

    public init(initialOverrides: [Key: String] = [:]) {
        self.overrides = initialOverrides
    }

    /// Records a user's chosen relative destination folder for a `(kind, sender)` pair.
    public func recordOverride(kind: DeweyCategory, sender: String?, destinationFolder: String) {
        let cleanDestination = destinationFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDestination.isEmpty else { return }
        let key = Key(kind: kind, sender: sender)
        overrides[key] = cleanDestination
    }

    /// Returns the learned destination folder for `(kind, sender)`, falling back to `(kind, nil)` if present.
    public func preferredDestination(for kind: DeweyCategory, sender: String?) -> String? {
        let exactKey = Key(kind: kind, sender: sender)
        if let exact = overrides[exactKey] {
            return exact
        }
        if exactKey.normalizedSender != nil {
            let kindOnlyKey = Key(kind: kind, sender: nil)
            return overrides[kindOnlyKey]
        }
        return nil
    }

    /// Returns all recorded overrides.
    public func allOverrides() -> [Key: String] {
        overrides
    }
}
