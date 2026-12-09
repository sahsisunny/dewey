import Core
import SwiftUI

public struct HistoryView: View {
    public let records: [FileOperationRecord]
    public let isBusy: Bool
    public let onUndoRecord: (FileOperationRecord) -> Void
    public let onUndoBatch: (UUID) -> Void

    @State private var statusFilter: OperationStatusFilter = .all
    @State private var previewURL: URL?

    public enum OperationStatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case completed = "Completed"
        case undone = "Undone"
        case intent = "Pending"

        public var id: String { rawValue }
    }

    public init(
        records: [FileOperationRecord] = [],
        isBusy: Bool = false,
        onUndoRecord: @escaping (FileOperationRecord) -> Void = { _ in },
        onUndoBatch: @escaping (UUID) -> Void = { _ in }
    ) {
        self.records = records
        self.isBusy = isBusy
        self.onUndoRecord = onUndoRecord
        self.onUndoBatch = onUndoBatch
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if filteredRecords.isEmpty {
                ContentUnavailableView(
                    "No File History",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Completed and undone file operations will appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(groupedBatches, id: \.batchID) { batch in
                        Section {
                            ForEach(batch.records) { record in
                                recordRow(record)
                            }
                        } header: {
                            batchHeader(batchID: batch.batchID, records: batch.records)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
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

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.forestSage)
                    Text("HISTORY")
                        .font(.caption2.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(DeweyTheme.secondaryText)
                }

                Text("File Map & Undo History")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(DeweyTheme.primaryText)

                Text("\(records.count) logged operation(s)")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
            }

            Spacer()

            Picker("", selection: $statusFilter) {
                ForEach(OperationStatusFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 320)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func batchHeader(batchID: UUID, records: [FileOperationRecord]) -> some View {
        let hasUndoable = records.contains { $0.status == .completed }

        return HStack {
            Text("Batch \(batchID.uuidString.prefix(8)) • \(records.count) item(s)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(DeweyTheme.secondaryText)
            Spacer()
            if hasUndoable {
                Button("Undo Batch") {
                    onUndoBatch(batchID)
                }
                .buttonStyle(.bordered)
                .tint(DeweyTheme.forestSage)
                .controlSize(.mini)
                .disabled(isBusy)
            }
        }
    }

    private func recordRow(_ record: FileOperationRecord) -> some View {
        let timestamp = record.completedAt ?? record.createdAt

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.originalName)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(DeweyTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(record.destinationPath)
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            statusBadge(for: record.status)

            Text(timestamp.formatted(date: .numeric, time: .shortened))
                .font(.caption)
                .foregroundStyle(DeweyTheme.secondaryText)
                .frame(width: 120, alignment: .trailing)

            Button {
                let path = record.status == .completed ? record.destinationPath : record.sourcePath
                previewURL = URL(fileURLWithPath: path)
            } label: {
                Image(systemName: "eye")
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.forestSage)
            }
            .buttonStyle(.plain)
            .help("Preview file")

            Button("Undo") {
                onUndoRecord(record)
            }
            .buttonStyle(.bordered)
            .tint(DeweyTheme.forestSage)
            .controlSize(.small)
            .disabled(record.status != .completed || isBusy)
        }
        .padding(.vertical, 4)
    }

    private func statusBadge(for status: OperationStatus) -> some View {
        let (title, color): (String, Color) = switch status {
        case .completed: ("Applied", DeweyTheme.forestSage)
        case .undone: ("Undone", DeweyTheme.secondaryText)
        case .intent: ("Intent", DeweyTheme.terracotta)
        }

        return Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var filteredRecords: [FileOperationRecord] {
        records.filter { record in
            switch statusFilter {
            case .all: true
            case .completed: record.status == .completed
            case .undone: record.status == .undone
            case .intent: record.status == .intent
            }
        }
    }

    private var groupedBatches: [(batchID: UUID, records: [FileOperationRecord])] {
        var order: [UUID] = []
        var grouped: [UUID: [FileOperationRecord]] = [:]

        for record in filteredRecords {
            if grouped[record.batchID] == nil {
                order.append(record.batchID)
            }
            grouped[record.batchID, default: []].append(record)
        }

        return order.map { batchID in
            (batchID: batchID, records: grouped[batchID] ?? [])
        }
    }
}
