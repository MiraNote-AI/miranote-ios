import XCTest

// swiftlint:disable file_length

/// The Warm Light restyle's before/after walk (#354): every screen the
/// restyle touches, photographed with the same seeded content so two runs
/// differ only by the look. Each shot also writes the frames of the
/// screen's controls, bars, images and containers, so a diff can tell a
/// recolor from a control that moved.
///
/// Nothing here asserts behavior, a missing step is skipped and noted, and
/// the walk takes minutes: a normal test pass skips it. Environment
/// (TEST_RUNNER_ prefix for xcodebuild):
/// - WL_WALK: 1 to run the walk (as MONKEY=1 runs the monkey)
/// - SHOTS_DIR: where `NN-surface.png` and `NN-surface.json` go
/// - WL_ARGS: extra launch arguments, space separated (a look variant)
/// - WL_LANG: a language for `-AppleLanguages` (zh-Hans)
/// - WL_APPEARANCE: forest or sunlitPop, picked in Settings first
/// - WL_TEXT_SCALE: max, set in Settings first
final class WarmLightShotsUITests: XCTestCase { // swiftlint:disable:this type_body_length
    private var app: XCUIApplication!
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        try XCTSkipUnless(env["WL_WALK"] == "1", "Set TEST_RUNNER_WL_WALK=1 to run the Warm Light walk.")
        continueAfterFailure = true
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Launch

    private func launch(_ arguments: [String] = []) {
        var all = ["-UITEST", "-OWNER_SHOTS", "-REDUCE_MOTION", "-SAMPLE_SHAPES", "-STICKER_SAMPLE", "leaf.fill"]
        all += arguments
        if let extra = env["WL_ARGS"], !extra.isEmpty { all += extra.split(separator: " ").map(String.init) }
        if let language = env["WL_LANG"], !language.isEmpty { all += ["-AppleLanguages", "(\(language))"] }
        app.launchArguments = all
        app.launch()
        XCTAssertTrue(app.buttons["home.root"].firstMatch.waitForExistence(timeout: 10)
                      || app.buttons["home.settings"].waitForExistence(timeout: 5), "Home is up")
        applySettings()
    }

    /// The appearance and text size a run asks for, set the way a person
    /// sets them, then back to Home.
    private func applySettings() {
        let appearance = env["WL_APPEARANCE"] ?? ""
        let scale = env["WL_TEXT_SCALE"] ?? ""
        guard !appearance.isEmpty || !scale.isEmpty else { return }
        openSettings()
        if !scale.isEmpty {
            let slider = app.sliders.firstMatch
            if slider.waitForExistence(timeout: 3) { slider.adjust(toNormalizedSliderPosition: 1.0) }
        }
        if !appearance.isEmpty {
            app.buttons["settings.appearance"].tap()
            tapIf(app.buttons["appearance.\(appearance)"])
            settle(0.6)
            backFromSettingsPage()
        }
        tapIf(app.buttons["settings.back"])
        _ = app.buttons["home.settings"].waitForExistence(timeout: 5)
    }

    private func openSettings() {
        tapIf(app.buttons["home.settings"])
        _ = app.buttons["settings.appearance"].waitForExistence(timeout: 5)
    }

    /// Back from a page pushed inside Settings (Appearance, Language).
    private func backFromSettingsPage() {
        let back = app.buttons.matching(NSPredicate(format: "identifier == 'settings.back' OR label == 'Back'"))
            .firstMatch
        if back.exists { back.tap() }
        _ = app.buttons["settings.appearance"].waitForExistence(timeout: 5)
    }

    // MARK: Helpers

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func settle(_ seconds: TimeInterval = 0.8) {
        _ = XCTWaiter().wait(for: [XCTestExpectation()], timeout: seconds)
    }

    @discardableResult
    private func tapIf(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        guard element.waitForExistence(timeout: timeout) else {
            record("missing: \(element)")
            return false
        }
        element.tap()
        return true
    }

    private func record(_ note: String) {
        let attachment = XCTAttachment(string: note)
        attachment.name = "note"
        attachment.lifetime = .keepAlways
        add(attachment)
        NSLog("WL-NOTE %@", note)
    }

    private var prefix: String { env["WL_PREFIX"] ?? "" }

    /// Photographs the screen as `id`.png and writes its frames as `id`.json.
    private func shot(_ id: String, settle seconds: TimeInterval = 1.2) {
        settle(seconds)
        let name = prefix + id
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let directory = env["SHOTS_DIR"] else { return }
        let folder = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
        if let frames = frames() {
            try? frames.write(to: folder.appendingPathComponent("\(name).json"))
        }
    }

    private static let framedTypes: Set<XCUIElement.ElementType> = [
        .button, .image, .toolbar, .tabBar, .navigationBar, .slider, .switch, .textField, .textView,
        .searchField, .cell, .scrollView, .collectionView, .table, .sheet, .alert, .staticText, .other,
        .segmentedControl, .menu, .menuItem, .keyboard
    ]

    /// Every framed element of the window, in one snapshot.
    private func frames() -> Data? {
        guard let root = try? app.snapshot() else { return nil }
        var rows: [[String: Any]] = []
        func walk(_ node: XCUIElementSnapshot, depth: Int) {
            let type = node.elementType
            let frame = node.frame
            let named = !node.identifier.isEmpty || !node.label.isEmpty
            if Self.framedTypes.contains(type), !frame.isEmpty, type != .other || named {
                rows.append([
                    "type": Self.typeName(type),
                    "id": node.identifier,
                    "label": String(node.label.prefix(80)),
                    "x": Double(frame.minX), "y": Double(frame.minY),
                    "w": Double(frame.width), "h": Double(frame.height),
                    "depth": depth
                ])
            }
            for child in node.children { walk(child, depth: depth + 1) }
        }
        walk(root, depth: 0)
        return try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func typeName(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: return "button"
        case .image: return "image"
        case .toolbar: return "toolbar"
        case .tabBar: return "tabBar"
        case .navigationBar: return "navigationBar"
        case .slider: return "slider"
        case .switch: return "switch"
        case .textField: return "textField"
        case .textView: return "textView"
        case .searchField: return "searchField"
        case .cell: return "cell"
        case .scrollView: return "scrollView"
        case .collectionView: return "collectionView"
        case .table: return "table"
        case .sheet: return "sheet"
        case .alert: return "alert"
        case .staticText: return "staticText"
        case .segmentedControl: return "segmentedControl"
        case .menu: return "menu"
        case .menuItem: return "menuItem"
        case .keyboard: return "keyboard"
        default: return "other"
        }
    }

    // MARK: Canvas helpers

    private var photos: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "element.image")
    }

    private func startMemory() {
        tapIf(app.buttons["Start a memory"], timeout: 8)
        _ = app.buttons["mode.text"].waitForExistence(timeout: 5)
    }

    private func letGo() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).tap()
        settle(0.5)
    }

    private func addWords(_ words: String) {
        tapIf(app.buttons["mode.text"])
        let field = any("canvas.textEditor")
        guard field.waitForExistence(timeout: 5) else { return record("no text editor") }
        field.typeText(words)
        tapIf(app.buttons["keyboard.done"])
        _ = app.buttons["mode.text"].waitForExistence(timeout: 5)
        settle(0.6)
    }

    private func addPhoto(_ index: Int) {
        tapIf(app.buttons["mode.image"])
        tapIf(app.buttons["image.library.open"])
        tapIf(any("image.library.photo.\(index)"))
        tapIf(app.buttons["image.composer.add"])
        _ = app.miraComposer.waitForExistence(timeout: 8)
        settle(0.6)
    }

    private func addSticker() {
        tapIf(app.buttons["mode.sticker"])
        tapIf(app.buttons["sticker.tab.food"])
        tapIf(app.buttons["sticker.preset.ramen"])
        settle(0.6)
        if app.buttons["sticker.tab.make"].exists { tapIf(app.buttons["mode.sticker"]) }
        _ = app.miraComposer.waitForExistence(timeout: 5)
    }

    /// The page every canvas shot shows: words, a photo and a sticker.
    private func fillPage() {
        addWords("Sunday at the lake")
        addPhoto(0)
        addSticker()
        letGo()
    }

    // MARK: 01-09 Home, collections, reading, star jar

    func testA_HomeAndLibrary() {
        launch()
        shot("01-home")
        app.swipeUp()
        shot("02-home-cards")
        app.swipeDown()
        settle(0.5)

        tapIf(app.buttons["collection.Daily Log"])
        let cover = app.buttons["note.Lunch by the river"]
        _ = cover.waitForExistence(timeout: 5)
        shot("03-daily-log")
        cover.tap()
        _ = app.buttons["reading.share"].waitForExistence(timeout: 5)
        shot("04-reading-from-home")
        tapIf(app.buttons["reading.share"])
        _ = app.buttons["export.format.png"].waitForExistence(timeout: 5)
        shot("05-export-sheet")
        tapIf(app.buttons["reading.share"])
        settle(0.6)
        tapIf(app.buttons["reading.back"])
        _ = cover.waitForExistence(timeout: 5)
        app.buttons.matching(NSPredicate(format: "label == 'Home'")).firstMatch.tap()
        _ = app.buttons["Start a memory"].waitForExistence(timeout: 5)

        app.swipeUp()
        if tapIf(app.buttons["collection.new"]) {
            shot("06-new-collection-menu")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            settle(0.6)
        }
        app.swipeDown()

        if tapIf(app.buttons["home.starJar"]) {
            shot("07-star-jar")
            if tapIf(any("jar.period.week"), timeout: 3) {
                shot("08-star-jar-week")
            }
            if tapIf(any("jar.period.month"), timeout: 3) {
                let previous = app.buttons["Previous month"]
                if previous.exists { previous.tap() }
                shot("09-star-jar-past-month")
            }
        }
    }

    // MARK: 10-14 Mira chat

    func testB_Chat() {
        launch()
        tapIf(app.homeAsk, timeout: 8)
        _ = app.chatField.waitForExistence(timeout: 5)
        shot("10-chat-keyboard")
        // An empty spot of the thread lets the keyboard go.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
        shot("11-chat-empty")
        app.chatField.tap()
        app.typeText("noodle shop\n")
        _ = app.buttons["chat.hit.Lunch by the river"].waitForExistence(timeout: 8)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
        shot("12-chat-messages")
        app.chatField.tap()
        app.typeText("and the river")
        shot("13-chat-composer-typing")
        if tapIf(app.buttons["chat.hit.Lunch by the river"]) {
            _ = app.buttons["reading.back"].waitForExistence(timeout: 5)
            shot("14-reading-from-chat")
        }
    }

    // MARK: 15-29 The editor: entry, idle, Background, Layout, Voice

    func testC_EditorTools() {
        launch(["-HINT", "editor-tools"])
        tapIf(app.buttons["Start a memory"], timeout: 8)
        settle(1)
        shot("15-tools-onboarding")
        let back = app.buttons["Back"]
        if back.exists { back.tap() }
        _ = app.buttons["mode.text"].waitForExistence(timeout: 5)
        shot("16-new-memory")

        fillPage()
        shot("17-canvas-idle")

        // Background: the four items, then each row.
        tapIf(app.buttons["mode.background"])
        _ = any("background.row.tools").waitForExistence(timeout: 5)
        shot("18-background-items")
        for (index, row) in ["sets", "color", "paper"].enumerated() {
            if app.buttons["background.row.back"].exists { app.buttons["background.row.back"].tap() }
            if tapIf(app.buttons["background.tool.\(row)"]) {
                _ = any("background.row.\(row)").waitForExistence(timeout: 5)
                shot("\(19 + index)-background-\(row)")
            }
        }
        if app.buttons["background.row.back"].exists { app.buttons["background.row.back"].tap() }
        let words = app.textFields["background.apply.input"]
        if words.waitForExistence(timeout: 3) {
            words.tap()
            words.typeText("soft watercolor sky")
            shot("22-background-paint-typing")
            app.keyboards.buttons["Return"].firstMatch.exists ? app.keyboards.buttons["Return"].tap() : ()
        }
        tapIf(app.buttons["background.back"], timeout: 3)
        settle(0.6)
        if !app.buttons["mode.layout"].exists { tapIf(app.buttons["mode.background"], timeout: 2) }

        // Layout.
        if tapIf(app.buttons["mode.layout"]) {
            _ = app.buttons["layout.template.tShape"].waitForExistence(timeout: 5)
            shot("23-layout")
            tapIf(app.buttons["mode.layout"], timeout: 2)
            settle(0.6)
        }

        // Voice: idle, recording, a take.
        if tapIf(app.buttons["mode.voice"]) {
            _ = app.buttons["recorder.record"].waitForExistence(timeout: 5)
            shot("24-voice-idle")
            tapIf(app.buttons["recorder.record"])
            settle(1.5)
            shot("25-voice-recording", settle: 0.2)
            tapIf(app.buttons["recorder.stop"])
            _ = app.buttons["recorder.keep"].waitForExistence(timeout: 8)
            shot("26-voice-take")
            tapIf(app.buttons["recorder.keep"])
            settle(0.8)
            shot("27-voice-on-page")
        }
    }

    // MARK: 30-39 Text tool

    func testD_TextTool() {
        launch()
        startMemory()
        addPhoto(0)
        tapIf(app.buttons["mode.text"])
        let field = any("canvas.textEditor")
        if field.waitForExistence(timeout: 5) { field.typeText("A long walk by the water") }
        shot("30-text-writing")
        for (index, row) in ["style.font", "style.colors", "style.size", "style.highlight", "style.ai"].enumerated() {
            if app.buttons["text.row.back"].exists { app.buttons["text.row.back"].tap(); settle(0.4) }
            if tapIf(app.buttons[row]) {
                shot("\(31 + index)-text-\(row.replacingOccurrences(of: "style.", with: ""))")
            }
        }
        if app.buttons["text.row.back"].exists { app.buttons["text.row.back"].tap() }
        tapIf(app.buttons["keyboard.done"])
        settle(0.6)
        shot("36-text-selected")
        if tapIf(app.miraComposer) {
            _ = app.miraInput.waitForExistence(timeout: 5)
            shot("37-text-refine")
        }
    }

    // MARK: 40-49 Image tool and photo edit, Layout waiting

    func testE_ImageTool() {
        launch(["-AI_EDIT_DELAY", "8000"])
        startMemory()
        addWords("A day by the sea")
        tapIf(app.buttons["mode.image"])
        _ = app.buttons["image.library.open"].waitForExistence(timeout: 5)
        shot("40-image-choose")
        tapIf(app.buttons["image.library.open"])
        _ = any("image.library.photo.0").waitForExistence(timeout: 5)
        shot("41-image-recents")
        tapIf(any("image.library.photo.0"))
        tapIf(any("image.library.photo.2"))
        shot("42-image-picked")
        tapIf(app.buttons["image.composer.add"])
        _ = app.miraComposer.waitForExistence(timeout: 8)
        settle(0.8)
        shot("43-image-on-page")

        letGo()
        photos.element(boundBy: 0).press(forDuration: 0.9)
        if tapIf(app.buttons["Edit photo"]) {
            _ = app.buttons["photo.filter.bw"].waitForExistence(timeout: 5)
            shot("44-photo-edit")
            if tapIf(app.buttons["photo.tile.ai"]) {
                let prompt = app.textFields["photo.prompt"]
                if prompt.waitForExistence(timeout: 5) {
                    prompt.tap()
                    prompt.typeText("make it autumn")
                    shot("45-photo-ask-mira")
                    tapIf(app.buttons["photo.composer.action"])
                    settle(1)
                    shot("46-photo-ask-working")
                }
            }
            tapIf(app.buttons["nav.trailing"])
            settle(0.8)
        }
        if tapIf(app.buttons["mode.layout"]) {
            shot("47-layout-waiting", settle: 0.6)
        }
        tapIf(app.buttons["image.source.generate"], timeout: 1)
    }

    // MARK: 50-59 Stickers

    func testF_Stickers() {
        launch()
        startMemory()
        tapIf(app.buttons["mode.sticker"])
        _ = app.buttons["sticker.tab.make"].waitForExistence(timeout: 5)
        shot("50-sticker-make")
        tapIf(app.buttons["sticker.tab.favorites"])
        shot("51-sticker-favorites")
        tapIf(app.buttons["sticker.tab.food"])
        shot("52-sticker-set")
        tapIf(app.buttons["sticker.tab.make"])
        let prompt = app.descendants(matching: .any).matching(NSPredicate(
            format: "elementType == %d OR elementType == %d",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        if prompt.waitForExistence(timeout: 3) {
            prompt.tap()
            prompt.typeText("a small leaf")
            shot("53-sticker-typing")
            tapIf(app.buttons["sticker.generate.run"])
            _ = any("sticker.result.0").waitForExistence(timeout: 10)
            shot("54-sticker-results")
            tapIf(any("sticker.result.0"))
            shot("55-sticker-draft")
        }
    }

    // MARK: 60-69 Mira in the canvas, Save, saved

    func testG_MiraAndSave() {
        launch()
        startMemory()
        fillPage()
        tapIf(app.miraComposer)
        _ = app.miraInput.waitForExistence(timeout: 5)
        shot("60-mira-canvas")
        if tapIf(app.buttons["mira.action.Make text warmer"], timeout: 3) {
            _ = app.staticTexts["mira.receipt"].waitForExistence(timeout: 8)
            shot("62-mira-receipt")
        }
        let canvas = app.buttons["Canvas"]
        if canvas.exists { canvas.tap() }
        settle(0.8)
        shot("63-canvas-after-mira")
        tapIf(app.buttons["nav.trailing"])
        settle(2.5)
        shot("64-saved")
        settle(2.5)
        shot("65-saved-later")
    }

    // MARK: 70-79 Settings, sign-in, consent, delete

    // swiftlint:disable:next cyclomatic_complexity
    func testH_Settings() {
        launch(["-SHARED-SEED", "-AI-CONSENT-ASK"])
        openSettings()
        shot("70-settings")
        app.swipeUp()
        shot("71-settings-scrolled")
        app.swipeUp()
        shot("72-settings-end")
        app.swipeDown()
        app.swipeDown()
        settle(0.4)
        if tapIf(app.buttons["settings.appearance"]) {
            shot("73-settings-appearance")
            backFromSettingsPage()
        }
        if tapIf(app.buttons["settings.language"]) {
            shot("74-settings-language")
            backFromSettingsPage()
        }
        let allow = app.buttons["settings.aiAllow"]
        if allow.waitForExistence(timeout: 3) || { app.swipeUp(); return allow.waitForExistence(timeout: 2) }() {
            if !allow.isHittable { app.swipeUp() }
            allow.tap()
            if app.staticTexts["aiConsent.title"].waitForExistence(timeout: 5) {
                shot("75-ai-consent")
                tapIf(app.buttons["aiConsent.details"])
                shot("76-ai-consent-details")
                tapIf(app.buttons["aiConsent.notNow"])
                settle(0.6)
            }
        }
        let delete = app.buttons["settings.deleteAccount"]
        for _ in 0..<3 where !delete.isHittable { app.swipeUp() }
        if tapIf(delete) {
            _ = app.staticTexts["What is deleted"].waitForExistence(timeout: 5)
            shot("77-delete-account")
            if tapIf(app.buttons["deleteAccount.delete"]) {
                _ = app.alerts.firstMatch.waitForExistence(timeout: 5)
                shot("78-delete-account-confirm")
                let cancel = app.alerts.buttons["Cancel"]
                if cancel.exists { cancel.tap() }
            }
            tapIf(app.buttons["deleteAccount.cancel"], timeout: 3)
            settle(0.6)
        }
        for _ in 0..<3 { app.swipeDown() }
        if any("settings.accountCard").waitForExistence(timeout: 3) {
            app.swipeUp()
            shot("79-account")
        }
    }

    func testI_SignInAndPlans() {
        launch(["-SIGN-IN-ASK"])
        openSettings()
        if tapIf(app.buttons["settings.signIn"]) {
            _ = app.staticTexts["signIn.title"].waitForExistence(timeout: 5)
            shot("80-sign-in")
            tapIf(app.buttons["signIn.notNow"])
            settle(0.6)
        }
        let plans = app.buttons["settings.seePlans"]
        for _ in 0..<2 where !plans.exists { app.swipeUp() }
        if tapIf(plans, timeout: 3) {
            _ = app.staticTexts["paywall.title"].waitForExistence(timeout: 5)
            shot("81-paywall")
            tapIf(app.buttons["paywall.close"])
        }
    }

    // MARK: 85-89 Shared collections

    func testJ_SharedCollections() {
        launch(["-SHARED-SEED"])
        let lisbon = any("shared.collection.Lisbon")
        for _ in 0..<6 where !(lisbon.waitForExistence(timeout: 2) && lisbon.isHittable) { app.swipeUp() }
        if lisbon.isHittable {
            shot("85-home-shared-card")
            lisbon.tap()
            _ = any("shared.collection.screen").waitForExistence(timeout: 5)
            shot("86-shared-collection")
            if tapIf(app.buttons["shared.menu"], timeout: 3) {
                shot("87-shared-menu")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
                settle(0.5)
            }
            if tapIf(app.buttons["shared.members"], timeout: 3) {
                shot("88-shared-members")
            }
        } else {
            record("no Lisbon")
        }
    }

    // MARK: 90-99 Toasts, errors, empty states

    func testK_StatesAndErrors() {
        launch()
        tapIf(app.homeAsk, timeout: 8)
        _ = app.chatField.waitForExistence(timeout: 5)
        app.chatField.typeText("please fail")
        tapIf(app.buttons["chat.send"])
        _ = app.buttons["chat.retry"].waitForExistence(timeout: 8)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        shot("90-chat-error")
        tapIf(app.buttons["chat.home"])
        _ = app.buttons["Start a memory"].waitForExistence(timeout: 5)

        startMemory()
        addWords("A note to delete")
        let block = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'A note to delete'"))
            .firstMatch
        if block.exists {
            block.press(forDuration: 1.0)
            settle(0.6)
            shot("91-block-menu")
            let delete = app.buttons["Delete"]
            if delete.exists {
                delete.tap()
                shot("92-undo-toast", settle: 0.4)
            }
        }
        tapIf(app.buttons["nav.leading"])
        settle(1)
        // A page in the bin: the Home entry and the bin screen.
        tapIf(app.buttons["collection.Daily Log"], timeout: 5)
        let cover = app.buttons["note.Lunch by the river"]
        if cover.waitForExistence(timeout: 5) {
            cover.press(forDuration: 0.9)
            tapIf(app.buttons["Delete"])
            tapIf(app.buttons["Home"])
            if tapIf(app.buttons["home.trash"], timeout: 5) {
                _ = app.buttons["trash.restore.Lunch by the river"].waitForExistence(timeout: 5)
                shot("93-recently-deleted")
            }
        }
    }
}
