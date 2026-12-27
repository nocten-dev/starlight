import Foundation
import GameController

enum LibraryMove: Equatable, Sendable {
    case up, down, left, right
}

enum LibraryCommand: Equatable, Sendable {
    case move(LibraryMove)
    case activate
    case dismiss
}

enum LibraryGridNavigation {
    static func index(after move: LibraryMove, from current: Int, count: Int, columns: Int) -> Int {
        guard count > 0 else { return 0 }
        let columns = max(1, columns)
        let current = min(max(current, 0), count - 1)
        let column = current % columns
        switch move {
        case .left:
            return column > 0 ? current - 1 : current
        case .right:
            return column < columns - 1 && current + 1 < count ? current + 1 : current
        case .up:
            return current >= columns ? current - columns : current
        case .down:
            if current + columns < count { return current + columns }
            // the row below is short: land on its last tile instead of doing nothing
            let lastRow = (count - 1) / columns
            return current / columns < lastRow ? count - 1 : current
        }
    }

    struct Outcome: Equatable {
        var focus: Int?
        var launch: Int?
    }

    /// The first move or A press only shows the highlight, so a stray press never starts a stream.
    static func apply(
        _ command: LibraryCommand,
        focus: Int?,
        count: Int,
        columns: Int,
        startIndex: Int? = nil
    ) -> Outcome {
        guard count > 0 else { return Outcome(focus: nil, launch: nil) }
        let focus = focus.flatMap { $0 < count ? $0 : nil }
        switch command {
        case .dismiss:
            return Outcome(focus: nil, launch: nil)
        case .move(let move):
            guard let focus else { return Outcome(focus: start(startIndex, count: count), launch: nil) }
            return Outcome(focus: index(after: move, from: focus, count: count, columns: columns), launch: nil)
        case .activate:
            guard let focus else { return Outcome(focus: start(startIndex, count: count), launch: nil) }
            return Outcome(focus: focus, launch: focus)
        }
    }

    private static func start(_ startIndex: Int?, count: Int) -> Int {
        guard let startIndex, startIndex >= 0, startIndex < count else { return 0 }
        return startIndex
    }
}

struct LibraryPadSnapshot: Equatable, Sendable {
    var dpadX: Float = 0
    var dpadY: Float = 0
    var stickX: Float = 0
    var stickY: Float = 0
    var confirm = false
    var back = false

    var direction: LibraryMove? {
        let threshold = LibraryInputInterpreter.stickThreshold
        let (x, y) = max(abs(dpadX), abs(dpadY)) >= threshold ? (dpadX, dpadY) : (stickX, stickY)
        guard max(abs(x), abs(y)) >= threshold else { return nil }
        if abs(x) > abs(y) {
            return x > 0 ? .right : .left
        }
        return y > 0 ? .up : .down
    }
}

struct LibraryInputInterpreter {
    static let stickThreshold: Float = 0.5
    static let initialRepeatDelay: TimeInterval = 0.4
    static let repeatInterval: TimeInterval = 0.12

    private var heldMove: LibraryMove?
    private var nextRepeat: TimeInterval = 0
    private var lastButtons: (confirm: Bool, back: Bool)?

    mutating func commands(for pad: LibraryPadSnapshot, at time: TimeInterval) -> [LibraryCommand] {
        var out: [LibraryCommand] = []
        let move = pad.direction
        if move != heldMove {
            heldMove = move
            if let move {
                out.append(.move(move))
                nextRepeat = time + Self.initialRepeatDelay
            }
        } else if let move, time >= nextRepeat {
            out.append(.move(move))
            nextRepeat = time + Self.repeatInterval
        }

        // buttons already held when polling starts (say, from ending a stream) are not presses
        if let last = lastButtons {
            if pad.confirm && !last.confirm { out.append(.activate) }
            if pad.back && !last.back { out.append(.dismiss) }
        }
        lastButtons = (pad.confirm, pad.back)
        return out
    }
}

@MainActor
@Observable
final class LibraryControllerPoller {
    private(set) var queued: [LibraryCommand] = []
    private(set) var hasController = !GCController.controllers().isEmpty
    @ObservationIgnored var swapConfirmAndBack = false

    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var interpreter = LibraryInputInterpreter()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func drain() -> [LibraryCommand] {
        defer { queued.removeAll() }
        return queued
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controllersChanged() }
            })
        }
        updateTimer()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        queued.removeAll()
        updateTimer()
    }

    private func controllersChanged() {
        updateTimer()
        hasController = !GCController.controllers().isEmpty
    }

    // polls only while the library is in charge and a pad is connected, so a stream never pays for it
    private func updateTimer() {
        let wanted = isRunning && GCController.controllers().contains { $0.extendedGamepad != nil }
        if wanted, timer == nil {
            interpreter = LibraryInputInterpreter()
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !wanted, let timer {
            timer.invalidate()
            self.timer = nil
        }
    }

    private func tick() {
        let pads = GCController.controllers().compactMap(\.extendedGamepad)
        guard !pads.isEmpty else { return }
        var snapshot = LibraryPadSnapshot()
        for pad in pads {
            let candidate = LibraryPadSnapshot(
                dpadX: pad.dpad.xAxis.value,
                dpadY: pad.dpad.yAxis.value,
                stickX: pad.leftThumbstick.xAxis.value,
                stickY: pad.leftThumbstick.yAxis.value
            )
            if snapshot.direction == nil, candidate.direction != nil {
                snapshot.dpadX = candidate.dpadX
                snapshot.dpadY = candidate.dpadY
                snapshot.stickX = candidate.stickX
                snapshot.stickY = candidate.stickY
            }
            let confirm = swapConfirmAndBack ? pad.buttonB : pad.buttonA
            let back = swapConfirmAndBack ? pad.buttonA : pad.buttonB
            snapshot.confirm = snapshot.confirm || confirm.isPressed
            snapshot.back = snapshot.back || back.isPressed
        }
        let commands = interpreter.commands(for: snapshot, at: ProcessInfo.processInfo.systemUptime)
        if !commands.isEmpty {
            queued.append(contentsOf: commands)
        }
    }
}
