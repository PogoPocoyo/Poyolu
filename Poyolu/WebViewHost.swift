import SwiftUI
import UIKit
import WebKit

/// A tab owns its WKWebView. Moving it between hosts must preserve its
/// document, scroll position, zoom and pinch recognizer.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    var clearance: UIEdgeInsets = .zero
    var background: UIColor = .systemBackground
    var pinch: UIGestureRecognizer? = nil

    func makeUIView(context: Context) -> Container {
        let container = Container()
        updateUIView(container, context: context)
        return container
    }

    func updateUIView(_ container: Container, context: Context) {
        container.backgroundColor = background
        if webView.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            webView.removeFromSuperview()
            let scroll = webView.scrollView
            // The SwiftUI parent supplies the window safe area exactly once.
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.automaticallyAdjustsScrollIndicatorInsets = false
            container.addSubview(webView)
            container.setNeedsLayout()
        }
        if let pinch, pinch.view !== container { container.addGestureRecognizer(pinch) }
        if container.clearance != clearance {
            container.clearance = clearance
            container.setNeedsLayout()
        }
    }

    final class Container: UIView {
        var clearance: UIEdgeInsets = .zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let web = subviews.first as? WKWebView,
                  bounds.width > clearance.left + clearance.right,
                  bounds.height > clearance.top + clearance.bottom else { return }

            if #available(iOS 26.0, *) {
                if web.frame != bounds { web.frame = bounds }
                guard web.obscuredContentInsets != clearance ||
                        web.scrollView.contentInset != clearance else { return }

                // WebKit positions fixed and sticky elements. UIScrollView
                // needs the same distances for the first and last scroll stops.
                let scroll = web.scrollView
                let old = scroll.adjustedContentInset
                let pinnedTop = abs(scroll.contentOffset.y + old.top) < 0.5
                let pinnedLeft = abs(scroll.contentOffset.x + old.left) < 0.5
                web.obscuredContentInsets = clearance
                scroll.contentInset = clearance
                scroll.verticalScrollIndicatorInsets = clearance
                scroll.horizontalScrollIndicatorInsets = clearance
                if !scroll.isTracking && !scroll.isDecelerating && !scroll.isZooming {
                    var offset = scroll.contentOffset
                    if pinnedTop { offset.y = -clearance.top }
                    if pinnedLeft { offset.x = -clearance.left }
                    if offset != scroll.contentOffset { scroll.contentOffset = offset }
                }
            } else {
                // Older WebKit cannot protect fixed headers with scroll insets.
                // The surrounding view paints the actual page canvas colour.
                let frame = bounds.inset(by: clearance)
                if web.frame != frame { web.frame = frame }
            }
        }
    }
}
