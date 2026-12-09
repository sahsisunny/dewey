import AppKit
import Core
import SwiftUI

struct OrganizedSubfolder: Identifiable, Hashable {
    var id: String { url.path }
    let name: String
    let url: URL
    let fileCount: Int
}

struct FoldersView: View {
    let managedFolders: [URL]
    let selectedFolderURL: URL?
    let onSelectFolder: (URL) -> Void
    let onAddFolder: () -> Void
    let onRemoveFolder: (URL) -> Void
    let onRescan: () -> Void
    let onOpenInbox: () -> Void

    @State private var organizedSubfolders: [OrganizedSubfolder] = []

    var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    managedFoldersSection
                    if selectedFolderURL != nil {
                        organizedFoldersSection
                    }
                }
                .padding(20)
            }
        }
        .background(DeweyTheme.canvasBackground)
        .onAppear {
            loadOrganizedSubfolders()
        }
        .onChange(of: selectedFolderURL) { _, _ in
            loadOrganizedSubfolders()
        }
    }

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.forestSage)
                    Text("FOLDERS")
                        .font(.caption2.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(DeweyTheme.secondaryText)
                }

                Text("Managed & Organized Folders")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(DeweyTheme.primaryText)

                Text("\(managedFolders.count) managed folder(s) • \(organizedSubfolders.reduce(0) { $0 + $1.fileCount }) filed item(s)")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
            }

            Spacer()

            Button(action: onRescan) {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(selectedFolderURL == nil)

            Button(action: onAddFolder) {
                Label("Add Folder…", systemImage: "plus")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(DeweyTheme.forestSage)
            .clipShape(Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var managedFoldersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Managed Roots")
                .font(.system(.subheadline, design: .serif).weight(.medium))
                .foregroundStyle(DeweyTheme.forestSage)

            if managedFolders.isEmpty {
                VStack(spacing: 10) {
                    Text("No managed folders yet")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(DeweyTheme.primaryText)
                    Button("Choose Folder…", action: onAddFolder)
                        .buttonStyle(.borderedProminent)
                        .tint(DeweyTheme.forestSage)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .botanicalCard()
            } else {
                ForEach(managedFolders, id: \.self) { url in
                    let isActive = url == selectedFolderURL
                    HStack(spacing: 12) {
                        Image(systemName: isActive ? "folder.fill.badge.gearshape" : "folder.fill")
                            .font(.title3)
                            .foregroundStyle(isActive ? DeweyTheme.forestSage : DeweyTheme.secondaryText)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(url.lastPathComponent)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(DeweyTheme.primaryText)
                                if isActive {
                                    Text("Active")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(DeweyTheme.forestSage.opacity(0.18), in: Capsule())
                                        .foregroundStyle(DeweyTheme.forestSage)
                                }
                            }
                            Text(url.path(percentEncoded: false))
                                .font(.caption)
                                .foregroundStyle(DeweyTheme.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        if !isActive {
                            Button("Select") {
                                onSelectFolder(url)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button("Open Inbox") {
                                onOpenInbox()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        } label: {
                            Image(systemName: "arrow.up.forward.square")
                                .font(.caption)
                                .foregroundStyle(DeweyTheme.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help("Show in Finder")

                        Button {
                            onRemoveFolder(url)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                                .foregroundStyle(DeweyTheme.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help("Remove folder")
                    }
                    .padding(12)
                    .botanicalCard(isSelected: isActive, cornerRadius: 12)
                }
            }
        }
    }

    private var organizedFoldersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Organized Destinations")
                    .font(.system(.subheadline, design: .serif).weight(.medium))
                    .foregroundStyle(DeweyTheme.forestSage)
                Spacer()
                Button("Refresh") {
                    loadOrganizedSubfolders()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            if organizedSubfolders.isEmpty {
                Text("Sorted files will appear here under Organized/ once you click Sort.")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .botanicalCard()
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                    ForEach(organizedSubfolders) { folder in
                        Button {
                            NSWorkspace.shared.open(folder.url)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(DeweyTheme.forestSage)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.name)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(DeweyTheme.primaryText)
                                        .lineLimit(1)
                                    Text("\(folder.fileCount) file(s)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(DeweyTheme.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(DeweyTheme.secondaryText)
                            }
                            .padding(12)
                            .botanicalCard(cornerRadius: 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func loadOrganizedSubfolders() {
        guard let root = selectedFolderURL else {
            organizedSubfolders = []
            return
        }
        let organizedURL = root.appendingPathComponent("Organized", isDirectory: true)
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: organizedURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            organizedSubfolders = []
            return
        }

        var results: [OrganizedSubfolder] = []
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let count = (try? fm.contentsOfDirectory(at: child, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).count) ?? 0
            results.append(OrganizedSubfolder(name: child.lastPathComponent, url: child, fileCount: count))
        }
        organizedSubfolders = results.sorted { $0.fileCount > $1.fileCount }
    }
}
