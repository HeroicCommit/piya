import AppKit
import Carbon.HIToolbox
import SwiftUI

/// System-wide hotkey via Carbon `RegisterEventHotKey`.
///
/// `NSEvent.addLocalMonitorForEvents` only sees keys while Piya is the active app, so the
/// toggle shortcut never fired from other apps. Carbon hotkeys work from anywhere and need
/// no Accessibility permission.
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void
    private static let signature: OSType = 0x5049_5941 // 'PIYA'

    /// Fails (returns nil) when the shortcut is already owned by another app.
    init?(keyCode: UInt32, modifiers: UInt32, id: UInt32 = 1, action: @escaping () -> Void) {
        self.action = action

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { hotKey.action() }
                return noErr
            },
            1, &spec, selfPtr, &handlerRef
        )
        guard installStatus == noErr else {
            NSLog("piya: global hotkey handler install failed (\(installStatus))")
            return nil
        }

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard status == noErr else {
            NSLog("piya: global hotkey registration failed (\(status)) — shortcut may be in use")
            if let handlerRef { RemoveEventHandler(handlerRef) }
            return nil
        }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}

// MARK: - Shortcut model

/// A key + modifier combination, stored with Carbon modifier flags.
struct KeyShortcut: Equatable, Codable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    /// Unshifted character for display/menus ("" for named keys like Space or F5).
    var character: String

    static let defaultToggle = KeyShortcut(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(controlKey | cmdKey),
        character: " "
    )

    init(keyCode: UInt32, carbonModifiers: UInt32, character: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.character = character
    }

    /// Builds a shortcut from a key press; nil unless ⌘, ⌃, or ⌥ is held
    /// (bare keys or ⇧-only combos would hijack normal typing everywhere).
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        self.keyCode = UInt32(event.keyCode)
        self.carbonModifiers = carbon
        self.character = event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
    }

    var displayString: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyName
    }

    private static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    var keyName: String {
        if let name = Self.namedKeys[Int(keyCode)] { return name }
        return character.uppercased()
    }

    /// SwiftUI equivalent for showing the shortcut in menus (nil for keys SwiftUI can't express).
    var swiftUIShortcut: KeyboardShortcut? {
        let key: KeyEquivalent
        switch Int(keyCode) {
        case kVK_Space: key = .space
        case kVK_Return: key = .return
        case kVK_Tab: key = .tab
        case kVK_Delete: key = .delete
        case kVK_Escape: key = .escape
        case kVK_LeftArrow: key = .leftArrow
        case kVK_RightArrow: key = .rightArrow
        case kVK_UpArrow: key = .upArrow
        case kVK_DownArrow: key = .downArrow
        default:
            guard Self.namedKeys[Int(keyCode)] == nil, let c = character.first else { return nil }
            key = KeyEquivalent(c)
        }
        var mods: SwiftUI.EventModifiers = []
        if carbonModifiers & UInt32(cmdKey) != 0 { mods.insert(.command) }
        if carbonModifiers & UInt32(controlKey) != 0 { mods.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { mods.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { mods.insert(.shift) }
        return KeyboardShortcut(key, modifiers: mods)
    }
}

// MARK: - Manager

/// Owns the "Ask Piya" global shortcut: persistence, registration, and live changes.
@MainActor
final class HotKeyManager: ObservableObject {
    static let shared = HotKeyManager()

    @Published private(set) var toggleShortcut: KeyShortcut
    /// Set when the chosen shortcut couldn't be registered (taken by another app).
    @Published private(set) var registrationError: String?

    private var hotKey: GlobalHotKey?
    private static let defaultsKey = "PiyaToggleShortcut"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode(KeyShortcut.self, from: data) {
            toggleShortcut = saved
        } else {
            toggleShortcut = .defaultToggle
        }
    }

    func start() { register() }

    func setToggleShortcut(_ shortcut: KeyShortcut) {
        toggleShortcut = shortcut
        if let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        register()
    }

    func resetToDefault() { setToggleShortcut(.defaultToggle) }

    /// Temporarily releases the hotkey so a recorder can capture the same keys.
    func suspend() { hotKey = nil }
    func resume() { if hotKey == nil { register() } }

    private func register() {
        hotKey = nil // unregister the previous combination first
        hotKey = GlobalHotKey(keyCode: toggleShortcut.keyCode, modifiers: toggleShortcut.carbonModifiers) {
            Task { @MainActor in HummingbirdPanelController.shared.toggle() }
        }
        registrationError = hotKey == nil
            ? "\(toggleShortcut.displayString) is already used by another app. Choose a different shortcut."
            : nil
    }
}

// MARK: - Recorder

/// Click, then press the new key combination. Esc cancels.
struct ShortcutRecorder: View {
    @ObservedObject private var manager = HotKeyManager.shared
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Button(recording ? "Type shortcut…" : manager.toggleShortcut.displayString) {
                    recording ? stop() : start()
                }
                .font(.system(.body, design: .rounded).weight(.medium))
                .help(recording ? "Press a key combination with ⌘, ⌃ or ⌥. Esc cancels." : "Click to change")
                if manager.toggleShortcut != .defaultToggle, !recording {
                    Button("Reset") { manager.resetToDefault() }
                        .buttonStyle(.borderless)
                        .help("Back to \(KeyShortcut.defaultToggle.displayString)")
                }
            }
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.orange)
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        hint = nil
        recording = true
        manager.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape), event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                stop()
                return nil
            }
            guard let shortcut = KeyShortcut(event: event) else {
                hint = "Include ⌘, ⌃ or ⌥ in the shortcut."
                return nil
            }
            manager.setToggleShortcut(shortcut)
            stop(resumeOld: false)
            return nil
        }
    }

    private func stop() { stop(resumeOld: true) }

    private func stop(resumeOld: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording, resumeOld { manager.resume() }
        recording = false
    }
}
