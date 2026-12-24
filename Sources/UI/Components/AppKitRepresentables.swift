import Network
import SwiftUI
import WebKit
import AppKit
import UniformTypeIdentifiers

/// Web views do not use the app's URLSession, so the proxy has to be set on
/// them separately.
enum WebViewProxy {
    /// `nil` when a web view would not follow the settings: it cannot be told
    /// to avoid the system's proxy, and takes one of its own only since macOS 14.
    static func configuration(for settings: ProxySettings) -> WKWebViewConfiguration? {
        let configuration = WKWebViewConfiguration()
        guard settings.mode != .system else { return configuration }
        guard #available(macOS 14.0, *),
              settings.usesManualProxy,
              !settings.normalizedHost.isEmpty,
              let port = settings.normalizedPort.flatMap({ NWEndpoint.Port(rawValue: UInt16($0)) }) else { return nil }

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(settings.normalizedHost), port: port)
        let proxy = settings.mode == .socks5
            ? ProxyConfiguration(socksv5Proxy: endpoint)
            : ProxyConfiguration(httpCONNECTProxy: endpoint)
        if let username = settings.normalizedUsername {
            proxy.applyCredential(username: username, password: settings.normalizedPassword ?? "")
        }
        // Not the shared store, which outlives a change of settings.
        configuration.websiteDataStore = .nonPersistent()
        configuration.websiteDataStore.proxyConfigurations = [proxy]
        return configuration
    }
}

/// Shows a profile in the app, or offers the browser when a page loaded in the
/// app would bypass the proxy settings.
struct ProfilePageView: View {
    let url: URL
    @Environment(\.openURL) private var openURL
    @State private var configuration = WebViewProxy.configuration(for: ProxySettingsStore.app.load())

    var body: some View {
        if let configuration {
            ProfileWebView(url: url, configuration: configuration)
        } else {
            VStack(spacing: 10) {
                Text("Pages cannot be shown here with the current proxy settings.")
                    .font(.custom("Avenir Next Medium", size: 12))
                    .foregroundStyle(.secondary)
                Button("Open in Browser") { openURL(url) }
            }
        }
    }
}

struct ProfileWebView: NSViewRepresentable {
    let url: URL
    let configuration: WKWebViewConfiguration

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if webView.url != url {
            webView.load(URLRequest(url: url))
        }
    }
}

struct AnimatedAvatarImage: NSViewRepresentable {
    let urls: [URL]
    let size: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WebViewProxy.configuration(for: ProxySettingsStore.app.load())
        // Better no avatar than a request that bypasses the proxy settings.
        context.coordinator.isBlocked = configuration == nil
        let webView = WKWebView(frame: .zero, configuration: configuration ?? WKWebViewConfiguration())
        webView.setValue(false, forKey: "drawsBackground")
        webView.enclosingScrollView?.drawsBackground = false
        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = false
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.load(urls: urls, into: webView)
    }

    final class Coordinator {
        private var lastMarkup: String?
        var isBlocked = false

        func load(urls: [URL], into webView: WKWebView) {
            guard !isBlocked else { return }
            let candidates = urls.map(\.absoluteString)
            guard let data = try? JSONSerialization.data(withJSONObject: candidates),
                  let json = String(data: data, encoding: .utf8) else { return }

            // Use HTML img object-fit cover so avatar is cropped like native cover mode,
            // while still preserving GIF animation.
            let markup = """
            <html>
              <head>
                <meta name="viewport" content="width=device-width, initial-scale=1.0">
                <style>
                  html,body{margin:0;padding:0;overflow:hidden;background:transparent;width:100%;height:100%;}
                  #avatar{width:100%;height:100%;object-fit:cover;border-radius:50%;display:block;}
                </style>
              </head>
              <body>
                <img id="avatar" alt="" />
                <script>
                  const urls = \(json);
                  let i = 0;
                  const img = document.getElementById('avatar');
                  function next() {
                    if (i >= urls.length) return;
                    img.src = urls[i++];
                  }
                  img.onerror = next;
                  next();
                </script>
              </body>
            </html>
            """

            guard markup != lastMarkup else { return }
            lastMarkup = markup
            webView.loadHTMLString(markup, baseURL: nil)
        }
    }
}
