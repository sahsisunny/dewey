import AppKit
import SwiftUI

@MainActor
final class NotchHUDController {
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func show(
        title: String,
        subtitle: String?,
        isSensitive: Bool,
        canUndo: Bool,
        onUndo: @escaping @MainActor () -> Void
    ) {
        dismissTask?.cancel()

        let hudView = NotchHUDView(
            title: isSensitive ? "Private file queued for review" : title,
            subtitle: isSensitive ? "Hidden from screen sharing" : subtitle,
            isSensitive: isSensitive,
            canUndo: canUndo && !isSensitive,
            onUndo: { [weak self] in
                self?.dismiss()
                onUndo()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )

        let hosting = NSHostingView(rootView: hudView)
        let fittingSize = hosting.fittingSize
        let width = max(320, min(460, fittingSize.width))
        let height = max(56, fittingSize.height)

        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let topInset = screen?.safeAreaInsets.top ?? 0
        let yOffset: CGFloat = topInset > 0 ? topInset + 6 : 28

        let originX = screenFrame.midX - (width / 2)
        let targetOriginY = screenFrame.maxY - yOffset - height
        let startOriginY = screenFrame.maxY - height

        let targetPanel: NSPanel
        if let existing = panel {
            targetPanel = existing
        } else {
            let newPanel = NSPanel(
                contentRect: NSRect(x: originX, y: startOriginY, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.level = .statusBar
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = false
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            newPanel.ignoresMouseEvents = false
            self.panel = newPanel
            targetPanel = newPanel
        }

        targetPanel.sharingType = isSensitive ? .none : .readOnly
        targetPanel.contentView = hosting
        targetPanel.setFrame(NSRect(x: originX, y: startOriginY, width: width, height: height), display: true)
        targetPanel.alphaValue = 0
        targetPanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            targetPanel.animator().setFrame(
                NSRect(x: originX, y: targetOriginY, width: width, height: height),
                display: true
            )
            targetPanel.animator().alphaValue = 1
        }

        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        guard let panel else { return }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor [weak self] in
                self?.panel?.orderOut(nil)
            }
        }
    }
}

private struct NotchHUDView: View {
    let title: String
    let subtitle: String?
    let isSensitive: Bool
    let canUndo: Bool
    let onUndo: () -> Void
    let onDismiss: () -> Void

    @State private var glowPulse = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((isSensitive ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color.sageGlow).opacity(glowPulse ? 0.35 : 0.16))
                    .frame(width: 30, height: 30)
                Image(systemName: isSensitive ? "lock.shield.fill" : "leaf.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSensitive ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color.sageGlow)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            if canUndo {
                Button("Undo", action: onUndo)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThickMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            (isSensitive ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color.sageGlow).opacity(0.65),
                            Color(red: 0.47, green: 0.64, blue: 0.56).opacity(0.35)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
        .shadow(color: (isSensitive ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color.sageGlow).opacity(0.28), radius: 14, y: 4)
        .padding(8)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                glowPulse = true
            }
        }
    }
}

private extension Color {
    static let sageGlow = Color(red: 0.231, green: 0.431, blue: 0.361)
}

