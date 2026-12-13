import SwiftUI
import UIKit
import WebKit

/// Shows an existing WKWebView. The web view is owned by its tab, not by
/// this view, so swapping tabs moves views around without reloading pages.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    /// Room left under the page for the floating bar, so the end of the
    /// page can scroll clear of it.
    var bottomInset: CGFloat = 0
    /// A pinch to put on the page's holder (see WebTab.pagePinch).
    var pinch: UIGestureRecognizer? = nil

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .systemBackground
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if webView.superview !== container { attach(to: container) }
        if let pinch, pinch.view !== container { container.addGestureRecognizer(pinch) }
        applyInset()
    }

    private func attach(to container: UIView) {
        for view in container.subviews { view.removeFromSuperview() }
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
        if let pinch, pinch.view !== container { container.addGestureRecognizer(pinch) }
        applyInset()
    }

    private func applyInset() {
        let scrollView = webView.scrollView
        guard scrollView.contentInset.bottom != bottomInset else { return }
        scrollView.contentInset.bottom = bottomInset
        scrollView.verticalScrollIndicatorInsets.bottom = bottomInset
    }
}
