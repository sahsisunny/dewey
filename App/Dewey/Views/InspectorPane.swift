import AppKit
import Core
import QuickLookUI
import SwiftUI

public struct InspectorField: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let label: String
    public let value: String

    public init(id: UUID = UUID(), label: String, value: String) {
        self.id = id
        self.label = label
        self.value = value
    }
}

public struct QuickLookPreviewRepresentable: NSViewRepresentable {
    public let url: URL?

    public init(url: URL?) {
        self.url = url
    }

    public func makeNSView(context: Context) -> QLPreviewView {
        let previewView = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        previewView.autostarts = true
        previewView.previewItem = url as NSURL?
        return previewView
    }

    public func updateNSView(_ nsView: QLPreviewView, context: Context) {
        let currentURL = nsView.previewItem as? URL
        if currentURL != url {
            nsView.previewItem = url as NSURL?
        }
    }
}

public struct InspectorPane: View {
    public let operation: SuggestedOperation?
    public let extractedFields: [InspectorField]
    public let reason: String?

    public init(
        operation: SuggestedOperation?,
        extractedFields: [InspectorField] = [],
        reason: String? = nil
    ) {
        self.operation = operation
        self.extractedFields = extractedFields
        self.reason = reason
    }

    public var body: some View {
        Group {
            if let operation {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        quickLookSection(for: operation)
                        reasonCard(for: operation)
                        extractedFieldsSection(for: operation)
                    }
                    .padding(16)
                }
            } else {
                ContentUnavailableView(
                    "No Item Selected",
                    systemImage: "sidebar.right",
                    description: Text("Select a suggested rename or move to inspect its preview, extracted metadata, and naming rationale.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 280)
    }

    @ViewBuilder
    private func quickLookSection(for operation: SuggestedOperation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Preview")
                    .font(.headline)
                Spacer()
                Button {
                    NSWorkspace.shared.open(operation.sourceURL)
                } label: {
                    Label("Open", systemImage: "arrow.up.forward.square")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([operation.sourceURL])
                } label: {
                    Label("Finder", systemImage: "folder")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }

            QuickLookPreviewRepresentable(url: operation.sourceURL)
                .frame(height: 220)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(.separator, lineWidth: 1)
                )
        }
    }

    @ViewBuilder
    private func reasonCard(for operation: SuggestedOperation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Why this name?", systemImage: "lightbulb.fill")
                .font(.headline)
                .foregroundStyle(.amber)

            Text(reason ?? defaultReason(for: operation))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack(spacing: 6) {
                Text(operation.oldName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text(operation.newName)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(.separator, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func extractedFieldsSection(for operation: SuggestedOperation) -> some View {
        let fields = resolvedFields(for: operation)
        VStack(alignment: .leading, spacing: 8) {
            Text("Extracted Fields")
                .font(.headline)

            VStack(spacing: 6) {
                ForEach(fields) { field in
                    HStack(alignment: .top) {
                        Text(field.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 96, alignment: .leading)
                        Text(field.value)
                            .font(.caption)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 4)
                    if field.id != fields.last?.id {
                        Divider()
                    }
                }
            }
            .padding(12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.separator, lineWidth: 1)
            )
        }
    }

    private func defaultReason(for operation: SuggestedOperation) -> String {
        "Standardizes '\(operation.oldName)' and places it in '\(operation.destinationFolderName)' based on detected file attributes."
    }

    private func resolvedFields(for operation: SuggestedOperation) -> [InspectorField] {
        if !extractedFields.isEmpty {
            return extractedFields
        }
        return [
            InspectorField(label: "Original Name", value: operation.oldName),
            InspectorField(label: "Suggested Name", value: operation.newName),
            InspectorField(label: "Destination", value: operation.destinationFolderName),
            InspectorField(label: "Source Path", value: operation.sourceURL.path(percentEncoded: false))
        ]
    }
}

private extension ShapeStyle where Self == Color {
    static var amber: Color { .orange }
}

public struct FileQuickLookSheet: View {
    public let url: URL
    public let onClose: () -> Void

    public init(url: URL, onClose: @escaping () -> Void) {
        self.url = url
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundStyle(DeweyTheme.forestSage)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                    Text(url.path(percentEncoded: false))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Open") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.bordered)
                Button("Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .buttonStyle(.bordered)
                Button("Close", action: onClose)
                    .buttonStyle(.borderedProminent)
                    .tint(DeweyTheme.forestSage)
            }
            .padding(14)

            Divider()

            QuickLookPreviewRepresentable(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DeweyTheme.canvasBackground)
        }
        .frame(minWidth: 680, minHeight: 520)
    }
}

