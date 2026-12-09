import AppKit
import Core
import Foundation
import Observation

enum ReviewFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case ready = "Ready"
    case needsReview = "Needs Review"
    case privateItems = "Private"

    var id: String { rawValue }
}

struct NotSureItem: Identifiable, Sendable {
    let id: UUID
    let file: ScannedFile
    let operation: SuggestedOperation
    let engineCandidates: [NameSuggestionResult]
    let isSensitive: Bool
}

@MainActor
@Observable
final class AppViewModel {
    // Navigation & selection
    var selectedSection: SidebarSection = .inbox
    var selectedOperationID: UUID?
    var reviewFilter: ReviewFilter = .all
    var selectedCategoryFilter: String?
    var isSearchPresented: Bool = false
    var showOnboarding: Bool = false

    // Core folder & preview state
    var selectedFolderURL: URL?
    var managedFolders: [URL] = []
    var suggestions: [SuggestedOperation] = []
    var notSureItems: [NotSureItem] = []
    var suggestionDetails: [UUID: (fields: [InspectorField], reason: String, isSensitive: Bool, confidence: Double, category: String)] = [:]
    var isDryRun: Bool = false
    var isSpatialMode: Bool = true
    var isAnimatingSort: Bool = false
    var canUndo: Bool = false
    var statusMessage: String?
    var errorMessage: String?
    var isBusy: Bool = false
    var scanProgressCurrent: Int = 0
    var scanProgressTotal: Int = 0
    var pendingUndoConflict: UndoConflict?

    // Floating Undo toast banner
    var toastMessage: String?
    var toastShowsUndo: Bool = false

    // History, search, cleanup, private vault
    var historyRecords: [FileOperationRecord] = []
    var searchQuery: String = ""
    var searchResults: [SearchResultItem] = []
    var cleanUpCandidates: [Dewey.CleanUpCandidate] = []
    var privateFiles: [ScannedFile] = []
    var isWatcherPaused: Bool = false {
        didSet {
            Task { await syncWatcherConfiguration() }
        }
    }

    // Onboarding & settings state
    var onboardingNamingStyle: OnboardingView.NamingStyleOption = .dateDescription
    var onboardingCategories: Set<String> = ["Receipts & Invoices", "Documents", "Screenshots"]
    var onboardingAutoSort: Bool = false

    var useTitleCase: Bool = true {
        didSet { persistSettingsAndRebuildSuggester() }
    }
    var includeAmountInNames: Bool = true {
        didSet { persistSettingsAndRebuildSuggester() }
    }
    var dateAtStart: Bool = true {
        didSet { persistSettingsAndRebuildSuggester() }
    }
    var autoSortModeSetting: AutoSortModeSetting = .reviewFirst {
        didSet {
            Task { await syncWatcherConfiguration() }
            persistSettings()
        }
    }
    var quietHoursEnabled: Bool = false {
        didSet {
            Task { await syncWatcherConfiguration() }
            persistSettings()
        }
    }
    var quietHoursStart: Date = Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date()) ?? Date() {
        didSet {
            Task { await syncWatcherConfiguration() }
            persistSettings()
        }
    }
    var quietHoursEnd: Date = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date() {
        didSet {
            Task { await syncWatcherConfiguration() }
            persistSettings()
        }
    }
    var notificationsEnabled: Bool = true {
        didSet { persistSettings() }
    }
    var sensitiveHandlingSetting: SensitiveHandlingSetting = .moveToPrivateVault {
        didSet {
            UserDefaults.standard.set(sensitiveHandlingSetting.rawValue, forKey: "dewey.sensitiveHandling")
        }
    }
    var launchAtLogin: Bool = false {
        didSet {
            Task {
                try? await settingsStore.setLaunchAtLogin(launchAtLogin)
                persistSettings()
            }
        }
    }
    var iconStyleSetting: MenuBarIconStyleSetting = .monochrome {
        didSet { persistSettings() }
    }
    var cachedItemCount: Int = 0

    private let scanner = DirectoryScanner(minimumFileAge: 2.0)
    private var suggester: ConsensusNamingEngine
    private var extractionCache: ExtractionCache?
    private var namingCache: NamingResultCache?
    private let bookmarkStore = SecurityScopedBookmarkStore()
    private let settingsStore = SettingsStore()
    private let cleanUpService = CleanUpService()
    private let notificationService = NotificationService()
    private let notchHUD = NotchHUDController()
    private let logger = RedactedLogger(category: "AppViewModel")

    private var undoLogStore: UndoLogStore?
    private var fileService: FileOperationService?
    private var searchIndex: SearchIndex?
    private var licenseService: LicenseService?
    private var folderWatcher: FolderWatcher?
    private var scanTask: Task<Void, Never>?
    private var isApplyingBatch = false
    private var lastApplyTimestamp: Date = .distantPast
    private var activeSecurityScopedURL: URL?
    private var coreCleanUpMap: [UUID: Core.CleanUpCandidate] = [:]
    private var toastDismissTask: Task<Void, Never>?

    init(suggester: ConsensusNamingEngine = ConsensusNamingEngine()) {
        self.suggester = suggester
    }

    var selectedOperation: SuggestedOperation? {
        if let selectedOperationID {
            if let ready = suggestions.first(where: { $0.id == selectedOperationID }) {
                return ready
            }
            if let notSure = notSureItems.first(where: { $0.id == selectedOperationID }) {
                return notSure.operation
            }
        }
        return suggestions.first ?? notSureItems.first?.operation
    }

    var selectedInspectorFields: [InspectorField] {
        guard let op = selectedOperation else { return [] }
        return suggestionDetails[op.id]?.fields ?? []
    }

    var selectedInspectorReason: String? {
        guard let op = selectedOperation else { return nil }
        return suggestionDetails[op.id]?.reason
    }

    var selectedInspectorConfidence: Double? {
        guard let op = selectedOperation else { return nil }
        return suggestionDetails[op.id]?.confidence
    }

    var categoryCounts: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for op in suggestions {
            let cat = suggestionDetails[op.id]?.category ?? "Other"
            counts[cat, default: 0] += 1
        }
        for item in notSureItems {
            let cat = suggestionDetails[item.id]?.category ?? "Other"
            counts[cat, default: 0] += 1
        }
        return counts
            .map { (name: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
    }

    var filteredSuggestions: [SuggestedOperation] {
        guard reviewFilter == .all || reviewFilter == .ready || reviewFilter == .privateItems else {
            return []
        }
        return suggestions.filter { op in
            if reviewFilter == .privateItems, suggestionDetails[op.id]?.isSensitive != true {
                return false
            }
            if let selectedCategoryFilter, suggestionDetails[op.id]?.category != selectedCategoryFilter {
                return false
            }
            return true
        }
    }

    var filteredNotSureItems: [NotSureItem] {
        guard reviewFilter == .all || reviewFilter == .needsReview || reviewFilter == .privateItems else {
            return []
        }
        return notSureItems.filter { item in
            if reviewFilter == .privateItems, !item.isSensitive {
                return false
            }
            if let selectedCategoryFilter, suggestionDetails[item.id]?.category != selectedCategoryFilter {
                return false
            }
            return true
        }
    }

    var menuBarStatus: MenuBarStatus {
        if isBusy { return .working }
        let reviewCount = suggestions.count + notSureItems.count
        if reviewCount > 0 { return .needsReview(reviewCount) }
        return .idle
    }

    var currentAutoSortMode: AutoSortMode {
        switch autoSortModeSetting {
        case .reviewFirst:
            return .ask
        case .autoSortHighConfidence:
            return .confidentOnly
        case .paused:
            return .ask
        }
    }

    func initialize() async {
        notificationService.configure { [weak self] in
            guard let self else { return }
            Task { await self.undo() }
        }

        do {
            let appSupport = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let deweyDir = appSupport.appendingPathComponent("Dewey", isDirectory: true)
            try FileManager.default.createDirectory(at: deweyDir, withIntermediateDirectories: true)

            let undoStore = try UndoLogStore(databaseURL: deweyDir.appendingPathComponent("undo.sqlite"))
            let service = FileOperationService(undoLogStore: undoStore)
            let extCache = ExtractionCache(cacheURL: deweyDir.appendingPathComponent("extraction-cache.json"))
            let namCache = NamingResultCache(cacheURL: deweyDir.appendingPathComponent("naming-cache.json"))
            self.extractionCache = extCache
            self.namingCache = namCache
            self.suggester = ConsensusNamingEngine(
                extractor: ContentExtractor(cache: extCache),
                namingCache: namCache
            )
            self.undoLogStore = undoStore
            self.fileService = service
            self.searchIndex = try SearchIndex(databaseURL: deweyDir.appendingPathComponent("search.sqlite"))
            self.licenseService = try LicenseService(storageURL: deweyDir.appendingPathComponent("license.json"))

            let report = try await service.reconcileUnfinishedIntents()
            if report.completedRecoveredCount > 0 {
                showToast("Recovered \(report.completedRecoveredCount) interrupted operation(s).", canUndo: false)
            }

            self.canUndo = try await service.canUndo()
            self.historyRecords = try await undoStore.allRecords().reversed()
            self.cachedItemCount = await namCache.count
            await loadSavedSettings()

            if !UserDefaults.standard.bool(forKey: "dewey.hasCompletedOnboarding") {
                showOnboarding = true
            }

            if let resolved = try bookmarkStore.resolveBookmark() {
                if resolved.isStale {
                    try? bookmarkStore.saveBookmark(for: resolved.url)
                }
                if activateSecurityScopedFolder(resolved.url) {
                    await scanAndSuggest()
                    await startWatcher(for: resolved.url)
                } else {
                    errorMessage = "Folder access was revoked. Please choose the folder again."
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            logger.error("Initialization failed: \(error.localizedDescription)")
        }
    }

    func chooseFolder() async {
        let panel = NSOpenPanel()
        panel.title = "Choose Folder to Organize"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            try bookmarkStore.saveBookmark(for: url)
            _ = activateSecurityScopedFolder(url)
            statusMessage = nil
            errorMessage = nil
            selectedCategoryFilter = nil
            await scanAndSuggest()
            await startWatcher(for: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeManagedFolder(_ url: URL) {
        managedFolders.removeAll { $0 == url }
        if selectedFolderURL == url {
            selectedFolderURL = managedFolders.first
            suggestions = []
            notSureItems = []
        }
    }

    // MARK: - F5 Inline Editing, Approve & Skip

    func updateSuggestedName(id: UUID, newName: String) {
        guard let folderURL = selectedFolderURL else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let idx = suggestions.firstIndex(where: { $0.id == id }) {
            let old = suggestions[idx]
            let destDir = folderURL.appendingPathComponent(old.destinationFolderName, isDirectory: true)
            suggestions[idx] = SuggestedOperation(
                id: old.id,
                sourceURL: old.sourceURL,
                destinationURL: destDir.appendingPathComponent(trimmed, isDirectory: false),
                oldName: old.oldName,
                newName: trimmed,
                destinationFolderName: old.destinationFolderName
            )
        } else if let idx = notSureItems.firstIndex(where: { $0.id == id }) {
            let item = notSureItems[idx]
            let old = item.operation
            let destDir = folderURL.appendingPathComponent(old.destinationFolderName, isDirectory: true)
            let updatedOp = SuggestedOperation(
                id: old.id,
                sourceURL: old.sourceURL,
                destinationURL: destDir.appendingPathComponent(trimmed, isDirectory: false),
                oldName: old.oldName,
                newName: trimmed,
                destinationFolderName: old.destinationFolderName
            )
            notSureItems[idx] = NotSureItem(
                id: item.id,
                file: item.file,
                operation: updatedOp,
                engineCandidates: item.engineCandidates,
                isSensitive: item.isSensitive
            )
        }
    }

    func updateDestinationFolder(id: UUID, folderName: String) {
        guard let folderURL = selectedFolderURL else { return }
        let trimmed = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let idx = suggestions.firstIndex(where: { $0.id == id }) {
            let old = suggestions[idx]
            let destDir = folderURL.appendingPathComponent(trimmed, isDirectory: true)
            suggestions[idx] = SuggestedOperation(
                id: old.id,
                sourceURL: old.sourceURL,
                destinationURL: destDir.appendingPathComponent(old.newName, isDirectory: false),
                oldName: old.oldName,
                newName: old.newName,
                destinationFolderName: trimmed
            )
        } else if let idx = notSureItems.firstIndex(where: { $0.id == id }) {
            let item = notSureItems[idx]
            let old = item.operation
            let destDir = folderURL.appendingPathComponent(trimmed, isDirectory: true)
            let updatedOp = SuggestedOperation(
                id: old.id,
                sourceURL: old.sourceURL,
                destinationURL: destDir.appendingPathComponent(old.newName, isDirectory: false),
                oldName: old.oldName,
                newName: old.newName,
                destinationFolderName: trimmed
            )
            notSureItems[idx] = NotSureItem(
                id: item.id,
                file: item.file,
                operation: updatedOp,
                engineCandidates: item.engineCandidates,
                isSensitive: item.isSensitive
            )
        }
    }

    func acceptNotSureSuggestion(itemID: UUID, candidate: NameSuggestionResult) {
        guard let idx = notSureItems.firstIndex(where: { $0.id == itemID }),
              let folderURL = selectedFolderURL else { return }
        let item = notSureItems.remove(at: idx)

        let folderName = item.isSensitive
            ? "Private"
            : "Organized/\(candidate.kind.folderName)"
        let destURL = folderURL
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(candidate.suggestedFileName, isDirectory: false)

        let accepted = SuggestedOperation(
            id: item.id,
            sourceURL: item.file.url,
            destinationURL: destURL,
            oldName: item.file.fileName,
            newName: candidate.suggestedFileName,
            destinationFolderName: folderName
        )
        suggestionDetails[accepted.id] = (
            fields: [
                InspectorField(label: "Kind", value: candidate.kind.rawValue),
                InspectorField(label: "Confidence", value: "\(Int(candidate.confidence * 100))%"),
                InspectorField(label: "Engine", value: candidate.engineName)
            ],
            reason: candidate.reason,
            isSensitive: item.isSensitive,
            confidence: candidate.confidence,
            category: item.isSensitive ? "Private" : candidate.kind.folderName
        )
        suggestions.append(accepted)
        selectedOperationID = accepted.id
    }

    func approveAllNotSure() {
        let items = notSureItems
        for item in items {
            if let best = item.engineCandidates.max(by: { $0.confidence < $1.confidence }) {
                acceptNotSureSuggestion(itemID: item.id, candidate: best)
            }
        }
    }

    func skipItem(id: UUID) {
        suggestions.removeAll { $0.id == id }
        notSureItems.removeAll { $0.id == id }
        if selectedOperationID == id {
            selectedOperationID = suggestions.first?.id ?? notSureItems.first?.id
        }
    }

    func scanAndSuggest() async {
        guard let folderURL = selectedFolderURL else {
            suggestions = []
            notSureItems = []
            cleanUpCandidates = []
            privateFiles = []
            return
        }

        isBusy = true
        scanProgressCurrent = 0
        scanProgressTotal = 0
        defer {
            isBusy = false
            scanProgressCurrent = 0
            scanProgressTotal = 0
        }

        do {
            await refreshCleanUpCandidates(in: folderURL)

            let allFiles = try scanner.scan(rootURL: folderURL)
            // Idempotence: don't re-scan files already filed into Organized/ or Private/
            let files = allFiles.filter {
                !$0.relativePath.hasPrefix("Organized/") && !$0.relativePath.hasPrefix("Private/")
            }
            scanProgressTotal = files.count

            suggestions = []
            notSureItems = []
            suggestionDetails = [:]
            privateFiles = []
            var rawSuggestions: [SuggestedOperation] = []

            let engine = suggester
            let batchSize = 4
            for start in stride(from: 0, to: files.count, by: batchSize) {
                let end = min(start + batchSize, files.count)
                let slice = Array(files[start..<end])

                let outcomes = try await withThrowingTaskGroup(of: (ScannedFile, ConsensusNamingEngine.ConsensusOutcome).self) { group in
                    for file in slice {
                        group.addTask {
                            let outcome = try await engine.suggestWithEngineDetails(for: file)
                            return (file, outcome)
                        }
                    }
                    var collected: [(ScannedFile, ConsensusNamingEngine.ConsensusOutcome)] = []
                    for try await pair in group {
                        collected.append(pair)
                    }
                    return collected
                }

                for (file, outcome) in outcomes {
                    scanProgressCurrent += 1
                    let result = outcome.final
                    let categoryName = result.isSensitive ? "Private" : result.kind.folderName
                    let folderName = result.isSensitive ? "Private" : "Organized/\(categoryName)"
                    let op = SuggestedOperation(
                        sourceURL: file.url,
                        destinationURL: folderURL
                            .appendingPathComponent(folderName, isDirectory: true)
                            .appendingPathComponent(result.suggestedFileName, isDirectory: false),
                        oldName: file.fileName,
                        newName: result.suggestedFileName,
                        destinationFolderName: folderName
                    )

                    if result.isSensitive {
                        privateFiles.append(file)
                    }

                    let fields: [InspectorField] = [
                        InspectorField(label: "Kind", value: result.kind.rawValue),
                        InspectorField(label: "Language", value: result.language),
                        InspectorField(label: "Confidence", value: "\(Int(result.confidence * 100))%"),
                        InspectorField(label: "Engine", value: result.engineName)
                    ]
                    suggestionDetails[op.id] = (fields, result.reason, result.isSensitive, result.confidence, categoryName)

                    let forceReview = outcome.isNotSure || (result.isSensitive && sensitiveHandlingSetting == .askBeforeMoving)
                    let skipMove = result.isSensitive && sensitiveHandlingSetting == .neverTouch

                    if skipMove {
                        // Never touch sensitive files when configured, but surface in Private Vault
                    } else if forceReview {
                        notSureItems.append(
                            NotSureItem(
                                id: op.id,
                                file: file,
                                operation: op,
                                engineCandidates: outcome.engineCandidates,
                                isSensitive: result.isSensitive
                            )
                        )
                    } else if op.sourceURL.standardizedFileURL != op.destinationURL.standardizedFileURL {
                        rawSuggestions.append(op)
                        suggestions.append(op)
                    }

                    if selectedOperationID == nil {
                        selectedOperationID = op.id
                    }

                    if let searchIndex {
                        let doc = SearchDocument(
                            id: file.url.path,
                            path: file.url.path,
                            fileName: file.fileName,
                            kind: result.kind.rawValue,
                            category: categoryName,
                            sender: result.sender ?? "",
                            snippet: result.isSensitive ? "" : result.reason,
                            isSensitive: result.isSensitive
                        )
                        try? await searchIndex.index(document: doc)
                    }
                }
            }

            if let fileService {
                suggestions = try await fileService.plan(operations: rawSuggestions)
            }
            if selectedOperationID == nil {
                selectedOperationID = suggestions.first?.id ?? notSureItems.first?.id
            }

            await refreshCleanUpCandidates(in: folderURL)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func apply() async {
        guard let fileService, !isApplyingBatch else { return }

        // Prune any stale entries whose source file was moved/removed externally
        let liveSuggestions = suggestions.filter { FileManager.default.fileExists(atPath: $0.sourceURL.path) }
        if liveSuggestions.count != suggestions.count {
            suggestions = liveSuggestions
        }
        guard !liveSuggestions.isEmpty else { return }

        isApplyingBatch = true
        isBusy = true
        if !isDryRun && isSpatialMode {
            isAnimatingSort = true
            try? await Task.sleep(for: .milliseconds(850))
        }
        defer {
            isBusy = false
            isAnimatingSort = false
            isApplyingBatch = false
            lastApplyTimestamp = Date()
        }

        do {
            let result = try await fileService.apply(operations: suggestions, dryRun: isDryRun)
            canUndo = try await fileService.canUndo()
            if let undoLogStore {
                historyRecords = try await undoLogStore.allRecords().reversed()
            }
            errorMessage = nil

            if result.isDryRun {
                suggestions = result.plannedOperations
                showToast("Dry run: \(result.plannedOperations.count) operation(s) previewed.", canUndo: false)
            } else {
                if let licenseService {
                    _ = try? await licenseService.recordProcessedFiles(count: result.appliedCount)
                }
                if notificationsEnabled {
                    for op in result.plannedOperations {
                        let isSens = suggestionDetails[op.id]?.isSensitive ?? false
                        await notificationService.postRenameNotification(
                            oldName: op.oldName,
                            newName: op.newName,
                            isSensitive: isSens
                        )
                    }
                }
                cachedItemCount = await namingCache?.count ?? cachedItemCount
                showToast("Sorted \(result.appliedCount) file(s).", canUndo: true)
                let anySensitive = result.plannedOperations.contains { suggestionDetails[$0.id]?.isSensitive == true }
                let hudTitle = result.appliedCount == 1 && !anySensitive
                    ? "Sorted \(result.plannedOperations[0].newName)"
                    : "Sorted \(result.appliedCount) file(s)"
                let hudSubtitle = result.appliedCount == 1 && !anySensitive
                    ? "From \(result.plannedOperations[0].oldName) → \(result.plannedOperations[0].destinationFolderName)"
                    : "All changes can be undone"
                notchHUD.show(
                    title: hudTitle,
                    subtitle: hudSubtitle,
                    isSensitive: anySensitive,
                    canUndo: true
                ) { [weak self] in
                    guard let self else { return }
                    Task { await self.undo() }
                }
                await scanAndSuggest()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func undo(resolutions: [UUID: UndoConflictResolution] = [:]) async {
        guard let fileService else { return }

        isBusy = true
        defer { isBusy = false }

        do {
            let result = try await fileService.undoLastBatch(resolutions: resolutions)
            canUndo = try await fileService.canUndo()
            if let undoLogStore {
                historyRecords = try await undoLogStore.allRecords().reversed()
            }
            errorMessage = nil
            if let firstConflict = result.conflicts.first {
                pendingUndoConflict = firstConflict
                statusMessage = "Undo paused: conflict for \(firstConflict.record.originalName)."
            } else {
                pendingUndoConflict = nil
                showToast(
                    "Undid \(result.undoneCount) operation(s)" +
                        (result.skippedCount > 0 ? " (\(result.skippedCount) skipped)." : "."),
                    canUndo: false
                )
                await scanAndSuggest()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resolvePendingConflict(_ resolution: UndoConflictResolution) async {
        guard let conflict = pendingUndoConflict else { return }
        pendingUndoConflict = nil
        await undo(resolutions: [conflict.id: resolution])
    }

    func chooseLocationForConflict() async {
        guard let conflict = pendingUndoConflict else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Restore Destination Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let folderURL = panel.url else {
            return
        }

        let targetURL = folderURL.appendingPathComponent(conflict.record.originalName, isDirectory: false)
        await resolvePendingConflict(.chooseLocation(targetURL))
    }

    // MARK: - F6 FolderWatcher

    private func startWatcher(for folderURL: URL) async {
        if let existing = folderWatcher {
            await existing.stop()
        }

        let watcher = FolderWatcher(
            watchedURL: folderURL,
            mode: currentAutoSortMode,
            stabilityInterval: 3.0,
            quietHours: currentQuietHours(),
            onStableFiles: { [weak self] stableURLs in
                guard let self else { return }
                await self.handleStableWatcherFiles(stableURLs, rootURL: folderURL)
            }
        )
        self.folderWatcher = watcher

        if isWatcherPaused || autoSortModeSetting == .paused {
            await watcher.pause()
        }

        await watcher.start()
    }

    func syncWatcherConfiguration() async {
        guard let folderWatcher else {
            if let selectedFolderURL {
                await startWatcher(for: selectedFolderURL)
            }
            return
        }
        if isWatcherPaused || autoSortModeSetting == .paused {
            await folderWatcher.pause()
        } else {
            await folderWatcher.resume()
        }
    }

    private func currentQuietHours() -> QuietHours? {
        guard quietHoursEnabled else { return nil }
        let cal = Calendar.current
        let startHour = cal.component(.hour, from: quietHoursStart)
        let endHour = cal.component(.hour, from: quietHoursEnd)
        return QuietHours(startHour: startHour, endHour: endHour)
    }

    private func handleStableWatcherFiles(_ urls: [URL], rootURL: URL) async {
        guard !isWatcherPaused,
              autoSortModeSetting != .paused,
              !isApplyingBatch,
              Date().timeIntervalSince(lastApplyTimestamp) > 4.0,
              let fileService else {
            return
        }

        let fileManager = FileManager.default
        let eligibleURLs = urls.filter { url in
            let path = url.standardizedFileURL.path
            if path.contains("/Organized/") || path.contains("/Private/") {
                return false
            }
            var isDir: ObjCBool = false
            return fileManager.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
        }
        guard !eligibleURLs.isEmpty else { return }

        if autoSortModeSetting == .reviewFirst {
            await scanAndSuggest()
            return
        }

        var needsReviewRescan = false
        for url in eligibleURLs {
            let file = ScannedFile(
                url: url,
                relativePath: url.lastPathComponent,
                fileName: url.lastPathComponent,
                fileExtension: url.pathExtension
            )
            do {
                let outcome = try await suggester.suggestWithEngineDetails(for: file)
                let result = outcome.final

                if result.isSensitive {
                    needsReviewRescan = true
                    notchHUD.show(
                        title: "Private file queued for review",
                        subtitle: nil,
                        isSensitive: true,
                        canUndo: false,
                        onUndo: {}
                    )
                    await notificationService.postRenameNotification(
                        oldName: file.fileName,
                        newName: result.suggestedFileName,
                        isSensitive: true
                    )
                    continue
                }

                if autoSortModeSetting == .autoSortHighConfidence && outcome.isNotSure {
                    needsReviewRescan = true
                    continue
                }

                let folderName = "Organized/\(result.kind.folderName)"
                let op = SuggestedOperation(
                    sourceURL: file.url,
                    destinationURL: rootURL
                        .appendingPathComponent(folderName, isDirectory: true)
                        .appendingPathComponent(result.suggestedFileName, isDirectory: false),
                    oldName: file.fileName,
                    newName: result.suggestedFileName,
                    destinationFolderName: folderName
                )
                isApplyingBatch = true
                let batch = try await fileService.apply(operations: [op], dryRun: false)
                isApplyingBatch = false
                lastApplyTimestamp = Date()

                if batch.appliedCount > 0 {
                    canUndo = try await fileService.canUndo()
                    if let undoLogStore {
                        historyRecords = try await undoLogStore.allRecords().reversed()
                    }
                    showToast("Auto-sorted \(op.newName).", canUndo: true)
                    notchHUD.show(
                        title: "Auto-sorted \(op.newName)",
                        subtitle: "Moved to \(op.destinationFolderName)",
                        isSensitive: false,
                        canUndo: true
                    ) { [weak self] in
                        guard let self else { return }
                        Task { await self.undo() }
                    }
                    await notificationService.postRenameNotification(
                        oldName: op.oldName,
                        newName: op.newName,
                        isSensitive: false
                    )
                }
            } catch {
                isApplyingBatch = false
                logger.warning("Watcher processing failed: \(error.localizedDescription)")
            }
        }

        if needsReviewRescan {
            await scanAndSuggest()
        }
    }

    func performSearch() async {
        guard let searchIndex else {
            searchResults = []
            return
        }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        do {
            let results = try await searchIndex.search(query: trimmed, limit: 30)
            searchResults = results.map {
                SearchResultItem(
                    title: $0.fileName,
                    subtitle: $0.path,
                    url: URL(fileURLWithPath: $0.path),
                    category: $0.category
                )
            }
        } catch {
            searchResults = []
        }
    }

    func moveCleanUpCandidates(_ candidates: [Dewey.CleanUpCandidate]) async {
        guard let fileService, let folderURL = selectedFolderURL, !candidates.isEmpty else { return }
        let coreCandidates = candidates.compactMap { coreCleanUpMap[$0.id] }
        guard !coreCandidates.isEmpty else { return }

        isBusy = true
        defer { isBusy = false }

        do {
            let ops = await cleanUpService.planDuplicateMoves(from: coreCandidates, rootURL: folderURL)
            let result = try await fileService.apply(operations: ops, dryRun: false)
            canUndo = try await fileService.canUndo()
            if let undoLogStore {
                historyRecords = try await undoLogStore.allRecords().reversed()
            }
            showToast("Moved \(result.appliedCount) item(s) safely.", canUndo: true)
            await refreshCleanUpCandidates(in: folderURL)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearCache() {
        Task {
            await extractionCache?.removeAll()
            await namingCache?.removeAll()
            cachedItemCount = 0
            showToast("Cleared content & naming cache.", canUndo: false)
        }
    }

    private func loadSavedSettings() async {
        let loaded = (try? await settingsStore.load()) ?? DeweySettings()
        includeAmountInNames = loaded.includeAmountInNames
        dateAtStart = loaded.dateAtStart
        quietHoursEnabled = loaded.quietHoursEnabled
        notificationsEnabled = loaded.notificationsEnabled
        launchAtLogin = loaded.launchAtLogin
        if let icon = MenuBarIconStyleSetting(rawValue: loaded.iconStyle) {
            iconStyleSetting = icon
        }
        if let rawSensitive = UserDefaults.standard.string(forKey: "dewey.sensitiveHandling"),
           let sens = SensitiveHandlingSetting(rawValue: rawSensitive) {
            sensitiveHandlingSetting = sens
        }
        rebuildSuggester()
    }

    private func persistSettingsAndRebuildSuggester() {
        rebuildSuggester()
        persistSettings()
    }

    private func rebuildSuggester() {
        let options = NamingStyleOptions(
            dateAtStart: dateAtStart,
            includeAmount: includeAmountInNames,
            titleCase: useTitleCase
        )
        self.suggester = ConsensusNamingEngine(
            extractor: ContentExtractor(cache: extractionCache ?? ExtractionCache()),
            namingCache: namingCache,
            options: options
        )
    }

    private func persistSettings() {
        let cal = Calendar.current
        let settings = DeweySettings(
            autoSortModeRaw: currentAutoSortMode.rawValue,
            quietHoursEnabled: quietHoursEnabled,
            quietHoursStartHour: cal.component(.hour, from: quietHoursStart),
            quietHoursEndHour: cal.component(.hour, from: quietHoursEnd),
            preferredLanguage: "system",
            includeAmountInNames: includeAmountInNames,
            dateAtStart: dateAtStart,
            launchAtLogin: launchAtLogin,
            notificationsEnabled: notificationsEnabled,
            iconStyle: iconStyleSetting.rawValue,
            useExistingFolders: false
        )
        Task {
            try? await settingsStore.save(settings)
        }
    }

    func exportSettingsData() {
        Task {
            let data = try? await settingsStore.exportData()
            guard let data else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "dewey-settings.json"
            if panel.runModal() == .OK, let url = panel.url {
                try? data.write(to: url, options: .atomic)
                showToast("Exported settings.", canUndo: false)
            }
        }
    }

    func resetAllData() {
        Task {
            try? await settingsStore.resetAllData()
            await extractionCache?.removeAll()
            await namingCache?.removeAll()
            bookmarkStore.clearBookmark()
            selectedFolderURL = nil
            managedFolders = []
            suggestions = []
            notSureItems = []
            showToast("Settings and folder bookmarks reset.", canUndo: false)
        }
    }

    func completeOnboarding() {
        UserDefaults.standard.set(true, forKey: "dewey.hasCompletedOnboarding")
        showOnboarding = false
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toastMessage = nil
        toastShowsUndo = false
    }

    private func showToast(_ message: String, canUndo: Bool) {
        toastDismissTask?.cancel()
        statusMessage = message
        toastMessage = message
        toastShowsUndo = canUndo
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
            self?.toastShowsUndo = false
        }
    }

    private func refreshCleanUpCandidates(in folderURL: URL) async {
        do {
            let duplicates = try await cleanUpService.findExactDuplicates(in: folderURL)
            let installers = try await cleanUpService.scanInstallers(in: folderURL)
            let screenshots = try await cleanUpService.scanOldScreenshots(in: folderURL)
            let found = duplicates + installers + screenshots
            var map: [UUID: Core.CleanUpCandidate] = [:]
            var viewCandidates: [Dewey.CleanUpCandidate] = []
            for item in found {
                let id = item.id
                map[id] = item
                let category: CleanUpCategory
                let reason: String
                switch item.kind {
                case .exactDuplicate(let orig, _, _, _):
                    category = .duplicate
                    reason = "Exact duplicate of \(orig.lastPathComponent)"
                case .installerWithInstalledApp(_, let appName, _, _):
                    category = .installer
                    reason = "\(appName) is already installed in /Applications"
                case .oldScreenshot(_, let days, _):
                    category = .oldScreenshot
                    reason = "Screenshot is \(days) days old"
                case .largeOrUntouched(_, _, let days):
                    category = .oldScreenshot
                    reason = "Untouched for \(days) days"
                }
                viewCandidates.append(
                    Dewey.CleanUpCandidate(
                        id: id,
                        url: item.fileURL,
                        category: category,
                        byteSize: item.fileSize,
                        modifiedAt: Date(),
                        reason: reason
                    )
                )
            }
            coreCleanUpMap = map
            cleanUpCandidates = viewCandidates
        } catch {
            cleanUpCandidates = []
        }
    }

    @discardableResult
    private func activateSecurityScopedFolder(_ url: URL) -> Bool {
        if let previous = activeSecurityScopedURL {
            previous.stopAccessingSecurityScopedResource()
        }
        let started = url.startAccessingSecurityScopedResource()
        activeSecurityScopedURL = url
        selectedFolderURL = url
        if !managedFolders.contains(url) {
            managedFolders.append(url)
        }
        return started || FileManager.default.isReadableFile(atPath: url.path)
    }
}
