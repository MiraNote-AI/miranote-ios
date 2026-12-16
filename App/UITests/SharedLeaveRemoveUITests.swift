import XCTest

/// ios #321 (IOS-7) on the in-memory server: leave with the writer's page
/// count; another member's leave, seen at the next pull (ios #323); the
/// owner leaves through a new owner, or can only delete without an
/// editor; the owner removes people, changes roles and hands over from
/// the members list; pages are deleted for everyone by their author or the
/// owner, from the card and the reader; the owner deletes the collection;
/// the other phones' notices on Home; a refused card's Try again and
/// Remove. v0 has no pages made together (ios #239).
final class SharedLeaveRemoveUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Leave

    func testAnEditorLeavesWithTheirPagesCounted() {
        launch(["-SHARED-CREW", "editor"])
        openLisbon()
        menu("shared.menu.leave", "Leave")
        answer("Leave Lisbon?",
               saying: "Your 4 pages will be removed from Lisbon. Your own collections are not touched.",
               with: "Leave")
        expectLisbonGone()
        XCTAssertFalse(any("shared.notice").exists, "leaving is the writer's own doing: no notice")
    }

    func testAViewerWithNoPagesLeaves() {
        launch(["-SHARED-CREW", "viewer"])
        openLisbon()
        menu("shared.menu.leave", "Leave")
        XCTAssertFalse(app.buttons["shared.menu.invite"].exists, "a viewer has no Invite")
        answer("Leave Lisbon?", saying: "Your own collections are not touched.", with: "Leave")
        expectLisbonGone()
    }

    /// Sam leaves on their own phone (ios #323, flow 6): after a pull here
    /// Sam's page and Sam are gone; the writer's own pages and journal stay.
    func testAnotherMembersLeaveTakesTheirPageAtThePull() {
        launch(["-SHARED-CREW", "editor", "-SHARED-SAM-LEAVES-IN-BACKGROUND"])
        openLisbon()
        XCTAssertTrue(any("shared.page.Pasteis").waitForExistence(timeout: 8), "Sam's page")
        XCTAssertTrue(app.staticTexts["6 pages"].exists)
        expectValue(any("shared.members"), contains: "3")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(any("shared.page.Pasteis").waitForNonExistence(timeout: 8), "Sam's page goes with Sam")
        XCTAssertTrue(app.staticTexts["5 pages"].waitForExistence(timeout: 5), "one page fewer")
        for title in ["Tram 28", "Ferry", "Sunset", "Fado", "Miradouro"] {
            XCTAssertTrue(any("shared.page.\(title)").exists, "\(title) stays")
        }
        expectValue(any("shared.members"), contains: "2")
        openMembers()
        XCTAssertTrue(any("shared.member.Ann").waitForExistence(timeout: 5))
        XCTAssertTrue(any("shared.member.Mia").exists)
        XCTAssertFalse(any("shared.member.Sam").exists, "Sam is off the list")
        // Dragged most of the way down: a swipe on the small title leaves the half-height sheet up.
        let sheet = any("shared.members.sheet")
        sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the members sheet closes")
        any("shared.back").tap()
        app.expectSharedCollections(1)
        let journal = app.buttons["collection.Daily Log"]
        reveal(journal)
        journal.tap()
        XCTAssertTrue(app.buttons["note.Lunch by the river"].waitForExistence(timeout: 5), "the journal is untouched")
    }

    func testTheOwnerLeavesByChoosingANewOwner() {
        launch(["-SHARED-CREW", "owner"])
        openLisbon()
        menu("shared.menu.leave", "Leave")
        XCTAssertTrue(any("shared.leave.title").waitForExistence(timeout: 5))
        XCTAssertFalse(any("shared.leave.noEditor").exists)
        any("shared.leave.chooseOwner").tap()
        XCTAssertFalse(any("shared.leave.owner.Sam").exists, "a viewer cannot be chosen")
        let ann = any("shared.leave.owner.Ann")
        XCTAssertTrue(ann.waitForExistence(timeout: 3), "the editor is offered")
        ann.tap()
        let alert = app.alerts["Make Ann the owner and leave?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(message.contains("Ann becomes the owner."), message)
        XCTAssertTrue(message.contains("Your 1 page will be removed from Lisbon."), message)
        alert.buttons["Leave"].tap()
        expectLisbonGone()
    }

    func testAnOwnerWithNoEditorCanOnlyDelete() {
        launch(["-SHARED-CREW", "owner", "-SHARED-CREW-NO-EDITOR"])
        openLisbon()
        menu("shared.menu.leave", "Leave")
        let choose = any("shared.leave.chooseOwner")
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        XCTAssertFalse(choose.isEnabled, "nobody can take it over")
        XCTAssertEqual(any("shared.leave.noEditor").label, "Make someone an editor first.")
        any("shared.leave.delete").tap()
        answer("Delete Lisbon for everyone?", saying: "Members keep the pages in their own collections.",
               with: "Delete")
        expectLisbonGone()
    }

    // MARK: Delete the collection

    func testTheOwnerDeletesTheCollectionForEveryone() {
        launch(["-SHARED-CREW", "owner"])
        openLisbon()
        menu("shared.menu.delete", "Delete for everyone")
        answer("Delete Lisbon for everyone?", saying: "Members keep the pages in their own collections.",
               with: "Delete")
        expectLisbonGone()
    }

    // MARK: Members (the owner's)

    func testTheOwnerRemovesSomeoneAndTheirPagesGo() {
        launch(["-SHARED-CREW", "owner"])
        openLisbon()
        XCTAssertTrue(any("shared.page.Tram 28").waitForExistence(timeout: 8))
        openMembers()
        memberAction("Ann", "shared.member.remove", "Remove")
        answer("Remove Ann?", saying: "Ann's 3 pages will be removed from Lisbon.", with: "Remove")
        XCTAssertTrue(any("shared.member.Ann").waitForNonExistence(timeout: 5), "off the list at once")
        XCTAssertTrue(any("shared.member.Sam").exists)
        any("shared.members.sheet").swipeDown(velocity: .fast)
        XCTAssertTrue(any("shared.page.Tram 28").waitForNonExistence(timeout: 5), "her pages go with her")
        XCTAssertTrue(any("shared.page.Ferry").exists, "the others stay")
    }

    func testTheOwnerChangesARoleAndBack() {
        launch(["-SHARED-CREW", "owner"])
        openLisbon()
        openMembers()
        let ann = any("shared.member.Ann")
        XCTAssertTrue(ann.waitForExistence(timeout: 5))
        expectValue(ann, contains: "Editor")
        memberAction("Ann", "shared.member.role", "Make viewer")
        expectValue(ann, contains: "Viewer")
        memberAction("Ann", "shared.member.role", "Make editor")
        expectValue(ann, contains: "Editor")
    }

    func testANewViewerLosesThePlusAtOnce() {
        launch(["-SHARED-CREW", "editor", "-SHARED-DEMOTE-IN-BACKGROUND"])
        openLisbon()
        XCTAssertTrue(any("shared.add").waitForExistence(timeout: 5), "an editor adds pages")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        XCTAssertTrue(any("shared.add").waitForNonExistence(timeout: 10), "a viewer has no +")
        any("shared.menu").tap()
        XCTAssertTrue(app.buttons["Leave"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["shared.menu.invite"].exists, "and no Invite")
    }

    func testTheOwnerHandsOverFromTheMembersList() {
        launch(["-SHARED-CREW", "owner"])
        openLisbon()
        openMembers()
        XCTAssertFalse(any("shared.member.Mia.menu").exists, "no actions on the writer's own row")
        memberAction("Ann", "shared.member.owner", "Make owner")
        answer("Make Ann the owner?", saying: "You become an editor.", with: "Make owner")
        expectValue(any("shared.member.Ann"), contains: "Owner")
        expectValue(any("shared.member.Mia"), contains: "Editor")
        // An editor manages nobody: Sam's menu has only Report and Block (ios #322).
        any("shared.member.Sam.menu").tap()
        XCTAssertTrue(app.buttons["shared.member.report"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["shared.member.role"].exists, "an editor manages nobody")
    }

    // MARK: Delete a page

    func testTheAuthorDeletesTheirCopyAndTheOriginalStays() {
        launch(["-SHARED-SEED"])
        shareLunchToLisbon()
        deleteCard("Lunch by the river")
        answer("Delete for everyone?", saying: "The original stays in your own collections.", with: "Delete")
        XCTAssertTrue(app.staticTexts["No pages here yet."].waitForExistence(timeout: 5))
        any("shared.back").tap()
        app.buttons["Home"].firstMatch.tap()
        let journal = app.buttons["collection.Daily Log"]
        reveal(journal)
        journal.tap()
        XCTAssertTrue(app.buttons["note.Lunch by the river"].waitForExistence(timeout: 5), "the original stays")
    }

    func testTheOwnerDeletesOthersPagesFromTheCardAndTheReader() {
        launch(["-SHARED-CREW", "owner"])
        openLisbon()
        deleteCard("Tram 28")
        answer("Delete for everyone?", saying: "Ann's own collections are not touched.", with: "Delete")
        XCTAssertTrue(any("shared.page.Tram 28").waitForNonExistence(timeout: 5))

        any("shared.page.Belem").tap()
        let delete = app.buttons["reading.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the reader offers it to the owner")
        delete.tap()
        answer("Delete for everyone?", saying: "Ann's own collections are not touched.", with: "Delete")
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5), "the reader closes")
        XCTAssertTrue(any("shared.page.Belem").waitForNonExistence(timeout: 5))
    }

    func testAnEditorDeletesOnlyTheirOwnPages() {
        launch(["-SHARED-CREW", "editor"])
        openLisbon()
        any("shared.page.Tram 28").tap()
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reading.delete"].exists, "not Ann's page")
        app.buttons["reading.back"].tap()
        deleteCard("Ferry")
        answer("Delete for everyone?", saying: "It was made in Lisbon, so it will be gone everywhere.",
               with: "Delete")
        XCTAssertTrue(any("shared.page.Ferry").waitForNonExistence(timeout: 5))
    }

    // MARK: Notices and the refused card

    func testHomeTellsOfARemovalAndADeletion() {
        launch(["-SHARED-NOTICES"])
        let notices = app.staticTexts.matching(identifier: "shared.notice")
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: notices)
        XCTAssertEqual(XCTWaiter().wait(for: [both], timeout: 10), .completed, "two notices")
        XCTAssertEqual(Set(notices.allElementsBoundByIndex.map(\.label)),
                       ["You're no longer in Porto", "Ann deleted Faro"])
        app.expectSharedCollections(0)
    }

    func testARefusedCardTriesAgain() {
        launch(["-SHARED-SEED", "-SHARED-UPLOAD-REFUSED"])
        shareLunchToLisbon()
        let card = any("shared.page.Lunch by the river")
        expectValue(card, contains: "Couldn't upload")
        any("shared.page.failure").tap()
        answer("Shared storage is full", saying: nil, with: "Try again")
        let sent = NSPredicate(format: "NOT (value CONTAINS 'Couldn') AND NOT (value CONTAINS 'Uploading')")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: sent, object: card)],
                                        timeout: 15), .completed, "\(card.value ?? "")")
        XCTAssertFalse(any("shared.page.failure").exists, "sent, not refused again")
    }

    func testARefusedCardIsRemoved() {
        launch(["-SHARED-SEED", "-SHARED-UPLOAD-REFUSED"])
        shareLunchToLisbon()
        expectValue(any("shared.page.Lunch by the river"), contains: "Couldn't upload")
        any("shared.page.failure").tap()
        answer("Shared storage is full", saying: nil, with: "Remove")
        XCTAssertTrue(app.staticTexts["No pages here yet."].waitForExistence(timeout: 5))
    }
}
