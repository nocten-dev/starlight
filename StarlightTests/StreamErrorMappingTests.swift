import XCTest
@testable import Starlight

final class StreamErrorMappingTests: XCTestCase {
    func testPairingNeverSurfacesTheLaunchTimeNotPairedText() {
        let mapped = PairingService.pairingError(from: StreamError.notPaired(hostName: "Gaming Rig"), hostName: "Gaming Rig")
        XCTAssertFalse(mapped.localizedDescription.contains("Pair the host first"))
        XCTAssertTrue(mapped.localizedDescription.contains("Gaming Rig"))
        XCTAssertEqual(
            PairingService.pairingError(from: StreamError.hostOffline(hostName: "Gaming Rig"), hostName: "Gaming Rig") as? StreamError,
            .hostOffline(hostName: "Gaming Rig")
        )
    }

    func testPortHelperMapsEveryStageWithNetworkPorts() {
        let rtsp = StreamBlockedPorts.forStage(STAGE_RTSP_HANDSHAKE)
        XCTAssertEqual(
            rtsp.flags,
            UInt32(ML_PORT_FLAG_TCP_48010 | ML_PORT_FLAG_UDP_48010 | ML_PORT_FLAG_UDP_48000)
        )
        XCTAssertEqual(rtsp.ports, ["TCP 48010", "UDP 48000", "UDP 48010"])
        XCTAssertEqual(rtsp.formattedList, "TCP 48010, UDP 48000, UDP 48010")

        let control = StreamBlockedPorts.forStage(STAGE_CONTROL_STREAM_START)
        XCTAssertEqual(control.flags, UInt32(ML_PORT_FLAG_UDP_47999))
        XCTAssertEqual(control.ports, ["UDP 47999"])
        XCTAssertEqual(control.formattedList, "UDP 47999")
    }

    func testPortHelperReturnsEmptyForStagesWithoutPorts() {
        let nonPortStages: [Int32] = [
            STAGE_NONE,
            STAGE_PLATFORM_INIT,
            STAGE_NAME_RESOLUTION,
            STAGE_AUDIO_STREAM_INIT,
            STAGE_CONTROL_STREAM_INIT,
            STAGE_VIDEO_STREAM_INIT,
            STAGE_INPUT_STREAM_INIT,
            STAGE_VIDEO_STREAM_START,
            STAGE_AUDIO_STREAM_START,
            STAGE_INPUT_STREAM_START
        ]
        for stage in nonPortStages {
            let result = StreamBlockedPorts.forStage(stage)
            XCTAssertEqual(result.flags, 0, "stage \(stage) should not map to ports")
            XCTAssertTrue(result.isEmpty, "stage \(stage) should return no ports")
        }
    }

    func testPortHelperMapsTerminationCodesAndSkipsGracefulOrNonNetwork() {
        let noVideo = StreamBlockedPorts.forTerminationCode(ML_ERROR_NO_VIDEO_TRAFFIC)
        XCTAssertEqual(noVideo.flags, UInt32(ML_PORT_FLAG_UDP_47998 | ML_PORT_FLAG_UDP_48000))
        XCTAssertEqual(noVideo.ports, ["UDP 47998", "UDP 48000"])

        let noPortCodes: [Int32] = [
            ML_ERROR_GRACEFUL_TERMINATION,
            ML_ERROR_NO_VIDEO_FRAME,
            ML_ERROR_PROTECTED_CONTENT,
            ML_ERROR_UNEXPECTED_EARLY_TERMINATION,
            ML_ERROR_FRAME_CONVERSION
        ]
        for code in noPortCodes {
            let result = StreamBlockedPorts.forTerminationCode(code)
            XCTAssertEqual(result.flags, 0, "termination code \(code) should not map to ports")
            XCTAssertTrue(result.isEmpty, "termination code \(code) should return no ports")
        }
    }

    func testStageAndTerminationErrorMessagesIncludePortsOnlyWhenRelevant() {
        let rtspError = StreamError.from(moonlightStage: STAGE_RTSP_HANDSHAKE, errorCode: ETIMEDOUT, hostName: "Desk PC")
        XCTAssertEqual(rtspError.title, "Network Ports Blocked")
        XCTAssertEqual(rtspError.blockedPorts.ports, ["TCP 48010", "UDP 48000", "UDP 48010"])
        let rtspLan = rtspError.message(isRemoteOrTunnel: false)
        XCTAssertTrue(rtspLan.contains("TCP 48010, UDP 48000, UDP 48010"), rtspLan)
        XCTAssertTrue(rtspLan.contains("firewall or router"), rtspLan)
        XCTAssertFalse(rtspLan.contains("tunnel"), rtspLan)

        let rtspRemote = rtspError.message(isRemoteOrTunnel: true)
        XCTAssertTrue(rtspRemote.contains("TCP 48010, UDP 48000, UDP 48010"), rtspRemote)
        XCTAssertTrue(rtspRemote.contains("forwarded or reachable through the tunnel"), rtspRemote)

        let controlError = StreamError.from(moonlightStage: STAGE_CONTROL_STREAM_START, errorCode: ETIMEDOUT, hostName: "Desk PC")
        let controlRemote = controlError.message(isRemoteOrTunnel: true)
        XCTAssertTrue(controlRemote.contains("UDP 47999"), controlRemote)
        XCTAssertTrue(controlRemote.contains("blocking it."), controlRemote)
        XCTAssertTrue(controlRemote.contains("this port is forwarded or reachable through the tunnel"), controlRemote)

        let noVideoError = StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_TRAFFIC)
        XCTAssertEqual(noVideoError.title, "Network Ports Blocked")
        XCTAssertEqual(noVideoError.blockedPorts.ports, ["UDP 47998", "UDP 48000"])
        XCTAssertTrue(noVideoError.localizedDescription.contains("UDP 47998, UDP 48000"))

        let graceful = StreamError.from(terminationCode: ML_ERROR_GRACEFUL_TERMINATION)
        XCTAssertTrue(graceful.blockedPorts.isEmpty)
        XCTAssertNil(graceful.portHint(isRemoteOrTunnel: false))
        XCTAssertNil(graceful.portHint(isRemoteOrTunnel: true))
        XCTAssertFalse(graceful.localizedDescription.contains("UDP"))
        XCTAssertFalse(graceful.localizedDescription.contains("firewall"))

        let drm = StreamError.from(terminationCode: ML_ERROR_PROTECTED_CONTENT)
        XCTAssertTrue(drm.blockedPorts.isEmpty)
        XCTAssertNil(drm.portHint(isRemoteOrTunnel: true))
        XCTAssertFalse(drm.localizedDescription.contains("UDP"))

        let noFrame = StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_FRAME)
        XCTAssertEqual(noFrame.title, "Stream Ended")
        XCTAssertTrue(noFrame.blockedPorts.isEmpty)
        XCTAssertNil(noFrame.portHint(isRemoteOrTunnel: true))

        let platformInit = StreamError.from(moonlightStage: STAGE_PLATFORM_INIT, errorCode: -1, hostName: "Desk PC")
        XCTAssertEqual(platformInit.title, "Stream Ended")
        XCTAssertTrue(platformInit.blockedPorts.isEmpty)
        XCTAssertNil(platformInit.portHint(isRemoteOrTunnel: false))
    }
}
