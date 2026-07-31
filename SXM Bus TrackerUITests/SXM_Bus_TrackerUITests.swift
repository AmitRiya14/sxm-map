//
//  SXM_Bus_TrackerUITests.swift
//  SXM Bus TrackerUITests
//
//  Created by Amit Bijlani on 2026-07-10.
//

import XCTest

final class SXM_Bus_TrackerUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // XCUIAutomation Documentation
        // https://developer.apple.com/documentation/xcuiautomation
    }

    @MainActor
    func testTransitRoutePreviewDoesNotCrash() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SXMLIVEBUS_APP_ENV"] = "localDevelopment"
        app.launchEnvironment["SXMLIVEBUS_AUTH_MODE"] = "localDemo"
        app.launchEnvironment["SXMLIVEBUS_API_BASE_URL"] = "http://127.0.0.1:65535"
        app.launch()

        let email = app.textFields["Email"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("passenger.demo@sxmlivebus.local")

        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("local-demo")
        app.buttons["Sign In"].tap()

        let destinationSearch = app.buttons["Where do you want to go?"]
        XCTAssertTrue(destinationSearch.waitForExistence(timeout: 10))
        destinationSearch.tap()

        let maho = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Maho")
        ).firstMatch
        XCTAssertTrue(maho.waitForExistence(timeout: 5))
        maho.tap()

        XCTAssertTrue(app.staticTexts["Public transport"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
