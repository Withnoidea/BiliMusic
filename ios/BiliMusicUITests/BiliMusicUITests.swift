import XCTest

@MainActor
final class BiliMusicUITests: XCTestCase {
    private func launchApp() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        return app
    }

    private func scrollToHittable(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) {
        var swipes = 0
        while !element.isHittable && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
    }

    func testLaunchShowsFourTabs() {
        let app = launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30))
        for title in ["发现", "搜索", "资料库", "设置"] {
            XCTAssertTrue(tabBar.buttons[title].exists, "缺少 Tab：\(title)")
        }
    }

    func testSearchTabShowsEmptyState() {
        let app = launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30))
        tabBar.buttons["搜索"].tap()
        XCTAssertTrue(app.navigationBars["搜索"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["搜索音乐"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
    }

    func testLibraryTabShowsAllSegments() {
        let app = launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30))
        tabBar.buttons["资料库"].tap()
        XCTAssertTrue(app.navigationBars["资料库"].waitForExistence(timeout: 5))
        let segments = app.segmentedControls.firstMatch
        XCTAssertTrue(segments.waitForExistence(timeout: 5))
        for title in ["最近", "我喜欢", "歌单", "下载"] {
            XCTAssertTrue(segments.buttons[title].exists, "缺少分段：\(title)")
        }
        segments.buttons["下载"].tap()
        XCTAssertTrue(app.staticTexts["本地音乐"].waitForExistence(timeout: 5) || app.staticTexts["还没有下载的歌曲"].exists)
    }

    func testCreatePlaylistSheetOpensAndCancels() {
        let app = launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30))
        tabBar.buttons["资料库"].tap()
        XCTAssertTrue(app.navigationBars["资料库"].waitForExistence(timeout: 5))
        let segments = app.segmentedControls.firstMatch
        XCTAssertTrue(segments.waitForExistence(timeout: 5))
        segments.buttons["歌单"].tap()

        let createButton = app.buttons["createPlaylistButton"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 5))
        createButton.tap()
        let nameField = app.textFields["playlistNameField"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["新建歌单"].exists)
        app.buttons["取消"].firstMatch.tap()
        XCTAssertFalse(app.navigationBars["新建歌单"].waitForExistence(timeout: 2))
    }

    func testSettingsTabShowsCoreOptions() {
        let app = launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30))
        tabBar.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["播放音质"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["下载音质"].exists)
        XCTAssertTrue(app.staticTexts["外观"].exists)
        XCTAssertTrue(app.segmentedControls.buttons["跟随系统"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls.buttons["浅色"].exists)
        XCTAssertTrue(app.segmentedControls.buttons["深色"].exists)
    }

    func testDiscoverShowsRecommendedSectionAndLoginEntry() {
        let app = launchApp()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 5))
        let segments = app.segmentedControls.firstMatch
        XCTAssertTrue(segments.waitForExistence(timeout: 5))
        for title in ["推荐", "综合热歌榜", "新歌速递", "音乐区排行"] {
            XCTAssertTrue(segments.buttons[title].exists, "缺少发现分段：\(title)")
        }
        XCTAssertTrue(app.buttons["discoverLoginButton"].exists)
    }

    func testDiscoverLoginSheetOpensAndCloses() {
        let app = launchApp()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        let loginButton = app.buttons["discoverLoginButton"]
        XCTAssertTrue(loginButton.waitForExistence(timeout: 5))
        loginButton.tap()
        let closeButton = app.buttons["qrLoginClose"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["B 站账号"].exists)
        closeButton.tap()
        XCTAssertFalse(app.navigationBars["B 站账号"].waitForExistence(timeout: 2))
    }

    func testSettingsShowsAccountAndDiagnosticsEntry() {
        let app = launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30))
        tabBar.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["账号"].waitForExistence(timeout: 5))
        let loginButton = app.buttons["settingsLoginButton"]
        let logoutButton = app.buttons["settingsLogoutButton"]
        XCTAssertTrue(loginButton.waitForExistence(timeout: 5) || logoutButton.exists)

        if loginButton.exists {
            loginButton.tap()
            let closeButton = app.buttons["qrLoginClose"]
            XCTAssertTrue(closeButton.waitForExistence(timeout: 10))
            closeButton.tap()
            XCTAssertFalse(app.navigationBars["B 站账号"].waitForExistence(timeout: 2))
        }

        let diagnosticsButton = app.buttons["settingsDiagnostics"]
        scrollToHittable(diagnosticsButton, in: app)
        XCTAssertTrue(diagnosticsButton.waitForExistence(timeout: 5))
        diagnosticsButton.tap()
        XCTAssertTrue(app.navigationBars["诊断信息"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["diagnosticsCopy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["diagnosticsClear"].exists)
        app.navigationBars["诊断信息"].buttons["关闭"].tap()
        XCTAssertFalse(app.navigationBars["诊断信息"].waitForExistence(timeout: 2))
    }

    func testPlaylistImportSheetOpensAndCloses() {
        let app = launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30))
        tabBar.buttons["资料库"].tap()
        XCTAssertTrue(app.navigationBars["资料库"].waitForExistence(timeout: 5))
        let segments = app.segmentedControls.firstMatch
        XCTAssertTrue(segments.waitForExistence(timeout: 5))
        segments.buttons["歌单"].tap()

        let importButton = app.buttons["importPlaylistButton"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        importButton.tap()
        XCTAssertTrue(app.navigationBars["导入歌单"].waitForExistence(timeout: 5))
        let editor = app.descendants(matching: .any).matching(identifier: "importLinkEditor").firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["importParseButton"].exists)
        XCTAssertTrue(app.buttons["importPasteButton"].exists)
        app.buttons["importCloseButton"].tap()
        XCTAssertFalse(app.navigationBars["导入歌单"].waitForExistence(timeout: 2))
    }
}
