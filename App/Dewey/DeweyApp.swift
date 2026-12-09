import AppKit
import SwiftUI

@main
struct DeweyApp: App {
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 580)
        }
        .commands {
            CommandGroup(after: .textEditing) {
                Button("Search Files…") {
                    viewModel.isSearchPresented = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Rescan Folder") {
                    Task { await viewModel.scanAndSuggest() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button("Show Onboarding") {
                    viewModel.showOnboarding = true
                }
            }
        }

        MenuBarExtra("Dewey", systemImage: menuBarSymbolName) {
            MenuBarPopoverView(
                status: viewModel.menuBarStatus,
                reviewQueueCount: viewModel.suggestions.count + viewModel.notSureItems.count,
                isPaused: viewModel.isWatcherPaused,
                recentActions: Array(viewModel.historyRecords.prefix(5)),
                onTogglePause: {
                    viewModel.isWatcherPaused.toggle()
                },
                onUndoAction: { _ in
                    Task { await viewModel.undo() }
                },
                onOpenDewey: {
                    NSApp.activate(ignoringOtherApps: true)
                }
            )
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarSymbolName: String {
        switch viewModel.iconStyleSetting {
        case .monochrome:
            return "folder.badge.gearshape"
        case .colored:
            return "folder.fill.badge.gearshape"
        case .minimal:
            return "tray.full"
        }
    }
}
