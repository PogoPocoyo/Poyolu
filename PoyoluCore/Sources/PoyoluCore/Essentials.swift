import Foundation

/// A pinned site on the Essentials page.
public struct Pin: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var url: URL

    public init(id: UUID = UUID(), title: String, url: URL) {
        self.id = id
        self.title = title
        self.url = url
    }
}

public enum EssentialsError: Error, Equatable {
    /// Only http(s) pages can be pinned.
    case notPinnable
}

/// The ordered list of Essentials pins.
public struct Essentials: Equatable, Sendable {
    public static let maxTitleLength = 80

    public private(set) var pins: [Pin]

    public init(pins: [Pin] = []) {
        self.pins = pins
    }

    public func pin(for url: URL?) -> Pin? {
        guard let url else { return nil }
        let key = Self.matchKey(url)
        return pins.first { Self.matchKey($0.url) == key }
    }

    public func isPinned(_ url: URL?) -> Bool { pin(for: url) != nil }

    /// Pins a page. Pinning a page that is already pinned returns the existing pin.
    @discardableResult
    public mutating func add(url: URL, title: String) throws -> Pin {
        guard AddressResolver.isStorableWebURL(url) else { throw EssentialsError.notPinnable }
        if let existing = pin(for: url) { return existing }
        let pin = Pin(title: Self.cleanTitle(title, url: url), url: url)
        pins.append(pin)
        return pin
    }

    /// Renames a pin. An empty name falls back to the site's name.
    public mutating func rename(_ id: UUID, to title: String) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[index].title = Self.cleanTitle(title, url: pins[index].url)
    }

    public mutating func remove(_ id: UUID) {
        pins.removeAll { $0.id == id }
    }

    /// Moves the pins at `offsets` so they land before the pin that is at
    /// `destination` now. Same contract as SwiftUI's `onMove`.
    public mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let valid = offsets.filter { pins.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { pins[$0] }
        let insertAt = min(max(0, destination), pins.count) - valid.filter { $0 < destination }.count
        for index in valid.sorted(by: >) { pins.remove(at: index) }
        pins.insert(contentsOf: moving, at: max(0, min(insertAt, pins.count)))
    }

    /// Moves one pin by `delta` places (e.g. -1 for "Move Left").
    public mutating func shift(_ id: UUID, by delta: Int) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        let target = max(0, min(pins.count - 1, index + delta))
        guard target != index else { return }
        let pin = pins.remove(at: index)
        pins.insert(pin, at: target)
    }

    static func cleanTitle(_ title: String, url: URL) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? AddressResolver.displayHost(for: url) : trimmed
        return String(base.prefix(maxTitleLength))
    }

    /// Two URLs are the same pin when they differ only in scheme case, host
    /// case, a trailing slash or a fragment.
    static func matchKey(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.fragment = nil
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        var key = components.string ?? url.absoluteString
        if key.hasSuffix("/") { key.removeLast() }
        return key
    }
}
