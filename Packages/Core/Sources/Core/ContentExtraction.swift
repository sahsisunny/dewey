import CryptoKit
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import Speech
import UniformTypeIdentifiers
import Vision
#if canImport(AppKit)
import AppKit
#endif

/// Extracted text and metadata from a single file, capped and normalized for naming.
public struct ExtractedContent: Codable, Hashable, Sendable {
    public static let maxTextLength = 8_000

    public let contentHash: String
    public let text: String
    public let language: String
    public let isScreenshot: Bool
    public let exifDate: Date?
    public let exifDevice: String?
    public let pageCount: Int?
    public let imageLabels: [String]

    public init(
        contentHash: String,
        text: String,
        language: String,
        isScreenshot: Bool = false,
        exifDate: Date? = nil,
        exifDevice: String? = nil,
        pageCount: Int? = nil,
        imageLabels: [String] = []
    ) {
        self.contentHash = contentHash
        self.text = String(text.prefix(Self.maxTextLength))
        self.language = language
        self.isScreenshot = isScreenshot
        self.exifDate = exifDate
        self.exifDevice = exifDevice
        self.pageCount = pageCount
        self.imageLabels = imageLabels
    }
}

/// Thread-safe cache of extracted file content keyed by SHA-256 content hash.
public actor ExtractionCache {
    private var entries: [String: ExtractedContent] = [:]
    private let cacheURL: URL?
    private var isLoaded = false

    public init(cacheURL: URL? = nil) {
        self.cacheURL = cacheURL
    }

    public func get(for hash: String) -> ExtractedContent? {
        loadIfNeeded()
        return entries[hash]
    }

    public func set(_ content: ExtractedContent, for hash: String) {
        loadIfNeeded()
        entries[hash] = content
        persistIfNeeded()
    }

    public func removeAll() {
        entries.removeAll()
        isLoaded = true
        if let cacheURL {
            try? FileManager.default.removeItem(at: cacheURL)
        }
    }

    public var count: Int {
        loadIfNeeded()
        return entries.count
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let cacheURL,
              let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([String: ExtractedContent].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func persistIfNeeded() {
        guard let cacheURL else { return }
        do {
            let parent = cacheURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entries)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            // Cache persistence is best-effort and must not fail extraction.
        }
    }
}

public enum ContentExtractionError: Error, Sendable {
    case unreadableFile(URL)
}

/// Extracts text, language, and metadata from PDFs, images, text/Office documents, and media files.
public actor ContentExtractor {
    private let cache: ExtractionCache

    public init(cache: ExtractionCache = ExtractionCache()) {
        self.cache = cache
    }

    public func extract(from url: URL) async throws -> ExtractedContent {
        let hash = try Self.sha256Hex(of: url)
        if let cached = await cache.get(for: hash) {
            return cached
        }

        let ext = url.pathExtension.lowercased()
        let content: ExtractedContent

        if ext == "pdf" {
            content = extractPDF(at: url, hash: hash)
        } else if Self.imageExtensions.contains(ext) {
            content = extractImage(at: url, hash: hash)
        } else if Self.officeExtensions.contains(ext) {
            content = extractOffice(at: url, ext: ext, hash: hash)
        } else if Self.audioVideoExtensions.contains(ext) {
            content = extractAudioVideo(at: url, hash: hash)
        } else if Self.textExtensions.contains(ext) {
            content = extractPlainText(at: url, ext: ext, hash: hash)
        } else {
            content = extractFallback(at: url, hash: hash)
        }

        await cache.set(content, for: hash)
        return content
    }

    // MARK: - SHA-256

    public static func sha256Hex(of url: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw ContentExtractionError.unreadableFile(url)
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Language Detection

    public static func detectLanguage(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "und" }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        return recognizer.dominantLanguage?.rawValue ?? "und"
    }

    // MARK: - PDF Extraction

    private func extractPDF(at url: URL, hash: String) -> ExtractedContent {
        guard let document = PDFDocument(url: url) else {
            return ExtractedContent(contentHash: hash, text: "", language: "und")
        }

        let totalPages = document.pageCount
        let pagesToRead = min(3, totalPages)
        var collectedText = ""

        for index in 0..<pagesToRead {
            if let page = document.page(at: index), let pageText = page.string {
                if !collectedText.isEmpty {
                    collectedText.append("\n")
                }
                collectedText.append(pageText)
            }
            if collectedText.count >= ExtractedContent.maxTextLength {
                break
            }
        }

        let trimmedText = collectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedText.isEmpty && pagesToRead > 0 {
            var ocrChunks: [String] = []
            for index in 0..<pagesToRead {
                guard let page = document.page(at: index) else { continue }
                #if canImport(AppKit)
                let thumbnail = page.thumbnail(of: NSSize(width: 1600, height: 2200), for: .mediaBox)
                if let cgImage = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let pageOCR = Self.recognizeText(in: cgImage)
                    if !pageOCR.isEmpty {
                        ocrChunks.append(pageOCR)
                    }
                }
                #endif
            }
            collectedText = ocrChunks.joined(separator: "\n")
        }

        let capped = String(collectedText.prefix(ExtractedContent.maxTextLength))
        let language = Self.detectLanguage(for: capped)

        return ExtractedContent(
            contentHash: hash,
            text: capped,
            language: language,
            isScreenshot: false,
            pageCount: totalPages
        )
    }

    // MARK: - Image Extraction

    private func extractImage(at url: URL, hash: String) -> ExtractedContent {
        let metadata = Self.readImageMetadata(at: url)
        var recognizedText = ""
        var labels: [String] = []

        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            recognizedText = Self.recognizeText(in: cgImage)
            labels = Self.classifyImage(cgImage)
        }

        let capped = String(recognizedText.prefix(ExtractedContent.maxTextLength))
        let language = Self.detectLanguage(for: capped)

        return ExtractedContent(
            contentHash: hash,
            text: capped,
            language: language,
            isScreenshot: metadata.isScreenshot,
            exifDate: metadata.exifDate,
            exifDevice: metadata.exifDevice,
            pageCount: 1,
            imageLabels: labels
        )
    }

    private struct ImageMetadata {
        let isScreenshot: Bool
        let exifDate: Date?
        let exifDevice: String?
    }

    private static func readImageMetadata(at url: URL) -> ImageMetadata {
        let fileNameLower = url.lastPathComponent.lowercased()
        var isScreenshot = fileNameLower.contains("screenshot")
            || fileNameLower.contains("screen shot")
            || fileNameLower.contains("screen_shot")
            || fileNameLower.contains("cleanshot")

        var exifDate: Date?
        var exifDevice: String?

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return ImageMetadata(isScreenshot: isScreenshot, exifDate: nil, exifDevice: nil)
        }

        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let userComment = exif[kCGImagePropertyExifUserComment] as? String,
               userComment.localizedCaseInsensitiveContains("screenshot") {
                isScreenshot = true
            }
            let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            if let rawDate {
                exifDate = parseExifDate(rawDate)
            }
        }

        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            if exifDate == nil, let rawDate = tiff[kCGImagePropertyTIFFDateTime] as? String {
                exifDate = parseExifDate(rawDate)
            }
            let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let combined = [make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            if !combined.isEmpty {
                exifDevice = combined
            }
            if let software = tiff[kCGImagePropertyTIFFSoftware] as? String,
               software.localizedCaseInsensitiveContains("screenshot") {
                isScreenshot = true
            }
        }

        return ImageMetadata(isScreenshot: isScreenshot, exifDate: exifDate, exifDevice: exifDevice)
    }

    private static func parseExifDate(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: raw)
    }

    private static func recognizeText(in cgImage: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-IN", "en-US", "hi-IN"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    private static func classifyImage(_ cgImage: CGImage) -> [String] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return (request.results ?? [])
            .filter { $0.confidence >= 0.4 }
            .prefix(5)
            .map { $0.identifier }
    }

    // MARK: - Plain Text & RTF

    private func extractPlainText(at url: URL, ext: String, hash: String) -> ExtractedContent {
        var text = ""
        if ext == "rtf" {
            if let attributed = try? NSAttributedString(
                url: url,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            ) {
                text = attributed.string
            }
        }

        if text.isEmpty, let data = try? Data(contentsOf: url) {
            text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
        }

        let capped = String(text.prefix(ExtractedContent.maxTextLength))
        return ExtractedContent(
            contentHash: hash,
            text: capped,
            language: Self.detectLanguage(for: capped)
        )
    }

    // MARK: - Office (docx, xlsx, pptx)

    private func extractOffice(at url: URL, ext: String, hash: String) -> ExtractedContent {
        let innerPaths: [String]
        switch ext {
        case "docx":
            innerPaths = ["word/document.xml"]
        case "xlsx":
            innerPaths = ["xl/sharedStrings.xml"]
        case "pptx":
            innerPaths = ["ppt/slides/slide1.xml", "ppt/slides/slide2.xml", "ppt/slides/slide3.xml"]
        default:
            innerPaths = []
        }

        var rawXML = ""
        for inner in innerPaths {
            if let chunk = Self.unzipEntry(at: url, entryPath: inner), !chunk.isEmpty {
                rawXML.append(chunk)
                rawXML.append("\n")
            }
        }

        let stripped = Self.stripXMLTags(from: rawXML)
        let capped = String(stripped.prefix(ExtractedContent.maxTextLength))
        return ExtractedContent(
            contentHash: hash,
            text: capped,
            language: Self.detectLanguage(for: capped)
        )
    }

    private static func unzipEntry(at url: URL, entryPath: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, entryPath]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func stripXMLTags(from xml: String) -> String {
        guard !xml.isEmpty else { return "" }
        let withoutTags = xml.replacingOccurrences(
            of: "<[^>]+>",
            with: " ",
            options: .regularExpression
        )
        let unescaped = withoutTags
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")

        return unescaped
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Audio / Video (Speech availability hook)

    private func extractAudioVideo(at url: URL, hash: String) -> ExtractedContent {
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        let speechAvailable = (speechStatus == .authorized) && (SFSpeechRecognizer()?.isAvailable ?? false)
        let stem = url.deletingPathExtension().lastPathComponent
        let metadataText = speechAvailable
            ? stem
            : stem

        let capped = String(metadataText.prefix(ExtractedContent.maxTextLength))
        return ExtractedContent(
            contentHash: hash,
            text: capped,
            language: Self.detectLanguage(for: capped)
        )
    }

    // MARK: - Fallback

    private func extractFallback(at url: URL, hash: String) -> ExtractedContent {
        let stem = url.deletingPathExtension().lastPathComponent
        let capped = String(stem.prefix(ExtractedContent.maxTextLength))
        return ExtractedContent(
            contentHash: hash,
            text: capped,
            language: Self.detectLanguage(for: capped)
        )
    }

    // MARK: - Extension Sets

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "bmp", "gif", "webp"
    ]

    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "xml", "log", "rtf"
    ]

    private static let officeExtensions: Set<String> = [
        "docx", "xlsx", "pptx"
    ]

    private static let audioVideoExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "flac", "ogg", "mp4", "mov", "m4v", "mkv", "avi"
    ]
}
