import PoyoluCore
import SwiftUI
import UIKit

extension SpaceStore.Space {
    var color: Color { Color(hue: hue / 360, saturation: 0.55, brightness: 0.78) }
}

/// Which group of tabs the overview shows.
enum TabSection: Hashable {
    case space(UUID)
    case privateTabs
}

/// The drifting colours of a page (or of a recent page, or Poyolu's own
/// palette).
struct PageBackdrop: View {
    var webTab: WebTab?
    var fallback: UIImage? = nil

    var body: some View {
        if let webTab {
            Live(webTab: webTab, fallback: fallback)
        } else {
            DriftBackground(image: fallback)
        }
    }

    private struct Live: View {
        let webTab: WebTab
        let fallback: UIImage?

        var body: some View {
            DriftBackground(image: webTab.snapshot ?? fallback)
        }
    }
}
