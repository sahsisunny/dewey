import Core
import SwiftUI

public enum MenuBarStatus: Equatable, Sendable {
    case idle
    case working
    case needsReview(Int)

    public var title: String {
        switch self {
        case .idle:
            "Idle"
        case .working:
            "Working…"
        case .needsReview(let count):
            "Needs Review (\(count))"
        }
    }

    public var systemImage: String {
        switch self {
        case .idle:
            "checkmark.circle.fill"
        case .working:
            "arrow.triangle.2.circlepath.circle.fill"
        case .needsReview:
            "exclamationmark.circle.fill"
        }
    }

    public var tint: Color {
        switch self {
        case .idle:
            .green
        case .working:
            .blue
        case .needsReview:
            .orange
        }
    }
}

public struct MenuBarPopoverView: View {
    public let status: MenuBarStatus
    public let reviewQueueCount: Int
    public let isPaused: Bool
    public let recentActions: [FileOperationRecord]
    public let onTogglePause: () -> Void
    public let onUndoAction: (FileOperationRecord) -> Void
    public let onOpenDewey: () -> Void

    public init(
        status: MenuBarStatus = .idle,
        reviewQueueCount: Int = 0,
        isPaused: Bool = false,
        recentActions: [FileOperationRecord] = [],
        onTogglePause: @escaping () -> Void = {},
        onUndoAction: @escaping (FileOperationRecord) -> Void = { _ in },
        onOpenDewey: @escaping () -> Void = {}
    ) {
        self.status = status
        self.reviewQueueCount = reviewQueueCount
        self.isPaused = isPaused
        self.recentActions = Array(recentActions.prefix(5))
        self.onTogglePause = onTogglePause
        self.onUndoAction = onUndoAction
        self.onOpenDewey = onOpenDewey
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            Divider()
            recentActionsSection
            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 340)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: isPaused ? "pause.circle.fill" : status.systemImage)
                .font(.title2)
                .foregroundStyle(isPaused ? Color.secondary : status.tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(isPaused ? "Paused" : status.title)
                    .font(.headline)
                Text("\(reviewQueueCount) item(s) in review queue")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                onTogglePause()
            } label: {
                Label(isPaused ? "Resume" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var recentActionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent Actions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if recentActions.isEmpty {
                Text("No recent file operations.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                ForEach(recentActions) { record in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.originalName)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(URL(fileURLWithPath: record.destinationPath).lastPathComponent)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        Button("Undo") {
                            onUndoAction(record)
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .disabled(record.status != .completed)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Spacer()
            Button("Open Dewey") {
                onOpenDewey()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
    }
}

