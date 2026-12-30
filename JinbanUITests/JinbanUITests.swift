import XCTest

final class JinbanUITests: XCTestCase {
    @MainActor func testQuoteAndDraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["-ui-testing"]; app.launch()
        let ordersTab = app.tabBars.buttons["单据"]
        XCTAssertTrue(ordersTab.waitForExistence(timeout: 20), app.debugDescription)
        record("01-workspace", app: app)
        ordersTab.tap()
        app.buttons["新建报价"].tap()
        let total = app.staticTexts["quoteTotal"]
        app.swipeUp(); app.swipeUp()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertTrue(total.label.contains("579.60"))
        record("02-exchange-quote", app: app)
        let draft = app.buttons["saveDraft"]
        if !draft.isHittable { app.swipeUp() }
        draft.tap()
        XCTAssertTrue(app.staticTexts["本地草稿"].firstMatch.waitForExistence(timeout: 5))
        record("03-local-draft", app: app)
    }
    @MainActor private func record(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
}
