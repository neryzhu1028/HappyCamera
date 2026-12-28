import XCTest

final class QushiTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testGalleryFiltersCanSelectAndClearGroupPose() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["姿势库"].waitForExistence(timeout: 8))
        app.buttons["姿势库"].tap()
        XCTAssertTrue(app.navigationBars["姿势库"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["单手扶髋"].exists)
        app.segmentedControls.buttons["多人"].tap()
        XCTAssertTrue(app.staticTexts["三人同框"].exists)
        XCTAssertFalse(app.staticTexts["单手扶髋"].exists)
        saveScreenshot("姿势库多人筛选", in: app)
        app.staticTexts["三人同框"].tap()
        XCTAssertTrue(app.buttons["显示或隐藏参考"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["显示或隐藏参考"].isEnabled)
        app.buttons["左右翻转示范"].tap()
        app.buttons["显示或隐藏轮廓"].tap()
        saveScreenshot("相机取景页", in: app)
        app.buttons["姿势库"].tap()
        app.buttons["清除当前参考"].tap()
        XCTAssertFalse(app.buttons["显示或隐藏参考"].isEnabled)
    }

    func testPoseSearchMatchesSceneTags() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["姿势库"].tap()
        let search = app.textFields["pose-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("snow")
        XCTAssertTrue(app.staticTexts["雪地举帽"].exists)
        XCTAssertFalse(app.staticTexts["单手扶髋"].exists)
        app.buttons["清除搜索"].tap()
        XCTAssertTrue(app.staticTexts["单手扶髋"].exists)
    }

    func testLargeLibraryShowsManualReferences() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["姿势库"].tap()
        let countLabel = app.staticTexts.matching(
            NSPredicate(format: "label == %@ OR label == %@", "1,000 组参考", "1000 组参考")
        ).firstMatch
        XCTAssertTrue(countLabel.waitForExistence(timeout: 6))
        app.segmentedControls.buttons["手动"].tap()
        XCTAssertFalse(countLabel.exists)
        let manualLabel = app.images.matching(NSPredicate(format: "label == %@", "手动参考")).firstMatch
        XCTAssertTrue(manualLabel.waitForExistence(timeout: 4))
        saveScreenshot("手动参考筛选", in: app)
    }

    func testMaternitySeriesFiltersAndAppliesReference() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["姿势库"].tap()
        let search = app.textFields["pose-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("孕妇照")
        XCTAssertTrue(app.staticTexts["6 组参考"].waitForExistence(timeout: 4))
        saveScreenshot("孕妇照系列", in: app)

        let people = app.segmentedControls
        people.buttons["单人"].tap()
        XCTAssertTrue(app.staticTexts["3 组参考"].exists)
        people.buttons["双人"].tap()
        XCTAssertTrue(app.staticTexts["2 组参考"].exists)
        XCTAssertTrue(app.staticTexts["牵手散步"].exists)
        people.buttons["多人"].tap()
        XCTAssertTrue(app.staticTexts["1 组参考"].exists)
        app.staticTexts["沙发三人合照"].tap()
        let outline = app.buttons["显示或隐藏轮廓"]
        XCTAssertTrue(outline.waitForExistence(timeout: 5))
        XCTAssertTrue(outline.isEnabled)
        saveScreenshot("孕妇照取景叠加", in: app)

        app.buttons["姿势库"].tap()
        let searchAgain = app.textFields["pose-search"]
        XCTAssertTrue(searchAgain.waitForExistence(timeout: 5))
        searchAgain.tap()
        searchAgain.typeText("maternity")
        XCTAssertTrue(app.staticTexts["6 组参考"].exists)
    }

    func testFavoriteCanBeAddedAndRemoved() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["姿势库"].tap()
        let add = app.buttons["收藏 单手扶髋"]
        let remove = app.buttons["取消收藏 单手扶髋"]
        if remove.exists { remove.tap() }
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        app.buttons["收藏"].tap()
        XCTAssertTrue(app.staticTexts["单手扶髋"].exists)
        remove.tap()
        XCTAssertFalse(app.staticTexts["单手扶髋"].exists)
    }

    func testNightFilterCanBeSelected() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["夜拍"].waitForExistence(timeout: 5))
        app.buttons["夜拍"].tap()
        XCTAssertTrue(app.buttons["夜拍"].isSelected)
        app.buttons["原图"].tap()
        XCTAssertTrue(app.buttons["原图"].isSelected)
    }

    func testCameraHasOnlyLocalCaptureControls() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["camera-shutter"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["姿势库"].exists)
        XCTAssertTrue(app.buttons["拍摄设置"].exists)
        XCTAssertTrue(app.buttons["自动快门"].exists)
        XCTAssertFalse(app.buttons["帮拍"].exists)
        XCTAssertFalse(app.buttons["连接"].exists)
    }

    func testCameraLayoutRotatesInBothLandscapeDirections() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()
        let toolbar = app.descendants(matching: .any)["camera-toolbar"].firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 5))
        wait(for: toolbar, property: "value", toBe: "竖向")
        let portraitFinder = app.descendants(matching: .any)["camera-finder"].firstMatch
        XCTAssertTrue(portraitFinder.waitForExistence(timeout: 5))
        XCTAssertEqual(portraitFinder.frame.width, app.frame.width, accuracy: 2)
        XCTAssertEqual(portraitFinder.frame.height, app.frame.height, accuracy: 2)
        saveScreenshot("竖向全屏取景", in: app)
        device.orientation = .landscapeLeft
        wait(for: toolbar, property: "value", toBe: "横向")
        verifyLandscapeLayout(app)
        saveScreenshot("横向取景布局左", in: app)
        device.orientation = .landscapeRight
        wait(for: toolbar, property: "value", toBe: "横向")
        verifyLandscapeLayout(app)
        saveScreenshot("横向取景布局右", in: app)
        app.buttons["拍摄设置"].tap()
        let ratio = app.descendants(matching: .any)["photo-ratio"].firstMatch
        XCTAssertTrue(ratio.waitForExistence(timeout: 5))
        ratio.tap()
        XCTAssertTrue(app.buttons["4:3"].exists)
        XCTAssertTrue(app.buttons["16:9"].exists)
        app.buttons["16:9"].tap()
        app.buttons["完成"].tap()
        XCTAssertEqual(portraitFinder.value as? String, "指定比例取景")
        device.orientation = .portrait
        wait(for: toolbar, property: "value", toBe: "竖向")
        #else
        throw XCTSkip("真机由用户实际转动设备时验证")
        #endif
    }

    func testPoseGuideUsesTheSelectedPortraitAndLandscapeFrames() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()
        app.buttons["姿势库"].tap()
        let search = app.textFields["pose-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("maternity")
        app.staticTexts["窗边侧身托腹"].tap()
        let guide = app.descendants(matching: .any)["pose-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertEqual(guide.value as? String, "窗边侧身托腹")

        func assertFrame(_ name: String, aspect: CGFloat) {
            app.buttons["拍摄设置"].tap()
            let ratio = app.descendants(matching: .any)["photo-ratio"].firstMatch
            XCTAssertTrue(ratio.waitForExistence(timeout: 5))
            ratio.tap()
            app.buttons[name].tap()
            app.buttons["完成"].tap()
            let frameUpdated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let rectangle = guide.frame
                return rectangle.height > 0 && abs(rectangle.width / rectangle.height - aspect) < 0.02
            }, object: guide)
            XCTAssertEqual(XCTWaiter.wait(for: [frameUpdated], timeout: 5), .completed, name)
            let finder = app.descendants(matching: .any)["camera-finder"].firstMatch
            XCTAssertTrue(finder.frame.insetBy(dx: -2, dy: -2).contains(guide.frame))
            saveScreenshot("姿势参考_" + name.replacingOccurrences(of: ":", with: "比"), in: app, wholeScreen: true)
        }

        assertFrame("3:4", aspect: 3.0 / 4.0)
        assertFrame("9:16", aspect: 9.0 / 16.0)
        let framingOverlay = app.descendants(matching: .any)["framing-overlay"].firstMatch
        XCTAssertTrue(framingOverlay.exists)
        func chooseGuide(_ name: String) {
            app.buttons["拍摄设置"].tap()
            let control = app.descendants(matching: .any)["framing-guide"].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            control.tap()
            app.buttons[name].tap()
            app.buttons["完成"].tap()
        }
        chooseGuide("黄金曲线")
        wait(for: framingOverlay, property: "label", toBe: "黄金曲线")
        saveScreenshot("姿势参考_黄金曲线", in: app)
        chooseGuide("九宫格")
        wait(for: framingOverlay, property: "label", toBe: "九宫格")
        app.buttons["姿势库"].tap()
        let searchFrame = app.textFields["pose-search"]
        XCTAssertTrue(searchFrame.waitForExistence(timeout: 5))
        searchFrame.tap()
        searchFrame.typeText("maternity")
        XCTAssertTrue(app.staticTexts["6 组参考"].exists)
        app.buttons["适合当前画幅"].tap()
        XCTAssertTrue(app.staticTexts["窗边侧身托腹"].exists)
        XCTAssertFalse(app.staticTexts["6 组参考"].exists)
        XCTAssertFalse(app.staticTexts["沙发三人合照"].exists)
        app.buttons["关闭"].tap()
        device.orientation = .landscapeLeft
        let toolbar = app.descendants(matching: .any)["camera-toolbar"].firstMatch
        wait(for: toolbar, property: "value", toBe: "横向")
        assertFrame("4:3", aspect: 4.0 / 3.0)
        assertFrame("16:9", aspect: 16.0 / 9.0)
        #else
        throw XCTSkip("真机通过实际转动与比例切换检查")
        #endif
    }


    private func verifyLandscapeLayout(_ app: XCUIApplication) {
        let finder = app.descendants(matching: .any)["camera-finder"].firstMatch
        let controls = app.descendants(matching: .any)["camera-controls"].firstMatch
        XCTAssertTrue(finder.waitForExistence(timeout: 5))
        XCTAssertTrue(controls.exists)
        XCTAssertGreaterThan(finder.frame.width, finder.frame.height)
        XCTAssertEqual(finder.frame.width, app.frame.width, accuracy: 2)
        XCTAssertEqual(finder.frame.height, app.frame.height, accuracy: 2)
        XCTAssertEqual(finder.value as? String, "满屏取景")
        XCTAssertTrue(finder.frame.contains(controls.frame))
        XCTAssertGreaterThan(controls.frame.midX, finder.frame.midX)
        XCTAssertTrue(app.buttons["姿势库"].isHittable)
        XCTAssertTrue(app.buttons["拍摄设置"].isHittable)
        XCTAssertFalse(app.staticTexts["乐拍"].exists)
        XCTAssertFalse(app.staticTexts["HappyCamera"].exists)
    }

    func testSettingsExposeThreeShutterModes() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["拍摄设置"].tap()
        XCTAssertTrue(app.navigationBars["拍摄设置"].waitForExistence(timeout: 5))
        let modes = app.segmentedControls.firstMatch
        XCTAssertTrue(modes.buttons["精准"].exists)
        XCTAssertTrue(modes.buttons["宽松"].exists)
        XCTAssertTrue(modes.buttons["抓拍"].exists)
        modes.buttons["宽松"].tap()
        XCTAssertTrue(modes.buttons["宽松"].isSelected)
        saveScreenshot("自动快门设置", in: app)
    }

    func testDualBodyQuickSwitchRetroFilmPiPAndCollage() {
        let app = XCUIApplication()
        app.launch()
        let guide = app.descendants(matching: .any)["pose-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 8))
        let initialTitle = guide.value as? String

        // Quick pose switch without opening full gallery
        let nextPose = app.buttons["下一张姿势"]
        XCTAssertTrue(nextPose.waitForExistence(timeout: 4))
        nextPose.tap()
        let nextTitle = guide.value as? String
        XCTAssertNotEqual(initialTitle, nextTitle)

        // Toggle PiP reference card
        let pipButton = app.buttons["小窗示范"]
        XCTAssertTrue(pipButton.exists)
        pipButton.tap()
        let pipCard = app.descendants(matching: .any)["pose-pip-card"].firstMatch
        XCTAssertTrue(pipCard.waitForExistence(timeout: 4))
        saveScreenshot("奶油白取景与小窗", in: app)
        pipButton.tap()

        // Switch to Fuji Cool -> activates Retro CCD body & intensity slider button
        let fujiCool = app.buttons["富士冷蓝"]
        XCTAssertTrue(fujiCool.waitForExistence(timeout: 5))
        fujiCool.tap()
        XCTAssertTrue(fujiCool.isSelected)
        XCTAssertTrue(app.buttons["调节滤镜强度"].waitForExistence(timeout: 4))
        saveScreenshot("复古CCD机身取景", in: app)

        // Open Collage Studio from Settings and verify layouts
        app.buttons["拍摄设置"].tap()
        XCTAssertTrue(app.navigationBars["拍摄设置"].waitForExistence(timeout: 5))
        let collageButton = app.buttons["拼图工坊"]
        XCTAssertTrue(collageButton.waitForExistence(timeout: 4))
        collageButton.tap()
        XCTAssertTrue(app.navigationBars["美丽时刻 · 拼图"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["拍立得"].exists)
        XCTAssertTrue(app.buttons["双图杂志"].exists)
        XCTAssertTrue(app.buttons["三联胶片"].exists)
        XCTAssertTrue(app.buttons["四宫格"].exists)
        saveScreenshot("美丽时刻拼图工坊", in: app)
        app.buttons["关闭"].tap()
    }

    func testPoseMasterSwitchAndSceneCategories() {
        let app = XCUIApplication()
        app.launch()
        let toggle = app.buttons["pose-master-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if (toggle.value as? String) == "关闭" { toggle.tap() }
        wait(for: toggle, property: "value", toBe: "开启")
        let guide = app.descendants(matching: .any)["pose-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["显示或隐藏参考"].exists)

        // Turning off the master pose switch hides all pose overlays and pose adjustment controls.
        toggle.tap()
        wait(for: toggle, property: "value", toBe: "关闭")
        XCTAssertFalse(guide.exists)
        XCTAssertFalse(app.buttons["显示或隐藏参考"].exists)
        XCTAssertFalse(app.buttons["下一张姿势"].exists)
        saveScreenshot("关闭姿势参考纯净取景", in: app)

        // Picking a pose from the enriched scene gallery automatically re-enables pose guidance.
        app.buttons["姿势库"].tap()
        XCTAssertTrue(app.navigationBars["姿势库"].waitForExistence(timeout: 5))
        let coupleScene = app.buttons["情侣约会"]
        XCTAssertTrue(coupleScene.waitForExistence(timeout: 4))
        coupleScene.tap()
        XCTAssertTrue(app.staticTexts["街头牵手回眸"].waitForExistence(timeout: 4))
        saveScreenshot("分场景姿势库_情侣约会", in: app)
        app.staticTexts["街头牵手回眸"].tap()

        wait(for: toggle, property: "value", toBe: "开启")
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertEqual(guide.value as? String, "街头牵手回眸")
        saveScreenshot("情侣约会场景叠加", in: app)
    }

    func testAISceneSettingsTogglesWork() {
        let app = XCUIApplication()
        app.launch()
        let settingsButton = app.buttons["拍摄设置"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8))
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["拍摄设置"].waitForExistence(timeout: 5))

        let aiSceneSwitch = app.switches["AI 智能识景推荐"]
        let aiAutoSwitch = app.switches["AI 自动切换姿势"]
        XCTAssertTrue(aiSceneSwitch.waitForExistence(timeout: 5))
        XCTAssertTrue(aiAutoSwitch.waitForExistence(timeout: 5))

        // Ensure default state: AI scene suggestion ON, auto-apply OFF
        if (aiSceneSwitch.value as? String) != "1" { aiSceneSwitch.switches.firstMatch.tap() }
        if (aiAutoSwitch.value as? String) != "0" { aiAutoSwitch.switches.firstMatch.tap() }
        XCTAssertEqual(aiSceneSwitch.value as? String, "1")
        XCTAssertEqual(aiAutoSwitch.value as? String, "0")
        XCTAssertTrue(aiAutoSwitch.isEnabled)
        saveScreenshot("AI识景设置开关", in: app)

        // Toggle auto-apply ON then OFF
        aiAutoSwitch.switches.firstMatch.tap()
        XCTAssertEqual(aiAutoSwitch.value as? String, "1")
        aiAutoSwitch.switches.firstMatch.tap()
        XCTAssertEqual(aiAutoSwitch.value as? String, "0")

        // Turning off AI scene recognition disables auto-apply toggle
        aiSceneSwitch.switches.firstMatch.tap()
        XCTAssertEqual(aiSceneSwitch.value as? String, "0")
        XCTAssertFalse(aiAutoSwitch.isEnabled)

        // Restore default ON state
        aiSceneSwitch.switches.firstMatch.tap()
        XCTAssertEqual(aiSceneSwitch.value as? String, "1")
        XCTAssertTrue(aiAutoSwitch.isEnabled)
        app.buttons["完成"].tap()
    }

    func testV060BottomDeckLayoutAndProSettings() {
        let app = XCUIApplication()
        app.launch()
        let finder = app.descendants(matching: .any)["camera-finder"].firstMatch
        let toolbar = app.descendants(matching: .any)["camera-toolbar"].firstMatch
        XCTAssertTrue(finder.waitForExistence(timeout: 8))
        XCTAssertTrue(toolbar.waitForExistence(timeout: 5))
        // Confirm top toolbar has been integrated into the bottom control deck in portrait
        XCTAssertGreaterThan(toolbar.frame.minY, finder.frame.midY)
        saveScreenshot("v060全底部单手取景", in: app)

        // Minimize & expand bottom control deck smoothly
        let controls = app.descendants(matching: .any)["camera-controls"].firstMatch
        let expandedHeight = controls.frame.height
        let minimizeBtn = app.buttons["deck-minimize-toggle"]
        XCTAssertTrue(minimizeBtn.waitForExistence(timeout: 4))
        minimizeBtn.tap()
        XCTAssertTrue(app.buttons["camera-shutter"].exists)
        XCTAssertLessThan(controls.frame.height, expandedHeight * 0.65)
        saveScreenshot("v060底栏最小化纯拍", in: app)
        minimizeBtn.tap()
        XCTAssertGreaterThan(controls.frame.height, expandedHeight * 0.85)

        app.buttons["拍摄设置"].tap()
        XCTAssertTrue(app.navigationBars["拍摄设置"].waitForExistence(timeout: 5))
        let table = app.collectionViews.firstMatch
        if !app.switches["水平仪与仰拍引导"].isHittable { table.swipeUp() }
        XCTAssertTrue(app.switches["水平仪与仰拍引导"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.switches["闭眼防废片检测"].exists)
        XCTAssertTrue(app.switches["微笑自动抓拍"].exists)
        table.swipeUp()
        XCTAssertTrue(app.switches["底栏显示画幅与实况快捷钮"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.sliders["底栏面板透明度"].exists)
        saveScreenshot("v060新增进阶设置", in: app)
        app.buttons["完成"].tap()
    }

    func testPhysicalCameraSavesPhotoAndSwitchesLenses() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("此检查需要 iPhone 摄像头")
        #else
        let app = XCUIApplication()
        app.launch()
        let shutter = app.buttons["camera-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 12))
        allowSystemPermissionIfShown(timeout: 4)
        let lens = app.buttons["camera-lens"]
        XCTAssertTrue(lens.waitForExistence(timeout: 12))
        XCTAssertEqual(lens.value as? String, "后置")
        lens.tap()
        wait(for: lens, property: "value", toBe: "前置")
        lens.tap()
        wait(for: lens, property: "value", toBe: "后置")
        wait(for: shutter, property: "enabled", toBe: true)
        shutter.tap()
        allowSystemPermissionIfShown(timeout: 5)
        XCTAssertTrue(app.staticTexts["save-feedback"].waitForExistence(timeout: 14))
        XCTAssertEqual(app.staticTexts["save-feedback"].label, "已存入相册")
        #endif
    }

    private func wait(for element: XCUIElement, property: String, toBe value: Any) {
        let observed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "%K == %@", argumentArray: [property, value]), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [observed], timeout: 10), .completed)
    }

    private func allowSystemPermissionIfShown(timeout: TimeInterval) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        if alert.waitForExistence(timeout: timeout) {
            for name in ["允许", "好", "Allow", "OK", "允许添加照片", "Allow Adding Photos Only"] {
                let option = alert.buttons[name]
                if option.exists { option.tap(); break }
            }
        }
    }

    private func saveScreenshot(_ name: String, in app: XCUIApplication, wholeScreen: Bool = false) {
        let attachment = XCTAttachment(screenshot: wholeScreen ? XCUIScreen.main.screenshot() : app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
