import XCTest

enum PoseUITestMetrics {
    static let railWidth: CGFloat = 68
}

@MainActor
class PoseUITestCase: XCTestCase {
    var app: XCUIApplication!
    var launchScreen: String { "stream" }

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-ui-screenshot", launchScreen]
    }

    func settle(_ seconds: TimeInterval = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    func enter(angle: CGFloat, portrait: Bool, ready: XCUIElement) throws {
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "needs the iPhone Duo simulator")
        app.launch()
        hinge.angle = .pi
        settle(2)
        hinge.angle = angle
        settle(3)
        XCTAssertTrue(ready.waitForExistence(timeout: 10))
        for orientation in [UIDeviceOrientation.portrait, .landscapeRight, .landscapeLeft] {
            if (window.height > window.width) == portrait { break }
            XCUIDevice.shared.orientation = orientation
            settle(2)
        }
        XCTAssertEqual(window.height > window.width, portrait, "could not rotate the simulator")
    }

    var window: CGRect { app.windows.firstMatch.frame }

    func snapshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["POSE_SHOT_DIR"] else { return }
        let raw = app.windows.firstMatch.screenshot().image
        let image = uprightImage(raw) ?? raw
        try? image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("verify-pose-\(name).png"))
    }

    private func uprightImage(_ raw: UIImage) -> UIImage? {
        guard let cg = raw.cgImage, let turns = quarterTurnsToUpright(raw), let turned = rotate(cg, clockwiseQuarterTurns: turns) else { return nil }
        return UIImage(cgImage: turned)
    }

    func quarterTurnsToUpright(_ raw: UIImage) -> Int? {
        guard let cg = raw.cgImage else { return nil }
        let frame = window
        let target = frame.width / frame.height
        for turns in 0..<4 {
            guard let turned = rotate(cg, clockwiseQuarterTurns: turns) else { continue }
            let aspect = CGFloat(turned.width) / CGFloat(turned.height)
            guard abs(aspect - target) < 0.05 else { continue }
            let scale = CGFloat(turned.width) / frame.width
            guard let corner = pixel(turned, at: CGPoint(x: 2 * scale, y: 2 * scale)) else { continue }
            if corner.r > 200, corner.b > 200, corner.g < 80 {
                return turns
            }
        }
        return nil
    }

    func panelQuarterTurns() -> Int? {
        quarterTurnsToUpright(app.windows.firstMatch.screenshot().image)
    }

    private func rotate(_ image: CGImage, clockwiseQuarterTurns turns: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        let swapped = turns % 2 == 1
        let outWidth = swapped ? height : width
        let outHeight = swapped ? width : height
        guard let context = CGContext(
            data: nil,
            width: outWidth,
            height: outHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: CGFloat(outWidth) / 2, y: CGFloat(outHeight) / 2)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }

    private func pixel(_ image: CGImage, at point: CGPoint) -> (r: Int, g: Int, b: Int)? {
        let x = min(max(Int(point.x), 0), image.width - 1)
        let y = min(max(Int(point.y), 0), image.height - 1)
        guard let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }
}
