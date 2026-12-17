import AppKit
import WebKit

// No window is shown and no request leaves the test.
@MainActor private final class TestWebView: WKWebView {
    var loads: [URL] = []
    var reloads = 0
    override var url: URL? { loads.last }
    override func reload() -> WKNavigation? {
        reloads += 1
        return nil // WebKit could not create a navigation, so the host must load the entry.
    }
    override func load(_ request: URLRequest) -> WKNavigation? {
        loads.append(request.url!)
        return nil
    }
}

@main struct WebContentRecoveryCheck {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = TestWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 540), configuration: configuration)
        let entry = URL(string: "hh://app/index.html#chat")!
        let recovery = DesktopWebContentRecovery()
        let now = ProcessInfo.processInfo.systemUptime
        var reveals = 0
        recovery.recover(web, entry: entry, now: now) { reveals += 1 }
        precondition(web.loads == [entry] && reveals == 0)

        // A second termination before launchContentReady must surface a native way out.
        for second in [1.0, 2.0] {
            recovery.recover(web, entry: entry, now: now + second) { reveals += 1 }
        }
        precondition(web.loads == [entry] && reveals == 1)
        let prompts = web.subviews.compactMap { $0 as? NSStackView }
        precondition(prompts.count == 1)
        let button = prompts[0].arrangedSubviews.compactMap { $0 as? NSButton }.first!
        precondition(button.title == (CommandLine.arguments.last == "en" ? "Reload Page" : "重新加载页面"))
        button.performClick(nil)
        precondition(web.loads == [entry, entry] && prompts[0].superview == nil)
        recovery.recover(web, entry: entry, now: now + 60) { reveals += 1 }
        precondition(web.loads == [entry, entry, entry] && web.reloads == 2 && reveals == 1)

        var navigation = CompanionNavigation()
        navigation.ready = true
        navigation.enqueue(.budget)
        let (stale, _) = navigation.beginDelivery()!
        let originalPage = navigation.page
        navigation.pageEnded()
        precondition(navigation.page != originalPage && navigation.beginDelivery() == nil)
        navigation.finishDelivery(stale, delivered: true)
        navigation.ready = true
        guard case let (budget, .budget)? = navigation.beginDelivery() else {
            preconditionFailure("A callback from the terminated page consumed the budget request")
        }

        navigation.pageEnded()
        let item = CompanionItem(key: "latest", kind: "result", conversationId: "chat-1", goalId: nil,
                                 runId: "active-run", approvalId: nil, title: "Done", summary: "",
                                 createdAt: "", requiresAction: false, systemNotification: false)
        navigation.enqueue(.attention(nil))
        navigation.enqueue(.attention(item))
        navigation.pageEnded() // Provisional navigation starts after the companion click.
        precondition(navigation.beginDelivery() == nil)
        navigation.ready = true
        guard case let (delivery, .attention(target))? = navigation.beginDelivery() else {
            preconditionFailure("The ready page did not receive the latest companion target")
        }
        precondition(target == item)
        navigation.finishDelivery(budget, delivered: true)
        precondition(navigation.beginDelivery() == nil)
        navigation.finishDelivery(delivery, delivered: false)
        let (retry, _) = navigation.beginDelivery()!
        navigation.finishDelivery(retry, delivered: true)
        precondition(navigation.beginDelivery() == nil)
        print("Web content recovery passed")
    }
}
