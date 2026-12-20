import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
@Observable
public final class PairingAttemptController {
    public enum Phase: Equatable {
        case waitingForHost
        case paired
        case failed(String)
    }

    public typealias PairAction = @Sendable (Host, String) async throws -> PairingOutcome

    public private(set) var pin: String
    public private(set) var phase: Phase = .waitingForHost
    public private(set) var attemptCount = 0
    public private(set) var successCount = 0
    public private(set) var errorCount = 0

    @ObservationIgnored private let host: Host
    @ObservationIgnored private let pair: PairAction
    @ObservationIgnored private let makePIN: () -> String
    @ObservationIgnored private let onPaired: @MainActor (PairingOutcome) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var sceneActive = true
    @ObservationIgnored private var leftForegroundDuringAttempt = false
    @ObservationIgnored private var restartWhenActive = false

    public init(
        host: Host,
        makePIN: @escaping () -> String = PairingCrypto.generatePIN,
        pair: @escaping PairAction,
        onPaired: @escaping @MainActor (PairingOutcome) -> Void
    ) {
        self.host = host
        self.makePIN = makePIN
        self.pair = pair
        self.onPaired = onPaired
        self.pin = makePIN()
    }

    public var isAttempting: Bool { task != nil }

    public func start() {
        run()
    }

    public func retry() {
        guard task == nil else { return }
        run()
    }

    public func newPIN() {
        guard task == nil else { return }
        pin = makePIN()
        run()
    }

    public func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        restartWhenActive = false
    }

    public func setSceneActive(_ active: Bool) {
        sceneActive = active
        if !active {
            if task != nil { leftForegroundDuringAttempt = true }
            return
        }
        if restartWhenActive, task == nil {
            run()
        }
    }

    private func run() {
        guard task == nil else { return }
        phase = .waitingForHost
        restartWhenActive = false
        leftForegroundDuringAttempt = !sceneActive
        attemptCount += 1
        generation += 1
        let token = generation
        let host = host
        let pin = pin
        let pair = pair

        task = Task { [weak self] in
            do {
                let outcome = try await pair(host, pin)
                self?.finish(token: token, result: .success(outcome))
            } catch {
                self?.finish(token: token, result: .failure(error))
            }
        }
    }

    private func finish(token: Int, result: Result<PairingOutcome, Error>) {
        guard token == generation else { return }
        task = nil

        switch result {
        case .success(let outcome):
            onPaired(outcome)
            phase = .paired
            successCount += 1
        case .failure(let error):
            if error is CancellationError { return }
            if let streamError = error as? StreamError, streamError == .cancelled { return }

            if leftForegroundDuringAttempt {
                leftForegroundDuringAttempt = false
                if sceneActive {
                    run()
                } else {
                    restartWhenActive = true
                    phase = .waitingForHost
                }
                return
            }

            if let streamError = error as? StreamError {
                phase = .failed(streamError.localizedDescription)
            } else {
                phase = .failed("Pairing failed. Check that the host is reachable and try again.")
            }
            errorCount += 1
        }
    }
}

public enum BackgroundExecution {
    public static func run<T: Sendable>(_ name: String, _ body: @Sendable () async throws -> T) async throws -> T {
        let holder = await MainActor.run { BackgroundTaskHolder(name: name) }
        do {
            let value = try await body()
            await holder.end()
            return value
        } catch {
            await holder.end()
            throw error
        }
    }

    @MainActor
    public static func begin(name: String) -> BackgroundTaskHolder {
        BackgroundTaskHolder(name: name)
    }
}

@MainActor
public final class BackgroundTaskHolder {
    #if canImport(UIKit)
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    public init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    public func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
    #else
    private var activity: NSObjectProtocol?

    public init(name: String) {
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: name)
    }

    public func end() {
        guard let token = activity else { return }
        ProcessInfo.processInfo.endActivity(token)
        activity = nil
    }
    #endif
}
