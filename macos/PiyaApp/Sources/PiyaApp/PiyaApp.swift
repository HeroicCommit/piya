import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        PiyaBackend.bootstrap()
        NSApp.setActivationPolicy(.accessory)
        // "Ask Piya" shortcut from any app (configurable in Settings → General).
        Task { @MainActor in HotKeyManager.shared.start() }
        TaskNotificationWatcher.shared.start()
        DueTaskScheduler.shared.start()
        Task { @MainActor in
            ActivityObserver.shared.start()
            UpdateController.shared.startBackgroundChecks()
        }
        if CommandLine.arguments.contains("--open-chat") {
            DispatchQueue.main.async {
                HummingbirdPanelController.shared.show()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// Opens Settings and brings it to the front.
///
/// Piya runs as an accessory (menu-bar) app, so `SettingsLink` alone opens the window
/// behind the frontmost application. Activate the app first, open the scene, then
/// raise the window once SwiftUI has created it.
private struct SettingsMenuButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") {
            Self.openAndRaiseSettings(using: openSettings)
        }
        .keyboardShortcut(",")
    }

    static func openAndRaiseSettings(using openSettings: OpenSettingsAction) {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
        // The window is created asynchronously; raise it right away and again
        // shortly after in case it appeared late.
        DispatchQueue.main.async { raiseSettingsWindow() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { raiseSettingsWindow() }
    }

    private static func raiseSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        // Settings is an ordinary titled window. Skip the Hummingbird chat window (so
        // we never pop it open) and anything hidden.
        let candidates = NSApp.windows.filter {
            $0.styleMask.contains(.titled)
                && !($0 is HummingbirdWindow)
                && !($0 is NSPanel)
                && $0.canBecomeKey
                && $0.isVisible
        }
        for window in candidates {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }
}

private struct CheckForUpdatesMenuButton: View {
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var updater = UpdateController.shared

    var body: some View {
        Button(label) {
            updater.selectedSettingsTab = .general
            SettingsMenuButton.openAndRaiseSettings(using: openSettings)
            updater.check(silent: false)
        }
    }

    private var label: String {
        if let v = updater.availableVersion {
            return "Update Available (v\(v))…"
        }
        return "Check for Updates…"
    }
}

private struct ActivitySettingsMenuButton: View {
    let label: String
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button(label) {
            UpdateController.shared.selectedSettingsTab = .activity
            SettingsMenuButton.openAndRaiseSettings(using: openSettings)
        }
    }
}

@main
struct PiyaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var activity = ActivityObserver.shared
    @ObservedObject private var hotKeys = HotKeyManager.shared

    var body: some Scene {
        MenuBarExtra {
            Button("Ask Piya") {
                HummingbirdPanelController.shared.show()
            }
            .keyboardShortcut(hotKeys.toggleShortcut.swiftUIShortcut)

            Divider()

            if activity.settings.mode == "off" {
                ActivitySettingsMenuButton(label: "Activity Tracking: Off…")
            } else if activity.settings.isPaused {
                Button("Resume Activity Tracking") {
                    activity.pause(minutes: 0)
                }
            } else if activity.needsPermissionAttention {
                ActivitySettingsMenuButton(
                    label: "⚠️ Activity OCR Needs macOS Permission…"
                )
            } else {
                Menu("Activity Tracking: On (\(Self.modeLabel(activity.settings.mode)))") {
                    ActivitySettingsMenuButton(label: "View Today's Work Threads…")
                    Divider()
                    Button("Pause for 1 Hour") {
                        activity.pause(minutes: 60)
                    }
                    Button("Pause for Rest of Today") {
                        activity.pause(minutes: 12 * 60)
                    }
                }
            }

            Divider()

            SettingsMenuButton()
            CheckForUpdatesMenuButton()

            Divider()

            Button("Quit Piya") {
                NSApplication.shared.terminate(nil)
            }
        } label: {
            Image(nsImage: Self.menuBarIcon)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
        }
    }

    private static func modeLabel(_ raw: String) -> String {
        switch raw {
        case "full": return "Full"
        case "app_only": return "App Only"
        default: return "Text Only"
        }
    }

    /// Pink blossom from `AppIcon` — same mark as the original tray / app icon.
    private static let menuBarIcon: NSImage = {
        let source =
            NSImage(named: "AppIcon")
            ?? Bundle.main.image(forResource: "AppIcon")
            ?? Bundle.module.image(forResource: "AppIcon")
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Piya")!

        let size = NSSize(width: 18, height: 18)
        let icon = NSImage(size: size)
        icon.lockFocus()
        source.draw(
            in: NSRect(origin: .zero, size: size),
            from: NSRect(origin: .zero, size: source.size),
            operation: .sourceOver,
            fraction: 1.0
        )
        icon.unlockFocus()
        icon.isTemplate = false
        return icon
    }()
}
