import CoreServices
import Foundation

/// Controls how automatically Dewey acts on newly detected stable files.
public enum AutoSortMode: String, CaseIterable, Codable, Hashable, Sendable {
    case ask
    case confidentOnly
    case fullAuto
}

/// Optional quiet-hours window (24-hour clock) during which auto-sorting is deferred.
public struct QuietHours: Codable, Hashable, Sendable {
    public let startHour: Int
    public let endHour: Int

    public init(startHour: Int, endHour: Int) {
        self.startHour = max(0, min(23, startHour))
        self.endHour = max(0, min(23, endHour))
    }

    public func isQuiet(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        if startHour == endHour {
            return false
        }
        if startHour < endHour {
            return hour >= startHour && hour < endHour
        } else {
            // Overnight window, e.g. 22:00 -> 07:00
            return hour >= startHour || hour < endHour
        }
    }
}

private final class FSEventStreamBridge: @unchecked Sendable {
    weak var watcher: FolderWatcher?

    init(watcher: FolderWatcher) {
        self.watcher = watcher
    }
}

private let fsEventCallback: FSEventStreamCallback = { _, clientCallBackInfo, _, eventPaths, _, _ in
    guard let clientCallBackInfo else { return }
    let bridge = Unmanaged<FSEventStreamBridge>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
    guard let watcher = bridge.watcher else { return }

    let pathsArray = unsafeBitCast(eventPaths, to: NSArray.self)
    let paths = pathsArray.compactMap { $0 as? String }
    guard !paths.isEmpty else { return }

    Task {
        await watcher.handleFSEventPaths(paths)
    }
}

/// Watches a folder using `FSEventStreamCreate`, supports pause/resume and quiet hours,
/// skips partial downloads, and waits until a file's size and modification time remain stable.
public actor FolderWatcher {
    public static let partialDownloadExtensions: Set<String> = [
        "crdownload",
        "download",
        "part",
        "tmp",
        "opdownload"
    ]

    public let watchedURL: URL
    public let mode: AutoSortMode
    public let stabilityInterval: TimeInterval
    public var quietHours: QuietHours?

    private let onStableFiles: @Sendable ([URL]) async -> Void
    private let eventQueue = DispatchQueue(label: "com.dewey.folderwatcher.fsevents")
    private var stream: FSEventStreamRef?
    private var bridge: FSEventStreamBridge?

    private var isPausedState = false
    private var pendingTasks: [URL: Task<Void, Never>] = [:]
    private var deferredPaths: Set<URL> = []

    public var isWatching: Bool {
        stream != nil
    }

    public var isPaused: Bool {
        isPausedState
    }

    public init(
        watchedURL: URL,
        mode: AutoSortMode = .ask,
        stabilityInterval: TimeInterval = 3.0,
        quietHours: QuietHours? = nil,
        onStableFiles: @escaping @Sendable ([URL]) async -> Void
    ) {
        self.watchedURL = watchedURL.standardizedFileURL
        self.mode = mode
        self.stabilityInterval = max(0, stabilityInterval)
        self.quietHours = quietHours
        self.onStableFiles = onStableFiles
    }

    /// Starts the `FSEventStream` on the watched folder.
    public func start() {
        guard stream == nil else { return }

        let bridge = FSEventStreamBridge(watcher: self)
        self.bridge = bridge

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(bridge).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let pathsToWatch = [watchedURL.path] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )

        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            fsEventCallback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            flags
        ) else {
            self.bridge = nil
            return
        }

        FSEventStreamSetDispatchQueue(newStream, eventQueue)
        if FSEventStreamStart(newStream) {
            self.stream = newStream
        } else {
            FSEventStreamInvalidate(newStream)
            FSEventStreamRelease(newStream)
            self.bridge = nil
        }
    }

    /// Stops the `FSEventStream` and cancels pending stability checks.
    public func stop() {
        for (_, task) in pendingTasks {
            task.cancel()
        }
        pendingTasks.removeAll()
        deferredPaths.removeAll()

        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        bridge = nil
    }

    /// Pauses emitting file events; incoming paths are deferred until `resume()`.
    public func pause() {
        isPausedState = true
    }

    /// Resumes emitting file events and re-evaluates any paths deferred while paused.
    public func resume() {
        isPausedState = false
        let queued = Array(deferredPaths)
        deferredPaths.removeAll()
        for url in queued {
            scheduleStabilityCheck(for: url)
        }
    }

    /// Returns `true` if `date` falls within configured `quietHours`.
    public func isInQuietHours(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        quietHours?.isQuiet(at: date, calendar: calendar) ?? false
    }

    /// Checks whether a candidate file URL should be skipped (directories, hidden files, partial downloads).
    public nonisolated static func isPartialOrIgnored(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.isEmpty || name.hasPrefix(".") {
            return true
        }
        let ext = url.pathExtension.lowercased()
        if partialDownloadExtensions.contains(ext) {
            return true
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return true
        }
        return false
    }

    func handleFSEventPaths(_ paths: [String]) {
        for path in paths {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            if Self.isPartialOrIgnored(url) {
                continue
            }
            if isPausedState || isInQuietHours() {
                deferredPaths.insert(url)
                continue
            }
            scheduleStabilityCheck(for: url)
        }
    }

    private func scheduleStabilityCheck(for url: URL) {
        pendingTasks[url]?.cancel()
        let interval = stabilityInterval
        pendingTasks[url] = Task { [weak self] in
            guard let self else { return }
            let stable = await Self.waitForStability(of: url, interval: interval)
            await self.finishStabilityCheck(for: url, isStable: stable)
        }
    }

    private func finishStabilityCheck(for url: URL, isStable: Bool) async {
        pendingTasks.removeValue(forKey: url)
        guard isStable else { return }
        guard !isPausedState, !isInQuietHours() else {
            deferredPaths.insert(url)
            return
        }
        await onStableFiles([url])
    }

    private static func waitForStability(of url: URL, interval: TimeInterval) async -> Bool {
        guard !Self.isPartialOrIgnored(url),
              let initial = fileFingerprint(for: url) else {
            return false
        }

        if interval > 0 {
            let nanoseconds = UInt64(interval * 1_000_000_000)
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return false
            }
        }

        guard !Task.isCancelled,
              !Self.isPartialOrIgnored(url),
              let after = fileFingerprint(for: url) else {
            return false
        }

        return initial == after
    }

    private struct FileFingerprint: Equatable {
        let size: Int64
        let modificationDate: Date?
    }

    private static func fileFingerprint(for url: URL) -> FileFingerprint? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true else {
            return nil
        }
        return FileFingerprint(
            size: Int64(values.fileSize ?? 0),
            modificationDate: values.contentModificationDate
        )
    }
}
