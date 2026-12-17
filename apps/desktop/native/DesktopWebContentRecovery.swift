import AppKit
import WebKit

// Each window has its own retry budget. A successful first paint does not rule out a crash loop.
@MainActor final class DesktopWebContentRecovery: NSObject {
    private var lastReload: TimeInterval?
    private var retry: (() -> Void)?

    func recover(_ web: WKWebView, entry: URL, now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                 reveal: () -> Void) {
        guard retry == nil else { return }
        let reload = { [weak web] in
            guard let web else { return }
            if web.url == nil || web.reload() == nil {
                web.load(URLRequest(url: entry))
            }
        }
        guard let lastReload, now - lastReload < 30 else {
            self.lastReload = now
            reload()
            return
        }

        // The page cannot draw its own recovery UI while WebContent is down.
        let title = DesktopLanguage.text("页面意外关闭。", "The page closed unexpectedly.")
        let button = NSButton(title: DesktopLanguage.text("重新加载页面", "Reload Page"),
                              target: self, action: #selector(retryLoad))
        button.keyEquivalent = "\r"
        let prompt = NSStackView(views: [NSTextField(labelWithString: title), button])
        prompt.orientation = .vertical
        prompt.translatesAutoresizingMaskIntoConstraints = false
        let content = web.window?.contentView ?? web
        content.addSubview(prompt)
        NSLayoutConstraint.activate([
            prompt.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            prompt.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        retry = { [weak prompt] in
            prompt?.removeFromSuperview()
            reload()
        }
        reveal()
        web.window?.makeFirstResponder(button)
    }

    @objc private func retryLoad() {
        let reload = retry
        retry = nil
        lastReload = ProcessInfo.processInfo.systemUptime
        reload?()
    }
}
