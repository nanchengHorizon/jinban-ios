import XCTest

final class JinbanUITests: XCTestCase {
    @MainActor func testQuoteAndDraft() throws {
        let app = XCUIApplication(); app.launchArguments = ["-ui-testing"]; app.launch()
        app.tabBars.buttons["单据"].tap()
        app.buttons["新建报价"].tap()
        let total = app.staticTexts["quoteTotal"]
        app.swipeUp(); app.swipeUp()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertTrue(total.label.contains("579.60"))
        let draft = app.buttons["saveDraft"]
        if !draft.isHittable { app.swipeUp() }
        draft.tap()
        XCTAssertTrue(app.staticTexts["本地草稿"].firstMatch.waitForExistence(timeout: 5))
    }
}
