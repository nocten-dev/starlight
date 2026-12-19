import XCTest
@testable import Starlight

final class HostXMLParserTests: XCTestCase {
    func testParseServerInfoSunshineResponse() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <root status_code="200">
          <hostname>WORKSTATION</hostname>
          <appversion>7.1.431.-1</appversion>
          <GfeVersion>3.23.0.74</GfeVersion>
          <uniqueid>0123456789ABCDEF</uniqueid>
          <HttpsPort>47984</HttpsPort>
          <ExternalPort>47989</ExternalPort>
          <MaxLumaPixelsHEVC>1869449984</MaxLumaPixelsHEVC>
          <mac>AA:BB:CC:DD:EE:FF</mac>
          <PairStatus>1</PairStatus>
          <currentgame>881448767</currentgame>
          <state>SUNSHINE_SERVER_BUSY</state>
          <ServerCodecModeSupport>259</ServerCodecModeSupport>
        </root>
        """

        let info = try HostXMLParser.parseServerInfo(Data(xml.utf8))
        XCTAssertEqual(info.hostname, "WORKSTATION")
        XCTAssertEqual(info.appVersion, "7.1.431.-1")
        XCTAssertEqual(info.gfeVersion, "3.23.0.74")
        XCTAssertEqual(info.uniqueId, "0123456789ABCDEF")
        XCTAssertEqual(info.httpsPort, 47984)
        XCTAssertEqual(info.externalPort, 47989)
        XCTAssertEqual(info.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertTrue(info.pairStatus)
        XCTAssertEqual(info.currentGameId, 881448767)
        XCTAssertEqual(info.state, "SUNSHINE_SERVER_BUSY")
        XCTAssertEqual(info.serverCodecModeSupport, 259)
        XCTAssertEqual(info.maxLumaPixelsHEVC, 1869449984)
    }

    func testParseServerInfoUnpairedDefaults() throws {
        let xml = """
        <root status_code="200">
          <hostname>MoonshineHost</hostname>
          <appversion>7.1.431.-1</appversion>
          <uniqueid>DEADBEEF00001111</uniqueid>
          <PairStatus>0</PairStatus>
        </root>
        """

        let info = try HostXMLParser.parseServerInfo(Data(xml.utf8))
        XCTAssertEqual(info.hostname, "MoonshineHost")
        XCTAssertFalse(info.pairStatus)
        XCTAssertEqual(info.httpsPort, 47984)
        XCTAssertEqual(info.currentGameId, 0)
        XCTAssertEqual(info.serverCodecModeSupport, Int(SCM_H264))
        XCTAssertNil(info.macAddress)
    }

    func testParseServerInfoErrorStatusThrows() {
        let xml = """
        <root status_code="401" status_message="Client not paired"/>
        """
        XCTAssertThrowsError(try HostXMLParser.parseServerInfo(Data(xml.utf8))) { error in
            XCTAssertEqual(
                error as? StreamError,
                .serverError(code: 401, message: "Client not paired")
            )
        }
    }

    func testParseAppListMultipleAppsAndEntities() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <root status_code="200">
          <App>
            <IsHdrSupported>1</IsHdrSupported>
            <AppTitle>Steam Big Picture</AppTitle>
            <ID>101</ID>
          </App>
          <App>
            <IsHdrSupported>0</IsHdrSupported>
            <AppTitle>Ratchet &amp; Clank: Rift Apart</AppTitle>
            <ID>202</ID>
          </App>
          <App>
            <IsHdrSupported>1</IsHdrSupported>
            <AppTitle>Desktop</AppTitle>
            <ID>881448767</ID>
          </App>
        </root>
        """

        let apps = try HostXMLParser.parseAppList(Data(xml.utf8))
        XCTAssertEqual(apps.count, 3)
        XCTAssertEqual(apps[0], StreamApp(id: 101, title: "Steam Big Picture", isHDRSupported: true))
        XCTAssertEqual(apps[1], StreamApp(id: 202, title: "Ratchet & Clank: Rift Apart", isHDRSupported: false))
        XCTAssertEqual(apps[2], StreamApp(id: 881448767, title: "Desktop", isHDRSupported: true))
    }

    func testParseAppListEmpty() throws {
        let xml = "<root status_code=\"200\"></root>"
        let apps = try HostXMLParser.parseAppList(Data(xml.utf8))
        XCTAssertTrue(apps.isEmpty)
    }

    func testParseLaunchAndCancelXML() throws {
        let launchXML = """
        <root status_code="200">
          <gamesession>1</gamesession>
          <sessionUrl0>rtsp://192.0.2.10:48010</sessionUrl0>
        </root>
        """
        let launch = try HostXMLParser.parseLaunchResult(Data(launchXML.utf8))
        XCTAssertTrue(launch.gameSessionActive)
        XCTAssertEqual(launch.sessionURL, "rtsp://192.0.2.10:48010")

        let cancelXML = "<root status_code=\"200\"><cancel>1</cancel></root>"
        XCTAssertTrue(try HostXMLParser.parseCancelResult(Data(cancelXML.utf8)))
    }

    func testMalformedXMLThrowsInvalidResponse() {
        let broken = Data("<root><broken".utf8)
        XCTAssertThrowsError(try HostXMLParser.parseServerInfo(broken))
        XCTAssertThrowsError(try HostXMLParser.parseAppList(broken))
    }
}
