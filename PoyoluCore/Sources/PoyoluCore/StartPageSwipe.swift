import Foundation

/// Mirrors the tab picker's order: Private, then the normal Spaces.
public enum StartPageSwipe: Equatable {
    case privateTabs
    case space(UUID)

    public static func target(from current: Self, spaces: [UUID], horizontal dx: CGFloat, vertical dy: CGFloat) -> Self? {
        guard abs(dx) > 60, abs(dx) > abs(dy) * 1.5 else { return nil }
        switch current {
        case .privateTabs:
            return dx < 0 ? spaces.first.map(Self.space) : nil
        case .space(let id):
            guard let index = spaces.firstIndex(of: id) else { return nil }
            if dx > 0 {
                return index == 0 ? .privateTabs : .space(spaces[index - 1])
            }
            return index + 1 < spaces.count ? .space(spaces[index + 1]) : nil
        }
    }
}
