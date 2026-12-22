import UIKit
import WebKit

/// Keep native chrome, overscroll and the transparent web view on the same
/// canvas from the first request until a different appearance is committed.
struct PoyoluPageAppearance: Equatable {
    var shade: DarkShade? = nil
    // Only a committed, already-dark document can supply a native colour.
    // New navigations and converted light pages use the selected shade.
    var nativeCanvas: UIColor? = nil
    var background: UIColor? { shade == nil ? nil : (nativeCanvas ?? shade?.color) }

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
