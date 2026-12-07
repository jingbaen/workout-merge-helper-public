import XCTest

final class ColdStartUITests: XCTestCase {
    func testActionsAreDiscoverableWithoutPermissionsOrWorkouts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["合并"].waitForExistence(timeout: 15))
        for title in ["合并", "保存", "撤回", "权限"] { XCTAssertTrue(app.tabBars.buttons[title].exists) }
        XCTAssertTrue(app.buttons["merge.read"].exists)
        attach(app, "01-merge-initial")
        reveal(app.buttons["merge.preview"], in: app)
        XCTAssertTrue(app.buttons["merge.preview"].exists)
        XCTAssertFalse(app.buttons["merge.preview"].isEnabled)

        app.tabBars.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["save.empty"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["save.authorize"].isEnabled)
        reveal(app.buttons["merge.save"], in: app)
        XCTAssertTrue(app.buttons["merge.save"].exists)
        XCTAssertFalse(app.buttons["merge.save"].isEnabled)
        attach(app, "02-save-before-preview")

        app.tabBars.buttons["撤回"].tap()
        XCTAssertTrue(app.buttons["history.refresh"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["history.refresh"].isEnabled)
        XCTAssertTrue(app.buttons["history.undoLast"].exists)
        attach(app, "03-undo-empty-history")

        app.tabBars.buttons["权限"].tap()
        XCTAssertTrue(app.buttons["request.write"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["request.write"].isEnabled)
        XCTAssertTrue(app.buttons["request.read"].isEnabled)
        reveal(app.staticTexts["permission.writeSummary"], in: app)
        XCTAssertTrue(app.staticTexts["permission.writeSummary"].exists)
        reveal(app.staticTexts["permission.readExplanation"], in: app)
        XCTAssertTrue(app.staticTexts["permission.readExplanation"].exists)
        attach(app, "04-permissions-before-selection")
        // Do not tap an authorization or save/delete action in this UI check.
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<3 {
            if element.exists { return }
            app.swipeUp()
        }
    }
}
