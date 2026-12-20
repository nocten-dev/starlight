import UIKit
import XCTest
@testable import Starlight

@MainActor
final class SceneOrientationProbeTests: XCTestCase {
    func testOnlyTheTwoLandscapeOrientationsDecideWhereTheBigCornersAre() {
        XCTAssertEqual(StreamOrientationPolicy.bigCornersOnTop(interfaceOrientation: .landscapeRight), true)
        XCTAssertEqual(StreamOrientationPolicy.bigCornersOnTop(interfaceOrientation: .landscapeLeft), false)
        XCTAssertNil(StreamOrientationPolicy.bigCornersOnTop(interfaceOrientation: .portrait))
        XCTAssertNil(StreamOrientationPolicy.bigCornersOnTop(interfaceOrientation: .portraitUpsideDown))
        XCTAssertNil(StreamOrientationPolicy.bigCornersOnTop(interfaceOrientation: .unknown))
    }

    private func attachedProbe() throws -> (probe: SceneOrientationProbe.ProbeView, window: UIWindow, scene: UIWindowScene, reports: Reports) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "no window scene in the test host")
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        let reports = Reports()
        let probe = SceneOrientationProbe.ProbeView(frame: .zero)
        probe.onChange = { reports.values.append($0) }
        window.rootViewController?.view.addSubview(probe)
        return (probe, window, scene, reports)
    }

    final class Reports {
        var values: [UIInterfaceOrientation] = []
    }

    func testTheProbeReportsTheOwnSceneWhenItJoinsAWindow() throws {
        let (probe, window, scene, reports) = try attachedProbe()
        defer {
            probe.unbind()
            window.isHidden = true
        }
        XCTAssertEqual(reports.values.last, scene.effectiveGeometry.interfaceOrientation)
    }

    func testTheTransitionNotificationMakesTheProbeReadTheSceneAgain() throws {
        let (probe, window, scene, reports) = try attachedProbe()
        defer {
            probe.unbind()
            window.isHidden = true
        }
        let before = reports.values.count
        let reported = expectation(description: "probe reads the scene again")
        probe.onChange = {
            reports.values.append($0)
            reported.fulfill()
        }

        NotificationCenter.default.post(name: .streamSceneDidTransition, object: scene)

        wait(for: [reported], timeout: 2)
        XCTAssertEqual(reports.values.count, before + 1)
        XCTAssertEqual(reports.values.last, scene.effectiveGeometry.interfaceOrientation)
    }

    func testANotificationForAnotherSceneIsIgnored() throws {
        let (probe, window, _, reports) = try attachedProbe()
        defer {
            probe.unbind()
            window.isHidden = true
        }
        let before = reports.values.count

        NotificationCenter.default.post(name: .streamSceneDidTransition, object: NSObject())
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        XCTAssertEqual(reports.values.count, before)
    }

    func testAGeometryChangeOfTheSceneReachesTheProbeWithoutAnyNotification() throws {
        let (probe, window, scene, reports) = try attachedProbe()
        defer {
            probe.unbind()
            window.isHidden = true
        }
        let before = reports.values.count
        let reported = expectation(description: "probe reads the scene after its geometry key changed")
        probe.onChange = {
            reports.values.append($0)
            reported.fulfill()
        }

        scene.willChangeValue(forKey: "effectiveGeometry")
        scene.didChangeValue(forKey: "effectiveGeometry")

        wait(for: [reported], timeout: 2)
        XCTAssertEqual(reports.values.count, before + 1)
        XCTAssertEqual(reports.values.last, scene.effectiveGeometry.interfaceOrientation)
    }
}
