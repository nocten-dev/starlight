import XCTest
@testable import Starlight

final class StarlightRouteTests: XCTestCase {
    func testURLParserHandlesStreamAndHostLinksWithIDsNamesAndEncoding() throws {
        let hostID = UUID()

        let byID = try XCTUnwrap(URL(string: "starlight://stream?host=\(hostID.uuidString)&app=101&source=widget"))
        XCTAssertEqual(
            StarlightURLParser.parse(byID),
            .success(.startStream(hostQuery: hostID.uuidString, appQuery: "101"))
        )

        let byName = try XCTUnwrap(URL(string: "starlight://stream?host=Desk%20PC&app=Steam%20Big%20Picture&extra=ignored"))
        XCTAssertEqual(
            StarlightURLParser.parse(byName),
            .success(.startStream(hostQuery: "Desk PC", appQuery: "Steam Big Picture"))
        )

        let openHost = try XCTUnwrap(URL(string: "starlight://host?host=Living%20Room&tab=apps"))
        XCTAssertEqual(
            StarlightURLParser.parse(openHost),
            .success(.openHost(hostQuery: "Living Room"))
        )

        let builtStream = try XCTUnwrap(StarlightURLParser.streamURL(host: "Desk PC", app: "Hades II"))
        XCTAssertEqual(
            StarlightURLParser.parse(builtStream),
            .success(.startStream(hostQuery: "Desk PC", appQuery: "Hades II"))
        )

        let builtHost = try XCTUnwrap(StarlightURLParser.hostURL(host: hostID.uuidString))
        XCTAssertEqual(
            StarlightURLParser.parse(builtHost),
            .success(.openHost(hostQuery: hostID.uuidString))
        )
    }

    func testURLParserRejectsInvalidSchemeMissingParamsAndUnknownAction() throws {
        XCTAssertEqual(
            StarlightURLParser.parse(try XCTUnwrap(URL(string: "https://example.com/stream?host=PC&app=Steam"))),
            .failure(.invalidScheme)
        )
        XCTAssertEqual(
            StarlightURLParser.parse(try XCTUnwrap(URL(string: "starlight://stream?app=Steam"))),
            .failure(.missingHost)
        )
        XCTAssertEqual(
            StarlightURLParser.parse(try XCTUnwrap(URL(string: "starlight://stream?host=Desk%20PC"))),
            .failure(.missingApp)
        )
        XCTAssertEqual(
            StarlightURLParser.parse(try XCTUnwrap(URL(string: "starlight://host"))),
            .failure(.missingHost)
        )
        XCTAssertEqual(
            StarlightURLParser.parse(try XCTUnwrap(URL(string: "starlight://settings?host=Desk%20PC"))),
            .failure(.unknownAction("settings"))
        )
    }

    func testRouteResolverMatchesHostsAndAppsByIDAndName() {
        let host = Host(name: "Desk PC", address: "10.0.0.10", uniqueId: "HOST-ABC-01", isPaired: true)
        let other = Host(name: "Living Room", address: "10.0.0.20", uniqueId: "HOST-XYZ-02", isPaired: true)
        let hosts = [host, other]

        XCTAssertEqual(StarlightRouteResolver.findHost(matching: host.id.uuidString, in: hosts)?.id, host.id)
        XCTAssertEqual(StarlightRouteResolver.findHost(matching: "host-abc-01", in: hosts)?.id, host.id)
        XCTAssertEqual(StarlightRouteResolver.findHost(matching: "desk pc", in: hosts)?.id, host.id)
        XCTAssertEqual(StarlightRouteResolver.findHost(matching: "10.0.0.20", in: hosts)?.id, other.id)
        XCTAssertNil(StarlightRouteResolver.findHost(matching: "Nonexistent PC", in: hosts))

        let apps = [
            StreamApp(id: 101, title: "Steam Big Picture"),
            StreamApp(id: 103, title: "Hades II")
        ]
        XCTAssertEqual(StarlightRouteResolver.findApp(matching: "101", in: apps)?.id, 101)
        XCTAssertEqual(StarlightRouteResolver.findApp(matching: "hades ii", in: apps)?.id, 103)
        XCTAssertNil(StarlightRouteResolver.findApp(matching: "Portal", in: apps))
    }

    func testSettingsStorePersistsCachedApps() {
        let suite = "com.patrickhere.starlight.cachedapps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        let hostID = UUID()
        let apps = [
            StreamApp(id: 101, title: "Steam", isHDRSupported: true),
            StreamApp(id: 102, title: "Desktop", isHDRSupported: false)
        ]
        store.saveCachedApps([hostID: apps])
        XCTAssertEqual(store.loadCachedApps()[hostID], apps)
    }

    @MainActor
    func testSharedHandleRouteCoversStartBusySwitchReplaceAndUnknown() async throws {
        let suite = "com.patrickhere.starlight.routes.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        let windowA = UUID()
        let idleHost = Host(name: "Desk PC", address: "10.0.0.10", isPaired: true, currentGameId: 0, state: .online)
        let busyHost = Host(name: "Living Room", address: "10.0.0.20", isPaired: true, currentGameId: 101, state: .online)
        let unpairedHost = Host(name: "Guest PC", address: "10.0.0.30", isPaired: false, state: .online)
        store.saveHosts([idleHost, busyHost, unpairedHost])
        store.saveCachedApps([
            idleHost.id: [StreamApp(id: 101, title: "Steam"), StreamApp(id: 102, title: "Hades II")],
            busyHost.id: [StreamApp(id: 101, title: "Steam"), StreamApp(id: 103, title: "Cyberpunk 2077")]
        ])

        let model = AppModel(settingsStore: store)
        model.registerWindow(windowA)

        // Unknown host opens library with a short message, never crashes.
        let missingHost = await model.handleRoute(.openHost(hostQuery: "Missing PC"), fromWindowID: windowA)
        XCTAssertEqual(missingHost, .unknownHost("Missing PC"))
        XCTAssertTrue(model.statusNotice?.contains("Missing PC") == true)

        // Open host selects it.
        let opened = await model.handleRoute(.openHost(hostQuery: "Desk PC"), fromWindowID: windowA)
        XCTAssertEqual(opened, .openedHost(idleHost.id))
        XCTAssertEqual(model.selectedHostID, idleHost.id)

        // Unpaired host surfaces the same not-paired error as a tap.
        let unpaired = await model.handleRoute(.startStream(hostQuery: "Guest PC", appQuery: "Steam"), fromWindowID: windowA)
        XCTAssertEqual(unpaired, .notPaired(hostName: "Guest PC"))
        XCTAssertEqual(model.bannerError, .notPaired(hostName: "Guest PC"))
        model.bannerError = nil

        // Unknown app on a known host shows a short notice.
        let missingApp = await model.handleRoute(.startStream(hostQuery: "Desk PC", appQuery: "Portal"), fromWindowID: windowA)
        XCTAssertEqual(missingApp, .unknownApp(hostName: "Desk PC", appQuery: "Portal"))
        XCTAssertTrue(model.statusNotice?.contains("Portal") == true)

        // Busy host with a different app triggers the quit-and-start prompt.
        let busyOutcome = await model.handleRoute(.startStream(hostQuery: "Living Room", appQuery: "Cyberpunk 2077"), fromWindowID: windowA)
        XCTAssertEqual(busyOutcome, .promptedSwitch(hostID: busyHost.id, runningTitle: "Steam", targetAppID: 103))
        XCTAssertEqual(model.pendingSwitch?.app.id, 103)
        model.pendingSwitch = nil

        // Starting on an idle host launches the stream.
        let started = await model.handleRoute(.startStream(hostQuery: "Desk PC", appQuery: "Steam"), fromWindowID: windowA)
        XCTAssertEqual(started, .startedStream(hostID: idleHost.id, appID: 101))
        XCTAssertEqual(model.activeStream?.app.id, 101)

        // Starting another app while a stream runs triggers the one-stream replacement prompt.
        let replace = await model.handleRoute(.startStream(hostQuery: "Desk PC", appQuery: "Hades II"), fromWindowID: windowA)
        XCTAssertEqual(
            replace,
            .promptedReplaceStream(
                currentHostName: "Desk PC",
                currentAppTitle: "Steam",
                targetHostID: idleHost.id,
                targetAppID: 102
            )
        )
        XCTAssertEqual(model.pendingStreamReplacement?.targetApp.id, 102)
    }

    @MainActor
    func testLinkRoutesAskBeforeStartingAStream() async throws {
        let suite = "com.patrickhere.starlight.routes.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        let window = UUID()
        let host = Host(name: "Desk PC", address: "10.0.0.10", isPaired: true, currentGameId: 0, state: .online)
        store.saveHosts([host])
        store.saveCachedApps([host.id: [StreamApp(id: 101, title: "Steam")]])

        let model = AppModel(settingsStore: store)
        model.registerWindow(window)

        let outcome = await model.handleRoute(
            .startStream(hostQuery: "Desk PC", appQuery: "Steam"),
            fromWindowID: window,
            confirmLaunch: true
        )
        XCTAssertEqual(outcome, .promptedLaunch(hostID: host.id, appID: 101))
        XCTAssertNil(model.activeStream)
        XCTAssertEqual(model.pendingRouteLaunch?.app.id, 101)

        model.confirmPendingRouteLaunch()
        XCTAssertNil(model.pendingRouteLaunch)
        XCTAssertEqual(model.activeStream?.app.id, 101)
    }

    func testIntentCatalogLooksUpHostsAndAppsByIDAndNameAndFiltersHidden() {
        let desk = Host(name: "Desk PC", address: "10.0.0.10", isPaired: true)
        let lounge = Host(name: "Living Room", address: "10.0.0.20", isPaired: false)
        let hosts = [lounge, desk]
        let appsByHostID: [UUID: [StreamApp]] = [
            desk.id: [
                StreamApp(id: 101, title: "Steam Big Picture"),
                StreamApp(id: 102, title: "Hades II"),
                StreamApp(id: 103, title: "Secret Tool")
            ]
        ]
        let hiddenByHostID: [UUID: Set<Int>] = [desk.id: [103]]

        let suggestedHosts = StarlightIntentCatalog.suggestedHostEntities(hosts: hosts)
        XCTAssertEqual(suggestedHosts.map(\.name), ["Desk PC", "Living Room"])

        XCTAssertEqual(
            StarlightIntentCatalog.hostEntities(for: [desk.id.uuidString, "Living Room"], hosts: hosts).map(\.name),
            ["Desk PC", "Living Room"]
        )
        XCTAssertEqual(
            StarlightIntentCatalog.hostEntities(matching: "desk", hosts: hosts).map(\.name),
            ["Desk PC"]
        )

        let suggestedApps = StarlightIntentCatalog.suggestedAppEntities(
            hosts: hosts,
            appsByHostID: appsByHostID,
            hiddenByHostID: hiddenByHostID
        )
        XCTAssertEqual(suggestedApps.map(\.title), ["Hades II", "Steam Big Picture"])

        let steamID = StreamAppEntity.makeID(hostID: desk.id, appID: 101)
        XCTAssertEqual(
            StarlightIntentCatalog.appEntities(for: [steamID], hosts: hosts, appsByHostID: appsByHostID).map(\.title),
            ["Steam Big Picture"]
        )
        XCTAssertEqual(
            StarlightIntentCatalog.appEntities(
                matching: "Steam Big Picture on Desk PC",
                hosts: hosts,
                appsByHostID: appsByHostID,
                hiddenByHostID: hiddenByHostID
            ).map(\.title),
            ["Steam Big Picture"]
        )
    }
}
