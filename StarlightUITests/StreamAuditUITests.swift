import XCTest

@MainActor
final class StreamAuditUITests: PoseUITestCase {
    private struct Shot {
        let name: String
        let angle: CGFloat?
        let portrait: Bool
        let controls: [String]
    }

    private let aspects = ["16:9", "4:3"]

    private var shotDirectory: String? { ProcessInfo.processInfo.environment["POSE_SHOT_DIR"] }

    private var deviceName: String {
        if XCUIDevice.shared.hinge != nil { return "duo" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    }

    func testAuditDuoPoses() throws {
        try XCTSkipUnless(shotDirectory != nil, "set POSE_SHOT_DIR to render the audit shots")
        try XCTSkipIf(XCUIDevice.shared.hinge == nil, "needs the iPhone Duo simulator")
        try run([
            Shot(name: "outer-portrait", angle: 0, portrait: true, controls: ["auto", "off"]),
            Shot(name: "outer-landscape", angle: 0, portrait: false, controls: ["auto", "off"]),
            Shot(name: "flat-landscape", angle: .pi, portrait: false, controls: ["auto", "off"]),
            Shot(name: "tent", angle: 0.5, portrait: false, controls: ["auto"]),
            Shot(name: "upright", angle: .pi, portrait: true, controls: ["auto"]),
            Shot(name: "laptop", angle: 1.8, portrait: true, controls: ["auto"]),
            Shot(name: "book", angle: 1.8, portrait: false, controls: ["auto"])
        ])
    }

    func testAuditSingleScreenDevices() throws {
        try XCTSkipUnless(shotDirectory != nil, "set POSE_SHOT_DIR to render the audit shots")
        try XCTSkipIf(XCUIDevice.shared.hinge != nil, "single screen devices only")
        try run([
            Shot(name: "portrait", angle: nil, portrait: true, controls: ["auto", "off"]),
            Shot(name: "landscape", angle: nil, portrait: false, controls: ["auto", "off"])
        ])
    }

    private func run(_ shots: [Shot]) throws {
        for shot in shots {
            for controls in shot.controls {
                for aspect in aspects {
                    try capture(shot, controls: controls, aspect: aspect)
                }
            }
        }
    }

    private func capture(_ shot: Shot, controls: String, aspect: String) throws {
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-ui-screenshot", launchScreen, "-demo-aspect", aspect, "-demo-controls", controls]
        app.launch()
        if let angle = shot.angle, let hinge = XCUIDevice.shared.hinge {
            hinge.angle = .pi
            settle(2)
            hinge.angle = angle
            settle(3)
        }
        let ready = app.descendants(matching: .any)["demo-video"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 10))
        for orientation in [UIDeviceOrientation.portrait, .landscapeRight, .landscapeLeft] {
            if (window.height > window.width) == shot.portrait { break }
            XCUIDevice.shared.orientation = orientation
            settle(2)
        }
        settle(1)
        snapshot("audit-\(deviceName)-\(shot.name)-pad-\(controls)-\(aspect.replacingOccurrences(of: ":", with: "x"))")
    }
}
