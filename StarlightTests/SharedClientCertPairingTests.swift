import XCTest
@testable import Starlight

final class SharedClientCertPairingTests: XCTestCase {
    private let hostID = UUID()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func pairedHost(uid: String?, cert: String?) -> Host {
        Host(
            id: hostID,
            name: "gaming rig",
            address: "192.0.2.90",
            serverCertPEM: "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----",
            isPaired: true,
            pairedWithClientUniqueId: uid,
            pairedWithClientCert: cert,
            state: .online
        )
    }

    private func merge(remote: Host, remoteAt: Date, local: [Host] = [], localAt: Date? = nil, uid: String, cert: String?) -> Host? {
        let records = [hostID: SyncedHostRecord(host: SyncedHostPayload(host: remote, localClientUniqueId: nil), updatedAt: remoteAt)]
        return CloudSyncMerger.mergeHosts(
            localHosts: local,
            localUpdatedAt: localAt.map { [hostID: $0] } ?? [:],
            localTombstones: [:],
            remoteRecords: records,
            remoteTombstones: [:],
            localClientUniqueId: uid,
            localClientCert: cert,
            now: now
        ).hosts.first
    }

    func testAnotherDeviceWithTheSameCertButItsOwnUniqueIdStaysPaired() {
        let merged = merge(remote: pairedHost(uid: "CLIENT-AAAA", cert: "cert-x"), remoteAt: now, uid: "CLIENT-BBBB", cert: "cert-x")
        XCTAssertEqual(merged?.isPaired, true)
    }

    func testADeviceWithADifferentCertIsNotPaired() {
        let merged = merge(remote: pairedHost(uid: "CLIENT-AAAA", cert: "cert-x"), remoteAt: now, uid: "CLIENT-AAAA", cert: "cert-y")
        XCTAssertEqual(merged?.isPaired, false)
    }

    func testPairingOnOneDeviceKeepsTheOtherPaired() {
        let onA = pairedHost(uid: "CLIENT-AAAA", cert: "cert-x")
        let fromB = pairedHost(uid: "CLIENT-BBBB", cert: "cert-x")
        let merged = merge(
            remote: fromB,
            remoteAt: now,
            local: [onA],
            localAt: now.addingTimeInterval(-60),
            uid: "CLIENT-AAAA",
            cert: "cert-x"
        )
        XCTAssertEqual(merged?.isPaired, true)
        XCTAssertEqual(merged?.pairedWithClientUniqueId, "CLIENT-BBBB")
    }

    func testARecordFromBeforeCertsWereSyncedStillFallsBackToTheUniqueId() {
        XCTAssertEqual(merge(remote: pairedHost(uid: "CLIENT-AAAA", cert: nil), remoteAt: now, uid: "CLIENT-AAAA", cert: "cert-x")?.isPaired, true)
        XCTAssertEqual(merge(remote: pairedHost(uid: "CLIENT-AAAA", cert: nil), remoteAt: now, uid: "CLIENT-BBBB", cert: "cert-x")?.isPaired, false)
    }

    func testAPairedHostSavedWithoutACertPicksUpThisDevicesCert() {
        let payload = SyncedHostPayload(host: pairedHost(uid: "CLIENT-AAAA", cert: nil), localClientUniqueId: "CLIENT-AAAA", localClientCert: "cert-x")
        XCTAssertEqual(payload.pairedWithClientCert, "cert-x")

        var unpaired = pairedHost(uid: nil, cert: nil)
        unpaired.isPaired = false
        XCTAssertNil(SyncedHostPayload(host: unpaired, localClientUniqueId: "CLIENT-AAAA", localClientCert: "cert-x").pairedWithClientCert)
    }

    func testTheFingerprintIsTheSha256OfTheCert() throws {
        let identity = try ClientIdentityStore.generateEphemeral()
        let fingerprint = ClientIdentityStore.fingerprint(of: identity.certificateDER)
        XCTAssertEqual(fingerprint.count, 64)
        XCTAssertEqual(fingerprint, ClientIdentityStore.fingerprint(of: identity.certificateDER))
        XCTAssertNotEqual(fingerprint, ClientIdentityStore.fingerprint(of: try ClientIdentityStore.generateEphemeral().certificateDER))
    }
}
