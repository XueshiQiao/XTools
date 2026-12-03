import XCTest

/// Which tools are "added" decides what gets created at launch, so the rules
/// around first run and future tools must hold exactly.
final class ToolSelectionTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suite = "ToolSelectionTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testFirstRunKeepsEveryToolAdded() {
        let sel = ToolSelection(defaults: defaults, knownIDs: ["a", "b", "c"])
        XCTAssertEqual(sel.load(), ["a", "b", "c"])
    }

    func testRemovingAndAddingPersistsInCatalogOrder() {
        let sel = ToolSelection(defaults: defaults, knownIDs: ["a", "b", "c"])
        XCTAssertEqual(sel.set("b", enabled: false), ["a", "c"])
        XCTAssertEqual(sel.set("a", enabled: false), ["c"])
        XCTAssertEqual(sel.set("a", enabled: true), ["a", "c"])
        XCTAssertEqual(ToolSelection(defaults: defaults, knownIDs: ["a", "b", "c"]).load(), ["a", "c"])
    }

    func testANewToolIsNotAddedForSomeoneWhoAlreadyChose() {
        _ = ToolSelection(defaults: defaults, knownIDs: ["a", "b"]).set("b", enabled: false)
        // A later build ships tool "new".
        XCTAssertEqual(ToolSelection(defaults: defaults, knownIDs: ["a", "b", "new"]).load(), ["a"])
    }

    func testRemovingEverythingStaysEmpty() {
        let sel = ToolSelection(defaults: defaults, knownIDs: ["a"])
        sel.set("a", enabled: false)
        XCTAssertEqual(sel.load(), [])
    }

    func testIdsOfDeletedToolsAreDropped() {
        defaults.set(["gone", "a"], forKey: ToolSelection.key)
        XCTAssertEqual(ToolSelection(defaults: defaults, knownIDs: ["a", "b"]).load(), ["a"])
    }
}
