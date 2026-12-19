import XCTest
@testable import Starlight

final class StreamErrorMappingTests: XCTestCase {
    func testTLSFailureOnAPlainHTTPRequestIsNeverNotPaired() {
        for code in [URLError.Code.secureConnectionFailed, .serverCertificateUntrusted, .clientCertificateRejected] {
            let error = StreamError.from(urlError: URLError(code), hostName: "Gaming Rig", overHTTPS: false)
            XCTAssertNotEqual(error, .notPaired(hostName: "Gaming Rig"), "\(code)")
            guard case .connectionFailed(let name, let detail) = error else { return XCTFail("\(code) -> \(error)") }
            XCTAssertEqual(name, "Gaming Rig")
            XCTAssertFalse(detail.isEmpty)
        }
    }

    func testTLSFailureOnTheHTTPSRequestsMeansNotPaired() {
        for code in [URLError.Code.secureConnectionFailed, .serverCertificateUntrusted, .clientCertificateRejected, .clientCertificateRequired] {
            XCTAssertEqual(
                StreamError.from(urlError: URLError(code), hostName: "Gaming Rig", overHTTPS: true),
                .notPaired(hostName: "Gaming Rig")
            )
        }
    }

    func testATSRefusalGetsARealMessageInsteadOfHostOffline() {
        let error = StreamError.from(urlError: URLError(.appTransportSecurityRequiresSecureConnection), hostName: "Gaming Rig", overHTTPS: false)
        guard case .connectionFailed = error else { return XCTFail("got \(error)") }
        XCTAssertTrue(error.localizedDescription.contains("Gaming Rig"))
        XCTAssertNotEqual(error, .hostOffline(hostName: "Gaming Rig"))
    }

    func testUnreachableCodesStillMeanOffline() {
        for code in [URLError.Code.timedOut, .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .dnsLookupFailed, .networkConnectionLost] {
            XCTAssertEqual(
                StreamError.from(urlError: URLError(code), hostName: "Gaming Rig", overHTTPS: false),
                .hostOffline(hostName: "Gaming Rig")
            )
        }
    }

    func testPairingTLSFailureReadsAsPairingTextWithTheReason() {
        let error = StreamError.fromPairing(urlError: URLError(.secureConnectionFailed), hostName: "Gaming Rig", overHTTPS: true)
        guard case .pairingFailed(let reason) = error else { return XCTFail("got \(error)") }
        XCTAssertTrue(reason.contains("Couldn't reach Gaming Rig over a secure connection"))
        XCTAssertFalse(error.localizedDescription.contains("Pair the host first"))
    }

    func testPairingNeverSurfacesTheLaunchTimeNotPairedText() {
        let mapped = PairingService.pairingError(from: StreamError.notPaired(hostName: "Gaming Rig"), hostName: "Gaming Rig")
        XCTAssertFalse(mapped.localizedDescription.contains("Pair the host first"))
        XCTAssertTrue(mapped.localizedDescription.contains("Gaming Rig"))
        XCTAssertEqual(
            PairingService.pairingError(from: StreamError.hostOffline(hostName: "Gaming Rig"), hostName: "Gaming Rig") as? StreamError,
            .hostOffline(hostName: "Gaming Rig")
        )
    }
}
