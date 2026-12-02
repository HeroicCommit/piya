import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct HummingbirdView: View {
    @ObservedObject var model: ChatViewModel
    @State private var isDropTargeted = false
    /// Held, not observed: scrolling must only re-render the jump buttons, never this view.
    @State private var scrollJump = ScrollJumpTracker()
    @AppStorage(ChatAppearance.sizeKey) private var chatFontSize: Double = ChatAppearance.defaultSize
    @AppStorage(ChatAppearance.styleKey) private var chatFontStyle: String = ChatFontStyle.system.rawValue

    var body: some View {
        HStack(spacing: 0) {
            if model.panel == .chat && model.showSidebar {
                sessionSidebar
                Divider()
            }
            VStack(spacing: 0) {
                header
                Divider()
                Group {
                    if model.panel == .chat {
                        chatPanel
                    } else {
                        TasksView(model: model)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var sessionSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Chats")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: { model.newSession() }) {
                    Image(systemName: "square.and.pencil")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .help("New chat")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(WindowDragArea())

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.sessions) { session in
                        sessionRow(session)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .frame(width: 180)
        .background(Color.primary.opacity(0.03))
    }

    private func sessionRow(_ session: ChatSessionItem) -> some View {
        let selected = session.id == model.activeSessionId
        return Button {
            model.selectSession(session.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(selected ? .primary : .secondary)
                TimeAgoLabel(date: session.updatedAt)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                selected ? Color.accentColor.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Delete", role: .destructive) {
                model.deleteSession(session.id)
            }
            .disabled(model.sessions.count <= 1)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if model.panel == .chat {
                Button {
                    model.showSidebar.toggle()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(model.showSidebar ? "Hide chats" : "Show chats")
            }

            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.98, green: 0.66, blue: 0.83),
                            Color(red: 0.93, green: 0.28, blue: 0.6),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("Piya")
                    .font(.headline)
                Text(model.panel.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.panel == .chat {
                Button(action: { model.newSession() }) {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("New chat")
            } else {
                Button(action: { model.reloadTasks() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Refresh tasks")
            }
            panelSwitch
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(WindowDragArea())
    }

    private var panelSwitch: some View {
        HStack(spacing: 2) {
            ForEach(AppPanel.allCases, id: \.self) { panel in
                Button {
                    model.setPanel(panel)
                } label: {
                    Text(panel.label)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            model.panel == panel ? Color.primary.opacity(0.08) : Color.clear,
                            in: Capsule()
                        )
                        .foregroundStyle(model.panel == panel ? .primary : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.quaternary.opacity(0.5), in: Capsule())
    }

    private var chatPanel: some View {
        VStack(spacing: 0) {
            messageList
            composer
            Text("Enter to send · ⌘V or drop files · Hold ⌃⇧Space to talk")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
                .padding(.bottom, 10)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .png, .image], isTargeted: $isDropTargeted, perform: handleDrop)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL? = {
                        if let data = item as? Data {
                            return URL(dataRepresentation: data, relativeTo: nil)
                        }
                        return item as? URL
                    }()
                    if let url {
                        Task { @MainActor in
                            model.attachFileURLs([url])
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    guard let data, !data.isEmpty else { return }
                    let tempURL = URL(fileURLWithPath: NSTemporaryDirectory())
                        .appendingPathComponent("Dropped-\(UUID().uuidString.prefix(8)).png")
                    if (try? data.write(to: tempURL, options: .atomic)) != nil {
                        Task { @MainActor in
                            model.attachFileURLs([tempURL], displayNameOverride: "Dropped image.png")
                        }
                    }
                }
            }
        }
        return accepted
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Color.clear
                        .frame(height: 1)
                        .id(Self.scrollTopID)
                        .background(ScrollOffsetObserver(tracker: scrollJump))
                    ForEach(Array(model.messages.enumerated()), id: \.element.id) { index, msg in
                        let isLatest = index == model.messages.count - 1
                        let nextReply: String? = {
                            guard index + 1 < model.messages.count,
                                  model.messages[index + 1].role == "user" else { return nil }
                            return model.messages[index + 1].text
                        }()
                        MessageRow(
                            msg: msg,
                            canSelectDecision: isLatest && !model.isSending && msg.role != "user",
                            nextUserReply: nextReply,
                            onSelectChoice: { choice in model.sendChoice(choice) }
                        )
                        .id(msg.id)
                    }
                    if model.isSending {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(model.activityStatus ?? "Thinking…")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.leading, 4)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.scrollBottomID)
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                ScrollJumpButtons(
                    tracker: scrollJump,
                    toTop: { scroll(proxy, to: Self.scrollTopID, anchor: .top) },
                    toBottom: { scroll(proxy, to: Self.scrollBottomID, anchor: .bottom) }
                )
            }
            .onChange(of: model.messages.count) { old, new in
                guard new > old else { return }
                jumpToBottom(proxy)
            }
            .onChange(of: model.sessionContentEpoch) { _, _ in
                jumpToBottom(proxy)
            }
            .onChange(of: model.isSending) { _, sending in
                guard sending else { return }
                jumpToBottom(proxy)
            }
        }
    }

    private static let scrollBottomID = "chat-scroll-bottom"
    private static let scrollTopID = "chat-scroll-top"

    private func scroll(_ proxy: ScrollViewProxy, to id: String, anchor: UnitPoint) {
        withAnimation(.easeInOut(duration: 0.3)) {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    /// One-shot scroll — never bind `scrollPosition`, which feedback-loops AttributeGraph.
    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            proxy.scrollTo(Self.scrollBottomID, anchor: .bottom)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let err = model.errorMessage, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        model.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if !model.pendingAttachments.isEmpty || model.isStagingAttachment {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.pendingAttachments) { att in
                            pendingAttachmentChip(att)
                        }
                        if model.isStagingAttachment {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Preparing…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }

            if model.isRecordingVoice {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7, height: 7)
                    Text("Listening on-device… edit text anytime or press Enter to send")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 4)
            }

            HStack(alignment: .center, spacing: 8) {
                Button(action: { model.openAttachmentPicker() }) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.isSending)
                .help("Attach image, PDF, document, or audio file")

                if model.largePaste != nil {
                    largePasteComposer
                } else {
                    ComposerTextView(
                        text: $model.input,
                        onSubmit: {
                            if model.hasOutgoingContent, !model.isSending, !model.isStagingAttachment {
                                model.send()
                            }
                        },
                        onLargePaste: { model.attachPasteFromClipboard() },
                        onPasteAttachment: { model.pasteAttachmentFromClipboard() },
                        font: ChatAppearance.nsFont(size: chatFontSize + 0.5, style: chatFontStyle)
                    )
                    .frame(minHeight: 28)
                    .onChange(of: model.input) { _, _ in
                        model.absorbLargeInputIfNeeded()
                    }
                }

                Button(action: { model.toggleVoiceDictation() }) {
                    Image(systemName: model.isRecordingVoice ? "waveform" : "mic.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(model.isRecordingVoice ? Color.red : Color.secondary)
                        .frame(width: 28, height: 28)
                        .background(
                            model.isRecordingVoice ? Color.red.opacity(0.15) : Color.clear,
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .disabled(model.isSending)
                .help(model.isRecordingVoice ? "Stop dictation" : "Dictate with Apple on-device speech (or hold ⌃⇧Space)")

                let canSend = model.hasOutgoingContent && !model.isStagingAttachment
                Button(action: {
                    if model.isSending {
                        model.stop()
                    } else {
                        model.send()
                    }
                }) {
                    Image(systemName: model.isSending ? "stop.fill" : "arrow.up")
                        .font(.system(size: model.isSending ? 11 : 13, weight: .bold))
                        .foregroundStyle(
                            model.isSending
                                ? Color(nsColor: .windowBackgroundColor)
                                : (canSend ? Color.white : Color.secondary.opacity(0.6))
                        )
                        .frame(width: 28, height: 28)
                        .background(
                            model.isSending
                                ? Color.primary.opacity(0.88)
                                : (canSend ? Color.accentColor : Color.primary.opacity(0.08)),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .disabled(!model.isSending && !canSend)
                .help(model.isSending ? "Stop" : "Send")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        model.isRecordingVoice
                            ? Color.red.opacity(0.5)
                            : Color.primary.opacity(0.12),
                        lineWidth: 1
                    )
            )
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func pendingAttachmentChip(_ att: AttachmentItem) -> some View {
        HStack(spacing: 7) {
            if att.isImage, let nsImg = NSImage(contentsOfFile: att.resolvedPath) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: att.symbolName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(att.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text(att.badgeLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Button {
                model.removePendingAttachment(att.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove attachment")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var largePasteComposer: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Large paste ready")
                    .font(.caption.weight(.semibold))
                Text(MessageMarkdown.sizeLabel(model.largePaste ?? ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Clear") {
                model.clearComposer()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onKeyPress(.return, phases: .down) { _ in
            if !model.isSending {
                model.send()
            }
            return .handled
        }
    }
}

/// Hover/copy state stays here so the rest of Hummingbird is not invalidated.
private struct MessageRow: View {
    let msg: ChatMessage
    var canSelectDecision: Bool = false
    var nextUserReply: String? = nil
    var onSelectChoice: ((String) -> Void)? = nil
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        let isUser = msg.role == "user"
        HStack(alignment: .top, spacing: 6) {
            if isUser { Spacer(minLength: 48) }
            MessageBubbleContent(
                text: msg.text,
                attachments: msg.attachments,
                isUser: isUser,
                canSelectDecision: canSelectDecision,
                nextUserReply: nextUserReply,
                onSelectChoice: onSelectChoice
            )
                .overlay(alignment: isUser ? .topLeading : .topTrailing) {
                    if hovering || copied {
                        copyButton
                            .offset(x: isUser ? -4 : 4, y: -4)
                    }
                }
                .padding(4)
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .onHover { hovering = $0 }
            if !isUser { Spacer(minLength: 48) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    private var copyButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(msg.text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(5)
                .background(Color.primary.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .help(copied ? "Copied" : "Copy message")
    }
}

/// Hands window dragging directly to macOS WindowServer (`NSWindow.performDrag(with:)`)
/// so the window stays anchored to the cursor when crossing displays.
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
