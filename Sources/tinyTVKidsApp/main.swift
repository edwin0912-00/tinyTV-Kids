import AppKit
import WebKit
import TinyTVKidsCore

@main
struct TinyTVKidsMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = KidsApp()
        KidsApp.shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class KidsApp: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static var shared: KidsApp!
    private(set) var window: NSWindow?
    private var web: WKWebView?
    private let server = PhoneServer()

    func applicationDidFinishLaunching(_ note: Notification) {
        try? FileManager.default.createDirectory(at: Kids.support, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Kids.cache, withIntermediateDirectories: true)
        buildMenu()
        server.start()
        Kino.shared.warmUp()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let w = NSWindow(contentRect: screen, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "tinyTV Kids"
        w.appearance = NSAppearance(named: .darkAqua)
        w.collectionBehavior = [.fullScreenPrimary, .managed]
        w.minSize = NSSize(width: 640, height: 420)
        w.backgroundColor = NSColor(calibratedRed: 0.055, green: 0.059, blue: 0.075, alpha: 1)
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "tinyTVKids")
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: screen, configuration: config)
        view.autoresizingMask = [.width, .height]
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = false
        view.underPageBackgroundColor = w.backgroundColor
        w.contentView = view
        window = w; web = view
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        loadChooser()
        DispatchQueue.main.async { [weak self] in self?.window?.toggleFullScreen(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ note: Notification) { Schedule.shared.save() }

    private func loadChooser() {
        guard let web else { return }
        web.load(URLRequest(url: URL(string: "http://127.0.0.1:\(Kids.apiPort)/kino")!))
    }

    private func buildMenu() {
        let main = NSMenu()
        let app = NSMenu(title: "tinyTV Kids")
        app.addItem(withTitle: "About tinyTV Kids", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Choose a video folder…", action: #selector(chooseFolder), keyEquivalent: "o")
        app.addItem(withTitle: "Show video folder in Finder", action: #selector(openLibraryFolder), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit tinyTV Kids", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(); appItem.submenu = app; main.addItem(appItem)
        NSApp.mainMenu = main
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = "Add folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        LocalLibrary.shared.addFolder(url)
        web?.evaluateJavaScript("window.libChanged && window.libChanged()")
    }

    @objc private func openLibraryFolder() {
        LocalLibrary.shared.ensureDefaultFolder()
        NSWorkspace.shared.open(LocalLibrary.defaultFolder)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let command = body["cmd"] as? String else { return }
        if command == "chooseFolder" { chooseFolder() }
        if command == "openFolder" { openLibraryFolder() }
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if url?.scheme == "about" || url?.scheme == "blob" || url?.scheme == "data" { decisionHandler(.allow); return }
        if url?.host == "127.0.0.1", url?.port == Int(Kids.apiPort) { decisionHandler(.allow); return }
        decisionHandler(.cancel)
    }

    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert(); alert.messageText = message; alert.runModal(); completionHandler()
    }
    func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert(); alert.messageText = message; alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
}
