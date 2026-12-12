import Cocoa
import UserNotifications
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler, WKDownloadDelegate, UNUserNotificationCenterDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        buildMenu()

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let contentController = WKUserContentController()
        contentController.add(self, name: "kvaellNative")
        contentController.addUserScript(WKUserScript(
            source: Self.notificationShim,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true))
        configuration.userContentController = contentController

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 750),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = "Kväll"
        window.minSize = NSSize(width: 800, height: 550)
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if let indexURL = Bundle.main.url(forResource: "index", withExtension: "html"),
           let resourceURL = Bundle.main.resourceURL {
            webView.loadFileURL(indexURL, allowingReadAccessTo: resourceURL)
        }

        UpdateChecker.checkOnFirstLaunchOfDay()
    }

    @objc func checkForUpdates(_ sender: Any?) {
        UpdateChecker.check(manual: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: - Menu

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Nach Updates suchen…",
                        action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Kväll", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Navigation

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            // External links open in the default browser; the app itself
            // only ever displays the bundled index.html.
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.canShowMIMEType {
            decisionHandler(.allow)
        } else {
            decisionHandler(.download)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction,
                 didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse,
                 didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        completionHandler(downloads?.appendingPathComponent(suggestedFilename))
    }

    // MARK: - Native notifications (bridged from the web Notification API)

    private static let notificationShim = """
    (() => {
      if ('Notification' in window) return;
      let permission = 'default';
      let resolvePermission = null;
      window.__kvaellSetNotificationPermission = (value) => {
        permission = value;
        if (resolvePermission) { resolvePermission(value); resolvePermission = null; }
      };
      class KvaellNotification {
        constructor(title, options = {}) {
          window.webkit.messageHandlers.kvaellNative.postMessage({
            type: 'notify', title: String(title), body: String(options.body || '')
          });
        }
        static get permission() { return permission; }
        static requestPermission() {
          return new Promise((resolve) => {
            resolvePermission = resolve;
            window.webkit.messageHandlers.kvaellNative.postMessage({ type: 'requestPermission' });
          });
        }
      }
      window.Notification = KvaellNotification;
    })();
    """

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        switch type {
        case "requestPermission":
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                DispatchQueue.main.async {
                    let value = granted ? "granted" : "denied"
                    self.webView.evaluateJavaScript(
                        "window.__kvaellSetNotificationPermission && window.__kvaellSetNotificationPermission('\(value)')")
                }
            }
        case "notify":
            let content = UNMutableNotificationContent()
            content.title = body["title"] as? String ?? "Kväll"
            content.body = body["body"] as? String ?? ""
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        default:
            break
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                    @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()



// MARK: - Update splash (Discord-style)

/// Small window with the app logo and three bouncing dots, shown while
/// checking for and installing updates.
final class UpdateSplash {
    static let shared = UpdateSplash()
    private var window: NSWindow?
    private var statusLabel: NSTextField?
    private var dots: [NSView] = []
    private var timer: Timer?
    private var phase = 0.0

    func show(status: String) {
        if window == nil { buildWindow() }
        statusLabel?.stringValue = status
        window?.center()
        window?.orderFrontRegardless()
        startAnimating()
    }

    func setStatus(_ status: String) {
        statusLabel?.stringValue = status
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
    }

    private func buildWindow() {
        let size = NSSize(width: 260, height: 210)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.level = .floating

        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(
            red: 0xFB / 255, green: 0xFB / 255, blue: 0xF9 / 255, alpha: 1).cgColor
        content.layer?.cornerRadius = 20
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor(
            red: 0xE6 / 255, green: 0xE4 / 255, blue: 0xDF / 255, alpha: 1).cgColor

        let logo = NSImageView(frame: NSRect(x: 85, y: 105, width: 90, height: 90))
        logo.image = NSApp.applicationIconImage
        logo.imageScaling = .scaleProportionallyUpOrDown
        content.addSubview(logo)

        dots = (0..<3).map { index in
            let dot = NSView(frame: NSRect(x: 105 + index * 20, y: 72, width: 10, height: 10))
            dot.wantsLayer = true
            dot.layer?.backgroundColor = NSColor(
                red: 0x1E / 255, green: 0x3A / 255, blue: 0x2F / 255, alpha: 1).cgColor
            dot.layer?.cornerRadius = 5
            content.addSubview(dot)
            return dot
        }

        let label = NSTextField(labelWithString: "Checking for Updates…")
        label.frame = NSRect(x: 20, y: 30, width: 220, height: 20)
        label.alignment = .center
        label.font = .systemFont(ofSize: 13)
        label.textColor = NSColor(
            red: 0x6B / 255, green: 0x6B / 255, blue: 0x66 / 255, alpha: 1)
        content.addSubview(label)
        statusLabel = label

        win.contentView = content
        window = win
    }

    private func startAnimating() {
        timer?.invalidate()
        phase = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.phase += 0.35
            for (index, dot) in self.dots.enumerated() {
                let bounce = max(0, sin(self.phase - Double(index) * 0.9)) * 8
                dot.frame.origin.y = 72 + CGFloat(bounce)
            }
        }
    }
}

// MARK: - Updates

/// Checks GitHub Releases for a newer build on the first launch of each day
/// (and on demand from the app menu) and installs it after confirmation.
enum UpdateChecker {
    private static let latestReleaseURL =
        URL(string: "https://api.github.com/repos/8accurateBITS/kvaell/releases/latest")!
    private static let lastCheckDayKey = "lastUpdateCheckDay"
    private static var isChecking = false

    static func checkOnFirstLaunchOfDay() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        guard UserDefaults.standard.string(forKey: lastCheckDayKey) != today else { return }
        check(manual: false)
    }

    static func check(manual: Bool) {
        guard !isChecking else { return }
        isChecking = true
        UpdateSplash.shared.show(status: "Checking for Updates…")

        var request = URLRequest(url: latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Kvaell", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                isChecking = false
                guard error == nil, let data,
                      let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = release["tag_name"] as? String,
                      let publishedAt = release["published_at"] as? String,
                      let assets = release["assets"] as? [[String: Any]],
                      let dmgAsset = assets.first(where: {
                          ($0["name"] as? String)?.hasSuffix(".dmg") == true
                      }),
                      let downloadString = dmgAsset["browser_download_url"] as? String,
                      let downloadURL = URL(string: downloadString) else {
                    UpdateSplash.shared.hide()
                    if manual {
                        showAlert(title: "Update-Prüfung fehlgeschlagen",
                                  message: "Die neueste Version konnte nicht abgerufen werden. Bitte prüfe deine Internetverbindung.")
                    }
                    return
                }

                // Only remember the day after a successful check, so a
                // failed attempt is retried on the next launch.
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd"
                UserDefaults.standard.set(formatter.string(from: Date()), forKey: lastCheckDayKey)

                if isNewer(tag: tag, publishedAt: publishedAt) {
                    // Splash stays visible behind the Install/Later dialog;
                    // it switches to "Installing Update…" after confirmation.
                    offerUpdate(tag: tag, downloadURL: downloadURL)
                } else {
                    UpdateSplash.shared.hide()
                    if manual {
                        showAlert(title: "Kväll ist aktuell",
                                  message: "Du nutzt bereits die neueste Version (\(currentVersion)).")
                    }
                }
            }
        }.resume()
    }

    private static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private static func isNewer(tag: String, publishedAt: String) -> Bool {
        guard tag != currentVersion else { return false }
        // Versions look like YYYY.MM.DD-<sha>; the sha cannot be ordered,
        // so compare the release date with this build's creation date.
        guard let buildDateString = Bundle.main.infoDictionary?["KvaellBuildDate"] as? String else {
            return tag > currentVersion
        }
        let iso = ISO8601DateFormatter()
        guard let buildDate = iso.date(from: buildDateString),
              let releaseDate = iso.date(from: publishedAt) else {
            return tag > currentVersion
        }
        return releaseDate > buildDate
    }

    private static func offerUpdate(tag: String, downloadURL: URL) {
        let alert = NSAlert()
        alert.messageText = "Update verfügbar"
        alert.informativeText = "Kväll \(tag) ist verfügbar (installiert: \(currentVersion)). "
            + "Das Update wird heruntergeladen, installiert und die App startet danach neu."
        alert.addButton(withTitle: "Installieren")
        alert.addButton(withTitle: "Später")
        guard alert.runModal() == .alertFirstButtonReturn else {
            UpdateSplash.shared.hide()
            return
        }
        downloadAndInstall(downloadURL)
    }

    private static func downloadAndInstall(_ downloadURL: URL) {
        UpdateSplash.shared.show(status: "Installing Update…")
        URLSession.shared.downloadTask(with: downloadURL) { location, _, error in
            DispatchQueue.main.async {
                guard error == nil, let location else {
                    UpdateSplash.shared.hide()
                    showAlert(title: "Download fehlgeschlagen",
                              message: "Das Update konnte nicht heruntergeladen werden.")
                    return
                }
                let dmgURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("Kvaell-update.dmg")
                try? FileManager.default.removeItem(at: dmgURL)
                do {
                    try FileManager.default.moveItem(at: location, to: dmgURL)
                    try install(dmgURL: dmgURL)
                } catch {
                    UpdateSplash.shared.hide()
                    showAlert(title: "Installation fehlgeschlagen",
                              message: "Das Update konnte nicht installiert werden: \(error.localizedDescription)")
                }
            }
        }.resume()
    }

    private static func install(dmgURL: URL) throws {
        // Install over the running app, or into /Applications when the app
        // was started from a mounted DMG or another temporary location.
        let bundlePath = Bundle.main.bundlePath
        let targetPath = bundlePath.hasPrefix("/Applications/")
            ? bundlePath
            : "/Applications/Kvaell.app"

        // A helper script waits for this process to exit, swaps the app
        // bundle, removes the quarantine flag and relaunches the app.
        let script = """
        #!/bin/bash
        PID="$1"
        DMG="$2"
        TARGET="$3"
        while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
        MOUNT="$(mktemp -d /tmp/kvaell-update.XXXXXX)"
        hdiutil attach -nobrowse -mountpoint "$MOUNT" "$DMG" >/dev/null || exit 1
        rm -rf "$TARGET"
        cp -R "$MOUNT/Kvaell.app" "$TARGET"
        hdiutil detach "$MOUNT" >/dev/null
        xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null
        open "$TARGET"
        """
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kvaell-install-update.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            dmgURL.path,
            targetPath,
        ]
        try process.run()
        NSApp.terminate(nil)
    }

    private static func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
