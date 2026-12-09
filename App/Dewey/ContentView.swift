import AppKit
import Core
import SwiftUI

struct ContentView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNamespace
    @Namespace private var sidebarNamespace
    @State private var previewSheetURL: URL?

    var body: some View {
        NavigationSplitView {
            botanicalSidebar
                .navigationSplitViewColumnWidth(min: 205, ideal: 230)
        } detail: {
            detailContent
                .background(DeweyTheme.canvasBackground)
        }
        .tint(DeweyTheme.forestSage)
        .task {
            await viewModel.initialize()
        }
        .sheet(isPresented: $viewModel.isSearchPresented) {
            SearchCommandBarView(
                query: $viewModel.searchQuery,
                results: viewModel.searchResults,
                onSelect: { item in
                    viewModel.isSearchPresented = false
                    if let url = item.url {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                },
                onDismiss: {
                    viewModel.isSearchPresented = false
                }
            )
            .onChange(of: viewModel.searchQuery) { _, _ in
                Task { await viewModel.performSearch() }
            }
        }
        .sheet(isPresented: $viewModel.showOnboarding) {
            OnboardingView(
                selectedFolderURL: $viewModel.selectedFolderURL,
                selectedNamingStyle: $viewModel.onboardingNamingStyle,
                enabledCategories: $viewModel.onboardingCategories,
                autoSortEnabled: $viewModel.onboardingAutoSort,
                onChooseFolder: {
                    Task { await viewModel.chooseFolder() }
                },
                onComplete: {
                    viewModel.completeOnboarding()
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { previewSheetURL != nil },
            set: { if !$0 { previewSheetURL = nil } }
        )) {
            if let previewSheetURL {
                FileQuickLookSheet(url: previewSheetURL) {
                    self.previewSheetURL = nil
                }
            }
        }
        .confirmationDialog(
            "Undo Conflict",
            isPresented: Binding(
                get: { viewModel.pendingUndoConflict != nil },
                set: { if !$0 { viewModel.pendingUndoConflict = nil } }
            ),
            presenting: viewModel.pendingUndoConflict
        ) { _ in
            Button("Restore with Numbered Name") {
                Task { await viewModel.resolvePendingConflict(.restoreWithNumberedName) }
            }
            Button("Choose Location…") {
                Task { await viewModel.chooseLocationForConflict() }
            }
            Button("Skip", role: .cancel) {
                Task { await viewModel.resolvePendingConflict(.skip) }
            }
        } message: { conflict in
            switch conflict.reason {
            case .destinationOccupied:
                Text("'\(conflict.record.originalName)' already exists at its original location.")
            case .movedFileMissing:
                Text("'\(conflict.record.destinationPath)' could not be found to undo.")
            }
        }
    }

    // MARK: - Botanical Sidebar

    private var botanicalSidebar: some View {
        VStack(spacing: 12) {
            Button {
                viewModel.isSearchPresented = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.secondaryText)
                    Text("Find a file by what it is")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.secondaryText)
                    Spacer()
                    Text("⌘K")
                        .font(.caption2.monospaced())
                        .foregroundStyle(DeweyTheme.secondaryText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(DeweyTheme.cardBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(DeweyTheme.cardBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.top, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sidebarSection("Workspace") {
                        sidebarRow(.inbox, badge: viewModel.suggestions.count + viewModel.notSureItems.count, accent: DeweyTheme.forestSage)
                        sidebarRow(.folders, badge: viewModel.managedFolders.count, accent: DeweyTheme.forestSage)
                    }

                    sidebarSection("Activity") {
                        sidebarRow(.history, badge: viewModel.historyRecords.count, accent: DeweyTheme.forestSage)
                        sidebarRow(.cleanUp, badge: viewModel.cleanUpCandidates.count, accent: DeweyTheme.terracotta)
                        sidebarRow(.privateVault, badge: viewModel.privateFiles.count, accent: DeweyTheme.terracotta)
                        sidebarRow(.search, badge: 0, accent: DeweyTheme.forestSage)
                    }

                    sidebarSection("System") {
                        sidebarRow(.settings, badge: 0, accent: DeweyTheme.forestSage)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }

            VStack(spacing: 10) {
                Button {
                    Task { await viewModel.chooseFolder() }
                } label: {
                    HStack {
                        Image(systemName: "plus")
                        Text("Add Folder…")
                        Spacer()
                    }
                    .font(.callout)
                    .foregroundStyle(DeweyTheme.forestSage)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Auto-sort", systemImage: "bolt.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(DeweyTheme.primaryText)
                        Text(viewModel.isWatcherPaused ? "Paused" : "Active")
                            .font(.caption2)
                            .foregroundStyle(DeweyTheme.secondaryText)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { !viewModel.isWatcherPaused },
                        set: { viewModel.isWatcherPaused = !$0 }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
                .padding(10)
                .background(DeweyTheme.cardBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DeweyTheme.cardBorder, lineWidth: 1)
                )

                HStack(spacing: 6) {
                    Image(systemName: "leaf.fill")
                        .font(.caption2)
                        .foregroundStyle(DeweyTheme.forestSage)
                    Text("100% On-Device Naming")
                        .font(.caption2)
                        .foregroundStyle(DeweyTheme.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .background(DeweyTheme.sidebarBackground)
    }

    private func sidebarSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(DeweyTheme.secondaryText)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
            content()
        }
    }

    private func sidebarRow(_ section: SidebarSection, badge: Int, accent: Color) -> some View {
        let isSelected = viewModel.selectedSection == section

        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                viewModel.selectedSection = section
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? accent : DeweyTheme.secondaryText)
                    .frame(width: 18)

                Text(section.title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? DeweyTheme.primaryText : DeweyTheme.secondaryText)

                Spacer()

                if badge > 0 {
                    Text("\(badge)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accent.opacity(isSelected ? 0.28 : 0.16), in: Capsule())
                        .foregroundStyle(accent)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(accent.opacity(0.35), lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "sidebarSelection", in: sidebarNamespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Content

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.selectedSection {
        case .inbox:
            folderWorkspaceView
        case .folders:
            FoldersView(
                managedFolders: viewModel.managedFolders,
                selectedFolderURL: viewModel.selectedFolderURL,
                onSelectFolder: { url in
                    viewModel.selectedFolderURL = url
                    Task { await viewModel.scanAndSuggest() }
                },
                onAddFolder: {
                    Task { await viewModel.chooseFolder() }
                },
                onRemoveFolder: { url in
                    viewModel.removeManagedFolder(url)
                },
                onRescan: {
                    Task { await viewModel.scanAndSuggest() }
                },
                onOpenInbox: {
                    viewModel.selectedSection = .inbox
                }
            )
        case .history:
            HistoryView(
                records: viewModel.historyRecords,
                isBusy: viewModel.isBusy,
                onUndoRecord: { _ in
                    Task { await viewModel.undo() }
                },
                onUndoBatch: { _ in
                    Task { await viewModel.undo() }
                }
            )
        case .search:
            SearchCommandBarView(
                query: $viewModel.searchQuery,
                results: viewModel.searchResults,
                onSelect: { item in
                    if let url = item.url {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                },
                onDismiss: {}
            )
            .onChange(of: viewModel.searchQuery) { _, _ in
                Task { await viewModel.performSearch() }
            }
        case .cleanUp:
            CleanUpView(
                candidates: viewModel.cleanUpCandidates,
                isBusy: viewModel.isBusy,
                onRescan: {
                    Task { await viewModel.scanAndSuggest() }
                },
                onMoveDuplicatesToFolder: { items in
                    Task { await viewModel.moveCleanUpCandidates(items) }
                },
                onMoveSelectedToFolder: { items in
                    Task { await viewModel.moveCleanUpCandidates(items) }
                }
            )
        case .privateVault:
            PrivateVaultView(
                items: viewModel.privateFiles,
                onRevealInFinder: { file in
                    NSWorkspace.shared.activateFileViewerSelecting([file.url])
                }
            )
        case .settings:
            SettingsView(
                managedFolders: $viewModel.managedFolders,
                useTitleCase: $viewModel.useTitleCase,
                includeAmountInNames: $viewModel.includeAmountInNames,
                dateAtStart: $viewModel.dateAtStart,
                autoSortMode: $viewModel.autoSortModeSetting,
                quietHoursEnabled: $viewModel.quietHoursEnabled,
                quietHoursStart: $viewModel.quietHoursStart,
                quietHoursEnd: $viewModel.quietHoursEnd,
                notificationsEnabled: $viewModel.notificationsEnabled,
                sensitiveHandling: $viewModel.sensitiveHandlingSetting,
                launchAtLogin: $viewModel.launchAtLogin,
                iconStyle: $viewModel.iconStyleSetting,
                cacheCount: viewModel.cachedItemCount,
                onAddFolder: {
                    Task { await viewModel.chooseFolder() }
                },
                onRemoveFolder: { url in
                    viewModel.removeManagedFolder(url)
                },
                onClearCache: {
                    viewModel.clearCache()
                },
                onShowOnboarding: {
                    viewModel.showOnboarding = true
                },
                onExportData: {
                    viewModel.exportSettingsData()
                },
                onResetData: {
                    viewModel.resetAllData()
                }
            )
        }
    }

    // MARK: - Folder Workspace (Spatial Canvas + Review List + Inspector)

    private var folderWorkspaceView: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                botanicalHeroHeader
                Divider()
                if viewModel.selectedFolderURL != nil {
                    workspaceControlBar
                    Divider()
                }
                HStack(spacing: 0) {
                    Group {
                        if viewModel.selectedFolderURL == nil {
                            emptyFolderState
                        } else if viewModel.isSpatialMode {
                            SpatialSortingCanvas(
                                folderName: viewModel.selectedFolderURL?.lastPathComponent ?? "Folder",
                                readyItems: viewModel.suggestions,
                                notSureItems: viewModel.notSureItems,
                                duplicateCount: viewModel.cleanUpCandidates.filter { $0.category == .duplicate }.count,
                                isAnimatingSort: viewModel.isAnimatingSort,
                                isScanning: viewModel.isBusy && viewModel.scanProgressTotal > 0,
                                onSelectCategory: { category in
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                                        viewModel.selectedCategoryFilter = category
                                        viewModel.isSpatialMode = false
                                    }
                                },
                                onSelectOperation: { id in
                                    viewModel.selectedOperationID = id
                                },
                                onOpenCleanUp: {
                                    viewModel.selectedSection = .cleanUp
                                }
                            )
                        } else {
                            unifiedPreviewList
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Divider()
                    InspectorPane(
                        operation: viewModel.selectedOperation,
                        extractedFields: viewModel.selectedInspectorFields,
                        reason: viewModel.selectedInspectorReason
                    )
                    .frame(width: 290)
                    .background(DeweyTheme.cardBackground.opacity(0.6))
                }
            }

            if let toast = viewModel.toastMessage {
                floatingUndoToast(message: toast, showUndo: viewModel.toastShowsUndo)
                    .padding(.bottom, 18)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity)
                    )
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: viewModel.toastMessage)
    }

    private var botanicalHeroHeader: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "leaf.fill")
                            .font(.caption)
                            .foregroundStyle(DeweyTheme.forestSage)
                        Text("DEWEY")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.2)
                            .foregroundStyle(DeweyTheme.secondaryText)
                    }

                    if let folderURL = viewModel.selectedFolderURL {
                        Text("Your \(folderURL.lastPathComponent), ready to sort")
                            .font(.system(size: 24, weight: .semibold, design: .serif))
                            .foregroundStyle(DeweyTheme.primaryText)

                        HStack(spacing: 8) {
                            Circle()
                                .fill(DeweyTheme.forestSage)
                                .frame(width: 6, height: 6)
                            Text("\(viewModel.suggestions.count + viewModel.notSureItems.count) files")
                                .font(.caption.weight(.medium))
                            Text("•")
                                .foregroundStyle(.tertiary)
                            Text("\(viewModel.suggestions.count) ready")
                                .font(.caption)
                                .foregroundStyle(DeweyTheme.forestSage)
                                .contentTransition(.numericText())
                            Text("•")
                                .foregroundStyle(.tertiary)
                            Text("\(viewModel.notSureItems.count) need review")
                                .font(.caption)
                                .foregroundStyle(DeweyTheme.terracotta)
                                .contentTransition(.numericText())
                        }
                    } else {
                        Text("Calm, On-Device File Organization")
                            .font(.system(size: 24, weight: .semibold, design: .serif))
                            .foregroundStyle(DeweyTheme.primaryText)
                    }
                }

                Spacer()

                Button {
                    Task { await viewModel.chooseFolder() }
                } label: {
                    Label("Folder…", systemImage: "folder")
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await viewModel.scanAndSuggest() }
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.selectedFolderURL == nil || viewModel.isBusy)

                Toggle("Dry Run", isOn: $viewModel.isDryRun)
                    .toggleStyle(.checkbox)

                Button {
                    Task { await viewModel.undo() }
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .disabled(!viewModel.canUndo || viewModel.isBusy)

                Button {
                    Task { await viewModel.apply() }
                } label: {
                    Label(
                        viewModel.isDryRun
                            ? "Preview \(viewModel.suggestions.count) Files"
                            : "Sort \(viewModel.suggestions.count) Files",
                        systemImage: "leaf.fill"
                    )
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(DeweyTheme.forestSage)
                .clipShape(Capsule())
                .disabled(viewModel.suggestions.isEmpty || viewModel.isBusy)
            }

            if viewModel.isBusy && viewModel.scanProgressTotal > 0 {
                HStack(spacing: 10) {
                    ProgressView(
                        value: Double(viewModel.scanProgressCurrent),
                        total: Double(max(1, viewModel.scanProgressTotal))
                    )
                    .progressViewStyle(.linear)
                    .tint(DeweyTheme.forestSage)
                    Text("Reading \(viewModel.scanProgressCurrent) of \(viewModel.scanProgressTotal)…")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(DeweyTheme.secondaryText)
                }
                .transition(.opacity)
            }

            if let error = viewModel.errorMessage {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.terracotta)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(DeweyTheme.canvasBackground)
    }

    private var workspaceControlBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Picker("View", selection: $viewModel.isSpatialMode) {
                    Label("Canvas", systemImage: "square.grid.2x2").tag(true)
                    Label("Review List", systemImage: "list.bullet").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)

                if !viewModel.isSpatialMode {
                    HStack(spacing: 4) {
                        ForEach(ReviewFilter.allCases) { filter in
                            let isSelected = viewModel.reviewFilter == filter
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                                    viewModel.reviewFilter = filter
                                }
                            } label: {
                                Text(filterLabel(for: filter))
                                    .font(.caption.weight(isSelected ? .semibold : .regular))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background {
                                        if isSelected {
                                            Capsule()
                                                .fill(DeweyTheme.forestSage.opacity(0.18))
                                                .matchedGeometryEffect(id: "reviewFilterPill", in: filterNamespace)
                                        }
                                    }
                                    .foregroundStyle(isSelected ? DeweyTheme.forestSage : DeweyTheme.secondaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(DeweyTheme.cardBackground, in: Capsule())
                }

                Spacer()

                if !viewModel.notSureItems.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                            viewModel.approveAllNotSure()
                        }
                    } label: {
                        Label("Approve Best (\(viewModel.notSureItems.count))", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(DeweyTheme.forestSage)
                    .controlSize(.small)
                }
            }

            if !viewModel.isSpatialMode && !viewModel.categoryCounts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(title: "All Categories", count: nil, isSelected: viewModel.selectedCategoryFilter == nil) {
                            viewModel.selectedCategoryFilter = nil
                        }
                        ForEach(viewModel.categoryCounts, id: \.name) { entry in
                            categoryChip(
                                title: entry.name,
                                count: entry.count,
                                isSelected: viewModel.selectedCategoryFilter == entry.name
                            ) {
                                viewModel.selectedCategoryFilter = (viewModel.selectedCategoryFilter == entry.name) ? nil : entry.name
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(DeweyTheme.canvasBackground)
    }

    private var emptyFolderState: some View {
        VStack(spacing: 14) {
            Image(systemName: "leaf.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(DeweyTheme.forestSage)
            Text("Choose a Folder to Begin")
                .font(.system(.title2, design: .serif).weight(.semibold))
                .foregroundStyle(DeweyTheme.primaryText)
            Text("Select Downloads, Desktop, or any folder to preview smart names and spatial categories.")
                .font(.callout)
                .foregroundStyle(DeweyTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button {
                Task { await viewModel.chooseFolder() }
            } label: {
                Label("Choose Folder…", systemImage: "folder.fill")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(DeweyTheme.forestSage)
            .clipShape(Capsule())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DeweyTheme.canvasBackground)
    }

    private func filterLabel(for filter: ReviewFilter) -> String {
        switch filter {
        case .all:
            return "All (\(viewModel.suggestions.count + viewModel.notSureItems.count))"
        case .ready:
            return "Ready (\(viewModel.suggestions.count))"
        case .needsReview:
            return "Needs Review (\(viewModel.notSureItems.count))"
        case .privateItems:
            return "Private (\(viewModel.privateFiles.count))"
        }
    }

    private func categoryChip(title: String, count: Int?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if let count {
                    Text("\(count)")
                        .foregroundStyle(DeweyTheme.secondaryText)
                }
            }
            .font(.caption2.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                isSelected ? DeweyTheme.forestSage.opacity(0.18) : DeweyTheme.cardBackground,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(isSelected ? DeweyTheme.forestSage.opacity(0.5) : DeweyTheme.cardBorder, lineWidth: 1)
            )
            .foregroundStyle(isSelected ? DeweyTheme.forestSage : DeweyTheme.primaryText)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var unifiedPreviewList: some View {
        if viewModel.filteredSuggestions.isEmpty && viewModel.filteredNotSureItems.isEmpty {
            ContentUnavailableView(
                "Everything Looks Tidy",
                systemImage: "checkmark.seal.fill",
                description: Text("No pending renames or moves match the current filter.")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.filteredSuggestions) { op in
                        readyOperationCard(op)
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
                    }

                    ForEach(viewModel.filteredNotSureItems) { item in
                        notSureOperationCard(item)
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity, removal: .scale(scale: 0.96).combined(with: .opacity)))
                    }
                }
                .padding(16)
            }
            .background(DeweyTheme.canvasBackground)
        }
    }

    private func readyOperationCard(_ op: SuggestedOperation) -> some View {
        let isSelected = viewModel.selectedOperation?.id == op.id
        let isSensitive = viewModel.suggestionDetails[op.id]?.isSensitive ?? false

        return HStack(spacing: 12) {
            Image(systemName: iconName(for: op.oldName, isSensitive: isSensitive))
                .font(.title3)
                .foregroundStyle(isSensitive ? DeweyTheme.terracotta : DeweyTheme.forestSage)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(op.oldName)
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(DeweyTheme.forestSage)

                    TextField(
                        "New Name",
                        text: Binding(
                            get: { op.newName },
                            set: { viewModel.updateSuggestedName(id: op.id, newName: $0) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(DeweyTheme.primaryText)
                }

                HStack(spacing: 6) {
                    Image(systemName: isSensitive ? "lock.fill" : "folder")
                        .font(.caption2)
                        .foregroundStyle(isSensitive ? DeweyTheme.terracotta : DeweyTheme.secondaryText)

                    TextField(
                        "Destination",
                        text: Binding(
                            get: { op.destinationFolderName },
                            set: { viewModel.updateDestinationFolder(id: op.id, folderName: $0) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
                }
            }

            Spacer()

            Text("Ready")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(DeweyTheme.forestSage.opacity(0.15), in: Capsule())
                .foregroundStyle(DeweyTheme.forestSage)

            Button {
                previewSheetURL = op.sourceURL
            } label: {
                Image(systemName: "eye")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.forestSage)
            }
            .buttonStyle(.plain)
            .help("Preview file")

            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                    viewModel.skipItem(id: op.id)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
            }
            .buttonStyle(.plain)
            .help("Skip this file")
        }
        .padding(12)
        .botanicalCard(isSelected: isSelected, accent: isSensitive ? DeweyTheme.terracotta : DeweyTheme.forestSage, cornerRadius: 12)
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectedOperationID = op.id
        }
    }

    private func notSureOperationCard(_ item: NotSureItem) -> some View {
        let isSelected = viewModel.selectedOperation?.id == item.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: iconName(for: item.file.fileName, isSensitive: item.isSensitive))
                    .font(.title3)
                    .foregroundStyle(DeweyTheme.terracotta)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.file.fileName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(DeweyTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.operation.destinationFolderName)
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.secondaryText)
                }

                Spacer()

                Text(item.isSensitive ? "Private" : "Needs Review")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(DeweyTheme.terracotta.opacity(0.16), in: Capsule())
                    .foregroundStyle(DeweyTheme.terracotta)

                Button {
                    previewSheetURL = item.file.url
                } label: {
                    Image(systemName: "eye")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.forestSage)
                }
                .buttonStyle(.plain)
                .help("Preview file")

                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                        viewModel.skipItem(id: item.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Skip this file")
            }

            Divider()

            VStack(spacing: 6) {
                ForEach(item.engineCandidates, id: \.engineName) { candidate in
                    HStack(spacing: 8) {
                        Text(candidate.engineName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(DeweyTheme.secondaryText)
                            .frame(width: 130, alignment: .leading)

                        Text(candidate.suggestedFileName)
                            .font(.caption)
                            .foregroundStyle(DeweyTheme.primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer()

                        Text("\(candidate.kind.rawValue) • \(Int(candidate.confidence * 100))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(DeweyTheme.secondaryText)

                        Button("Accept") {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                                viewModel.acceptNotSureSuggestion(itemID: item.id, candidate: candidate)
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(DeweyTheme.forestSage)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
        .botanicalCard(isSelected: isSelected, accent: DeweyTheme.terracotta, cornerRadius: 12)
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectedOperationID = item.id
        }
    }

    private func floatingUndoToast(message: String, showUndo: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "leaf.circle.fill")
                .foregroundStyle(DeweyTheme.forestSage)
            Text(message)
                .font(.callout.weight(.medium))
                .foregroundStyle(DeweyTheme.primaryText)
            if showUndo && viewModel.canUndo {
                Button("Undo") {
                    viewModel.dismissToast()
                    Task { await viewModel.undo() }
                }
                .buttonStyle(.borderedProminent)
                .tint(DeweyTheme.forestSage)
                .controlSize(.small)
            }
            Button {
                viewModel.dismissToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DeweyTheme.cardBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(DeweyTheme.cardBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.15), radius: 12, y: 4)
    }

    private func iconName(for fileName: String, isSensitive: Bool) -> String {
        if isSensitive { return "lock.doc.fill" }
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext.fill"
        case "png", "jpg", "jpeg", "heic", "webp": return "photo.fill"
        case "mp4", "mov", "m4a", "mp3", "wav": return "play.rectangle.fill"
        case "zip", "tar", "gz", "7z": return "archivebox.fill"
        case "dmg", "pkg": return "shippingbox.fill"
        case "csv", "xlsx": return "tablecells.fill"
        case "md", "txt", "docx": return "doc.text.fill"
        default: return "doc.fill"
        }
    }
}
