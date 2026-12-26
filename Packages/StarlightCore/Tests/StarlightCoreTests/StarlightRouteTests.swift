import Foundation
import XCTest
@testable import StarlightCore

private typealias Host = StarlightCore.Host

final class StarlightRouteTests: XCTestCase {
    func testURLParserParsesValidHostAndStreamLinks() throws {
        let hostURL = try XCTUnwrap(StarlightURLParser.hostURL(host: "Desk PC"))
        XCTAssertEqual(StarlightURLParser.parse(hostURL), .success(.openHost(hostQuery: "Desk PC")))

        let streamURL = try XCTUnwrap(StarlightURLParser.streamURL(host: "Desk PC", app: "Hades II"))
        XCTAssertEqual(StarlightURLParser.parse(streamURL), .success(.startStream(hostQuery: "Desk PC", appQuery: "Hades II")))

        XCTAssertEqual(
            StarlightURLParser.parse(URL(string: "https://example.com/stream?host=a&app=b")!),
            .failure(.invalidScheme)
        )
        XCTAssertEqual(
            StarlightURLParser.parse(URL(string: "starlight://stream?host=Desk")!),
            .failure(.missingApp)
        )
        XCTAssertEqual(
            StarlightURLParser.parse(URL(string: "starlight://host")!),
            .failure(.missingHost)
        )
        XCTAssertEqual(
            StarlightURLParser.parse(URL(string: "starlight://bogus?host=Desk")!),
            .failure(.unknownAction("bogus"))
        )
    }

    func testResolverAndIntentCatalogMatchHostsAndApps() {
        let desk = Host(name: "Desk PC", address: "10.0.0.10", uniqueId: "UID-DESK", isPaired: true)
        let box = Host(name: "Living Room", address: "10.0.0.20", isPaired: false)
        let apps = [StreamApp(id: 101, title: "Steam"), StreamApp(id: 102, title: "Hades II")]

        XCTAssertEqual(StarlightRouteResolver.findHost(matching: desk.id.uuidString, in: [desk, box])?.id, desk.id)
        XCTAssertEqual(StarlightRouteResolver.findHost(matching: "uid-desk", in: [desk, box])?.id, desk.id)
        XCTAssertEqual(StarlightRouteResolver.findHost(matching: "desk pc", in: [desk, box])?.id, desk.id)
        XCTAssertEqual(StarlightRouteResolver.findApp(matching: "102", in: apps)?.id, 102)
        XCTAssertEqual(StarlightRouteResolver.findApp(matching: "hades ii", in: apps)?.id, 102)

        let suggested = StarlightIntentCatalog.suggestedAppEntities(
            hosts: [box, desk],
            appsByHostID: [desk.id: apps],
            hiddenByHostID: [desk.id: [101]]
        )
        XCTAssertEqual(suggested.map(\.title), ["Hades II"])
        XCTAssertEqual(suggested.first?.hostName, "Desk PC")
    }

    @MainActor
    func testHandleRouteStartsStreamPromptsBusyAndPromptsReplacement() async throws {
        let suite = "starlight.core.route.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identity = ClientIdentityStore(ephemeral: try ClientIdentityStore.generateEphemeral())
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        let desk = Host(name: "Desk PC", address: "10.0.0.10", isPaired: true, currentGameId: 0, state: .online)
        let apps = [StreamApp(id: 101, title: "Steam"), StreamApp(id: 102, title: "Hades II")]
        store.saveHosts([desk])
        store.saveCachedApps([desk.id: apps])

        let model = AppModel(settingsStore: store, identityStore: identity)
        XCTAssertEqual(model.appsByHostID[desk.id]?.count, 2)

        let openOutcome = await model.handleRoute(.openHost(hostQuery: "Desk PC"))
        XCTAssertEqual(openOutcome, .openedHost(desk.id))
        XCTAssertEqual(model.selectedHostID, desk.id)

        let startOutcome = await model.handleRoute(.startStream(hostQuery: "Desk PC", appQuery: "Hades II"))
        XCTAssertEqual(startOutcome, .startedStream(hostID: desk.id, appID: 102))
        XCTAssertEqual(model.activeStream?.app.id, 102)

        let replaceOutcome = await model.handleRoute(.startStream(hostQuery: "Desk PC", appQuery: "Steam"))
        XCTAssertEqual(
            replaceOutcome,
            .promptedReplaceStream(currentHostName: "Desk PC", currentAppTitle: "Hades II", targetHostID: desk.id, targetAppID: 101)
        )
        XCTAssertNotNil(model.pendingRouteReplacement)

        model.activeStream = nil
        model.pendingRouteReplacement = nil
        model.hosts[0].currentGameId = 101
        let busyOutcome = await model.handleRoute(.startStream(hostQuery: "Desk PC", appQuery: "Hades II"))
        XCTAssertEqual(busyOutcome, .promptedSwitch(hostID: desk.id, runningTitle: "Steam", targetAppID: 102))
        XCTAssertNotNil(model.pendingRouteSwitch)

        let unknown = await model.handleRoute(.openHost(hostQuery: "Missing"))
        XCTAssertEqual(unknown, .unknownHost("Missing"))
        XCTAssertNotNil(model.statusNotice)
    }
}
