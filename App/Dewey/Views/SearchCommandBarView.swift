import AppKit
import Core
import SwiftUI

public struct SearchResultItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let subtitle: String
    public let url: URL?
    public let category: String

    public init(
        id: UUID = UUID(),
        title: String,
        subtitle: String,
        url: URL? = nil,
        category: String = "File"
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.category = category
    }
}

public struct SearchCommandBarView: View {
    @Binding public var query: String
    public let results: [SearchResultItem]
    public let onSelect: (SearchResultItem) -> Void
    public let onDismiss: () -> Void

    @FocusState private var isSearchFieldFocused: Bool
    @State private var previewURL: URL?

    public init(
        query: Binding<String>,
        results: [SearchResultItem] = [],
        onSelect: @escaping (SearchResultItem) -> Void = { _ in },
        onDismiss: @escaping () -> Void = {}
    ) {
        self._query = query
        self.results = results
        self.onSelect = onSelect
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(DeweyTheme.forestSage)

                TextField("Find a file by what it is…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearchFieldFocused)
                    .onSubmit {
                        if let first = filteredResults.first {
                            onSelect(first)
                        }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DeweyTheme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }

                Button("Esc") {
                    onDismiss()
                }
                .keyboardShortcut(.escape, modifiers: [])
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(16)

            Divider()

            if filteredResults.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "Search Your Files" : "No Results",
                    systemImage: "magnifyingglass",
                    description: Text(
                        query.isEmpty
                            ? "Search by title, sender, category, or extracted contents."
                            : "No matching items for \"\(query)\"."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredResults) { item in
                            HStack(spacing: 12) {
                                Image(systemName: "doc.text.magnifyingglass")
                                    .foregroundStyle(DeweyTheme.forestSage)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(DeweyTheme.primaryText)
                                        .lineLimit(1)
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(DeweyTheme.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Text(item.category)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(DeweyTheme.forestSage.opacity(0.16), in: Capsule())
                                    .foregroundStyle(DeweyTheme.forestSage)

                                if let url = item.url {
                                    Button {
                                        previewURL = url
                                    } label: {
                                        Image(systemName: "eye")
                                            .font(.caption)
                                            .foregroundStyle(DeweyTheme.forestSage)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Preview file")
                                }
                            }
                            .padding(10)
                            .botanicalCard(cornerRadius: 10)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onSelect(item)
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(minWidth: 580, minHeight: 400)
        .background(DeweyTheme.canvasBackground)
        .onAppear {
            isSearchFieldFocused = true
        }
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

    private var filteredResults: [SearchResultItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return results }
        return results.filter {
            $0.title.localizedStandardContains(trimmed) ||
            $0.subtitle.localizedStandardContains(trimmed) ||
            $0.category.localizedStandardContains(trimmed)
        }
    }
}
