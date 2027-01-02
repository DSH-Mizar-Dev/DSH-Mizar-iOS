import XCTest

/// Queries that stay valid when the morph overlay and its placeholder share an identifier.
///
/// A single `app.buttons["sessions.new"]` subscript throws once both controls
/// are in the tree, and a waiter on that subscript never sees the hittable one.
enum UIHit {
    static func button(_ identifier: String, in app: XCUIApplication) -> XCUIElement? {
        let matches = app.buttons.matching(identifier: identifier)
        for index in 0..<matches.count {
            let button = matches.element(boundBy: index)
            if button.exists, button.isHittable { return button }
        }
        return nil
    }

    /// The sidebar is in front when its new-session control or its search field can be tapped.
    static func sidebarIsInFront(_ app: XCUIApplication) -> Bool {
        if button("sessions.new", in: app) != nil { return true }
        for query in [app.textFields, app.searchFields] {
            let fields = query.matching(identifier: "sidebar.search")
            for index in 0..<fields.count {
                let field = fields.element(boundBy: index)
                if field.exists, field.isHittable { return true }
            }
        }
        return false
    }

    static func waitForSidebar(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        waitForSidebar(app, open: true, timeout: timeout)
    }

    static func waitForSidebar(_ app: XCUIApplication, open: Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if sidebarIsInFront(app) == open { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return sidebarIsInFront(app) == open
    }

    static func waitForButton(
        _ identifier: String,
        in app: XCUIApplication,
        timeout: TimeInterval,
    ) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let button = button(identifier, in: app) { return button }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return nil
    }

    /// The model rail is mounted only while the composer field is focused.
    /// A cold conversation shows the field and the stop/send control, not the model.
    static func revealModelRail(in app: XCUIApplication, timeout: TimeInterval) -> XCUIElement? {
        if let model = button("composer.model", in: app) { return model }
        let field = app.textViews["composer.field"]
        guard field.waitForExistence(timeout: timeout) else { return nil }
        if field.isHittable { field.tap() }
        return waitForButton("composer.model", in: app, timeout: timeout)
    }

    /// Open the turn index. The title button leaves the tree once the plane covers the card, so a second tap is only safe while that button is still hittable.
    static func openTurnIndex(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        if turnIndexRowsVisible(app) { return true }
        guard let opener = waitForButton("session.turnIndex", in: app, timeout: timeout) else {
            return false
        }
        opener.tap()
        if waitForTurnIndexRows(app, timeout: min(timeout, 8)) { return true }
        if let again = button("session.turnIndex", in: app) {
            again.tap()
            return waitForTurnIndexRows(app, timeout: min(timeout, 8))
        }
        return waitForTurnIndexRows(app, timeout: min(timeout, 8))
    }

    private static func turnIndexRowsVisible(_ app: XCUIApplication) -> Bool {
        if app.buttons["turnIndex.running"].exists { return true }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "turnIndex.entry."))
            .firstMatch
            .exists
    }

    private static func waitForTurnIndexRows(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if turnIndexRowsVisible(app) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return turnIndexRowsVisible(app)
    }
}
