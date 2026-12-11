//
//  DinoBrowserUITests.swift
//  dinoUITests
//

import XCTest

final class DinoBrowserUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10), "Primary Dino window did not appear")
        return app
    }

    @MainActor
    func testSingleWindowLaunchAndMultiWindowKeyboardShortcuts() throws {
        let app = launchApp()
        let initialCount = app.windows.count
        XCTAssertEqual(initialCount, 1, "Expected 1 browser window at clean launch")

        // Open second browser window via ⌘N
        app.typeKey("n", modifierFlags: .command)
        let deadline = Date().addingTimeInterval(5)
        while app.windows.count < 2 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "Expected ⌘N to open a second browser window")

        // Close active browser window via ⌘⇧W
        app.typeKey("w", modifierFlags: [.command, .shift])
        let closeDeadline = Date().addingTimeInterval(5)
        while app.windows.count > 1 && Date() < closeDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(app.windows.count, 1, "Expected ⌘⇧W to close second window cleanly")
    }

    @MainActor
    func testOmniboxOpenAndCloseTabFlow() throws {
        let app = launchApp()

        // Open Omnibox via ⌘T or sidebar New tab button
        let newTabBtn = app.buttons["dino.sidebar.newTab"]
        if newTabBtn.waitForExistence(timeout: 3) {
            newTabBtn.click()
        } else {
            app.typeKey("t", modifierFlags: .command)
        }

        let omnibox = app.textFields["dino.omnibox.input"]
        XCTAssertTrue(omnibox.waitForExistence(timeout: 5), "Omnibox search field should appear")
        omnibox.click()
        omnibox.typeText("about:blank\r")

        // Wait briefly for navigation commit then close tab with ⌘W
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.windows.firstMatch.exists)
    }

    @MainActor
    func testExtensionsModalAndSpaceSwitcherInteractions() throws {
        let app = launchApp()

        // Toggle Extensions Modal (⌘E) and dismiss with Escape
        app.typeKey("e", modifierFlags: .command)
        let extSearch = app.textFields["dino.extensions.search"]
        XCTAssertTrue(extSearch.waitForExistence(timeout: 5), "Extensions modal search field should open on ⌘E")
        app.typeKey(.escape, modifierFlags: [])

        let dismissDeadline = Date().addingTimeInterval(4)
        while extSearch.exists && Date() < dismissDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertFalse(extSearch.exists, "Extensions modal should close on Escape")

        // Open Space Switcher popover via accessibility identifier & switch spaces via Ctrl+1/Ctrl+2
        let spaceBtn = app.buttons["dino.space.switcher"]
        if spaceBtn.waitForExistence(timeout: 4) {
            spaceBtn.click()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            app.typeKey(.escape, modifierFlags: [])
        }
        app.typeKey("2", modifierFlags: .control)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        app.typeKey("1", modifierFlags: .control)
        XCTAssertTrue(app.windows.firstMatch.exists)
    }

    @MainActor
    func testCreateAndRenameTabGroup() throws {
        let app = launchApp()

        let newTabBtn = app.buttons["dino.sidebar.newTab"]
        XCTAssertTrue(newTabBtn.waitForExistence(timeout: 5), "Sidebar New tab button should exist")
        newTabBtn.rightClick()

        let newGroupMenuItem = app.menuItems["New Tab Group"]
        XCTAssertTrue(newGroupMenuItem.waitForExistence(timeout: 4), "Context menu should expose New Tab Group")
        newGroupMenuItem.click()

        let renameField = app.textFields["dino.group.renameField"]
        XCTAssertTrue(renameField.waitForExistence(timeout: 4), "Group rename field should auto-focus after creation")
        renameField.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        app.typeText("1234")
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        app.typeKey(.return, modifierFlags: [])

        let renamedLabel = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'dino.group.label'")).firstMatch
        XCTAssertTrue(renamedLabel.waitForExistence(timeout: 4), "Renamed tab group label should appear in sidebar")
        let labelText = (renamedLabel.value as? String) ?? renamedLabel.label
        XCTAssertTrue(labelText.contains("1234"), "Expected '1234' in '\(labelText)'")
    }
}
