import Foundation

/// A Poyolu backup file: local Essentials and open normal tabs only.
///
/// It never contains Private tabs, cookies, credentials, browsing history or
/// any other website data: the types below have no fields for them.
public struct BackupDocument: Codable, Equatable, Sendable {
    public static let formatIdentifier = "app.poyolu.backup"
    public static let currentVersion = 1
    public static let maxItems = 2000
    public static let maxTitleLength = 500
    public static let maxURLLength = 8192

    public struct Item: Codable, Equatable, Sendable {
        public var title: String
        public var url: URL

        public init(title: String, url: URL) {
            self.title = title
            self.url = url
        }
    }

    public var format: String
    public var version: Int
    public var createdAt: Date
    public var essentials: [Item]
    public var tabs: [Item]
    /// Index into `tabs` of the tab that was selected, if any.
    public var selectedTabIndex: Int?

    public init(format: String = BackupDocument.formatIdentifier,
                version: Int = BackupDocument.currentVersion,
                createdAt: Date, essentials: [Item], tabs: [Item], selectedTabIndex: Int?) {
        self.format = format
        self.version = version
        self.createdAt = createdAt
        self.essentials = essentials
        self.tabs = tabs
        self.selectedTabIndex = selectedTabIndex
    }
}

public enum BackupError: Error, Equatable, CustomStringConvertible {
    case notJSON
    case notAPoyoluBackup
    case unsupportedVersion(Int)
    case invalidItem(section: String, index: Int)
    case tooManyItems
    case invalidSelection

    public var description: String {
        switch self {
        case .notJSON:
            return "The file isn't readable JSON."
        case .notAPoyoluBackup:
            return "The file isn't a Poyolu backup."
        case .unsupportedVersion(let version):
            return "This backup uses format version \(version), which this version of Poyolu can't read."
        case .invalidItem(let section, let index):
            return "Item \(index + 1) in \(section) isn't a valid web address."
        case .tooManyItems:
            return "The backup has more items than Poyolu accepts."
        case .invalidSelection:
            return "The backup's selected tab doesn't exist."
        }
    }
}

/// A summary shown before a backup replaces anything.
public struct BackupPreview: Equatable, Sendable {
    public var createdAt: Date
    public var essentials: [BackupDocument.Item]
    public var tabs: [BackupDocument.Item]
    public var currentEssentialsCount: Int
    public var currentNormalTabCount: Int
}

public enum BackupCodec {
    /// Builds a backup of local Essentials and open normal tabs.
    /// Only the active profile. Private tabs and Essentials-page tabs (no URL) are left out.
    public static func makeDocument(essentials: Essentials, tabs store: TabStore, now: Date = Date(), profileID: UUID? = nil) -> BackupDocument {
        let pins = essentials.pins.map { BackupDocument.Item(title: $0.title, url: $0.url) }
        var items: [BackupDocument.Item] = []
        var selectedIndex: Int?
        let selectedNormal = store.selected?.mode == .normal ? store.selectedID : store.lastNormalSelectedID
        for tab in store.tabs(in: .normal) where tab.profileID == profileID {
            guard let url = tab.url, AddressResolver.isStorableWebURL(url) else { continue }
            if tab.id == selectedNormal { selectedIndex = items.count }
            items.append(.init(title: tab.title, url: url))
        }
        return BackupDocument(createdAt: now, essentials: pins, tabs: items, selectedTabIndex: selectedIndex)
    }

    public static func encode(_ document: BackupDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    /// Decodes and fully validates a backup. Throws without side effects if
    /// anything is wrong, so a bad file can never partly replace data.
    public static func decode(_ data: Data) throws -> BackupDocument {
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            throw BackupError.notJSON
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        struct Header: Decodable { var format: String?; var version: Int? }
        let header = try? decoder.decode(Header.self, from: data)
        guard header?.format == BackupDocument.formatIdentifier, let version = header?.version else {
            throw BackupError.notAPoyoluBackup
        }
        guard (1...BackupDocument.currentVersion).contains(version) else {
            throw BackupError.unsupportedVersion(version)
        }

        let document: BackupDocument
        do {
            document = try decoder.decode(BackupDocument.self, from: data)
        } catch {
            throw BackupError.notAPoyoluBackup
        }
        try validate(document)
        return document
    }

    static func validate(_ document: BackupDocument) throws {
        guard document.essentials.count <= BackupDocument.maxItems,
              document.tabs.count <= BackupDocument.maxItems
        else { throw BackupError.tooManyItems }
        for (section, items) in [("Essentials", document.essentials), ("Tabs", document.tabs)] {
            for (index, item) in items.enumerated() {
                guard AddressResolver.isStorableWebURL(item.url),
                      item.url.absoluteString.count <= BackupDocument.maxURLLength,
                      item.title.count <= BackupDocument.maxTitleLength
                else { throw BackupError.invalidItem(section: section, index: index) }
            }
        }
        if let index = document.selectedTabIndex, !document.tabs.indices.contains(index) {
            throw BackupError.invalidSelection
        }
    }

    public static func preview(_ document: BackupDocument, current essentials: Essentials, tabs store: TabStore, profileID: UUID? = nil) -> BackupPreview {
        BackupPreview(createdAt: document.createdAt,
                      essentials: document.essentials,
                      tabs: document.tabs,
                      currentEssentialsCount: essentials.pins.count,
                      currentNormalTabCount: store.tabs(in: .normal).filter { $0.profileID == profileID }.count)
    }

    /// Applies a validated backup: replaces Essentials and normal tabs.
    /// Private tabs and inactive profiles are left alone.
    public static func apply(_ document: BackupDocument, to essentials: inout Essentials, tabs store: inout TabStore, profileID: UUID? = nil) {
        var restoredPins = Essentials()
        for item in document.essentials {
            _ = try? restoredPins.add(url: item.url, title: item.title)
        }
        let records = document.tabs.map { TabRecord(url: $0.url, title: $0.title, mode: .normal, profileID: profileID) }
        let selected = document.selectedTabIndex.map { records[$0].id }
        essentials = restoredPins
        let others = store.tabs(in: .normal).filter { $0.profileID != profileID }
        store.replaceNormalTabs(with: records + others, selecting: selected)
        if records.isEmpty && !others.isEmpty {
            store.open(mode: .normal, select: store.selected?.isPrivate != true, profileID: profileID)
        }
    }
}
