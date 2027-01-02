import Security
import XCTest
@testable import StarlightCore

final class StreamBlockedPortsTests: XCTestCase {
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
    }

    func testPortHelperReturnsEmptyForNonPortStagesAndCodes() {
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
            XCTAssertTrue(StreamBlockedPorts.forStage(stage).isEmpty)
        }

        let noVideo = StreamBlockedPorts.forTerminationCode(ML_ERROR_NO_VIDEO_TRAFFIC)
        XCTAssertEqual(noVideo.flags, UInt32(ML_PORT_FLAG_UDP_47998 | ML_PORT_FLAG_UDP_48000))
        XCTAssertEqual(noVideo.ports, ["UDP 47998", "UDP 48000"])

        for code in [
            ML_ERROR_GRACEFUL_TERMINATION,
            ML_ERROR_NO_VIDEO_FRAME,
            ML_ERROR_PROTECTED_CONTENT,
            ML_ERROR_UNEXPECTED_EARLY_TERMINATION,
            ML_ERROR_FRAME_CONVERSION
        ] {
            XCTAssertTrue(StreamBlockedPorts.forTerminationCode(code).isEmpty)
        }
    }

    func testErrorMessagesIncludePortsAndRemoteGuidanceOnlyWhenRelevant() {
        let rtsp = StreamError.from(moonlightStage: STAGE_RTSP_HANDSHAKE, errorCode: ETIMEDOUT, hostName: "Desk PC")
        XCTAssertEqual(rtsp.title, "Network Ports Blocked")
        XCTAssertEqual(rtsp.blockedPorts.ports, ["TCP 48010", "UDP 48000", "UDP 48010"])
        XCTAssertTrue(rtsp.message(isRemoteOrTunnel: false).contains("firewall or router"))
        XCTAssertFalse(rtsp.message(isRemoteOrTunnel: false).contains("tunnel"))
        XCTAssertTrue(rtsp.message(isRemoteOrTunnel: true).contains("forwarded or reachable through the tunnel"))

        let control = StreamError.from(moonlightStage: STAGE_CONTROL_STREAM_START, errorCode: ETIMEDOUT, hostName: "Desk PC")
        let controlRemote = control.message(isRemoteOrTunnel: true)
        XCTAssertTrue(controlRemote.contains("UDP 47999"))
        XCTAssertTrue(controlRemote.contains("this port is forwarded or reachable through the tunnel"))

        let noVideo = StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_TRAFFIC)
        XCTAssertEqual(noVideo.title, "Network Ports Blocked")
        XCTAssertTrue(noVideo.localizedDescription.contains("UDP 47998, UDP 48000"))

        let graceful = StreamError.from(terminationCode: ML_ERROR_GRACEFUL_TERMINATION)
        XCTAssertTrue(graceful.blockedPorts.isEmpty)
        XCTAssertNil(graceful.portHint(isRemoteOrTunnel: true))

        let noFrame = StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_FRAME)
        XCTAssertEqual(noFrame.title, "Stream Ended")
        XCTAssertTrue(noFrame.blockedPorts.isEmpty)
        XCTAssertNil(noFrame.portHint(isRemoteOrTunnel: true))
    }
}

final class HostTLSFailurePolicyTests: XCTestCase {
    func testOnlyCertificateRejectionsCountAsUnpaired() {
        XCTAssertTrue(HostTLSFailurePolicy.isCertificateRejection(errSSLBadCert))
        XCTAssertTrue(HostTLSFailurePolicy.isCertificateRejection(errSSLXCertChainInvalid))
        XCTAssertTrue(HostTLSFailurePolicy.isCertificateRejection(errSSLPeerUnknownCA))
        XCTAssertFalse(HostTLSFailurePolicy.isCertificateRejection(errSSLClosedAbort))
        XCTAssertFalse(HostTLSFailurePolicy.isCertificateRejection(errSSLClosedNoNotify))
        XCTAssertFalse(HostTLSFailurePolicy.isCertificateRejection(errSSLProtocol))
    }
}
