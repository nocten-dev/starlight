import CoreGraphics

enum AuditScreen: Equatable {
    case inner
    case outer(bigCornersOnTop: Bool)
    case single
}

enum AuditPose: String {
    case outerLandscape
    case tent
    case flatLandscape
    case upright
    case laptop
    case book
    case landscape
    case portrait

    var hasOverlayPad: Bool {
        switch self {
        case .outerLandscape, .flatLandscape, .landscape, .portrait: return true
        case .tent, .upright, .laptop, .book: return false
        }
    }
}

struct AuditFrames {
    var window: CGRect
    var picture: CGRect
    var area: CGRect
    var rail: [String: CGRect] = [:]
    var railFloats = false
    var pad: [String: CGRect] = [:]
    var fold: CGRect?
    var nativePixels: CGSize?
    var safePixels: CGSize?
    var sentPixels: CGSize?
    var scale: CGFloat = 3
    var clearsCorners = true
}

struct AuditResult {
    var violations: [String] = []
    var notes: [String] = []
}

enum LayoutAuditRules {
    static let innerRadius: CGFloat = 55
    static let outerBigRadius: CGFloat = 59
    static let outerSmallRadius: CGFloat = 8
    static let barHeight: CGFloat = 72
    static let smallCornerIsEdgeToEdge: CGFloat = 20
    static let cornerTolerance: CGFloat = 0.75
    static let fillTolerance: CGFloat = 2
    static let alignTolerancePixels: CGFloat = 9
    static let visibleBand: CGFloat = 0.06

    static let railLabels = [
        "Show Keyboard", "Hide Keyboard", "Use Gamepad", "Use Trackpad",
        "Touch Mode: Trackpad", "Touch Mode: Touchscreen",
        "Show Performance Stats", "Hide Performance Stats", "Special Keys", "Disconnect", "Hide Rail"
    ]

    static let padLabels = [
        "L1", "L2", "R1", "R2", "L3", "R3", "Select", "Home", "Start",
        "Up", "Down", "Left", "Right", "A", "B", "X", "Y", "Thumbstick"
    ]

    static func cornerClearance(_ radius: CGFloat) -> CGFloat {
        radius * (1 - 1 / 2.0.squareRoot())
    }

    static func areaIsTopHalf(pose: AuditPose) -> Bool { pose == .upright || pose == .laptop }

    static func check(
        pose: AuditPose,
        screen: AuditScreen,
        frames f: AuditFrames,
        streamMatchesArea: Bool
    ) -> AuditResult {
        var result = AuditResult()
        let followsArea = asksForTheArea(pose: pose, screen: screen)
        rule1PictureStaysInsideTheUsableShape(pose: pose, screen: screen, frames: f, into: &result)
        rule2NothingCoversThePicture(pose: pose, frames: f, into: &result)
        rule3NoWastedSpace(frames: f, streamMatchesArea: streamMatchesArea && followsArea, into: &result)
        rule4TheStreamAsksForTheArea(pose: pose, screen: screen, frames: f, into: &result)
        return result
    }

    static func cornerViolations(of rect: CGRect, in window: CGRect, radii: (tl: CGFloat, tr: CGFloat, bl: CGFloat, br: CGFloat)) -> [String] {
        var out: [String] = []
        func check(_ name: String, radius: CGFloat, dx: CGFloat, dy: CGFloat) {
            guard radius >= smallCornerIsEdgeToEdge, dx < radius, dy < radius else { return }
            let distance = (((radius - dx) * (radius - dx)) + ((radius - dy) * (radius - dy))).squareRoot()
            if distance > radius + cornerTolerance {
                out.append("picture runs into the \(name) corner (\(Int(radius))pt radius): its corner sits \(fmt(dx)) x \(fmt(dy)) from the screen corner, needs \(fmt(cornerClearance(radius))) each way")
            }
        }
        check("top left", radius: radii.tl, dx: rect.minX - window.minX, dy: rect.minY - window.minY)
        check("top right", radius: radii.tr, dx: window.maxX - rect.maxX, dy: rect.minY - window.minY)
        check("bottom left", radius: radii.bl, dx: rect.minX - window.minX, dy: window.maxY - rect.maxY)
        check("bottom right", radius: radii.br, dx: window.maxX - rect.maxX, dy: window.maxY - rect.maxY)
        return out
    }

    static func rule1PictureStaysInsideTheUsableShape(pose: AuditPose, screen: AuditScreen, frames f: AuditFrames, into result: inout AuditResult) {
        let p = f.picture
        let w = f.window
        if p.width < 1 || p.height < 1 {
            result.violations.append("rule 1: the picture is empty \(fmt(p))")
            return
        }
        if p.minX < w.minX - 1 || p.minY < w.minY - 1 || p.maxX > w.maxX + 1 || p.maxY > w.maxY + 1 {
            result.violations.append("rule 1: picture \(fmt(p)) leaves the window \(fmt(w))")
        }
        switch f.clearsCorners ? screen : .single {
        case .inner:
            let r = innerRadius
            result.violations += cornerViolations(of: p, in: w, radii: (r, r, r, r)).map { "rule 1: " + $0 }
        case .outer(let bigOnTop):
            let big = outerBigRadius
            let small = outerSmallRadius
            let radii = bigOnTop ? (tl: big, tr: big, bl: small, br: small) : (tl: small, tr: small, bl: big, br: big)
            result.violations += cornerViolations(of: p, in: w, radii: radii).map { "rule 1: " + $0 }
            let bar = bigOnTop
                ? CGRect(x: w.minX, y: w.minY, width: w.width, height: barHeight)
                : CGRect(x: w.minX, y: w.maxY - barHeight, width: w.width, height: barHeight)
            let overlap = p.intersection(bar)
            if !overlap.isNull, overlap.height > 1 {
                result.violations.append("rule 1: picture \(fmt(p)) reaches into the camera bar \(fmt(bar)) on the \(bigOnTop ? "top" : "bottom") (big corners \(bigOnTop ? "top" : "bottom"))")
            }
            if small < smallCornerIsEdgeToEdge {
                result.notes.append("outer small corners (\(Int(small))pt) are exempt: the picture runs edge to edge on the side without the bar")
            }
        case .single:
            if !f.clearsCorners {
                result.notes.append("whole screen: the picture runs into the corners and under the camera bar on purpose")
            }
        }
        if pose == .book {
            result.notes.append("book spans the fold gap by design (the picture sits between the two pad columns)")
        } else if let fold = f.fold, fold.width > 0, fold.height > 0 {
            let overlap = p.intersection(fold)
            if !overlap.isNull, overlap.width > 0.5, overlap.height > 0.5 {
                result.violations.append("rule 1: picture \(fmt(p)) covers the fold gap \(fmt(fold))")
            }
        }
    }

    static func rule2NothingCoversThePicture(pose: AuditPose, frames f: AuditFrames, into result: inout AuditResult) {
        let p = f.picture.insetBy(dx: 0.5, dy: 0.5)
        guard p.width > 0, p.height > 0 else { return }
        if !f.clearsCorners || f.railFloats, f.rail.values.contains(where: { $0.intersects(p) }) {
            result.notes.append("rail floats over the picture in \(pose.rawValue) (\(f.railFloats ? "auto-hide" : "whole screen"))")
        } else {
            for (label, frame) in f.rail where frame.intersects(p) {
                result.violations.append("rule 2: rail button \(label) \(fmt(frame)) covers the picture \(fmt(f.picture))")
            }
        }
        if pose.hasOverlayPad {
            result.notes.append("pad over the picture allowed in \(pose.rawValue) (overlay layout)")
        } else {
            for (label, frame) in f.pad where frame.intersects(p) {
                result.violations.append("rule 2: pad button \(label) \(fmt(frame)) covers the picture \(fmt(f.picture))")
            }
        }
        for (railLabel, railFrame) in f.rail {
            for (padLabel, padFrame) in f.pad where railFrame.insetBy(dx: 0.5, dy: 0.5).intersects(padFrame.insetBy(dx: 0.5, dy: 0.5)) {
                result.violations.append("rule 2: rail button \(railLabel) \(fmt(railFrame)) sits on pad button \(padLabel) \(fmt(padFrame))")
            }
        }
    }

    static func rule3NoWastedSpace(frames f: AuditFrames, streamMatchesArea: Bool, into result: inout AuditResult) {
        let p = f.picture
        let a = f.area
        guard a.width > 0, a.height > 0 else {
            result.violations.append("rule 3: the area is empty \(fmt(a))")
            return
        }
        let t = fillTolerance
        if p.minX < a.minX - t || p.minY < a.minY - t || p.maxX > a.maxX + t || p.maxY > a.maxY + t {
            result.violations.append("rule 3: picture \(fmt(p)) sticks out of its area \(fmt(a))")
        }
        let fillsWidth = abs(p.width - a.width) <= t
        let fillsHeight = abs(p.height - a.height) <= t
        if streamMatchesArea {
            let box = askedBox(for: a)
            if abs(p.width - box.width) > t || abs(p.height - box.height) > t || abs(p.minY - box.minY) > t {
                result.violations.append("rule 3: the stream has the shape it asked for but picture \(fmt(p)) does not fill \(fmt(box)) (band \(fmt(box.width - p.width)) x \(fmt(box.height - p.height)))")
            }
        } else if !(fillsWidth || fillsHeight) {
            result.violations.append("rule 3: picture \(fmt(p)) fills neither width nor height of its area \(fmt(a))")
        }
    }

    static let streamAspectRange: ClosedRange<CGFloat> = (6.0 / 5.0)...(21.0 / 9.0)

    // the size a stream asks for is the area, as a landscape box pinned to its top when the area is too narrow or too wide
    static func askedBox(for a: CGRect) -> CGRect {
        guard a.width > 0, a.height > 0 else { return a }
        let aspect = a.width / a.height
        if aspect < streamAspectRange.lowerBound {
            return CGRect(x: a.minX, y: a.minY, width: a.width, height: a.width / streamAspectRange.lowerBound)
        }
        if aspect > streamAspectRange.upperBound {
            let width = a.height * streamAspectRange.upperBound
            return CGRect(x: a.midX - width / 2, y: a.minY, width: width, height: a.height)
        }
        return a
    }

    // a phone or ipad held upright asks for its window turned landscape, the way games run, and letterboxes it
    static func asksForTheArea(pose: AuditPose, screen: AuditScreen) -> Bool {
        !(screen == .single && pose == .portrait)
    }

    static func rule4TheStreamAsksForTheArea(pose: AuditPose, screen: AuditScreen, frames f: AuditFrames, into result: inout AuditResult) {
        let boxPixels: CGSize
        if asksForTheArea(pose: pose, screen: screen) {
            let box = askedBox(for: f.area)
            boxPixels = CGSize(width: box.width * f.scale, height: box.height * f.scale)
        } else {
            let w = f.window.width * f.scale
            let h = f.window.height * f.scale
            boxPixels = CGSize(width: max(w, h), height: min(w, h))
        }
        guard let sent = f.sentPixels else {
            result.violations.append("rule 4: no stream start size for \(pose.rawValue)")
            return
        }
        if abs(sent.width - boxPixels.width) > alignTolerancePixels || abs(sent.height - boxPixels.height) > alignTolerancePixels {
            result.violations.append("rule 4: a stream started in \(pose.rawValue) asks for \(Int(sent.width))x\(Int(sent.height)) px but the picture area is \(Int(boxPixels.width))x\(Int(boxPixels.height)) px")
        }
    }

    // fit drops a band as tall as the corner radius under the two curved top corners, whole screen keeps the full half
    static func deckAreaExtents(pose: AuditPose, frames f: AuditFrames, foldTopEdge: CGFloat) -> [String] {
        guard areaIsTopHalf(pose: pose) else { return [] }
        let band = f.clearsCorners ? innerRadius : 0
        let a = f.area
        var out: [String] = []
        if abs(a.minX - f.window.minX) > 1.5 || abs(a.maxX - f.window.maxX) > 1.5 {
            out.append("rule 1: the \(pose.rawValue) area \(fmt(a)) is not the full window width")
        }
        if abs(a.minY - (f.window.minY + band)) > 1.5 {
            out.append("rule 3: the \(pose.rawValue) area \(fmt(a)) does not start \(fmt(band)) below the top edge")
        }
        if abs(a.maxY - foldTopEdge) > 1.5 {
            out.append("rule 3: the \(pose.rawValue) area \(fmt(a)) stops \(fmt(foldTopEdge - a.maxY)) short of the fold edge at \(fmt(foldTopEdge))")
        }
        return out
    }

    static func expectsRestartOffer(frames f: AuditFrames) -> Bool? {
        let a = f.area.width * f.area.height
        guard a > 0 else { return nil }
        let band = 1 - (f.picture.width * f.picture.height) / a
        if band > visibleBand + 0.03 { return true }
        if band < visibleBand - 0.03 { return false }
        return nil
    }

    static func fmt(_ value: CGFloat) -> String { String(format: "%.1f", value) }

    static func fmt(_ rect: CGRect) -> String {
        "[\(fmt(rect.minX)),\(fmt(rect.minY)) \(fmt(rect.width))x\(fmt(rect.height))]"
    }
}
