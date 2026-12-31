import AppKit
import WebKit

@MainActor
final class RunCardCapture: NSObject, WKNavigationDelegate {
    private static let viewport = CGRect(x: 0, y: 0, width: 1280, height: 807)
    private static let thumbnailWidth = 368
    private static let settleTime = Duration.milliseconds(500)

    private let webView: WKWebView
    private var continuation: CheckedContinuation<NSImage?, Never>?
    private var deadline: Task<Void, Never>?
    private var settling: Task<Void, Never>?
    private var isFinished = false

    static func image(of url: URL, timeout: Duration = .seconds(8)) async -> NSImage? {
        let capture = RunCardCapture()
        return await withTaskCancellationHandler {
            await capture.load(url, timeout: timeout)
        } onCancel: {
            Task { @MainActor in capture.finish(nil) }
        }
    }

    private override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        webView = WKWebView(frame: Self.viewport, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    private func load(_ url: URL, timeout: Duration) async -> NSImage? {
        await withCheckedContinuation { continuation in
            guard !isFinished, !Task.isCancelled else { return continuation.resume(returning: nil) }
            self.continuation = continuation
            deadline = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.finish(nil)
            }
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
        }
    }

    private func snapshot() {
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: Self.thumbnailWidth)
        webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            self?.finish(image)
        }
    }

    private func finish(_ image: NSImage?) {
        guard !isFinished else { return }
        isFinished = true
        deadline?.cancel()
        settling?.cancel()
        webView.navigationDelegate = nil
        webView.stopLoading()
        continuation?.resume(returning: image)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settleTime)
            guard !Task.isCancelled else { return }
            self?.snapshot()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(nil)
    }
}
