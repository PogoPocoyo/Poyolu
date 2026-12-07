import XCTest
@testable import PoyoluSync

final class ZenPasswordsTests: XCTestCase {
    let fields = LoginFields(origin: "https://example.com", username: "dummy", password: "old-dummy")

    func testDescriptionsNeverContainPassword() {
        let login = SavedLogin(id: "1", fields: fields)
        XCTAssertFalse(String(describing: login).contains("old-dummy"))
        XCTAssertFalse(String(reflecting: fields).contains("old-dummy"))
        XCTAssertFalse("\(fields)".contains("old-dummy"))
    }

    func testUnchangedLoginAppliesEdit() {
        let login = SavedLogin(id: "1", fields: fields)
        var edited = fields
        edited.password = "new-dummy"
        let edit = PendingLoginEdit.update(login, to: edited)
        XCTAssertEqual(LoginEditReconciler.plan([edit], current: [login]), [.apply(edit)])
    }

    func testChangedElsewhereIsAConflictNotAnOverwrite() {
        let login = SavedLogin(id: "1", fields: fields)
        var mine = fields
        mine.password = "mine-dummy"
        let edit = PendingLoginEdit.update(login, to: mine)
        var theirs = login
        theirs.fields.password = "theirs-dummy"
        let actions = LoginEditReconciler.plan([edit], current: [theirs])
        guard case .conflict(let conflict) = actions.first else { return XCTFail("expected conflict") }
        XCTAssertEqual(conflict.current, theirs)

        XCTAssertEqual(LoginEditReconciler.resolve(conflict, .keepTheirs), .drop(edit))
        guard case .apply(let rebased) = LoginEditReconciler.resolve(conflict, .keepMine) else { return XCTFail() }
        XCTAssertEqual(rebased.base, theirs.fields)
        XCTAssertEqual(rebased.edited, mine)
    }

    func testSameEditElsewhereIsDropped() {
        let login = SavedLogin(id: "1", fields: fields)
        var edited = fields
        edited.username = "renamed"
        let edit = PendingLoginEdit.update(login, to: edited)
        XCTAssertEqual(LoginEditReconciler.plan([edit], current: [SavedLogin(id: "1", fields: edited)]), [.drop(edit)])
    }

    func testDeletedElsewhere() {
        let login = SavedLogin(id: "1", fields: fields)
        let delete = PendingLoginEdit.delete(login)
        XCTAssertEqual(LoginEditReconciler.plan([delete], current: []), [.drop(delete)])

        let update = PendingLoginEdit.update(login, to: fields)
        guard case .conflict(let conflict) = LoginEditReconciler.plan([update], current: []).first else { return XCTFail() }
        XCTAssertNil(conflict.current)
        guard case .apply(let readd) = LoginEditReconciler.resolve(conflict, .keepMine) else { return XCTFail() }
        XCTAssertEqual(readd.kind, .add)
    }

    func testDeleteOfChangedLoginNeedsDecision() {
        let login = SavedLogin(id: "1", fields: fields)
        var changed = login
        changed.fields.username = "other"
        guard case .conflict = LoginEditReconciler.plan([.delete(login)], current: [changed]).first else { return XCTFail() }
    }

    func testSyncCheckRequiresBothDirections() {
        var check = PasswordSyncCheck()
        XCTAssertFalse(check.writesAllowed)
        XCTAssertEqual(check.dummyFields.origin, PasswordSyncCheck.origin)
        check.didAddDummy(id: "d1")
        XCTAssertEqual(check.step, .waitingForZenEdit)

        // Confirming early does nothing.
        check.personConfirmedZenShowsPoyoluEdit()
        XCTAssertFalse(check.writesAllowed)

        var dummy = SavedLogin(id: "d1", fields: check.dummyFields)
        XCTAssertFalse(check.observe([dummy]))
        dummy.fields.password = check.zenCode
        XCTAssertTrue(check.observe([dummy]))
        XCTAssertEqual(check.step, .waitingForZenToShowPoyoluEdit)
        XCTAssertEqual(check.poyoluEditFields.password, check.poyoluCode)
        check.personConfirmedZenShowsPoyoluEdit()
        XCTAssertTrue(check.writesAllowed)
        XCTAssertTrue(PasswordSyncCheck.isDummy(dummy))
    }
}
