import XCTest

extension XCUIApplication {
    /// Waits for the shared collections this phone holds
    /// (`debug.sharedCollections`, launched with `-SHARED-SEED`) to read
    /// `count`: ios #316's wipe on sign-out and Delete account.
    func expectSharedCollections(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let probe = descendants(matching: .any)["debug.sharedCollections"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 8), file: file, line: line)
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "\(count)"),
                                                object: probe)
        XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: 5), .completed,
                       "shared collections: \(probe.label)", file: file, line: line)
    }
}
