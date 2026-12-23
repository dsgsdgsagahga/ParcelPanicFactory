import SwiftUI
import WebKit

struct BrowserScreen: View {
    static let privacyURL = URL(string: "https://parcelpanic-factory.top/privacy-policy.php")!
    let url: URL
    let manual: Bool
    let exit: () -> Void
    private var appDelegate: AppDelegate? { UIApplication.shared.delegate as? AppDelegate }
    @State private var status = BrowserStatus.loading
    @State private var attempt = 0

    var body: some View {
        ZStack {
            BrowserFrame(url: url, status: $status)
                .id(attempt)
                .ignoresSafeArea(.container)
            if status == .loading {
                ProgressView().padding().background(.regularMaterial, in: Capsule())
            } else if status == .failed {
                Palette.navy.ignoresSafeArea()
                VStack(spacing: 16) {
                    Text("Unable to open this page").font(.headline)
                    Button("Retry") {
                        status = .loading
                        attempt += 1
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Palette.navy)
                    Button("Open game", action: exit)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if manual {
                Button("Close", action: exit)
                    .font(.subheadline.bold())
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Palette.navy.opacity(0.94), in: Capsule())
                    .padding(8)
                    .accessibilityIdentifier("closePolicy")
            }
        }
        .tint(Palette.teal)
        .statusBarHidden(true)
        .onAppear { appDelegate?.setBrowserVisible(true) }
        .onDisappear { appDelegate?.setBrowserVisible(false) }
        .preferredColorScheme(.dark)
    }
}

private enum BrowserStatus { case loading, ready, failed }

private struct BrowserFrame: UIViewRepresentable {
    let url: URL
    @Binding var status: BrowserStatus

    func makeCoordinator() -> Coordinator { Coordinator(status: $status) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = ContentSession.shared.dataStore
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        web.allowsBackForwardNavigationGestures = true
        if url == BrowserScreen.privacyURL { web.accessibilityIdentifier = url.absoluteString }
        context.coordinator.initialLoad = Task { @MainActor in
            await ContentSession.shared.prepare()
            guard !Task.isCancelled else { return }
            web.load(RequestPolicy.fresh(URLRequest(url: url)))
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.initialLoad?.cancel()
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var status: BrowserStatus
        var initialLoad: Task<Void, Never>?
        private var receivedMainResponse = false
        private var hasDisplayedPage = false
        init(status: Binding<BrowserStatus>) { _status = status }

        func webView(_ web: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if !hasDisplayedPage, response.isForMainFrame {
                guard let http = response.response as? HTTPURLResponse,
                      http.statusCode < 400, http.statusCode != 204, http.statusCode != 205,
                      response.canShowMIMEType else {
                    status = .failed
                    decisionHandler(.cancel)
                    return
                }
                receivedMainResponse = true
            }
            decisionHandler(.allow)
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            // WebKit can finish an empty document without a response for a blocked URL.
            guard receivedMainResponse else {
                status = .failed
                return
            }
            hasDisplayedPage = true
            status = .ready
        }

        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }

        func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }

        private func handle(_ error: Error) {
            let failure = error as NSError
            if !hasDisplayedPage && !(failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled) {
                status = .failed
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { status = .failed }

        func webView(_ web: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { web.load(navigationAction.request) }
            return nil
        }
    }
}
