import AppKit
import SwiftUI
import WebKit

/// Chat content that needs a browser engine: Mermaid diagrams and LaTeX equations.
/// Rendered fully offline with the Mermaid + KaTeX copies bundled in `Contents/Resources/web`.
enum RichBlockKind: String {
    /// ```mermaid fenced block.
    case mermaid
    /// Display equation: `$$…$$`, `\[…\]`, or a ```math / ```latex block.
    case math
    /// A prose paragraph containing inline `\(…\)` math.
    case prose
}

// MARK: - SwiftUI block

struct RichWebBlock: View {
    let kind: RichBlockKind
    let source: String

    @AppStorage(ChatAppearance.sizeKey) private var fontSize: Double = ChatAppearance.defaultSize
    @AppStorage(ChatAppearance.styleKey) private var fontStyle: String = ChatFontStyle.system.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @State private var height: CGFloat
    @State private var error: String?
    @State private var showSource = false
    @State private var flowing = false
    @State private var copied = false
    @State private var hovering = false

    init(kind: RichBlockKind, source: String) {
        self.kind = kind
        self.source = source
        _height = State(initialValue: kind == .mermaid ? 120 : 28)
    }

    var body: some View {
        switch kind {
        case .prose: proseBody
        case .math: mathBody
        case .mermaid: diagramBody
        }
    }

    private var web: some View {
        RichWebView(
            kind: kind,
            source: source,
            fontSize: Double(ChatAppearance.clamped(fontSize)),
            cssFamily: ChatAppearance.style(fontStyle).cssFamily,
            dark: colorScheme == .dark,
            flowing: flowing,
            height: $height,
            error: $error
        )
        .frame(height: height)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var proseBody: some View {
        if error != nil {
            Text(source)
                .font(ChatAppearance.font(size: fontSize, style: fontStyle))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            web
        }
    }

    @ViewBuilder
    private var mathBody: some View {
        if let error {
            sourceView(language: "latex", error: error)
        } else {
            web
                .padding(.vertical, 2)
                .overlay(alignment: .topTrailing) {
                    if hovering {
                        copyButton(help: "Copy LaTeX").padding(4)
                    }
                }
                .onHover { hovering = $0 }
        }
    }

    private var diagramBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("diagram", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if error == nil {
                    if !showSource {
                        Button {
                            flowing.toggle()
                        } label: {
                            Label(flowing ? "Stop" : "Flow", systemImage: flowing ? "stop.fill" : "play.fill")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(flowing ? Color.accentColor : .secondary)
                        .help(flowing ? "Stop flow animation" : "Animate diagram flow")
                    }
                    Button(showSource ? "Diagram" : "Source") {
                        showSource.toggle()
                        if showSource { flowing = false }
                    }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                copyButton(help: "Copy Mermaid source")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06))

            if let error {
                sourceView(language: nil, error: error)
            } else if showSource {
                sourceText
            } else {
                web.padding(10)
            }
        }
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var sourceText: some View {
        Text(source)
            .font(ChatAppearance.codeFont(size: fontSize))
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func sourceView(language: String?, error: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let language {
                CodeBlockView(language: language, code: source)
            } else {
                sourceText
            }
            Label("Couldn't render: \(error)", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .padding(.horizontal, language == nil ? 10 : 0)
                .padding(.bottom, language == nil ? 8 : 0)
        }
    }

    private func copyButton(help: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(source, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(copied ? "Copied" : help)
    }
}

// MARK: - WKWebView bridge

/// Lets the chat scroll when the pointer is over a diagram; horizontal swipes still pan wide equations.
final class PassthroughWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}

struct RichWebView: NSViewRepresentable {
    let kind: RichBlockKind
    let source: String
    let fontSize: Double
    let cssFamily: String
    let dark: Bool
    let flowing: Bool
    @Binding var height: CGFloat
    @Binding var error: String?

    fileprivate var renderKey: String { "\(kind.rawValue)|\(fontSize)|\(cssFamily)|\(dark)|\(source)" }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> PassthroughWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(PiyaWebSchemeHandler.shared, forURLScheme: PiyaWebSchemeHandler.scheme)
        config.userContentController.add(WeakScriptHandler(context.coordinator), name: "piya")
        let web = PassthroughWebView(frame: .zero, configuration: config)
        web.setValue(false, forKey: "drawsBackground") // transparent over the chat bubble
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: PiyaWebSchemeHandler.indexURL))
        return web
    }

    func updateNSView(_ web: PassthroughWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.renderIfNeeded(web)
    }

    static func dismantleNSView(_ web: PassthroughWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "piya")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: RichWebView
        private var loaded = false
        private var renderedKey: String?
        private var appliedFlowing = false

        init(parent: RichWebView) { self.parent = parent }

        func renderIfNeeded(_ web: WKWebView) {
            guard loaded else { return }
            if renderedKey != parent.renderKey {
                renderedKey = parent.renderKey
                appliedFlowing = parent.flowing
                let args: [Any] = [parent.kind.rawValue, parent.source, parent.fontSize, parent.cssFamily, parent.flowing]
                guard let data = try? JSONSerialization.data(withJSONObject: args),
                      let json = String(data: data, encoding: .utf8) else { return }
                web.evaluateJavaScript("render.apply(null, \(json));", completionHandler: nil)
            } else if parent.kind == .mermaid, appliedFlowing != parent.flowing {
                appliedFlowing = parent.flowing
                web.evaluateJavaScript("setFlow(\(parent.flowing ? "true" : "false"));", completionHandler: nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            renderIfNeeded(webView)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            if url.scheme == PiyaWebSchemeHandler.scheme {
                return decisionHandler(.allow)
            }
            // Links inside rendered content open in the browser, never inside the block.
            if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let h = body["height"] as? Double, h > 0 {
                let newHeight = CGFloat(min(h, 2_000))
                if abs(newHeight - parent.height) > 0.5 {
                    DispatchQueue.main.async { self.parent.height = newHeight }
                }
            }
            if let err = body["error"] as? String {
                DispatchQueue.main.async { self.parent.error = err }
            }
        }
    }
}

/// Avoids the WKUserContentController → handler retain cycle.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

// MARK: - Local scheme: page template + bundled assets

/// Serves `piyaweb://local/index.html` (the template below) and `piyaweb://local/<asset>` from
/// `Contents/Resources/web`. Nothing is fetched from the network.
final class PiyaWebSchemeHandler: NSObject, WKURLSchemeHandler {
    static let shared = PiyaWebSchemeHandler()
    static let scheme = "piyaweb"
    static let indexURL = URL(string: "\(scheme)://local/index.html")!

    private let webRoot = Bundle.main.resourceURL?.appendingPathComponent("web", isDirectory: true).standardizedFileURL
    private var cache: [String: Data] = [:]
    private let lock = NSLock()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path
        let data: Data?
        let mime: String
        if path == "/index.html" {
            data = Data(Self.template.utf8)
            mime = "text/html"
        } else {
            data = asset(at: path)
            mime = Self.mimeType(for: (path as NSString).pathExtension)
        }
        guard let data else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)"]
        )!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func asset(at path: String) -> Data? {
        guard let webRoot else { return nil }
        let fileURL = webRoot.appendingPathComponent(String(path.drop(while: { $0 == "/" }))).standardizedFileURL
        // Refuse anything outside Resources/web (e.g. `../`).
        guard fileURL.path.hasPrefix(webRoot.path + "/") else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[fileURL.path] { return cached }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        cache[fileURL.path] = data
        return data
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "js": return "text/javascript"
        case "css": return "text/css"
        case "woff2": return "font/woff2"
        case "svg": return "image/svg+xml"
        default: return "application/octet-stream"
        }
    }

    /// One page per block. Swift calls `render(kind, source, fontSize, cssFamily)` after load;
    /// the page reports its content height (or an error) back through `piya` messages.
    private static let template = #"""
    <!doctype html>
    <html><head><meta charset="utf-8">
    <meta name="color-scheme" content="light dark">
    <link rel="stylesheet" href="katex/katex.min.css">
    <style>
      html, body { margin: 0; padding: 0; background: transparent; overflow: hidden; }
      body { font-size: var(--size, 13px); line-height: 1.45; font-family: var(--family, -apple-system);
             color: #1d1d1f; -webkit-user-select: text; cursor: text; }
      @media (prefers-color-scheme: dark) { body { color: #f2f2f7; } }
      #root { padding: 1px 0; }
      #root.prose { white-space: pre-wrap; word-wrap: break-word; }
      #root.diagram { text-align: center; }
      #root.diagram svg { max-width: 100%; height: auto; }
      #root.diagram g.node,
      #root.diagram g.statediagram-state,
      #root.diagram g.classGroup,
      #root.diagram g.actor {
        transition: opacity 180ms ease, filter 180ms ease;
      }
      #root.diagram svg:has(g.node:hover) g.node:not(:hover) { opacity: 0.58; }
      #root.diagram g.node:hover,
      #root.diagram g.statediagram-state:hover,
      #root.diagram g.classGroup:hover,
      #root.diagram g.actor:hover {
        filter: drop-shadow(0 2px 6px rgba(10, 132, 255, 0.32));
      }
      @keyframes piya-flow-dash {
        from { stroke-dashoffset: 26; }
        to { stroke-dashoffset: 0; }
      }
      #root.diagram.flowing path.flowchart-link,
      #root.diagram.flowing .edgePaths path,
      #root.diagram.flowing .edgePath path,
      #root.diagram.flowing path.transition,
      #root.diagram.flowing path.relation,
      #root.diagram.flowing line.messageLine0,
      #root.diagram.flowing line.messageLine1,
      #root.diagram.flowing path.messageLine0,
      #root.diagram.flowing path.messageLine1 {
        stroke-dasharray: 8 5 !important;
        animation: piya-flow-dash 0.75s linear infinite;
      }
      #root.diagram.flowing svg:has(.piya-step-active) g.node:not(.piya-step-active),
      #root.diagram.flowing svg:has(.piya-step-active) g.statediagram-state:not(.piya-step-active),
      #root.diagram.flowing svg:has(.piya-step-active) g.classGroup:not(.piya-step-active),
      #root.diagram.flowing svg:has(.piya-step-active) g.actor:not(.piya-step-active) {
        opacity: 0.55;
      }
      #root.diagram.flowing .piya-step-active {
        opacity: 1 !important;
        filter: drop-shadow(0 0 8px rgba(10, 132, 255, 0.55));
      }
      @media (prefers-reduced-motion: reduce) {
        #root.diagram * { animation: none !important; transition: none !important; }
      }
      #root.math { text-align: center; }
      .katex-display { margin: 2px 0; overflow-x: auto; overflow-y: hidden; padding: 2px 0; }
      .katex { font-size: 1.1em; }
      a { color: #0a84ff; }
    </style>
    <script src="katex/katex.min.js"></script>
    <script src="katex/contrib/auto-render.min.js"></script>
    </head><body><div id="root"></div>
    <script>
      const reducedMotion = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
      let flowTimer = null;
      let hasAnimatedOnce = false;
      let desiredFlow = false;
      function post(msg) { window.webkit.messageHandlers.piya.postMessage(msg); }
      function report() {
        const h = document.getElementById('root').getBoundingClientRect().height;
        post({ height: Math.ceil(h) + 2 });
      }
      new ResizeObserver(report).observe(document.getElementById('root'));
      function loadMermaid() {
        return new Promise((resolve, reject) => {
          if (window.mermaid) return resolve();
          const s = document.createElement('script');
          s.src = 'mermaid/mermaid.min.js';
          s.onload = () => resolve();
          s.onerror = () => reject(new Error('Mermaid failed to load'));
          document.head.appendChild(s);
        });
      }
      function stopFlow() {
        if (flowTimer) { clearInterval(flowTimer); flowTimer = null; }
        const root = document.getElementById('root');
        root.classList.remove('flowing');
        root.querySelectorAll('.piya-step-active').forEach(el => el.classList.remove('piya-step-active'));
      }
      function setFlow(active) {
        desiredFlow = !!active;
        stopFlow();
        if (!active) return;
        const root = document.getElementById('root');
        // Toggled before Mermaid finished rendering: render() applies desiredFlow when done.
        if (!root.querySelector('svg')) return;
        root.classList.add('flowing');
        if (reducedMotion()) return;
        const nodes = Array.from(root.querySelectorAll('g.node, g.statediagram-state, g.classGroup, g.actor'));
        if (nodes.length < 2) return;
        let idx = 0;
        const highlight = () => {
          nodes.forEach((n, i) => n.classList.toggle('piya-step-active', i === idx));
          idx = (idx + 1) % nodes.length;
        };
        highlight();
        flowTimer = setInterval(highlight, 650);
      }
      function animateEntrance(svg) {
        if (!svg || hasAnimatedOnce || reducedMotion()) return;
        hasAnimatedOnce = true;
        const nodes = Array.from(svg.querySelectorAll('g.node, g.cluster, g.statediagram-state, g.classGroup, g.actor'));
        const edges = Array.from(svg.querySelectorAll('path.flowchart-link, .edgePaths path, .edgePath path, path.transition, path.relation'));
        const labels = Array.from(svg.querySelectorAll('.edgeLabel'));
        const edgeMeta = [];
        nodes.forEach((el, i) => {
          const delay = Math.min(i * 35, 350);
          el.style.opacity = '0';
          el.style.transition = `opacity 260ms ease ${delay}ms`;
        });
        edges.forEach((el, i) => {
          let len = 0;
          try { len = el.getTotalLength(); } catch (_) { return; }
          if (!len || !isFinite(len)) return;
          const prevDash = el.style.strokeDasharray;
          const prevOffset = el.style.strokeDashoffset;
          const delay = Math.min(80 + i * 35, 400);
          el.style.strokeDasharray = String(len);
          el.style.strokeDashoffset = String(len);
          el.style.transition = `stroke-dashoffset 380ms cubic-bezier(0.22, 1, 0.36, 1) ${delay}ms`;
          edgeMeta.push({ el, prevDash, prevOffset, delay });
        });
        labels.forEach((el, i) => {
          const delay = Math.min(180 + i * 30, 450);
          el.style.opacity = '0';
          el.style.transition = `opacity 220ms ease ${delay}ms`;
        });
        void svg.getBoundingClientRect();
        requestAnimationFrame(() => {
          nodes.forEach((el, i) => {
            const delay = Math.min(i * 35, 350);
            el.style.opacity = '1';
            setTimeout(() => { el.style.opacity = ''; el.style.transition = ''; }, delay + 320);
          });
          edgeMeta.forEach(({ el, prevDash, prevOffset, delay }) => {
            el.style.strokeDashoffset = '0';
            setTimeout(() => {
              el.style.strokeDasharray = prevDash;
              el.style.strokeDashoffset = prevOffset;
              el.style.transition = '';
            }, delay + 440);
          });
          labels.forEach((el, i) => {
            const delay = Math.min(180 + i * 30, 450);
            el.style.opacity = '1';
            setTimeout(() => { el.style.opacity = ''; el.style.transition = ''; }, delay + 280);
          });
        });
      }
      async function render(kind, source, size, family, flowing) {
        desiredFlow = !!flowing;
        stopFlow();
        document.body.style.setProperty('--size', size + 'px');
        document.body.style.setProperty('--family', family);
        const root = document.getElementById('root');
        try {
          if (kind === 'mermaid') {
            root.className = 'diagram';
            await loadMermaid();
            const dark = matchMedia('(prefers-color-scheme: dark)').matches;
            mermaid.initialize({ startOnLoad: false, securityLevel: 'strict',
                                 theme: dark ? 'dark' : 'default', fontFamily: family });
            const id = 'piya' + Date.now();
            try {
              const { svg } = await mermaid.render(id, source);
              root.innerHTML = svg;
            } finally {
              document.querySelectorAll('[id^="d' + id + '"]').forEach(n => n.remove());
            }
            const svgEl = root.querySelector('svg');
            if (desiredFlow) {
              hasAnimatedOnce = true;
              setFlow(true);
            } else {
              animateEntrance(svgEl);
            }
          } else if (kind === 'math') {
            root.className = 'math';
            katex.render(source, root, { displayMode: true, throwOnError: true, strict: 'ignore', trust: false });
          } else {
            root.className = 'prose';
            root.textContent = source;
            renderMathInElement(root, {
              delimiters: [
                { left: '$$', right: '$$', display: true },
                { left: '\\[', right: '\\]', display: true },
                { left: '\\(', right: '\\)', display: false }
              ],
              throwOnError: false, strict: 'ignore', trust: false
            });
          }
          report();
        } catch (e) {
          post({ error: String((e && e.message) || e) });
        }
      }
    </script>
    </body></html>
    """#
}
