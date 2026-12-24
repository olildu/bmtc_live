import UIKit
import WebKit

/// Reads the prices off Rapido's public booking page, opened out of sight. One page at a time, kept for nobody.
final class RapidoPrices: NSObject {
    private var web: WKWebView?
    private var waiting: [(URL, (String?) -> Void)] = []

    func read(_ url: URL, _ done: @escaping (String?) -> Void) {
        waiting.append((url, done))
        if web == nil { next() }
    }

    private func next() {
        guard let (url, _) = waiting.first else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: config)
        // A page that is in no window is put to sleep, so it sits behind everything.
        page.isUserInteractionEnabled = false
        page.accessibilityElementsHidden = true
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        window?.insertSubview(page, at: 0)
        web = page
        page.load(URLRequest(url: url, timeoutInterval: 15))
        look(until: Date().addingTimeInterval(15))
    }

    private func look(until end: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, let web = self.web else { return }
            web.evaluateJavaScript("document.body ? document.body.innerText : ''") { text, _ in
                let text = text as? String ?? ""
                if text.contains("₹") { return self.finish(text) }
                Date() < end ? self.look(until: end) : self.finish(nil)
            }
        }
    }

    private func finish(_ text: String?) {
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        let (_, done) = waiting.removeFirst()
        done(text)
        next()
    }
}
