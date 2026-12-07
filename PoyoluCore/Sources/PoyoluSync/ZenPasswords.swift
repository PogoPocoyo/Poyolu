import Foundation

// Zen Passwords: Poyolu reads and edits the logins that Zen syncs, through
// Mozilla's logins component on the device. This file holds the decisions
// that don't need that component, so they can be tested anywhere.
//
// Secrets in these types are kept in memory and in the Keychain only. They are
// never written to backups or logs, and their descriptions hide the password.

/// The fields of a saved login that a person can edit.
public struct LoginFields: Codable, Equatable, Sendable {
    public var origin: String
    public var username: String
    public var password: String
    public var httpRealm: String?
    public var formActionOrigin: String?

    public init(origin: String, username: String, password: String, httpRealm: String? = nil, formActionOrigin: String? = nil) {
        self.origin = origin
        self.username = username
        self.password = password
        self.httpRealm = httpRealm
        self.formActionOrigin = formActionOrigin
    }
}

extension LoginFields: CustomStringConvertible, CustomDebugStringConvertible {
    // Never print the password, even by accident in a debugger log.
    public var description: String { "LoginFields(origin: \(origin), username: <\(username.count) chars>, password: <hidden>)" }
    public var debugDescription: String { description }
}

/// A saved login as Poyolu shows it.
public struct SavedLogin: Equatable, Sendable, Identifiable {
    public var id: String
    public var fields: LoginFields
    public var timePasswordChanged: Date?
    public var timeLastUsed: Date?

    public init(id: String, fields: LoginFields, timePasswordChanged: Date? = nil, timeLastUsed: Date? = nil) {
        self.id = id
        self.fields = fields
        self.timePasswordChanged = timePasswordChanged
        self.timeLastUsed = timeLastUsed
    }

    public var displayHost: String {
        URL(string: fields.origin)?.host ?? fields.origin
    }
}

extension SavedLogin: CustomStringConvertible {
    public var description: String { "SavedLogin(id: \(id), \(fields.description))" }
}

/// An edit the person made in Poyolu that hasn't been applied yet. It keeps
/// the login as it was when editing started, so a change made meanwhile on
/// another device is noticed instead of overwritten.
public struct PendingLoginEdit: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case update, add, delete }

    public var id: UUID
    public var kind: Kind
    /// The login being changed (nil for .add).
    public var loginID: String?
    /// The login when the edit began (nil for .add).
    public var base: LoginFields?
    /// The new values (nil for .delete).
    public var edited: LoginFields?
    public var createdAt: Date

    public init(id: UUID = UUID(), kind: Kind, loginID: String?, base: LoginFields?, edited: LoginFields?, createdAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.loginID = loginID
        self.base = base
        self.edited = edited
        self.createdAt = createdAt
    }

    public static func update(_ login: SavedLogin, to edited: LoginFields) -> PendingLoginEdit {
        PendingLoginEdit(kind: .update, loginID: login.id, base: login.fields, edited: edited)
    }

    public static func add(_ fields: LoginFields) -> PendingLoginEdit {
        PendingLoginEdit(kind: .add, loginID: nil, base: nil, edited: fields)
    }

    public static func delete(_ login: SavedLogin) -> PendingLoginEdit {
        PendingLoginEdit(kind: .delete, loginID: login.id, base: login.fields, edited: nil)
    }
}

/// A pending edit that can't be applied because the login changed elsewhere.
public struct LoginConflict: Equatable, Sendable, Identifiable {
    public var edit: PendingLoginEdit
    /// The login as it is now (nil if it was deleted on another device).
    public var current: SavedLogin?
    public var id: UUID { edit.id }

    public enum Resolution: Sendable {
        /// Apply Poyolu's edit over the other device's change.
        case keepMine
        /// Drop Poyolu's edit and keep what's synced now.
        case keepTheirs
    }
}

public enum LoginEditReconciler {
    public enum Action: Equatable, Sendable {
        case apply(PendingLoginEdit)
        case conflict(LoginConflict)
        /// Nothing to do (for example, deleting a login that's already gone).
        case drop(PendingLoginEdit)
    }

    /// Decides, after pulling the latest logins, what happens to each pending
    /// edit. An edit is applied only if the login still matches what the
    /// person started from; otherwise they choose.
    public static func plan(_ edits: [PendingLoginEdit], current: [SavedLogin]) -> [Action] {
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return edits.map { edit in
            switch edit.kind {
            case .add:
                return .apply(edit)
            case .update, .delete:
                guard let id = edit.loginID, let base = edit.base else { return .drop(edit) }
                guard let now = byID[id] else {
                    // Deleted elsewhere. Deleting again is a no-op; an edit needs a decision.
                    return edit.kind == .delete ? .drop(edit) : .conflict(LoginConflict(edit: edit, current: nil))
                }
                if now.fields == base { return .apply(edit) }
                if edit.kind == .update, now.fields == edit.edited { return .drop(edit) }
                return .conflict(LoginConflict(edit: edit, current: now))
            }
        }
    }

    /// What to do once the person picks a side.
    public static func resolve(_ conflict: LoginConflict, _ resolution: LoginConflict.Resolution) -> Action {
        switch resolution {
        case .keepTheirs:
            return .drop(conflict.edit)
        case .keepMine:
            var edit = conflict.edit
            if let current = conflict.current {
                edit.base = current.fields
            } else if edit.kind == .update {
                // Re-create the deleted login with Poyolu's values.
                edit = PendingLoginEdit(id: edit.id, kind: .add, loginID: nil, base: nil, edited: edit.edited, createdAt: edit.createdAt)
            }
            return .apply(edit)
        }
    }
}

// MARK: - Proving that edits sync both ways before enabling writes

/// Before Poyolu may change real saved logins, the person proves with a dummy
/// login that an edit made in Poyolu reaches Zen and an edit made in Zen
/// reaches Poyolu. Until then Zen Passwords is read-only.
public struct PasswordSyncCheck: Codable, Equatable, Sendable {
    public static let origin = "https://poyolu-sync-check.invalid"

    public enum Step: String, Codable, Equatable, Sendable {
        /// Poyolu adds the dummy login and syncs.
        case notStarted
        /// The person finds the dummy login in Zen and changes its password to `zenCode`.
        case waitingForZenEdit
        /// Poyolu saw `zenCode`; it now changes the password to `poyoluCode` and syncs,
        /// and the person confirms Zen shows it.
        case waitingForZenToShowPoyoluEdit
        /// Both directions worked. The dummy login can be deleted.
        case passed
    }

    public var step: Step
    public var loginID: String?
    public let username: String
    public let initialCode: String
    public let zenCode: String
    public let poyoluCode: String

    public init(step: Step = .notStarted, loginID: String? = nil, username: String? = nil,
                initialCode: String? = nil, zenCode: String? = nil, poyoluCode: String? = nil) {
        func code() -> String { String(format: "%06d", Int.random(in: 0..<1_000_000)) }
        self.step = step
        self.loginID = loginID
        self.username = username ?? "poyolu-check-\(code())"
        self.initialCode = initialCode ?? "start-\(code())"
        self.zenCode = zenCode ?? "zen-\(code())"
        self.poyoluCode = poyoluCode ?? "poyolu-\(code())"
    }

    /// The dummy login Poyolu adds to start the check.
    public var dummyFields: LoginFields {
        LoginFields(origin: Self.origin, username: username, password: initialCode, formActionOrigin: Self.origin)
    }

    public mutating func didAddDummy(id: String) {
        loginID = id
        step = .waitingForZenEdit
    }

    /// After a sync: did Zen's edit arrive?
    @discardableResult
    public mutating func observe(_ logins: [SavedLogin]) -> Bool {
        guard step == .waitingForZenEdit, let loginID,
              let login = logins.first(where: { $0.id == loginID }) else { return false }
        if login.fields.password == zenCode {
            step = .waitingForZenToShowPoyoluEdit
            return true
        }
        return false
    }

    /// The edit Poyolu makes once Zen's edit has arrived.
    public var poyoluEditFields: LoginFields {
        var fields = dummyFields
        fields.password = poyoluCode
        return fields
    }

    public mutating func personConfirmedZenShowsPoyoluEdit() {
        guard step == .waitingForZenToShowPoyoluEdit else { return }
        step = .passed
    }

    public var writesAllowed: Bool { step == .passed }

    /// Dummy logins never appear in the list of real logins.
    public static func isDummy(_ login: SavedLogin) -> Bool { login.fields.origin == origin }
}
