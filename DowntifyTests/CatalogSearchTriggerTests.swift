import XCTest
@testable import Downtify

final class CatalogSearchTriggerTests: XCTestCase {
    func testCountsOnlyLettersAndDigits() {
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters(""), 0)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("  ab  "), 2)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("a.b,c!"), 3)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("!!!!"), 0)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("AC/DC"), 4)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("a b c d"), 4)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("Beyoncé"), 7)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("2Pac"), 4)
        XCTAssertEqual(CatalogSearchTrigger.countedCharacters("♥♥♥♥"), 0)
    }

    func testTypingSearchesOnlyAfterMoreThanThreeCountedCharacters() {
        for query in ["", "a", "ab", "abc", "a.b.c.", "!!!!", "  abc  "] {
            XCTAssertFalse(CatalogSearchTrigger.shouldSearchWhileTyping(query), query)
        }
        for query in ["abcd", "AC/DC", "a b c d", "Muse!"] {
            XCTAssertTrue(CatalogSearchTrigger.shouldSearchWhileTyping(query), query)
        }
    }

    func testSubmittingAllowsAnyNonEmptyQuery() {
        XCTAssertTrue(CatalogSearchTrigger.canSubmit("ab"))
        XCTAssertTrue(CatalogSearchTrigger.canSubmit("U2"))
        XCTAssertFalse(CatalogSearchTrigger.canSubmit("   "))
        XCTAssertFalse(CatalogSearchTrigger.canSubmit(""))
    }
}
