import SwiftUI
import XCTest
@testable import Starlight

final class StreamSafeRectTests: XCTestCase {
    private let scale: CGFloat = 3
    private let rail = StreamRailMetrics.width
    private let barHeight = StreamRailMetrics.horizontalSize.height + 2 * StreamRailMetrics.stripMargin

    private struct Case {
        let name: String
        let window: CGSize
        let insets: EdgeInsets
        let screen: StreamScreen?
        let edge: StreamStripEdge?
        var bigOnTop = false
    }

    private var cases: [Case] {
        let outer = CGSize(width: 678, height: 466)
        let inner = CGSize(width: 951, height: 669)
        let phone = CGSize(width: 852, height: 393)
        return [
            Case(name: "outer big corners on top", window: outer, insets: EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0), screen: .outer, edge: .top, bigOnTop: true),
            Case(name: "outer big corners on the bottom", window: outer, insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), screen: .outer, edge: .bottom),
            Case(name: "outer big corners on top with the inset on the other side", window: outer, insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), screen: .outer, edge: .top, bigOnTop: true),
            Case(name: "outer big corners on the bottom without insets", window: outer, insets: EdgeInsets(), screen: .outer, edge: .bottom),
            Case(name: "inner flat", window: inner, insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0), screen: .inner, edge: nil),
            Case(name: "inner with a camera strip leading", window: inner, insets: EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0), screen: .inner, edge: .leading),
            Case(name: "inner with a camera strip trailing", window: inner, insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), screen: .inner, edge: .trailing),
            Case(name: "iphone with a wide camera inset leading", window: phone, insets: EdgeInsets(top: 0, leading: 74, bottom: 21, trailing: 0), screen: nil, edge: .leading),
            Case(name: "iphone with a wide camera inset trailing", window: phone, insets: EdgeInsets(top: 0, leading: 0, bottom: 21, trailing: 74), screen: nil, edge: .trailing),
            Case(name: "iphone with 62pt on both sides", window: phone, insets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62), screen: nil, edge: nil),
            Case(name: "iphone without insets", window: phone, insets: EdgeInsets(), screen: nil, edge: nil)
        ]
    }

    private func camera(_ item: Case) -> StreamCameraInputs {
        StreamCameraInputs(leading: item.insets.leading, trailing: item.insets.trailing, scale: scale, screen: item.screen, bigCornersOnTop: item.bigOnTop)
    }

    private func metrics(_ item: Case) -> StreamSceneMetrics {
        StreamSceneMetrics(windowSize: item.window, safeAreaInsets: item.insets, scale: scale)
    }

    private func frames(_ pose: StreamPose, _ item: Case, hasRail: Bool = true) -> StreamPoseFrames {
        let inputs = StreamPoseInputs(size: item.window, camera: camera(item))
        return StreamPoseResolver.frames(for: pose, inputs: inputs, hasRail: hasRail)
    }

    func testTheVideoIsTheSafeRectAndTheRailSitsInTheStripOffTheVideo() throws {
        for item in cases {
            guard let edge = item.edge else { continue }
            for pose in [StreamPose.overlay, .tent] {
                let result = frames(pose, item)
                let safe = try XCTUnwrap(StreamPoseResolver.safeRect(for: StreamPoseInputs(size: item.window, camera: camera(item))), item.name)
                let strip = try XCTUnwrap(safe.strip, item.name)
                let railFrame = try XCTUnwrap(result.rail, "\(item.name) \(pose)")
                let context = "\(item.name) \(pose)"

                XCTAssertEqual(result.video, safe.rect, context)
                XCTAssertEqual(result.controls, safe.rect, context)
                XCTAssertTrue(strip.insetBy(dx: -0.001, dy: -0.001).contains(railFrame), "rail \(railFrame) outside strip \(strip) in \(context)")
                XCTAssertFalse(railFrame.intersects(result.video), "rail covers video in \(context)")
                XCTAssertEqual(railFrame.midX, strip.midX, accuracy: 0.001, context)
                XCTAssertEqual(railFrame.midY, strip.midY, accuracy: 0.001, context)
                XCTAssertTrue(result.usesCameraStrip, context)
                XCTAssertEqual(safe.edge, edge, context)
                XCTAssertEqual(result.stripEdge, edge, context)
                XCTAssertEqual(result.railIsHorizontal, !edge.isSide, context)

                switch edge {
                case .leading:
                    XCTAssertEqual(railFrame.width, rail, context)
                    XCTAssertEqual(railFrame.height, item.window.height, context)
                    XCTAssertLessThan(railFrame.midX, result.video.minX, context)
                case .trailing:
                    XCTAssertEqual(railFrame.width, rail, context)
                    XCTAssertEqual(railFrame.height, item.window.height, context)
                    XCTAssertGreaterThan(railFrame.midX, result.video.maxX, context)
                case .top:
                    XCTAssertEqual(railFrame.size, StreamRailMetrics.horizontalSize, context)
                    XCTAssertLessThan(railFrame.midY, result.video.minY, context)
                case .bottom:
                    XCTAssertEqual(railFrame.size, StreamRailMetrics.horizontalSize, context)
                    XCTAssertGreaterThan(railFrame.midY, result.video.maxY, context)
                }
            }
        }
    }

    func testTheOuterPictureFillsEverythingOnTheOtherSideOfTheBarEdgeToEdge() throws {
        for item in cases where item.screen == .outer {
            let result = frames(.overlay, item)
            let bottom = item.edge == .bottom
            XCTAssertEqual(result.video.minX, 0, item.name)
            XCTAssertEqual(result.video.width, item.window.width, item.name)
            XCTAssertEqual(result.video.minY, bottom ? 0 : barHeight, item.name)
            XCTAssertEqual(result.video.height, item.window.height - barHeight, accuracy: 0.001, item.name)
            XCTAssertGreaterThanOrEqual(barHeight, 59, "the bar is tall enough for the big corners")
            XCTAssertEqual(barHeight, StreamRailMetrics.horizontalSize.height + 12, "and no taller than the rail plus its margins")
        }
    }

    func testTheStripStaysBlackAndTheVideoDoesNotGrowWhenTheRailIsOff() throws {
        for item in cases where item.edge != nil {
            for pose in [StreamPose.overlay, .tent] {
                let withRail = frames(pose, item)
                let without = frames(pose, item, hasRail: false)
                XCTAssertNil(without.rail, "\(item.name) \(pose)")
                XCTAssertEqual(without.video, withRail.video, "\(item.name) \(pose)")
                XCTAssertEqual(without.controls, withRail.controls, "\(item.name) \(pose)")
            }
        }
    }

    func testWithoutAStripTheLayoutIsTheOldOne() {
        for item in cases where item.edge == nil {
            let size = item.window
            let overlay = frames(.overlay, item)
            XCTAssertFalse(overlay.usesCameraStrip, item.name)
            let inset: CGFloat = item.screen == .inner ? StreamSceneMetrics.cornerClearance(radius: 55 * 3) / scale : 0
            XCTAssertEqual(
                overlay.video,
                CGRect(x: inset, y: inset, width: size.width - rail - inset, height: size.height - 2 * inset),
                item.name
            )
            XCTAssertEqual(overlay.rail, CGRect(x: size.width - rail, y: 0, width: rail, height: size.height), item.name)

            let tent = frames(.tent, item)
            XCTAssertEqual(tent.video, CGRect(x: inset, y: inset, width: size.width - 2 * inset, height: size.height - 2 * inset), item.name)
            XCTAssertEqual(
                tent.controls,
                CGRect(x: inset, y: inset, width: size.width - rail - inset, height: size.height - 2 * inset),
                item.name
            )
        }
    }

    func testSettingsSafeAreaIsTheDrawnVideoSizeInPixelsAlignedToEight() throws {
        for item in cases where item.edge != nil {
            let drawn = frames(.overlay, item).video
            let pixels = ResolutionPreset.alignedDimensions(
                width: Int((drawn.width * scale).rounded()),
                height: Int((drawn.height * scale).rounded())
            )
            let seen = metrics(item)
            let safeSize: CGSize
            if let screen = item.screen {
                safeSize = StreamScreenSizes(screen: screen, seen: seen).safeArea
            } else {
                safeSize = seen.safeRect(screen: nil).rect.size
            }
            let shown = ResolutionPreset.safeArea.dimensions(nativeSize: seen.nativePixels, safeAreaSize: safeSize)
            XCTAssertEqual([shown.width, shown.height], [pixels.width, pixels.height], item.name)
        }
    }

    @MainActor
    func testTheSizeSentAtStreamStartIsTheSizeThatIsDrawn() throws {
        let suite = "starlight.saferect.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.saferect.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }
        let model = AppModel(settingsStore: SettingsStore(defaults: defaults), identityStore: identityStore)
        model.hasHinge = true
        for item in cases where item.edge != nil && item.screen != nil {
            let drawn = frames(.overlay, item).video
            let sent = model.safeAreaPixels(for: metrics(item))
            XCTAssertEqual(sent.width, drawn.width * scale, accuracy: 0.01, item.name)
            XCTAssertEqual(sent.height, drawn.height * scale, accuracy: 0.01, item.name)
        }
    }

    func testTheSideStripCasesClearEveryRealCorner() {
        for item in cases {
            guard let screen = item.screen, screen == .inner, item.edge != nil else { continue }
            let seen = metrics(item)
            let safe = seen.safeRect(screen: screen)
            let radii = screen.cornerRadiiPixels(bigCornersOnTop: item.edge == .leading)
            let rect = safe.rect
            let width = seen.nativePixels.width
            let height = seen.nativePixels.height
            let corners: [(String, CGFloat, CGFloat, CGFloat)] = [
                ("top leading", rect.minX, rect.minY, radii.topLeading),
                ("top trailing", width - rect.maxX, rect.minY, radii.topTrailing),
                ("bottom leading", rect.minX, height - rect.maxY, radii.bottomLeading),
                ("bottom trailing", width - rect.maxX, height - rect.maxY, radii.bottomTrailing)
            ]
            for (name, dx, dy, radius) in corners where radius > 0 {
                let reach = pow(max(radius - dx, 0), 2) + pow(max(radius - dy, 0), 2)
                XCTAssertLessThanOrEqual(reach, radius * radius + 0.01, "\(item.name) \(name)")
            }
        }
    }

    func testTheOuterBarClearsTheTwoBigCornersAndLeavesTheSmallOnesToTheDisplay() {
        for item in cases where item.screen == .outer {
            let seen = metrics(item)
            let safe = seen.safeRect(screen: .outer, bigCornersOnTop: item.bigOnTop)
            let bigOnTop = item.bigOnTop
            let radii = StreamScreen.outer.cornerRadiiPixels(bigCornersOnTop: bigOnTop)
            let strip = safe.strip ?? .zero
            XCTAssertGreaterThanOrEqual(strip.height, max(radii.topLeading, radii.bottomLeading), item.name)
            XCTAssertEqual(strip.height, barHeight * scale, item.name)
            XCTAssertEqual(strip.minY == 0, bigOnTop, item.name)
            XCTAssertEqual(safe.rect.size, CGSize(width: seen.nativePixels.width, height: seen.nativePixels.height - strip.height), item.name)
        }
    }

    func testTheOuterPanelPutsTheTwoBigCornersOnTheCameraEnd() {
        let leading = StreamScreen.outer.cornerRadiiPixels(bigCornersOnTop: true)
        XCTAssertEqual([leading.topLeading, leading.topTrailing, leading.bottomLeading, leading.bottomTrailing], [177, 177, 24, 24])
        let trailing = StreamScreen.outer.cornerRadiiPixels(bigCornersOnTop: false)
        XCTAssertEqual([trailing.topLeading, trailing.topTrailing, trailing.bottomLeading, trailing.bottomTrailing], [24, 24, 177, 177])
        let inner = StreamScreen.inner.cornerRadiiPixels(bigCornersOnTop: true)
        XCTAssertEqual([inner.topLeading, inner.topTrailing, inner.bottomLeading, inner.bottomTrailing], [165, 165, 165, 165])
    }

    func testTheOuterTableIsABarOnTheEdgeWithTheBigCorners() {
        let bottom = StreamScreen.outer.tableMetrics.safeRect(screen: .outer)
        XCTAssertEqual(bottom.edge, .bottom)
        XCTAssertEqual(bottom.strip, CGRect(x: 0, y: 1182, width: 2034, height: 216))
        XCTAssertEqual(bottom.rect, CGRect(x: 0, y: 0, width: 2034, height: 1182))

        let top = StreamScreen.outer.tableMetrics.safeRect(screen: .outer, bigCornersOnTop: true)
        XCTAssertEqual(top.edge, .top)
        XCTAssertEqual(top.strip, CGRect(x: 0, y: 0, width: 2034, height: 216))
        XCTAssertEqual(top.rect, CGRect(x: 0, y: 216, width: 2034, height: 1182))
    }

    func testSceneMetricsDecodeWithoutAScaleAsTheOldThreeTimes() throws {
        let old = Data(#"{"nativePixels":[2034,1398],"leadingInsetPixels":252,"trailingInsetPixels":0}"#.utf8)
        let decoded = try JSONDecoder().decode(StreamSceneMetrics.self, from: old)
        XCTAssertEqual(decoded.scale, 3)
        XCTAssertEqual(decoded.leadingInsetPixels, 252)

        let round = try JSONDecoder().decode(StreamSceneMetrics.self, from: JSONEncoder().encode(StreamSceneMetrics(nativePixels: CGSize(width: 2, height: 1), leadingInsetPixels: 0, trailingInsetPixels: 0, scale: 2)))
        XCTAssertEqual(round.scale, 2)
    }
}
