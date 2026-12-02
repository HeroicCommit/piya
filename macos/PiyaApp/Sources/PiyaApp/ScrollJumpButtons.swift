import AppKit
import SwiftUI

/// "Jump to top / bottom" buttons for the chat transcript.
///
/// The top button appears while you scroll up (and aren't already near the top); the bottom
/// button while you scroll down (and aren't near the bottom). Both fade out after a short
/// pause unless the pointer is over them.
///
/// Scroll position comes straight from the enclosing `NSScrollView`'s clip view, so scrolling
/// never re-renders the message list — only the two small buttons observe this tracker.
@MainActor
final class ScrollJumpTracker: ObservableObject {
    @Published private(set) var showTop = false
    @Published private(set) var showBottom = false

    var hovering = false {
        didSet { if !hovering { scheduleHide() } }
    }

    private var lastOffset: CGFloat?
    private var hideWork: DispatchWorkItem?
    /// Within this distance of an edge, the button for that edge stays hidden.
    private let edgeSlack: CGFloat = 120
    private let idleHideDelay: TimeInterval = 2.0

    /// `offset` = distance scrolled from the top; `maxOffset` = furthest possible.
    func update(offset: CGFloat, maxOffset: CGFloat) {
        defer { lastOffset = offset }
        guard maxOffset > edgeSlack * 2 else { return set(top: false, bottom: false) }
        guard let last = lastOffset else { return }
        let delta = offset - last
        guard abs(delta) >= 1 else { return }

        let canGoUp = offset > edgeSlack
        let canGoDown = offset < maxOffset - edgeSlack
        if delta < 0 {
            set(top: canGoUp, bottom: false)
        } else {
            set(top: false, bottom: canGoDown)
        }
        scheduleHide()
    }

    func dismiss() { set(top: false, bottom: false) }

    private func set(top: Bool, bottom: Bool) {
        guard top != showTop || bottom != showBottom else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            showTop = top
            showBottom = bottom
        }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hovering else { return }
            self.dismiss()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleHideDelay, execute: work)
    }
}

/// Invisible view placed inside the ScrollView content; reports the clip view's scroll offset.
struct ScrollOffsetObserver: NSViewRepresentable {
    let tracker: ScrollJumpTracker

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.tracker = tracker
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.tracker = tracker
    }

    final class ObserverView: NSView {
        weak var tracker: ScrollJumpTracker?
        private weak var observedClip: NSClipView?
        private var token: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The SwiftUI hierarchy is attached a moment after the window; retry once on the next runloop.
            attach()
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        private func attach() {
            guard let clip = enclosingScrollView?.contentView, clip !== observedClip else { return }
            if let token { NotificationCenter.default.removeObserver(token) }
            observedClip = clip
            clip.postsBoundsChangedNotifications = true
            token = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clip,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        private func report() {
            guard let clip = observedClip, let doc = clip.documentView else { return }
            let viewport = clip.bounds.height
            let maxOffset = max(0, doc.frame.height - viewport)
            let y = clip.bounds.origin.y
            let offset = doc.isFlipped ? y : maxOffset - y
            tracker?.update(offset: offset, maxOffset: maxOffset)
        }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }
    }
}

/// The two floating buttons; overlay them on the chat ScrollView.
struct ScrollJumpButtons: View {
    @ObservedObject var tracker: ScrollJumpTracker
    let toTop: () -> Void
    let toBottom: () -> Void

    var body: some View {
        VStack {
            if tracker.showTop {
                button("arrow.up.to.line", help: "Jump to the beginning", action: toTop)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
            Spacer(minLength: 0)
            if tracker.showBottom {
                button("arrow.down.to.line", help: "Jump to the latest message", action: toBottom)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .padding(.vertical, 10)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button {
            tracker.dismiss()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { tracker.hovering = $0 }
    }
}
