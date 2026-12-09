import Foundation
import OSLog

public enum LicenseState: Equatable, Codable, Sendable {
    case trial(remaining: Int)
    case licensed(key: String, offlineGraceUntil: Date)
    case trialExpired
    case graceExpired
}

public enum LicenseError: Error, LocalizedError, Sendable {
    case invalidLicenseKey
    case trialExhausted
    case offlineGraceExpired

    public var errorDescription: String? {
        switch self {
        case .invalidLicenseKey:
            return "The provided license key is invalid."
        case .trialExhausted:
            return "Your 25-file free trial has ended."
        case .offlineGraceExpired:
            return "Your 14-day offline grace period has expired. Please reconnect to verify your license."
        }
    }
}

private struct StoredLicenseRecord: Codable, Sendable {
    var processedTrialFiles: Int
    var licenseKey: String?
    var offlineGraceUntil: Date?

    init(
        processedTrialFiles: Int = 0,
        licenseKey: String? = nil,
        offlineGraceUntil: Date? = nil
    ) {
        self.processedTrialFiles = processedTrialFiles
        self.licenseKey = licenseKey
        self.offlineGraceUntil = offlineGraceUntil
    }
}

public actor LicenseService {
    public static let trialLimit = 25
    public static let offlineGraceDuration: TimeInterval = 14 * 24 * 60 * 60

    private let storageURL: URL
    private var record: StoredLicenseRecord

    public init(storageURL: URL? = nil) throws {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storageURL = appSupport
                .appendingPathComponent("Dewey", isDirectory: true)
                .appendingPathComponent("license.json")
        }

        if FileManager.default.fileExists(atPath: self.storageURL.path) {
            let data = try Data(contentsOf: self.storageURL)
            self.record = try JSONDecoder().decode(StoredLicenseRecord.self, from: data)
        } else {
            self.record = StoredLicenseRecord()
        }
    }

    public func state(now: Date = Date()) -> LicenseState {
        if let key = record.licenseKey, !key.isEmpty {
            let graceUntil = record.offlineGraceUntil ?? .distantPast
            if now <= graceUntil {
                return .licensed(key: key, offlineGraceUntil: graceUntil)
            }
            return .graceExpired
        }

        let remaining = max(0, Self.trialLimit - record.processedTrialFiles)
        if remaining > 0 {
            return .trial(remaining: remaining)
        }
        return .trialExpired
    }

    public func canProcessFiles(now: Date = Date()) -> Bool {
        switch state(now: now) {
        case .trial(let remaining):
            return remaining > 0
        case .licensed:
            return true
        case .trialExpired, .graceExpired:
            return false
        }
    }

    @discardableResult
    public func recordProcessedFiles(count: Int, now: Date = Date()) throws -> LicenseState {
        guard count > 0 else {
            return state(now: now)
        }

        if record.licenseKey == nil {
            record.processedTrialFiles = min(Self.trialLimit, record.processedTrialFiles + count)
            try persist()
        }
        return state(now: now)
    }

    @discardableResult
    public func activate(licenseKey: String, now: Date = Date()) throws -> LicenseState {
        let trimmed = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LicenseError.invalidLicenseKey
        }

        let graceUntil = now.addingTimeInterval(Self.offlineGraceDuration)
        record.licenseKey = trimmed
        record.offlineGraceUntil = graceUntil
        try persist()
        return .licensed(key: trimmed, offlineGraceUntil: graceUntil)
    }

    @discardableResult
    public func refreshOfflineGrace(now: Date = Date()) throws -> LicenseState {
        guard let key = record.licenseKey, !key.isEmpty else {
            return state(now: now)
        }
        let graceUntil = now.addingTimeInterval(Self.offlineGraceDuration)
        record.offlineGraceUntil = graceUntil
        try persist()
        return .licensed(key: key, offlineGraceUntil: graceUntil)
    }

    @discardableResult
    public func deactivateForMoveToAnotherMac(now: Date = Date()) throws -> LicenseState {
        record.licenseKey = nil
        record.offlineGraceUntil = nil
        try persist()
        return state(now: now)
    }

    private func persist() throws {
        let parentDir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(record)
        try data.write(to: storageURL, options: .atomic)
    }
}

/// OSLog/Logger wrapper that redacts numeric sequences of 4+ digits and never logs file contents.
public struct RedactedLogger: Sendable {
    private let logger: Logger

    public init(subsystem: String = "com.dewey.app", category: String = "core") {
        self.logger = Logger(subsystem: subsystem, category: category)
    }

    public static func redact(_ message: String) -> String {
        message.replacing(/\d{4,}/, with: "[REDACTED]")
    }

    public func debug(_ message: String) {
        let sanitized = Self.redact(message)
        logger.debug("\(sanitized, privacy: .public)")
    }

    public func info(_ message: String) {
        let sanitized = Self.redact(message)
        logger.info("\(sanitized, privacy: .public)")
    }

    public func warning(_ message: String) {
        let sanitized = Self.redact(message)
        logger.warning("\(sanitized, privacy: .public)")
    }

    public func error(_ message: String) {
        let sanitized = Self.redact(message)
        logger.error("\(sanitized, privacy: .public)")
    }
}
