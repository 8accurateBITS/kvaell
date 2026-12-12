import UIKit
import UserNotifications
import WebKit

final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = WebViewController()
        window?.makeKeyAndVisible()
        return true
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                    @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler {
    private var webView: WKWebView!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0xF4 / 255, green: 0xF3 / 255, blue: 0xEF / 255, alpha: 1)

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
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        if let indexURL = Bundle.main.url(forResource: "index", withExtension: "html"),
           let resourceURL = Bundle.main.resourceURL {
            webView.loadFileURL(indexURL, allowingReadAccessTo: resourceURL)
        }

        UpdateChecker.checkOnFirstLaunchOfDay(presenter: self)
    }

    // MARK: - Navigation

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            UIApplication.shared.open(url)
        }
        return nil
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
}

// MARK: - Updates

/// Checks GitHub Releases for a newer build on the first launch of each day.
/// iOS does not allow apps to install updates by themselves, so the update
/// is handed to AltStore/SideStore (or downloaded in Safari) for sideloading.
enum UpdateChecker {
    private static let latestReleaseURL =
        URL(string: "https://api.github.com/repos/8accurateBITS/kvaell/releases/latest")!
    private static let lastCheckDayKey = "lastUpdateCheckDay"

    static func checkOnFirstLaunchOfDay(presenter: UIViewController) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        guard UserDefaults.standard.string(forKey: lastCheckDayKey) != today else { return }

        var request = URLRequest(url: latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Kvaell", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                guard error == nil, let data,
                      let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = release["tag_name"] as? String,
                      let publishedAt = release["published_at"] as? String,
                      let assets = release["assets"] as? [[String: Any]],
                      let ipaAsset = assets.first(where: {
                          ($0["name"] as? String)?.hasSuffix(".ipa") == true
                      }),
                      let downloadString = ipaAsset["browser_download_url"] as? String,
                      let downloadURL = URL(string: downloadString) else {
                    return
                }

                // Only remember the day after a successful check.
                UserDefaults.standard.set(today, forKey: lastCheckDayKey)

                guard isNewer(tag: tag, publishedAt: publishedAt) else { return }
                offerUpdate(tag: tag, downloadURL: downloadURL, presenter: presenter)
            }
        }.resume()
    }

    private static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private static func isNewer(tag: String, publishedAt: String) -> Bool {
        guard tag != currentVersion else { return false }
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

    private static func offerUpdate(tag: String, downloadURL: URL, presenter: UIViewController) {
        let alert = UIAlertController(
            title: "Update verfügbar",
            message: "Kväll \(tag) ist verfügbar (installiert: \(currentVersion)). "
                + "Das Update wird über AltStore/SideStore installiert.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "In AltStore installieren", style: .default) { _ in
            let encoded = downloadURL.absoluteString
                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            if let altStoreURL = URL(string: "altstore://install?url=\(encoded)"),
               UIApplication.shared.canOpenURL(altStoreURL) {
                UIApplication.shared.open(altStoreURL)
            } else if let sideStoreURL = URL(string: "sidestore://install?url=\(encoded)"),
                      UIApplication.shared.canOpenURL(sideStoreURL) {
                UIApplication.shared.open(sideStoreURL)
            } else {
                UIApplication.shared.open(downloadURL)
            }
        })
        alert.addAction(UIAlertAction(title: "IPA herunterladen", style: .default) { _ in
            UIApplication.shared.open(downloadURL)
        })
        alert.addAction(UIAlertAction(title: "Später", style: .cancel))
        presenter.present(alert, animated: true)
    }
}

UIApplicationMain(
    CommandLine.argc,
    CommandLine.unsafeArgv,
    nil,
    NSStringFromClass(AppDelegate.self))
