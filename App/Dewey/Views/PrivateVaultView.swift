import AppKit
import Core
import LocalAuthentication
import SwiftUI

public struct PrivateVaultView: View {
    public let items: [ScannedFile]
    public let onRevealInFinder: (ScannedFile) -> Void

    @State private var isUnlocked: Bool = false
    @State private var authError: String?
    @State private var isAuthenticating: Bool = false
    @State private var previewURL: URL?

    public init(
        items: [ScannedFile] = [],
        onRevealInFinder: @escaping (ScannedFile) -> Void = { _ in }
    ) {
        self.items = items
        self.onRevealInFinder = onRevealInFinder
    }

    public var body: some View {
        Group {
            if isUnlocked {
                unlockedContent
            } else {
                lockedContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DeweyTheme.canvasBackground)
        .onChange(of: isUnlocked) { _, unlocked in
            updateWindowSharingType(unlocked: unlocked)
        }
        .onAppear {
            updateWindowSharingType(unlocked: isUnlocked)
        }
        .onDisappear {
            isUnlocked = false
            updateWindowSharingType(unlocked: false)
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

    private var lockedContent: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(DeweyTheme.terracotta)

            Text("Private Vault Locked")
                .font(.system(.title2, design: .serif).weight(.semibold))
                .foregroundStyle(DeweyTheme.primaryText)

            Text("Authenticate with Touch ID or your macOS password to view sensitive files. Screen sharing is automatically disabled while unlocked.")
                .font(.callout)
                .foregroundStyle(DeweyTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)

            if let authError {
                Text(authError)
                    .font(.caption)
                    .foregroundStyle(DeweyTheme.terracotta)
            }

            Button {
                Task { await authenticate() }
            } label: {
                Label("Unlock Private Vault", systemImage: "touchid")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(DeweyTheme.forestSage)
            .clipShape(Capsule())
            .disabled(isAuthenticating)
        }
        .padding(32)
    }

    private var unlockedContent: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Private Vault Unlocked • Screen Sharing Disabled", systemImage: "lock.open.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(DeweyTheme.terracotta)
                Spacer()
                Button("Lock") {
                    isUnlocked = false
                }
                .buttonStyle(.bordered)
                .tint(DeweyTheme.terracotta)
                .controlSize(.small)
            }
            .padding(14)
            .background(DeweyTheme.terracotta.opacity(0.12))

            Divider()

            if items.isEmpty {
                ContentUnavailableView(
                    "No Private Items",
                    systemImage: "shield.checkmark",
                    description: Text("Sensitive files routed to your Private Vault will appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { item in
                            HStack(spacing: 12) {
                                Image(systemName: "lock.doc.fill")
                                    .foregroundStyle(DeweyTheme.terracotta)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.fileName)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(DeweyTheme.primaryText)
                                    Text(item.relativePath)
                                        .font(.caption)
                                        .foregroundStyle(DeweyTheme.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Button {
                                    previewURL = item.url
                                } label: {
                                    Image(systemName: "eye")
                                        .font(.caption)
                                        .foregroundStyle(DeweyTheme.forestSage)
                                }
                                .buttonStyle(.plain)
                                .help("Preview file")

                                Button("Reveal") {
                                    onRevealInFinder(item)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(12)
                            .botanicalCard(accent: DeweyTheme.terracotta, cornerRadius: 12)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private func updateWindowSharingType(unlocked: Bool) {
        NSApplication.shared.windows.forEach { $0.sharingType = unlocked ? .none : .readOnly }
    }

    private func authenticate() async {
        isAuthenticating = true
        defer { isAuthenticating = false }

        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            authError = error?.localizedDescription ?? "Authentication is unavailable on this Mac."
            return
        }

        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock Dewey Private Vault"
            )
            if success {
                authError = nil
                isUnlocked = true
            }
        } catch {
            authError = error.localizedDescription
        }
    }
}
