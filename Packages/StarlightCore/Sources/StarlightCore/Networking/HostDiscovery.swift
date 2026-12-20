import dnssd
import Foundation
import Network
import Observation

@MainActor
@Observable
public final class HostDiscovery {
    public private(set) var discoveredHosts: [DiscoveredHost] = []
    public private(set) var isSearching = false

    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "com.patrickhere.starlight.mdns")
    private var resolvedByKey: [String: DiscoveredHost] = [:]

    public init() {}

    public func start() {
        guard browser == nil else { return }
        let descriptor = NWBrowser.Descriptor.bonjour(type: "_nvstream._tcp", domain: "local.")
        let params = NWParameters()
        params.includePeerToPeer = false

        let newBrowser = NWBrowser(for: descriptor, using: params)
        newBrowser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isSearching = true
                case .failed, .cancelled:
                    self.isSearching = false
                default:
                    break
                }
            }
        }

        newBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            let endpoints = results.map(\.endpoint)
            Task { @MainActor [weak self] in
                self?.handleBrowseResults(endpoints)
            }
        }

        browser = newBrowser
        newBrowser.start(queue: queue)
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        isSearching = false
    }

    private func handleBrowseResults(_ endpoints: [NWEndpoint]) {
        var activeKeys = Set<String>()

        for endpoint in endpoints {
            guard case let .service(name, type, domain, _) = endpoint else { continue }
            let key = "\(name).\(type).\(domain)"
            activeKeys.insert(key)

            if resolvedByKey[key] == nil {
                // Seed with an mDNS fallback until SRV resolution returns the exact hostname and port.
                let sanitized = name.replacingOccurrences(of: " ", with: "-")
                resolvedByKey[key] = DiscoveredHost(
                    id: key,
                    name: name,
                    address: "\(sanitized).local",
                    port: 47989
                )
                resolveService(key: key, name: name, type: type, domain: domain)
            }
        }

        resolvedByKey = resolvedByKey.filter { activeKeys.contains($0.key) }
        discoveredHosts = resolvedByKey.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func resolveService(key: String, name: String, type: String, domain: String) {
        let queue = self.queue
        Task.detached { [weak self] in
            guard let resolved = await DNSSDResolver.resolve(name: name, type: type, domain: domain, queue: queue) else {
                return
            }
            await MainActor.run { [weak self] in
                guard let self, self.resolvedByKey[key] != nil else { return }
                self.resolvedByKey[key] = DiscoveredHost(
                    id: key,
                    name: name,
                    address: resolved.host,
                    port: resolved.port
                )
                self.discoveredHosts = self.resolvedByKey.values.sorted {
                    $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
            }
        }
    }
}

private enum DNSSDResolver {
    struct ResolvedService: Sendable {
        let host: String
        let port: Int
    }

    static func resolve(
        name: String,
        type: String,
        domain: String,
        queue: DispatchQueue
    ) async -> ResolvedService? {
        await withCheckedContinuation { continuation in
            final class Box: @unchecked Sendable {
                var continuation: CheckedContinuation<ResolvedService?, Never>?
                var serviceRef: DNSServiceRef?
                var retainedHandle: Unmanaged<Box>?
                var completed = false

                func finish(_ result: ResolvedService?) {
                    guard !completed else { return }
                    completed = true
                    if let ref = serviceRef {
                        DNSServiceRefDeallocate(ref)
                        serviceRef = nil
                    }
                    continuation?.resume(returning: result)
                    continuation = nil
                    retainedHandle?.release()
                    retainedHandle = nil
                }
            }

            let box = Box()
            box.continuation = continuation
            let retained = Unmanaged.passRetained(box)
            box.retainedHandle = retained
            let context = retained.toOpaque()

            let callback: DNSServiceResolveReply = { _, _, _, errorCode, _, hostTarget, port, _, _, ctx in
                guard let ctx else { return }
                let box = Unmanaged<Box>.fromOpaque(ctx).takeUnretainedValue()
                guard errorCode == kDNSServiceErr_NoError, let hostTarget else {
                    box.finish(nil)
                    return
                }
                var hostName = String(cString: hostTarget)
                if hostName.hasSuffix(".") {
                    hostName.removeLast()
                }
                let hostPort = Int(UInt16(bigEndian: port))
                box.finish(ResolvedService(host: hostName, port: hostPort > 0 ? hostPort : 47989))
            }

            var ref: DNSServiceRef?
            let err = DNSServiceResolve(&ref, 0, 0, name, type, domain, callback, context)
            guard err == kDNSServiceErr_NoError, let serviceRef = ref else {
                box.finish(nil)
                return
            }

            box.serviceRef = serviceRef
            DNSServiceSetDispatchQueue(serviceRef, queue)

            queue.asyncAfter(deadline: .now() + 3.0) {
                box.finish(nil)
            }
        }
    }
}
