import XCTest
@testable import Starlight

final class RunningSessionPolicyTests: XCTestCase {
    private let apps = [
        StreamApp(id: 101, title: "Steam Big Picture"),
        StreamApp(id: 102, title: "Desktop"),
        StreamApp(id: 103, title: "Hades II")
    ]

    private func host(running gameId: Int) -> Host {
        Host(name: "Desk PC", address: "192.0.2.10", isPaired: true, currentGameId: gameId, state: .online)
    }

    func testTheLibraryReReadsTheHostEveryTenSeconds() {
        XCTAssertEqual(RunningSessionPolicy.refreshInterval, .seconds(10))
    }

    func testStatusIsOnlineWhenNothingRuns() {
        XCTAssertEqual(RunningSessionPolicy.statusText(host: host(running: 0), apps: apps), "Online")
        XCTAssertEqual(RunningSessionPolicy.statusText(host: host(running: 0), apps: []), "Online")
    }

    func testStatusNamesTheListedApp() {
        XCTAssertEqual(RunningSessionPolicy.statusText(host: host(running: 103), apps: apps), "Streaming Hades II")
    }

    func testStatusIsBusyWhenTheRunningIdIsNotListed() {
        XCTAssertEqual(RunningSessionPolicy.statusText(host: host(running: 594305089), apps: apps), "Busy")
        XCTAssertEqual(RunningSessionPolicy.statusText(host: host(running: 101), apps: []), "Busy")
    }

    func testRunningTitleNeedsARunningSessionAndAMatch() {
        XCTAssertNil(RunningSessionPolicy.runningTitle(host: host(running: 0), apps: apps))
        XCTAssertNil(RunningSessionPolicy.runningTitle(host: host(running: 999), apps: apps))
        XCTAssertEqual(RunningSessionPolicy.runningTitle(host: host(running: 102), apps: apps), "Desktop")
    }

    func testDecisionLaunchesWhenNothingRuns() {
        XCTAssertEqual(RunningSessionPolicy.decision(host: host(running: 0), app: apps[0], apps: apps), .launch)
    }

    func testDecisionResumesTheRunningApp() {
        XCTAssertEqual(RunningSessionPolicy.decision(host: host(running: 102), app: apps[1], apps: apps), .resume)
    }

    func testDecisionResumesAnUnlistedRunningApp() {
        let unlisted = StreamApp(id: 594305089, title: "Running App")
        XCTAssertEqual(RunningSessionPolicy.decision(host: host(running: 594305089), app: unlisted, apps: apps), .resume)
    }

    func testDecisionAsksToSwitchAndNamesTheRunningApp() {
        XCTAssertEqual(
            RunningSessionPolicy.decision(host: host(running: 101), app: apps[2], apps: apps),
            .switchApps(runningTitle: "Steam Big Picture")
        )
    }

    func testDecisionSaysAnotherAppWhenTheRunningOneIsUnknown() {
        XCTAssertEqual(
            RunningSessionPolicy.decision(host: host(running: 594305089), app: apps[0], apps: apps),
            .switchApps(runningTitle: "another app")
        )
    }

    func testOnlyAServerErrorWithARunningGameCountsAsRefused() {
        let busy = host(running: 101)
        let refusal = StreamError.serverError(code: 599, message: "MOONSHINE_SERVER_BUSY")
        XCTAssertTrue(RunningSessionPolicy.isBlockedByRunningSession(error: refusal, host: busy))
        XCTAssertFalse(RunningSessionPolicy.isBlockedByRunningSession(error: refusal, host: host(running: 0)))
        XCTAssertFalse(RunningSessionPolicy.isBlockedByRunningSession(error: refusal, host: nil))
        XCTAssertFalse(RunningSessionPolicy.isBlockedByRunningSession(error: nil, host: busy))
    }

    func testOtherErrorsKeepTheirOwnMessageWhileAGameRuns() {
        let busy = host(running: 101)
        let others: [StreamError] = [
            .hostOffline(hostName: "Desk PC"),
            .notPaired(hostName: "Desk PC"),
            .portsBlocked(detail: "no video packets received on UDP 47998"),
            .streamEnded(reason: "Disconnected (code 1)."),
            .invalidResponse("bad xml"),
            .cancelled
        ]
        for error in others {
            XCTAssertFalse(RunningSessionPolicy.isBlockedByRunningSession(error: error, host: busy), "\(error)")
        }
    }
}
