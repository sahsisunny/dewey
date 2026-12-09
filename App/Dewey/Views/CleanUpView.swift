import AppKit
import Core
import SwiftUI

public enum CleanUpCategory: String, CaseIterable, Identifiable, Sendable {
    case duplicate = "Duplicates"
    case installer = "Installers"
    case oldScreenshot = "Old Screenshots"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .duplicate: "doc.on.doc.fill"
        case .installer: "shippingbox.fill"
        case .oldScreenshot: "camera.viewfinder"
        }
    }

    public var accentColor: Color {
        switch self {
        case .duplicate: DeweyTheme.terracotta
        case .installer: DeweyTheme.forestSage
        case .oldScreenshot: DeweyTheme.softSage
        }
    }
}

public struct CleanUpCandidate: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let category: CleanUpCategory
    public let byteSize: Int64
    public let modifiedAt: Date
    public let reason: String

    public init(
        id: UUID = UUID(),
        url: URL,
        category: CleanUpCategory,
        byteSize: Int64,
        modifiedAt: Date,
        reason: String
    ) {
        self.id = id
        self.url = url
        self.category = category
        self.byteSize = byteSize
        self.modifiedAt = modifiedAt
        self.reason = reason
    }
}

public struct CleanUpView: View {
    public let candidates: [CleanUpCandidate]
    public let isBusy: Bool
    public let onRescan: () -> Void
    public let onMoveDuplicatesToFolder: ([CleanUpCandidate]) -> Void
    public let onMoveSelectedToFolder: ([CleanUpCandidate]) -> Void

    @State private var selectedIDs: Set<UUID> = []
    @State private var selectedCategory: CleanUpCategory?
    @State private var previewURL: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNamespace

    public init(
        candidates: [CleanUpCandidate] = [],
        isBusy: Bool = false,
        onRescan: @escaping () -> Void = {},
        onMoveDuplicatesToFolder: @escaping ([CleanUpCandidate]) -> Void = { _ in },
        onMoveSelectedToFolder: @escaping ([CleanUpCandidate]) -> Void = { _ in }
    ) {
        self.candidates = candidates
        self.isBusy = isBusy
        self.onRescan = onRescan
        self.onMoveDuplicatesToFolder = onMoveDuplicatesToFolder
        self.onMoveSelectedToFolder = onMoveSelectedToFolder
    }

    public var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider()
            summaryCardsBar
            Divider()
            filterAndActionBar
            Divider()

            if visibleCandidates.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(visibleCandidates) { candidate in
                            candidateCard(candidate)
                        }
                    }
                    .padding(16)
                }
            }

            Divider()
            footerBar
        }
        .background(DeweyTheme.canvasBackground)
        .sheet(isPresented: Binding(
            get: { previewURL != nil },
            set: { if !$0 { previewURL = nil } }
        )) {
            if let previewURL {
                FileQuickLookSheet(url: previewURL) {
                    self.previewURL = nil
                }
            }
        }
    }

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.terracotta)
                    Text("CLEAN UP")
                        .font(.caption2.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(DeweyTheme.secondaryText)
                }

                Text("Declutter Safely")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(DeweyTheme.primaryText)

                Text("\(candidates.count) candidate(s) • \(ByteCountFormatter.string(fromByteCount: totalBytes(candidates), countStyle: .file)) movable")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
            }

            Spacer()

            Button {
                onRescan()
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(isBusy)

            Button {
                onMoveDuplicatesToFolder(duplicateCandidates)
            } label: {
                Label("Move Duplicates (\(duplicateCandidates.count))", systemImage: "doc.on.doc.fill")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(DeweyTheme.forestSage)
            .clipShape(Capsule())
            .disabled(duplicateCandidates.isEmpty || isBusy)

            Button {
                let selected = candidates.filter { selectedIDs.contains($0.id) }
                onMoveSelectedToFolder(selected)
            } label: {
                Label("Move Selected (\(selectedIDs.count))", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            .tint(DeweyTheme.forestSage)
            .disabled(selectedIDs.isEmpty || isBusy)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var summaryCardsBar: some View {
        HStack(spacing: 12) {
            ForEach(CleanUpCategory.allCases) { category in
                let items = candidates.filter { $0.category == category }
                let isSelected = selectedCategory == category
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                        selectedCategory = isSelected ? nil : category
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: category.systemImage)
                            .font(.title3)
                            .foregroundStyle(category.accentColor)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DeweyTheme.primaryText)
                            Text("\(items.count) • \(ByteCountFormatter.string(fromByteCount: totalBytes(items), countStyle: .file))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(DeweyTheme.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .botanicalCard(isSelected: isSelected, accent: category.accentColor, cornerRadius: 12)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var filterAndActionBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                filterPill(title: "All (\(candidates.count))", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(CleanUpCategory.allCases) { category in
                    let count = candidates.filter { $0.category == category }.count
                    filterPill(title: "\(category.rawValue) (\(count))", isSelected: selectedCategory == category) {
                        selectedCategory = category
                    }
                }
            }
            .padding(3)
            .background(DeweyTheme.cardBackground, in: Capsule())

            Spacer()

            if !visibleCandidates.isEmpty {
                Button(selectedIDs.count == visibleCandidates.count ? "Deselect All" : "Select All") {
                    if selectedIDs.count == visibleCandidates.count {
                        selectedIDs.removeAll()
                    } else {
                        selectedIDs = Set(visibleCandidates.map(\.id))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func filterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                action()
            }
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(DeweyTheme.forestSage.opacity(0.18))
                            .matchedGeometryEffect(id: "cleanUpFilterPill", in: filterNamespace)
                    }
                }
                .foregroundStyle(isSelected ? DeweyTheme.forestSage : DeweyTheme.secondaryText)
        }
        .buttonStyle(.plain)
    }

    private func candidateCard(_ candidate: CleanUpCandidate) -> some View {
        let isSelected = selectedIDs.contains(candidate.id)

        return HStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: { isSelected },
                set: { checked in
                    if checked {
                        selectedIDs.insert(candidate.id)
                    } else {
                        selectedIDs.remove(candidate.id)
                    }
                }
            )) {
                EmptyView()
            }
            .toggleStyle(.checkbox)

            Image(systemName: candidate.category.systemImage)
                .font(.title3)
                .foregroundStyle(candidate.category.accentColor)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.url.lastPathComponent)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(DeweyTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(candidate.reason)
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            Text(candidate.category.rawValue)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(candidate.category.accentColor.opacity(0.16), in: Capsule())
                .foregroundStyle(candidate.category.accentColor)

            Text(ByteCountFormatter.string(fromByteCount: candidate.byteSize, countStyle: .file))
                .font(.caption.monospacedDigit())
                .foregroundStyle(DeweyTheme.secondaryText)
                .frame(width: 72, alignment: .trailing)

            Button {
                previewURL = candidate.url
            } label: {
                Image(systemName: "eye")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.forestSage)
            }
            .buttonStyle(.plain)
            .help("Preview file")

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([candidate.url])
            } label: {
                Image(systemName: "folder")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
        }
        .padding(12)
        .botanicalCard(isSelected: isSelected, accent: candidate.category.accentColor, cornerRadius: 12)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelected {
                selectedIDs.remove(candidate.id)
            } else {
                selectedIDs.insert(candidate.id)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "leaf.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(DeweyTheme.forestSage)
            Text("Nothing to Clean Up")
                .font(.system(.title3, design: .serif).weight(.semibold))
                .foregroundStyle(DeweyTheme.primaryText)
            Text("No duplicate files, installed disk image installers, or old screenshots were detected.")
                .font(.callout)
                .foregroundStyle(DeweyTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerBar: some View {
        HStack {
            Label("Safe mode: Clean Up only moves items to a folder and never deletes files.", systemImage: "shield.checkmark.fill")
                .font(.caption)
                .foregroundStyle(DeweyTheme.forestSage)
            Spacer()
            Text("\(visibleCandidates.count) candidate(s)")
                .font(.caption)
                .foregroundStyle(DeweyTheme.secondaryText)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var visibleCandidates: [CleanUpCandidate] {
        guard let selectedCategory else { return candidates }
        return candidates.filter { $0.category == selectedCategory }
    }

    private var duplicateCandidates: [CleanUpCandidate] {
        candidates.filter { $0.category == .duplicate }
    }

    private func totalBytes(_ items: [CleanUpCandidate]) -> Int64 {
        items.reduce(0) { $0 + $1.byteSize }
    }
}
