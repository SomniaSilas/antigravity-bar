import AppKit
import SwiftUI
import WebKit

/// Hosts Antigravity Desktop's own live same-origin Web UI inside our native frosted-glass panel
/// for 100% millisecond real-time bidirectional sync with the main window.
struct DesktopWebView: NSViewRepresentable {
    let url: URL
    let csrfToken: String
    let reloadToken: Int
    let navigateTarget: RunningConversation?
    let navigateTick: Int
    let onModalStateChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onModalStateChange: onModalStateChange)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")

        let bootstrapJS = Self.makeBootstrapScript(csrfToken: csrfToken)
        let userScript = WKUserScript(source: bootstrapJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(userScript)

        let webView = KeyEquivalentWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = false

        context.coordinator.loadedURL = url
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastNavigateTick = navigateTick
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.loadedURL != url || context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.loadedURL = url
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.lastNavigateTick = navigateTick
            webView.configuration.userContentController.removeAllUserScripts()
            let script = WKUserScript(
                source: Self.makeBootstrapScript(csrfToken: csrfToken),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            webView.configuration.userContentController.addUserScript(script)
            webView.load(URLRequest(url: url))
            return
        }

        if context.coordinator.lastNavigateTick != navigateTick, let target = navigateTarget {
            context.coordinator.lastNavigateTick = navigateTick
            let escapedId = target.id
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            let escapedTitle = target.title
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            let js = "window.__agyBarNavigateToConversation && window.__agyBarNavigateToConversation('\(escapedId)', '\(escapedTitle)');"
            webView.evaluateJavaScript(js)
        }
    }

    private static func makeBootstrapScript(csrfToken: String) -> String {
        let escapedToken = csrfToken
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        return """
        (function() {
          const TOKEN = "\(escapedToken)";

          // 1. Auto-populate csrfToken when hub inline script sets window.__APP_CONFIG__
          let _appConfig = undefined;
          Object.defineProperty(window, '__APP_CONFIG__', {
            configurable: true,
            enumerable: true,
            get() { return _appConfig; },
            set(val) {
              if (val && typeof val === 'object') {
                val = Object.assign({}, val, { csrfToken: val.csrfToken || TOKEN });
              }
              _appConfig = val;
            }
          });

          // 2. Ensure same-origin fetch calls always carry the CSRF headers
          const origFetch = window.fetch.bind(window);
          window.fetch = function(input, init) {
            try {
              const reqUrl = typeof input === 'string' ? input : (input && input.url ? input.url : '');
              const isLocal = !reqUrl || reqUrl.startsWith('/') || reqUrl.startsWith(window.location.origin);
              if (isLocal && TOKEN) {
                init = Object.assign({}, init || {});
                const headers = new Headers(init.headers || (input instanceof Request ? input.headers : undefined));
                if (!headers.has('x-codeium-csrf-token')) headers.set('x-codeium-csrf-token', TOKEN);
                if (!headers.has('x-antigravity-csrf-token')) headers.set('x-antigravity-csrf-token', TOKEN);
                init.headers = headers;
              }
            } catch (_) {}
            return origFetch(input, init);
          };

          // 3. Inject compact chip bar + full-width overlay sidebar styles ONCE (never rewrite on mutations!)
          function ensureStyles() {
            if (document.getElementById('__agy_bar_styles')) return;
            const styleEl = document.createElement('style');
            styleEl.id = '__agy_bar_styles';
            styleEl.textContent = `
              body {
                overflow-x: hidden !important;
              }

              /* Compact single-row colored pill bar above composer */
              [data-agy-bar-ctx-row="1"] {
                display: flex !important;
                flex-direction: row !important;
                flex-wrap: nowrap !important;
                align-items: center !important;
                gap: 5px !important;
                padding: 5px 8px 3px 8px !important;
                margin-bottom: 2px !important;
                overflow-x: auto !important;
                scrollbar-width: none !important;
              }
              [data-agy-bar-ctx-row="1"]::-webkit-scrollbar {
                display: none !important;
              }

              [data-agy-bar-chip] {
                display: inline-flex !important;
                align-items: center !important;
                gap: 4px !important;
                height: 22px !important;
                min-height: 22px !important;
                padding: 0 7px !important;
                border-radius: 6px !important;
                font-size: 11px !important;
                font-weight: 500 !important;
                line-height: 1 !important;
                white-space: nowrap !important;
                flex-shrink: 0 !important;
                border: 0.75px solid transparent !important;
                transition: filter 0.12s ease !important;
              }
              [data-agy-bar-chip]:hover {
                filter: brightness(1.15) !important;
              }
              [data-agy-bar-chip] svg {
                width: 11.5px !important;
                height: 11.5px !important;
                flex-shrink: 0 !important;
              }
              /* Hide trailing dropdown chevron icon inside each chip */
              [data-agy-bar-chip] svg:last-of-type:not(:first-of-type),
              [data-agy-bar-chip] > span:last-child svg:only-child {
                display: none !important;
              }

              /* Dark mode chip palette (default) */
              [data-agy-bar-chip="env"] {
                background: rgba(59, 130, 246, 0.24) !important;
                border-color: rgba(96, 165, 250, 0.42) !important;
                color: #bfdbfe !important;
              }
              [data-agy-bar-chip="project"] {
                background: rgba(168, 85, 247, 0.24) !important;
                border-color: rgba(192, 132, 252, 0.42) !important;
                color: #e9d5ff !important;
                max-width: 175px !important;
                flex-shrink: 1 !important;
                overflow: hidden !important;
              }
              [data-agy-bar-chip="project"] span,
              [data-agy-bar-chip="project"] div {
                overflow: hidden !important;
                text-overflow: ellipsis !important;
                white-space: nowrap !important;
              }
              [data-agy-bar-chip="checkout"] {
                background: rgba(20, 184, 166, 0.24) !important;
                border-color: rgba(45, 212, 191, 0.42) !important;
                color: #99f6e4 !important;
              }

              /* High-contrast Light mode chip palette */
              html[data-agy-bar-theme="light"] [data-agy-bar-chip="env"] {
                background: rgba(37, 99, 235, 0.12) !important;
                border-color: rgba(37, 99, 235, 0.30) !important;
                color: #1d4ed8 !important;
              }
              html[data-agy-bar-theme="light"] [data-agy-bar-chip="project"] {
                background: rgba(126, 34, 206, 0.12) !important;
                border-color: rgba(126, 34, 206, 0.28) !important;
                color: #6b21a8 !important;
              }
              html[data-agy-bar-theme="light"] [data-agy-bar-chip="checkout"] {
                background: rgba(13, 148, 136, 0.13) !important;
                border-color: rgba(13, 148, 136, 0.32) !important;
                color: #0f766e !important;
              }
              [data-agy-bar-chip] * {
                color: inherit !important;
              }

              /* Full-width overlay sidebar when toggled open in narrow popover */
              @media (max-width: 680px) {
                [data-agy-bar-sidebar-open="1"] {
                  width: 100% !important;
                  min-width: 100% !important;
                  max-width: 100% !important;
                  flex: 1 1 100% !important;
                  padding-left: 8px !important;
                  padding-right: 8px !important;
                  overflow-y: auto !important;
                }
                [data-agy-bar-sidebar-open="1"] > *,
                [data-agy-bar-sidebar-open="1"] > * > * {
                  width: 100% !important;
                  max-width: 100% !important;
                }
                [data-agy-bar-sidebar-open="1"] ~ * {
                  display: none !important;
                }
              }
            `;
            (document.head || document.documentElement).appendChild(styleEl);
          }

          function setAttrIfChanged(el, name, value) {
            if (el.getAttribute(name) !== value) {
              el.setAttribute(name, value);
            }
          }

          function replaceLeafText(el, fromExact, toText) {
            const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, null);
            let node;
            while ((node = walker.nextNode())) {
              const trimmed = (node.nodeValue || '').trim();
              if (trimmed === fromExact) {
                node.nodeValue = node.nodeValue.replace(fromExact, toText);
              }
            }
          }

          let knownToggleSidebarBtn = null;

          // Capture the exact top-bar Toggle Sidebar button whenever the user clicks it
          document.addEventListener('click', function(ev) {
            const btn = ev.target && ev.target.closest ? ev.target.closest('button') : null;
            if (!btn) return;
            const r = btn.getBoundingClientRect();
            const txt = (btn.textContent || '').trim();
            if (r.top >= 0 && r.top < 52 && r.left > 70 && r.left < 175 && txt === '' && r.width < 44 && r.height < 44) {
              knownToggleSidebarBtn = btn;
            }
          }, true);

          function findToggleSidebarButton() {
            if (knownToggleSidebarBtn && document.contains(knownToggleSidebarBtn)) {
              const r = knownToggleSidebarBtn.getBoundingClientRect();
              if (r.top >= 0 && r.top < 52 && r.width > 0) {
                return knownToggleSidebarBtn;
              }
            }
            const buttons = Array.from(document.querySelectorAll('button'));
            for (const btn of buttons) {
              const r = btn.getBoundingClientRect();
              if (r.top < 0 || r.top >= 52 || r.width === 0) continue;
              const aria = (
                (btn.getAttribute('aria-label') || '') + ' ' +
                (btn.getAttribute('title') || '')
              ).toLowerCase();
              if (aria.includes('sidebar') || aria.includes('侧边栏')) {
                knownToggleSidebarBtn = btn;
                return btn;
              }
            }
            return null;
          }

          function enhanceComposerContextBar() {
            const buttons = Array.from(document.querySelectorAll('button'));
            let envBtn = null;
            let checkoutBtn = null;

            for (const btn of buttons) {
              // Never modify buttons inside modal dialogs (like "Create Project")
              if (btn.closest('[role="dialog"], [aria-modal="true"]')) continue;
              const txt = (btn.textContent || '').trim();
              if (!envBtn && (txt === 'This Computer' || txt === '本机')) {
                envBtn = btn;
              } else if (!checkoutBtn && (txt === 'Local Checkout' || txt === 'Local' || txt === 'Worktree')) {
                checkoutBtn = btn;
              }
            }

            if (!envBtn && !checkoutBtn) return;

            // Require both envBtn and checkoutBtn (or a composer textarea/contenteditable nearby)
            let row = null;
            if (envBtn && checkoutBtn) {
              let cur = envBtn.parentElement;
              while (cur && cur !== document.body) {
                if (cur.contains(checkoutBtn)) {
                  row = cur;
                  break;
                }
                cur = cur.parentElement;
              }
            } else {
              const anchor = envBtn || checkoutBtn;
              // Only apply if this button is in the lower half of the viewport (composer area)
              if (anchor.getBoundingClientRect().top < window.innerHeight * 0.45) return;
              row = anchor.parentElement;
            }
            if (!row || row.closest('[role="dialog"], [aria-modal="true"]')) return;

            setAttrIfChanged(row, 'data-agy-bar-ctx-row', '1');

            // Detect actual page theme (light vs dark) from body background luminance
            try {
              const bg = getComputedStyle(document.body).backgroundColor || '';
              const m = bg.match(/rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)/);
              let isLight = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches;
              if (m) {
                const lum = 0.299 * (+m[1]) + 0.587 * (+m[2]) + 0.114 * (+m[3]);
                isLight = lum > 140;
              }
              setAttrIfChanged(document.documentElement, 'data-agy-bar-theme', isLight ? 'light' : 'dark');
            } catch (_) {}

            const rowButtons = Array.from(row.querySelectorAll('button'));
            let projectAssigned = false;
            for (let i = 0; i < rowButtons.length; i++) {
              const btn = rowButtons[i];
              const txt = (btn.textContent || '').trim();
              if (!btn.title && txt) btn.title = txt;

              if (btn === envBtn || txt === 'This Computer' || txt === '本机') {
                setAttrIfChanged(btn, 'data-agy-bar-chip', 'env');
                replaceLeafText(btn, 'This Computer', '本机');
              } else if (btn === checkoutBtn || txt === 'Local Checkout' || txt === 'Local' || txt === 'Worktree') {
                setAttrIfChanged(btn, 'data-agy-bar-chip', 'checkout');
                replaceLeafText(btn, 'Local Checkout', 'Local');
              } else if (txt.length > 0 && rowButtons.length <= 4) {
                if (!projectAssigned) {
                  setAttrIfChanged(btn, 'data-agy-bar-chip', 'project');
                  projectAssigned = true;
                } else {
                  // Third chip (e.g. git branch like "main") gets distinct teal color
                  setAttrIfChanged(btn, 'data-agy-bar-chip', 'checkout');
                }
              }
            }
          }

          let sidebarListenerAttached = new WeakSet();

          function enhanceSidebarOverlay() {
            let sidebar = document.querySelector('[data-agy-bar-sidebar="1"]');

            if (!sidebar || !document.contains(sidebar)) {
              sidebar = null;
              const allBtns = Array.from(document.querySelectorAll('button, a'));
              const newConvBtn = allBtns.find(el => {
                if (el.closest('[role="dialog"], [aria-modal="true"]')) return false;
                const t = (el.textContent || '').trim();
                return t === 'New Conversation' || t === '新建对话' || t.startsWith('New Co');
              });
              if (newConvBtn) {
                // Walk up to the outermost left-pane container (stops before full-width layout parent)
                let best = null;
                let cur = newConvBtn.parentElement;
                while (cur && cur !== document.body) {
                  const rect = cur.getBoundingClientRect();
                  const txt = cur.textContent || '';
                  const isFullWidthLayout = rect.width >= window.innerWidth * 0.85 && cur.children.length >= 2;
                  if (isFullWidthLayout) break;
                  if (
                    rect.height > window.innerHeight * 0.5 &&
                    rect.left < 16 &&
                    (txt.includes('Settings') || txt.includes('Plugins') || txt.includes('Automations') || txt.includes('设置'))
                  ) {
                    best = cur;
                  }
                  cur = cur.parentElement;
                }
                sidebar = best;
              }
            }

            if (!sidebar) return;

            setAttrIfChanged(sidebar, 'data-agy-bar-sidebar', '1');

            const isClosed =
              sidebar.style.width === '0px' ||
              sidebar.style.display === 'none' ||
              sidebar.getAttribute('data-state') === 'closed' ||
              sidebar.getAttribute('aria-hidden') === 'true' ||
              getComputedStyle(sidebar).display === 'none';

            if (isClosed) {
              if (sidebar.hasAttribute('data-agy-bar-sidebar-open')) {
                sidebar.removeAttribute('data-agy-bar-sidebar-open');
              }
            } else {
              setAttrIfChanged(sidebar, 'data-agy-bar-sidebar-open', '1');
            }

            // Auto-collapse sidebar right after React processes the navigation click
            if (!sidebarListenerAttached.has(sidebar)) {
              sidebarListenerAttached.add(sidebar);
              sidebar.addEventListener('click', function(ev) {
                if (window.innerWidth >= 680) return;
                const el = ev.target && ev.target.closest
                  ? ev.target.closest('button, a, [role="button"], [role="listitem"], [role="menuitem"], li')
                  : null;
                if (!el || !sidebar.contains(el)) return;
                const t = (el.textContent || '').trim();
                if (/^Show \\d+ More$/i.test(t) || /^显示更多/.test(t)) return;
                const r = el.getBoundingClientRect();
                if (t === '' && r.width < 36 && r.height < 36) return;

                setTimeout(() => {
                  const toggleBtn = findToggleSidebarButton();
                  if (toggleBtn && document.contains(sidebar) && sidebar.getAttribute('data-agy-bar-sidebar-open') === '1') {
                    toggleBtn.click();
                  }
                }, 60);
              }, false);
            }
          }

          let enhanceTimer = null;
          let lastTypingAt = 0;

          // Track active typing so DOM enhancement NEVER competes with keystrokes or IME composition
          document.addEventListener('keydown', () => { lastTypingAt = Date.now(); }, true);
          document.addEventListener('input', () => { lastTypingAt = Date.now(); }, true);
          document.addEventListener('compositionupdate', () => { lastTypingAt = Date.now(); }, true);

          function runEnhance() {
            enhanceTimer = null;
            if (Date.now() - lastTypingAt < 350) {
              enhanceTimer = setTimeout(runEnhance, 350);
              return;
            }
            ensureStyles();
            enhanceComposerContextBar();
            enhanceSidebarOverlay();
          }

          function scheduleEnhance(mutations) {
            // Skip pure text/editor mutations while typing
            if (Date.now() - lastTypingAt < 350) {
              if (!enhanceTimer) enhanceTimer = setTimeout(runEnhance, 380);
              return;
            }
            if (mutations && mutations.length > 0) {
              const allInEditor = mutations.every(m => {
                const t = m.target && m.target.nodeType === 1 ? m.target : (m.target && m.target.parentElement);
                return t && t.closest && t.closest('textarea, input, [contenteditable="true"]');
              });
              if (allInEditor) return;
            }
            if (enhanceTimer) return;
            enhanceTimer = setTimeout(runEnhance, 160);
          }

          function boot() {
            ensureStyles();
            runEnhance();
            const observer = new MutationObserver(scheduleEnhance);
            observer.observe(document.documentElement, {
              childList: true,
              subtree: true,
              attributes: true,
              attributeFilter: ['style', 'data-state', 'aria-hidden']
            });
          }

          window.__agyBarNavigateToConversation = function(convId, title) {
            try {
              // 1. If a link or item with the conversation ID is already in DOM, click it for instant SPA routing
              if (convId) {
                const byHref = document.querySelector(`a[href*="${convId}"], [data-conversation-id="${convId}"]`);
                if (byHref) {
                  byHref.click();
                  return;
                }
              }

              // 2. If a visible sidebar item matches the conversation title, click it
              if (title) {
                const items = Array.from(document.querySelectorAll('a, button, [role="listitem"], [role="button"]'));
                const match = items.find(el => {
                  const t = (el.textContent || '').trim();
                  return t && (t === title || t.startsWith(title.slice(0, 16)));
                });
                if (match) {
                  match.click();
                  return;
                }
              }

              // 3. Otherwise navigate via URL pattern (preserve existing SPA route prefix if current URL already has a UUID)
              if (convId) {
                const uuidRe = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;
                if (uuidRe.test(window.location.href)) {
                  window.location.href = window.location.href.replace(uuidRe, convId);
                } else {
                  window.location.href = new URL('/conversation/' + convId, window.location.origin).href;
                }
              }
            } catch (_) {}
          };

          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', boot, { once: true });
          } else {
            boot();
          }
        })();
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var loadedURL: URL?
        var lastReloadToken: Int = 0
        var lastNavigateTick: Int = 0
        let onModalStateChange: (Bool) -> Void

        init(onModalStateChange: @escaping (Bool) -> Void) {
            self.onModalStateChange = onModalStateChange
        }

        // Trust local Antigravity Hub self-signed HTTPS certificate (127.0.0.1 / localhost only)
        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let host = challenge.protectionSpace.host
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               (host == "127.0.0.1" || host == "localhost"),
               let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        }

        // Open external links in default browser
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let targetURL = navigationAction.request.url {
                NSWorkspace.shared.open(targetURL)
            }
            return nil
        }

        // Support native file upload picker from inside Antigravity Web UI
        func webView(
            _ webView: WKWebView,
            runOpenPanelWith parameters: WKOpenPanelParameters,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping ([URL]?) -> Void
        ) {
            onModalStateChange(true)
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            let res = panel.runModal()
            onModalStateChange(false)
            completionHandler(res == .OK ? panel.urls : nil)
        }
    }
}

/// WKWebView subclass that guarantees Cmd+C/V/X/A/Z work inside LSUIElement panels without a main menu bar.
private final class KeyEquivalentWebView: WKWebView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "c":
                NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
                return true
            case "v":
                NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
                return true
            case "x":
                NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
                return true
            case "a":
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
                return true
            case "z":
                NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
                return true
            default:
                break
            }
        } else if mods == [.command, .shift],
                  event.charactersIgnoringModifiers?.lowercased() == "z" {
            NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
