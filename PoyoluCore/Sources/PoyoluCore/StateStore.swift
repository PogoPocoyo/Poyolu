import Foundation

/// Reads and writes Poyolu's local state as JSON files in one directory.
///
/// Only three files exist: Essentials, the normal-tab session and settings.
/// Private tabs have no file, and `saveSession` only accepts a snapshot,
/// which is built from normal tabs.
public struct StateStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    var essentialsURL: URL { directory.appendingPathComponent("essentials.json") }
    var sessionURL: URL { directory.appendingPathComponent("session.json") }
    var settingsURL: URL { directory.appendingPathComponent("settings.json") }

    private struct EssentialsFile: Codable {
        var version: Int
        var pins: [Pin]
    }

    public func loadEssentials() -> Essentials {
        guard let file: EssentialsFile = read(essentialsURL) else { return Essentials() }
        return Essentials(pins: file.pins.filter { AddressResolver.isStorableWebURL($0.url) })
    }

    public func saveEssentials(_ essentials: Essentials) throws {
        try write(EssentialsFile(version: 1, pins: essentials.pins), to: essentialsURL)
    }

    public func loadSession() -> SessionSnapshot? {
        read(sessionURL)
    }

    public func saveSession(_ snapshot: SessionSnapshot) throws {
        try write(snapshot, to: sessionURL)
    }

    public func loadSettings() -> BrowserSettings {
        read(settingsURL) ?? BrowserSettings()
    }

    public func saveSettings(_ settings: BrowserSettings) throws {
        try write(settings, to: settingsURL)
    }

    /// Loads any other JSON state file (history, site preferences, ...).
    public func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        read(directory.appendingPathComponent(name))
    }

    public func save<T: Encodable>(_ value: T, to name: String) throws {
        try write(value, to: directory.appendingPathComponent(name))
    }

    public func fileURL(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    private func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
