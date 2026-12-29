import XCTest

@MainActor
final class StreamAuditUITests: PoseUITestCase {
    private struct Shape {
        let name: String
        let argument: String
    }

    private struct Launch {
        let shape: Shape
        let pad: String
        let rail: String
        let scaling: String
        var picture = "whole"

        var name: String { "\(shape.name)-pad-\(pad)-rail-\(rail)-\(scaling)" + (picture == "whole" ? "" : "-\(picture)") }

        var arguments: [String] {
            ["-ui-screenshot", "stream", "-demo-aspect", shape.argument, "-demo-controls", pad, "-demo-rail", rail, "-demo-scaling", scaling, "-demo-shape", picture]
                + (rail == "autoHide" ? ["-demo-rail-revealed"] : [])
        }
    }

    private struct Step {
        let name: String
        let pose: AuditPose
        let screen: AuditScreen
        let angle: CGFloat?
        let orientation: UIDeviceOrientation
        let windowPortrait: Bool
        let statePose: String
        let stateScreen: String
        var optional = false
    }

    private let sixteenByNine = Shape(name: "16x9", argument: "16:9")
    private let fourByThree = Shape(name: "4x3", argument: "4:3")
    private let outerNative = Shape(name: "outer-native", argument: "2034:1398")
    private let innerNative = Shape(name: "inner-native", argument: "2853:2007")

    private var isFull: Bool { ProcessInfo.processInfo.environment["AUDIT_FULL"] == "1" }
    private var onDuo: Bool { XCUIDevice.shared.hinge != nil }

    private var deviceName: String {
        if onDuo { return "duo" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    }

    private var failures: [String] = []
    private var notes: Set<String> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
    }

    private func writeReport() {
        guard let dir = ProcessInfo.processInfo.environment["POSE_SHOT_DIR"], !failures.isEmpty || !notes.isEmpty else { return }
        let text = (["violations:"] + failures.sorted() + ["", "notes:"] + notes.sorted()).joined(separator: "\n") + "\n"
        let test = name.split(separator: " ").last.map { String($0.dropLast()) } ?? "audit"
        let file = URL(fileURLWithPath: dir).appendingPathComponent("audit-report-\(deviceName)-\(test).txt")
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    private var duoSteps: [Step] {
        [
            Step(name: "outer-landscape-left", pose: .outerLandscape, screen: .outer(bigCornersOnTop: true), angle: 0, orientation: .landscapeLeft, windowPortrait: false, statePose: "overlay", stateScreen: "outer"),
            Step(name: "outer-landscape-right", pose: .outerLandscape, screen: .outer(bigCornersOnTop: false), angle: 0, orientation: .landscapeRight, windowPortrait: false, statePose: "overlay", stateScreen: "outer"),
            Step(name: "tent-left", pose: .tent, screen: .outer(bigCornersOnTop: true), angle: 0.5, orientation: .landscapeLeft, windowPortrait: false, statePose: "tent", stateScreen: "outer"),
            Step(name: "tent-right", pose: .tent, screen: .outer(bigCornersOnTop: false), angle: 0.5, orientation: .landscapeRight, windowPortrait: false, statePose: "tent", stateScreen: "outer"),
            Step(name: "flat-landscape", pose: .flatLandscape, screen: .inner, angle: .pi, orientation: .portrait, windowPortrait: false, statePose: "overlay", stateScreen: "inner"),
            Step(name: "upright", pose: .upright, screen: .inner, angle: .pi, orientation: .landscapeRight, windowPortrait: true, statePose: "upright", stateScreen: "inner"),
            Step(name: "laptop", pose: .laptop, screen: .inner, angle: 1.8, orientation: .landscapeRight, windowPortrait: true, statePose: "laptop", stateScreen: "inner"),
            Step(name: "book", pose: .book, screen: .inner, angle: 1.8, orientation: .portrait, windowPortrait: false, statePose: "book", stateScreen: "inner")
        ]
    }

    private var singleSteps: [Step] {
        [
            Step(name: "landscape-left", pose: .landscape, screen: .single, angle: nil, orientation: .landscapeLeft, windowPortrait: false, statePose: "overlay", stateScreen: "single"),
            Step(name: "landscape-right", pose: .landscape, screen: .single, angle: nil, orientation: .landscapeRight, windowPortrait: false, statePose: "overlay", stateScreen: "single"),
            Step(name: "portrait", pose: .portrait, screen: .single, angle: nil, orientation: .portrait, windowPortrait: true, statePose: "overlay", stateScreen: "single", optional: UIDevice.current.userInterfaceIdiom != .pad)
        ]
    }

    private var steps: [Step] {
        let all = onDuo ? duoSteps : singleSteps
        guard let only = ProcessInfo.processInfo.environment["AUDIT_ONLY"], !only.isEmpty else { return all }
        let wanted = Set(only.split(separator: ",").map(String.init))
        return all.filter { wanted.contains($0.name) }
    }

    private func fastLaunches() -> [Launch] {
        [
            Launch(shape: sixteenByNine, pad: "auto", rail: "always", scaling: "fit"),
            Launch(shape: fourByThree, pad: "off", rail: "autoHide", scaling: "fill"),
            Launch(shape: outerNative, pad: "auto", rail: "off", scaling: "fit"),
            Launch(shape: sixteenByNine, pad: "auto", rail: "always", scaling: "fill", picture: "fit")
        ]
    }

    private func fullLaunches() -> [Launch] {
        var launches: [Launch] = []
        for shape in [sixteenByNine, fourByThree, outerNative, innerNative] {
            for pad in ["auto", "off"] {
                for rail in ["autoHide", "always", "off"] {
                    launches.append(Launch(shape: shape, pad: pad, rail: rail, scaling: "fit"))
                }
            }
        }
        for shape in [sixteenByNine, fourByThree] {
            launches.append(Launch(shape: shape, pad: "auto", rail: "always", scaling: "fill"))
        }
        for rail in ["autoHide", "always", "off"] {
            launches.append(Launch(shape: sixteenByNine, pad: "auto", rail: rail, scaling: "fill", picture: "fit"))
        }
        return launches
    }

    func testAuditEveryPoseFromAFreshStart() throws {
        defer { writeReport() }
        let launches = isFull ? fullLaunches() : fastLaunches()
        var turns: [String: Int] = [:]
        for step in steps {
            if app.state != .notRunning { app.terminate() }
            setPose(step)
            var firstAsk: CGSize?
            for launch in launches {
                try start(launch)
                guard let seen = try waitForPose(step, launch: launch, timeout: 10) else { continue }
                if let t = seen.panelTurns { turns[step.name] = t }
                check(seen, step: step, launch: launch, matching: false)
                if firstAsk == nil, launch.rail == "always", launch.picture == "whole" { firstAsk = seen.frames.sentPixels }
            }
            if var ask = firstAsk, ask.width > 0 {
                for attempt in 0..<3 {
                    let w = Int(ask.width.rounded())
                    let h = Int(ask.height.rounded())
                    let own = Launch(shape: Shape(name: "asked-\(w)x\(h)", argument: "\(w):\(h)"), pad: "auto", rail: "always", scaling: "fit")
                    try start(own)
                    guard let seen = try waitForPose(step, launch: own, timeout: 10) else { break }
                    if let now = seen.frames.sentPixels, abs(now.width - ask.width) > 1 || abs(now.height - ask.height) > 1, attempt < 2 {
                        notes.insert("\(deviceName) \(step.name): the size asked for depends on the stream's shape (the rail needs room), asked again")
                        ask = now
                        continue
                    }
                    check(seen, step: step, launch: own, matching: true)
                    break
                }
            }
        }
        checkBothTurns(turns)
    }

    func testAuditMidStreamPoseChanges() throws {
        defer { writeReport() }
        let launch = Launch(shape: outerNative, pad: "auto", rail: "always", scaling: "fit")
        try start(launch)
        var turns: [String: Int] = [:]
        for step in steps {
            guard let seen = try reach(step, launch: launch) else { continue }
            if let t = seen.panelTurns { turns[step.name] = t }
            check(seen, step: step, launch: launch, matching: false)
        }
        checkBothTurns(turns)
    }

    private func checkBothTurns(_ turns: [String: Int]) {
        for pose in ["outer-landscape", "tent"] {
            guard let l = turns["\(pose)-left"], let r = turns["\(pose)-right"] else { continue }
            if l == r {
                record("[\(deviceName) \(pose)] the panel was turned the same way for both landscape steps (turns \(l)), so the 180 degree turn was not exercised")
            }
        }
    }

    private func setPose(_ step: Step) {
        if let angle = step.angle, let hinge = XCUIDevice.shared.hinge, abs(hinge.angle - angle) > 0.05 {
            hinge.angle = angle
            settle(2)
        }
        if XCUIDevice.shared.orientation != step.orientation {
            XCUIDevice.shared.orientation = step.orientation
            settle(1.5)
        }
    }

    private func waitForPose(_ step: Step, launch: Launch, timeout: TimeInterval) throws -> Seen? {
        let label = "[\(deviceName) \(step.name) \(launch.name)]"
        var seen: Seen?
        var waited: TimeInterval = 0
        var rotations = 0
        while waited <= timeout {
            seen = try observeWithPanel(step)
            if waited >= 3, rotations < 3, let current = seen,
               (current.frames.window.height > current.frames.window.width) != step.windowPortrait {
                let order: [UIDeviceOrientation] = [.portrait, .landscapeRight, .landscapeLeft]
                XCUIDevice.shared.orientation = order[rotations]
                rotations += 1
                settle(2)
                if (window.height > window.width) == step.windowPortrait {
                    XCUIDevice.shared.orientation = step.orientation
                    settle(2)
                }
                continue
            }
            if let current = seen, matches(current, step) {
                settle(0.5)
                if let again = try observeWithPanel(step), matches(again, step) {
                    snapshot("audit-\(deviceName)-\(step.name)-\(launch.name)")
                    return again
                }
            }
            settle(1)
            waited += 1.5
        }
        if step.optional {
            notes.insert("\(deviceName) \(step.name): not reachable (an iPhone locks streams to landscape)")
            return nil
        }
        let got = seen.map {
            "pose=\($0.state["pose"] ?? "?") screen=\($0.state["screen"] ?? "?") app bigTop=\($0.state["bigTop"] ?? "?") panel turns=\($0.panelTurns.map(String.init) ?? "?") window=\(LayoutAuditRules.fmt($0.frames.window))"
        } ?? "no state"
        record("\(label) did not settle into the pose within \(Int(timeout))s (wanted \(step.statePose) on \(step.stateScreen), got \(got))")
        if let seen, seen.frames.picture.width > 0 { return seen }
        return nil
    }

    private struct Seen {
        var frames: AuditFrames
        var state: [String: String]
        var panelTurns: Int?
        var areaFrame: CGRect { frames.area }

        var bigCornersOnTopByThePanel: Bool? {
            switch panelTurns {
            case 3: return true
            case 1: return false
            default: return nil
            }
        }
    }

    private func start(_ launch: Launch) throws {
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = launch.arguments
        app.launch()
        XCTAssertTrue(videoCard.waitForExistence(timeout: 15), "[\(launch.name)] the demo stream did not start")
        settle(1)
    }

    private var videoCard: XCUIElement { app.descendants(matching: .any)["demo-video"].firstMatch }

    private func matches(_ seen: Seen, _ step: Step) -> Bool {
        let portrait = seen.frames.window.height > seen.frames.window.width
        guard portrait == step.windowPortrait,
              seen.state["pose"] == step.statePose,
              seen.state["screen"] == step.stateScreen else { return false }
        if case .outer = step.screen {
            guard let top = seen.bigCornersOnTopByThePanel else { return false }
            return seen.state["bigTop"] == (top ? "1" : "0")
        }
        return true
    }

    private func observeWithPanel(_ step: Step) throws -> Seen? {
        guard var seen = try observe() else { return nil }
        if case .outer = step.screen { seen.panelTurns = panelQuarterTurns() }
        return seen
    }

    private func reach(_ step: Step, launch: Launch) throws -> Seen? {
        let label = "[\(deviceName) \(step.name) \(launch.name)]"
        if let angle = step.angle, let hinge = XCUIDevice.shared.hinge, abs(hinge.angle - angle) > 0.05 {
            hinge.angle = angle
            settle(3)
        }
        XCUIDevice.shared.orientation = step.orientation
        var seen: Seen?
        var waited: TimeInterval = 0
        var forced = false
        while waited <= 12 {
            settle(1)
            waited += 1
            seen = try observeWithPanel(step)
            if let current = seen, matches(current, step) {
                settle(0.5)
                if let again = try observeWithPanel(step), matches(again, step) {
                    seen = again
                    if waited > 4 { notes.insert("\(deviceName) \(step.name): took \(Int(waited))s to settle into the pose") }
                    snapshot("audit-\(deviceName)-\(step.name)-\(launch.name)")
                    return again
                }
            }
            if waited == 6, !forced {
                forced = true
                XCUIDevice.shared.orientation = step.orientation == .portrait ? .landscapeLeft : .portrait
                settle(2)
                XCUIDevice.shared.orientation = step.orientation
            }
        }
        if step.optional {
            notes.insert("\(deviceName) \(step.name): not reachable (an iPhone locks streams to landscape)")
            return nil
        }
        let got = seen.map {
            "pose=\($0.state["pose"] ?? "?") screen=\($0.state["screen"] ?? "?") app bigTop=\($0.state["bigTop"] ?? "?") panel turns=\($0.panelTurns.map(String.init) ?? "?") window=\(LayoutAuditRules.fmt($0.frames.window))"
        } ?? "no state"
        record("\(label) did not settle into the pose within \(Int(waited))s (wanted \(step.statePose) on \(step.stateScreen), got \(got))")
        if let seen, seen.frames.picture.width > 0 { return seen }
        return nil
    }

    private func observe() throws -> Seen? {
        let snap = try app.snapshot()
        var buttons: [String: CGRect] = [:]
        var area: CGRect?
        var picture: CGRect?
        var stateText: String?
        var window: CGRect?
        func walk(_ element: XCUIElementSnapshot) {
            if element.elementType == .window, window == nil { window = element.frame }
            switch element.identifier {
            case "demo-video": picture = element.frame
            case "audit-area": area = element.frame
            case "audit-state": stateText = element.value as? String
            default: break
            }
            if element.elementType == .button, !element.label.isEmpty, buttons[element.label] == nil {
                buttons[element.label] = element.frame
            }
            element.children.forEach(walk)
        }
        walk(snap)
        guard let window, let picture, let area, let stateText else { return nil }
        var state: [String: String] = [:]
        for token in stateText.split(separator: " ") {
            let pair = token.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { state[String(pair[0])] = String(pair[1]) }
        }
        var frames = AuditFrames(window: window, picture: picture, area: area)
        frames.scale = UIScreen.main.scale
        if state["rail"] == "1" {
            for label in LayoutAuditRules.railLabels { if let f = buttons[label] { frames.rail[label] = f } }
        }
        for label in LayoutAuditRules.padLabels { if let f = buttons[label] { frames.pad[label] = f } }
        frames.nativePixels = pixels(state["native"])
        frames.safePixels = pixels(state["safe"])
        frames.sentPixels = pixels(state["sent"])
        frames.clearsCorners = state["shape"] != "whole"
        frames.railFloats = state["railFloats"] == "1"
        if let fold = state["fold"], fold != "none" {
            let n = fold.split(separator: ",").compactMap { Double($0) }
            if n.count == 5 {
                let rect = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
                state["foldEdge"] = String(Double(rect.minY))
                if n[4] == 1 { frames.fold = rect }
            }
        }
        return Seen(frames: frames, state: state)
    }

    private func pixels(_ text: String?) -> CGSize? {
        guard let text else { return nil }
        let n = text.split(separator: "x").compactMap { Double($0) }
        return n.count == 2 ? CGSize(width: n[0], height: n[1]) : nil
    }

    private func check(_ seen: Seen, step: Step, launch: Launch, matching: Bool) {
        let label = "[\(deviceName) \(step.name) \(launch.name)]"
        var screen = step.screen
        if case .outer = step.screen, let top = seen.bigCornersOnTopByThePanel {
            screen = .outer(bigCornersOnTop: top)
            notes.insert("\(deviceName) \(step.name): panel turns \(seen.panelTurns ?? -1), big corners \(top ? "top" : "bottom")")
        }
        let result = LayoutAuditRules.check(pose: step.pose, screen: screen, frames: seen.frames, streamMatchesArea: matching)
        for v in result.violations { record("\(label) \(v)") }
        if launch.rail == "off", seen.state["rail"] == "1" {
            record("\(label) rail is off but the stream draws it (\(seen.frames.rail.keys.sorted().joined(separator: ", ")))")
        }
        if launch.rail == "always", seen.frames.rail.isEmpty {
            record("\(label) rail is always on but no rail button is on screen")
        }
        if launch.pad == "off", !seen.frames.pad.isEmpty {
            if step.pose.hasOverlayPad || step.pose == .tent {
                record("\(label) pad is off but \(seen.frames.pad.keys.sorted().joined(separator: ", ")) are on screen")
            } else {
                notes.insert("\(deviceName) \(step.name): the pad stays on screen with the pad setting off (upright, laptop and book always draw the deck, StreamControlsPolicy)")
            }
        }
        if LayoutAuditRules.areaIsTopHalf(pose: step.pose) {
            let edge = seen.frames.fold?.minY ?? seen.frames.window.midY
            for v in LayoutAuditRules.deckAreaExtents(pose: step.pose, frames: seen.frames, foldTopEdge: edge) { record("\(label) \(v)") }
        }
        for n in result.notes { notes.insert("\(deviceName) \(step.name): \(n)") }
    }

    private func record(_ message: String) {
        failures.append(message)
        XCTFail(message)
    }

    func testRestartOfferFollowsTheVisibleBandOnTheInnerScreen() throws {
        try XCTSkipUnless(onDuo, "the restart item is offered on the Duo's inner screen")
        defer { writeReport() }
        let own = Shape(name: "own", argument: "1904:1376")
        let shapes = isFull ? [sixteenByNine, outerNative, innerNative, own] : [sixteenByNine, own]
        for step in duoSteps where step.pose == .upright || step.pose == .laptop {
            if app.state != .notRunning { app.terminate() }
            setPose(step)
            for shape in shapes {
                let launch = Launch(shape: shape, pad: "auto", rail: "always", scaling: "fit")
                try start(launch)
                guard let seen = try waitForPose(step, launch: launch, timeout: 10) else { continue }
                let label = "[duo \(step.name) \(launch.name)]"
                guard let expected = LayoutAuditRules.expectsRestartOffer(frames: seen.frames) else {
                    notes.insert("\(label) the band is close to the 6% line, restart offer not asserted")
                    continue
                }
                let disconnect = app.buttons["Disconnect"]
                guard disconnect.waitForExistence(timeout: 3) else {
                    record("\(label) no Disconnect button to open the menu from")
                    continue
                }
                disconnect.press(forDuration: 1.2)
                let item = app.buttons["Restart at This Size"]
                let shown = item.waitForExistence(timeout: expected ? 3 : 1.5)
                if shown != expected {
                    let band = 1 - (seen.frames.picture.width * seen.frames.picture.height) / (seen.frames.area.width * seen.frames.area.height)
                    record("\(label) rule 5: band is \(Int(band * 100))% of the area (picture \(LayoutAuditRules.fmt(seen.frames.picture)) in \(LayoutAuditRules.fmt(seen.frames.area))) so Restart at This Size should be \(expected ? "offered" : "absent") but is \(shown ? "offered" : "absent")")
                }
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
                settle(1)
                if !videoCard.exists { record("\(label) the menu dismiss tap left the stream"); break }
            }
        }
    }

    // the rules themselves, run on frames taken from the layouts that shipped with bugs

    private let duoInner = CGRect(x: 0, y: 0, width: 669, height: 951)
    private let duoOuterLandscape = CGRect(x: 0, y: 0, width: 678, height: 466)

    func testRulesAcceptTheCurrentUprightLayout() {
        let area = CGRect(x: 0, y: 55, width: 669, height: 475.5 - 55)
        let frames = AuditFrames(window: duoInner, picture: area, area: area, sentPixels: CGSize(width: 2000, height: 1256))
        let result = LayoutAuditRules.check(pose: .upright, screen: .inner, frames: frames, streamMatchesArea: true)
        XCTAssertEqual(result.violations, [])
        XCTAssertEqual(LayoutAuditRules.deckAreaExtents(pose: .upright, frames: frames, foldTopEdge: 475.5), [])
    }

    func testRulesNameTheUprightPictureThatRanIntoTheCornersAndStoppedShortOfTheMiddle() {
        let area = CGRect(x: 0, y: 0, width: 669, height: 475.5)
        let picture = CGRect(x: 0, y: 0, width: 669, height: 669 * 9 / 16)
        let frames = AuditFrames(window: duoInner, picture: picture, area: area, sentPixels: CGSize(width: 2848, height: 2000))
        let result = LayoutAuditRules.check(pose: .upright, screen: .inner, frames: frames, streamMatchesArea: false)
        XCTAssertTrue(result.violations.contains { $0.contains("rule 1") && $0.contains("top left corner") }, "\(result.violations)")
        XCTAssertTrue(result.violations.contains { $0.contains("rule 1") && $0.contains("top right corner") }, "\(result.violations)")
        XCTAssertTrue(result.violations.contains { $0.contains("rule 4") && $0.contains("asks for 2848x2000") }, "\(result.violations)")
        XCTAssertFalse(LayoutAuditRules.deckAreaExtents(pose: .upright, frames: frames, foldTopEdge: 475.5).isEmpty)
    }

    func testRulesNameTheOuterBarOnTheWrongSideAfterTurningTheOtherWay() {
        let bottomBar = CGRect(x: 0, y: 0, width: 678, height: 466 - 72)
        let frames = AuditFrames(window: duoOuterLandscape, picture: bottomBar, area: bottomBar)
        let result = LayoutAuditRules.check(pose: .outerLandscape, screen: .outer(bigCornersOnTop: true), frames: frames, streamMatchesArea: false)
        XCTAssertTrue(result.violations.contains { $0.contains("rule 1") && $0.contains("camera bar") }, "\(result.violations)")
        XCTAssertTrue(result.violations.contains { $0.contains("top left corner") }, "\(result.violations)")
    }

    func testRulesAcceptTheOuterBarOnTheSideTheBigCornersAreOn() {
        let top = CGRect(x: 0, y: 72, width: 678, height: 466 - 72)
        let frames = AuditFrames(window: duoOuterLandscape, picture: top, area: top, sentPixels: CGSize(width: 2032, height: 1176))
        let result = LayoutAuditRules.check(pose: .outerLandscape, screen: .outer(bigCornersOnTop: true), frames: frames, streamMatchesArea: true)
        XCTAssertEqual(result.violations, [])
    }

    func testRulesNameAPictureThatDoesNotFillAnAreaItsOwnShape() {
        let area = CGRect(x: 0, y: 72, width: 678, height: 394)
        let picture = CGRect(x: 40, y: 72, width: 598, height: 394)
        let frames = AuditFrames(window: duoOuterLandscape, picture: picture, area: area)
        XCTAssertTrue(LayoutAuditRules.check(pose: .outerLandscape, screen: .outer(bigCornersOnTop: true), frames: frames, streamMatchesArea: true).violations.contains { $0.contains("rule 3") })
        XCTAssertFalse(LayoutAuditRules.check(pose: .outerLandscape, screen: .outer(bigCornersOnTop: true), frames: frames, streamMatchesArea: false).violations.contains { $0.contains("rule 3") })
    }

    func testRulesNameARailOrPadOverThePicture() {
        let inset = LayoutAuditRules.cornerClearance(55)
        let area = CGRect(x: inset, y: inset, width: 669 - 2 * inset, height: 475.5 - inset)
        var frames = AuditFrames(window: duoInner, picture: area, area: area)
        frames.rail["Disconnect"] = CGRect(x: 300, y: 300, width: 48, height: 48)
        frames.pad["A"] = CGRect(x: 100, y: 100, width: 60, height: 60)
        let result = LayoutAuditRules.check(pose: .upright, screen: .inner, frames: frames, streamMatchesArea: true)
        XCTAssertTrue(result.violations.contains { $0.contains("rail button Disconnect") }, "\(result.violations)")
        XCTAssertTrue(result.violations.contains { $0.contains("pad button A") }, "\(result.violations)")
        var whole = frames
        whole.clearsCorners = false
        whole.pad = [:]
        XCTAssertEqual(LayoutAuditRules.check(pose: .upright, screen: .inner, frames: whole, streamMatchesArea: true).violations.filter { $0.contains("rule 2") }, [])
        var flat = frames
        flat.rail = [:]
        XCTAssertEqual(LayoutAuditRules.check(pose: .flatLandscape, screen: .inner, frames: flat, streamMatchesArea: true).violations.filter { $0.contains("rule 2") }, [])
    }

    func testRulesNameAPictureOverTheFoldGap() {
        let inset = LayoutAuditRules.cornerClearance(55)
        let picture = CGRect(x: inset, y: inset, width: 669 - 2 * inset, height: 500)
        var frames = AuditFrames(window: duoInner, picture: picture, area: picture)
        frames.fold = CGRect(x: 0, y: 465, width: 669, height: 20)
        let result = LayoutAuditRules.check(pose: .laptop, screen: .inner, frames: frames, streamMatchesArea: true)
        XCTAssertTrue(result.violations.contains { $0.contains("fold gap") }, "\(result.violations)")
    }

    func testRestartExpectationFollowsTheBand() {
        let area = CGRect(x: 0, y: 0, width: 600, height: 400)
        XCTAssertEqual(LayoutAuditRules.expectsRestartOffer(frames: AuditFrames(window: area, picture: CGRect(x: 0, y: 0, width: 600, height: 337), area: area)), true)
        XCTAssertEqual(LayoutAuditRules.expectsRestartOffer(frames: AuditFrames(window: area, picture: area, area: area)), false)
        XCTAssertNil(LayoutAuditRules.expectsRestartOffer(frames: AuditFrames(window: area, picture: CGRect(x: 0, y: 0, width: 600, height: 376), area: area)))
    }
}
