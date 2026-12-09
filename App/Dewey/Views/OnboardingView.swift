import Core
import SwiftUI

public struct OnboardingView: View {
    public enum Step: Int, CaseIterable, Identifiable, Sendable {
        case privacy = 0
        case chooseFolder = 1
        case demoPreview = 2
        case namingAndCategories = 3
        case autoSort = 4

        public var id: Int { rawValue }

        public var title: String {
            switch self {
            case .privacy: "Privacy Promise"
            case .chooseFolder: "Choose a Folder"
            case .demoPreview: "Safe 10-File Demo"
            case .namingAndCategories: "Naming & Categories"
            case .autoSort: "Auto-Sort"
            }
        }
    }

    public enum NamingStyleOption: String, CaseIterable, Identifiable, Sendable {
        case dateDescription = "Date + Description"
        case categoryDate = "Category + Date"
        case cleanOriginal = "Clean Original Name"

        public var id: String { rawValue }
    }

    @Binding public var selectedFolderURL: URL?
    @Binding public var selectedNamingStyle: NamingStyleOption
    @Binding public var enabledCategories: Set<String>
    @Binding public var autoSortEnabled: Bool

    public let onChooseFolder: () -> Void
    public let onComplete: () -> Void

    @State private var currentStep: Step = .privacy

    private let availableCategories = [
        "Receipts & Invoices",
        "Documents",
        "Screenshots",
        "Installers",
        "Media",
        "Archives"
    ]

    private let demoItems: [(oldName: String, newName: String, folder: String)] = [
        ("IMG_4821.PNG", "2026-11-04_Receipt_Coffee_Shop.png", "Receipts & Invoices"),
        ("Scan 2026-10-12.pdf", "2026-10-12_Lease_Agreement.pdf", "Documents"),
        ("Screenshot 2026-12-01 at 09.14.22.png", "2026-12-01_UI_Mockup_Review.png", "Screenshots"),
        ("invoice_9921_final(1).pdf", "2026-11-28_Acme_Cloud_Invoice.pdf", "Receipts & Invoices"),
        ("Dewey-1.0.4.dmg", "Dewey-1.0.4.dmg", "Installers"),
        ("notes_untitled.txt", "2026-12-02_Meeting_Notes.txt", "Documents"),
        ("DSC00912.JPG", "2026-09-18_Team_Offsite_Photo.jpg", "Media"),
        ("tax_w2_2025_copy.pdf", "2026-01-30_W2_Tax_Form.pdf", "Private Vault"),
        ("archive_backup_old.zip", "2026-08-14_Project_Backup.zip", "Archives"),
        ("contract_v3_signed.pdf", "2026-11-19_Vendor_Contract_Signed.pdf", "Documents")
    ]

    public init(
        selectedFolderURL: Binding<URL?>,
        selectedNamingStyle: Binding<NamingStyleOption>,
        enabledCategories: Binding<Set<String>>,
        autoSortEnabled: Binding<Bool>,
        onChooseFolder: @escaping () -> Void = {},
        onComplete: @escaping () -> Void = {}
    ) {
        self._selectedFolderURL = selectedFolderURL
        self._selectedNamingStyle = selectedNamingStyle
        self._enabledCategories = enabledCategories
        self._autoSortEnabled = autoSortEnabled
        self.onChooseFolder = onChooseFolder
        self.onComplete = onComplete
    }

    public var body: some View {
        VStack(spacing: 0) {
            stepHeader
            Divider()
            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            Divider()
            navigationFooter
        }
        .frame(width: 620, height: 480)
    }

    private var stepHeader: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Step \(currentStep.rawValue + 1) of \(Step.allCases.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(currentStep.title)
                    .font(.headline)
            }

            ProgressView(value: Double(currentStep.rawValue + 1), total: Double(Step.allCases.count))
                .progressViewStyle(.linear)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch currentStep {
        case .privacy:
            privacyStep
        case .chooseFolder:
            chooseFolderStep
        case .demoPreview:
            demoPreviewStep
        case .namingAndCategories:
            namingAndCategoriesStep
        case .autoSort:
            autoSortStep
        }
    }

    private var privacyStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("100% On-Device & Reversible", systemImage: "lock.shield.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(.blue)

            VStack(alignment: .leading, spacing: 12) {
                promiseRow(
                    icon: "cpu",
                    title: "Local Processing",
                    detail: "Your files are analyzed on your Mac. Nothing is uploaded to external servers."
                )
                promiseRow(
                    icon: "trash.slash",
                    title: "Never Deletes Files",
                    detail: "Dewey only renames or moves files. It never deletes user data."
                )
                promiseRow(
                    icon: "arrow.uturn.backward.circle",
                    title: "Persistent Undo Log",
                    detail: "Every rename and move is recorded so you can revert any batch at any time."
                )
            }
            Spacer()
        }
    }

    private var chooseFolderStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose a Folder to Watch")
                .font(.title2.weight(.bold))

            Text("Start with a single folder like Downloads or Desktop. You can add more folders later in Settings.")
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button("Choose Folder…") {
                    onChooseFolder()
                }
                .buttonStyle(.borderedProminent)

                if let selectedFolderURL {
                    Text(selectedFolderURL.path(percentEncoded: false))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("No folder selected yet")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.top, 8)

            Spacer()
        }
    }

    private var demoPreviewStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("10-File Safe Demo Preview")
                    .font(.title2.weight(.bold))
                Spacer()
                Text("Dry Run • No files modified")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.blue.opacity(0.12), in: Capsule())
                    .foregroundStyle(.blue)
            }

            List(demoItems, id: \.oldName) { item in
                HStack(spacing: 10) {
                    Text(item.oldName)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(item.newName)
                        .font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(1)
                    Text(item.folder)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .listStyle(.bordered)
        }
    }

    private var namingAndCategoriesStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Naming Style & Categories")
                .font(.title2.weight(.bold))

            Picker("Naming Style", selection: $selectedNamingStyle) {
                ForEach(NamingStyleOption.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.segmented)

            Text("Categories to Organize")
                .font(.headline)
                .padding(.top, 4)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                ForEach(availableCategories, id: \.self) { category in
                    Toggle(category, isOn: Binding(
                        get: { enabledCategories.contains(category) },
                        set: { isOn in
                            if isOn {
                                enabledCategories.insert(category)
                            } else {
                                enabledCategories.remove(category)
                            }
                        }
                    ))
                    .toggleStyle(.checkbox)
                }
            }

            Spacer()
        }
    }

    private var autoSortStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Optional Auto-Sort")
                .font(.title2.weight(.bold))

            Text("By default, Dewey queues suggestions in your Inbox for review. You can enable Auto-Sort to automatically organize new files.")
                .foregroundStyle(.secondary)

            Toggle("Automatically organize new files (Auto-Sort)", isOn: $autoSortEnabled)
                .toggleStyle(.switch)
                .padding(.top, 8)

            Label(
                autoSortEnabled
                    ? "High-confidence files will be organized automatically; sensitive items still wait for review."
                    : "Review First mode: nothing moves until you click Apply.",
                systemImage: autoSortEnabled ? "bolt.fill" : "hand.raised.fill"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

            Spacer()
        }
    }

    private var navigationFooter: some View {
        HStack {
            if currentStep != .privacy {
                Button("Back") {
                    if let previous = Step(rawValue: currentStep.rawValue - 1) {
                        currentStep = previous
                    }
                }
            }

            Spacer()

            if currentStep == .autoSort {
                Button("Finish Setup") {
                    onComplete()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Continue") {
                    if let next = Step(rawValue: currentStep.rawValue + 1) {
                        currentStep = next
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private func promiseRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.blue)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

