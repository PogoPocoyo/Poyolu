import UIKit
import WebKit

/// Keep native chrome, overscroll and the transparent web view on the same
/// canvas from the first request until a different appearance is committed.
struct PoyoluPageAppearance: Equatable {
    var shade: DarkShade? = nil
    var background: UIColor? { shade?.color }

    @MainActor func apply(to webView: WKWebView) {
        let color = background
        UIView.performWithoutAnimation {
            webView.underPageBackgroundColor = color
            webView.backgroundColor = color
            webView.scrollView.backgroundColor = color ?? .clear
            webView.isOpaque = color == nil
        }
    }
}
