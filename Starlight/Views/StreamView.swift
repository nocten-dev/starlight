import SwiftUI

struct StreamView: View {
    let context: ActiveStreamContext
    @Bindable var model: AppModel
    var onClose: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var session: MoonlightSession?
    @State private var showStatsOverlay: Bool
    @State private var scalingMode: VideoScalingMode
    @State private var touchMode: TouchInputMode
    @State private var showSoftwareKeyboard = false
    @State private var hasStarted = false
    @State private var leaving = false
    @State private var bigCornersOnTop = false
    @State private var railRevealedByTouch = false
    @State private var railDimTask: Task<Void, Never>?
    @State private var railTucked = false
    @State private var railTuckTask: Task<Void, Never>?
    @State private var railHandleShown = false
    @State private var railFloatsNow = false
    @State private var hinge: DeviceHinge?
    @State private var hingeReported = false
    @State private var pose: StreamPose = .overlay
    @State private var deckMode: StreamDeckMode = .gamepad
    @State private var activePresetKey: DuoPosePresetKey?
    @State private var lastRestoredDeckMode: StreamDeckMode?
    @State private var lastRestoredTouchMode: TouchInputMode?
    @State private var isEditingControls = false
    @State private var wasInputCapturedBeforeEditing = true

    init(context: ActiveStreamContext, model: AppModel, onClose: @escaping () -> Void = {}) {
        self.context = context
        self.model = model
        self.onClose = onClose
        self._showStatsOverlay = State(initialValue: model.settings.showStatsOverlay)
        self._scalingMode = State(initialValue: model.settings.videoScaling)
        self._touchMode = State(initialValue: model.settings.touchMode)
    }

    private func closeStream() {
        railDimTask?.cancel()
        railTuckTask?.cancel()
        onClose()
        dismiss()
    }

    private func revealRailTemporarily() {
        guard model.settings.railMode == .autoHide else { return }
        railRevealedByTouch = true
        railDimTask?.cancel()
        railDimTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            railRevealedByTouch = false
        }
    }

    static let railTuckDelay: Duration = .seconds(30)

    private func scheduleRailTuck() {
        railTuckTask?.cancel()
        railTuckTask = Task {
            try? await Task.sleep(for: Self.railTuckDelay)
            guard !Task.isCancelled else { return }
            tuckRail()
        }
    }

    // the handle shows for a moment so the swipe back in is easy to find
    private func tuckRail() {
        guard !railTucked else { return }
        railTuckTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { railTucked = true }
        railHandleShown = true
        railTuckTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { railHandleShown = false }
        }
    }

    private func untuckRail() {
        railHandleShown = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { railTucked = false }
        scheduleRailTuck()
    }

    // the stream asks for the area of the pose the phone is in right now, read from the geometry so it is right before the first frame
    private func streamRequest(in proxy: GeometryProxy) -> (metrics: StreamSceneMetrics, fold: StreamFold?, pose: StreamPose, wholeScreen: Bool) {
        let metrics = StreamSceneMetrics(
            sizeInsideSafeArea: proxy.size,
            safeAreaInsets: proxy.safeAreaInsets,
            scale: displayScale
        )
        let fold = fold(in: proxy)
        let window = CGSize(width: metrics.nativePixels.width / displayScale, height: metrics.nativePixels.height / displayScale)
        let livePose = StreamPoseResolver.resolve(
            StreamPoseInputs(
                size: window,
                hingeStatus: StreamHingeStatus(hinge?.status),
                hingeAngle: hinge?.angle.radians ?? 0,
                fold: fold
            ),
            previous: pose
        )
        let key = DuoPosePresetKey.resolve(
            pose: livePose,
            screen: model.hasHinge ? StreamScreen.classify(nativePixels: metrics.nativePixels) : nil,
            hasHinge: model.hasHinge,
            size: window
        )
        let wholeScreen = DuoPosePresetPolicy.wholeScreen(for: key, presets: model.settings.duoPosePresets)
        return (metrics, fold, livePose, wholeScreen)
    }

    private func streamSizes(in proxy: GeometryProxy) -> StreamSizes {
        let request = streamRequest(in: proxy)
        return model.streamSizes(for: request.metrics, fold: request.fold, pose: request.pose, wholeScreen: request.wholeScreen)
    }

    private func fold(in proxy: GeometryProxy) -> StreamFold? {
        StreamPoseInputs(proxy: proxy, hinge: hinge).fold.map {
            StreamFold(
                frame: $0.frame.offsetBy(dx: proxy.safeAreaInsets.leading, dy: proxy.safeAreaInsets.top),
                isActive: $0.isActive
            )
        }
    }

    private func restartAtCurrentSize(session: MoonlightSession, proxy: GeometryProxy) -> (() -> Void)? {
        guard session.state == .streaming else { return nil }
        let request = streamRequest(in: proxy)
        guard let plan = model.restartPlan(
            metrics: request.metrics,
            fold: request.fold,
            pose: request.pose,
            wholeScreen: request.wholeScreen,
            streamWidth: session.stats.width,
            streamHeight: session.stats.height
        ) else { return nil }
        return {
            session.restart(settings: plan.settings, nativeSize: plan.sizes.nativeForStream, safeAreaSize: plan.sizes.safePixelSize)
        }
    }

    @ViewBuilder
    private func auditProbe(
        pose: StreamPose,
        frames: StreamPoseFrames,
        inputs: StreamPoseInputs,
        railVisible: Bool,
        railFloats: Bool,
        session: MoonlightSession,
        sizes: StreamSizes
    ) -> some View {
        #if DEBUG
        if model.demoStream {
            let native = sizes.nativeForStream
            let safe = sizes.safePixelSize
            let streamSettings = model.settingsForStream(nativePixels: sizes.pixelSize)
            let request = streamSettings.dimensions(nativeSize: native, safeAreaSize: safe)
            let sent = CGSize(width: request.width, height: request.height)
            let fold = inputs.fold.map {
                "\(Int($0.frame.minX.rounded())),\(Int($0.frame.minY.rounded())),\(Int($0.frame.width.rounded())),\(Int($0.frame.height.rounded())),\($0.isActive ? 1 : 0)"
            } ?? "none"
            let screen = inputs.camera?.screen?.rawValue ?? "single"
            StreamAuditProbe(
                area: frames.pictureArea,
                state: "pose=\(pose) screen=\(screen) shape=\(streamSettings.shape.rawValue) native=\(Int(native.width))x\(Int(native.height)) safe=\(Int(safe.width))x\(Int(safe.height)) fold=\(fold) sent=\(Int(sent.width))x\(Int(sent.height)) rail=\(railVisible ? 1 : 0) railFloats=\(railFloats ? 1 : 0) bigTop=\(bigCornersOnTop ? 1 : 0) stream=\(session.stats.width)x\(session.stats.height)"
            )
        }
        #endif
    }

    private func disconnect(_ session: MoonlightSession) {
        guard !leaving else { return }
        leaving = true
        session.disconnect()
        model.clearEndedStream(id: context.id)
        closeStream()
    }

    private func quitAndDisconnect(_ session: MoonlightSession) {
        Task {
            let err = await session.quitAppAndDisconnect()
            if let err {
                model.bannerError = err
            }
            if model.demoMode { model.markRunning(hostID: context.host.id, appID: 0) }
            await model.refreshHost(context.host.id)
            model.clearEndedStream(id: context.id)
            closeStream()
        }
    }

    private func quitRunningAndClose(_ session: MoonlightSession) {
        guard !leaving else { return }
        leaving = true
        session.disconnect()
        Task {
            await model.quitRunningApp(on: context.host)
            await model.refreshHost(context.host.id)
            model.clearEndedStream(id: context.id)
            closeStream()
        }
    }

    private func blockedByRunningTitle(_ session: MoonlightSession) -> String? {
        guard case .ended(let error) = session.state else { return nil }
        let host = model.hosts.first(where: { $0.id == context.host.id })
        guard RunningSessionPolicy.isBlockedByRunningSession(error: error, host: host), let host else { return nil }
        return RunningSessionPolicy.runningTitle(host: host, apps: model.appsByHostID[host.id] ?? []) ?? "another app"
    }

    private func beginEditingControls(_ session: MoonlightSession) {
        guard !isEditingControls else { return }
        wasInputCapturedBeforeEditing = session.isInputCaptured
        showSoftwareKeyboard = false
        deckMode = .gamepad
        session.setInputCaptured(false)
        isEditingControls = true
    }

    private func endEditingControls(_ session: MoonlightSession) {
        guard isEditingControls else { return }
        isEditingControls = false
        if wasInputCapturedBeforeEditing {
            session.setInputCaptured(true)
        }
    }

    private func editorAvoidRects(inputs: StreamPoseInputs, poseFrames: StreamPoseFrames) -> [CGRect] {
        var rects: [CGRect] = []
        if let fold = inputs.fold, fold.isActive, fold.frame.width > 0, fold.frame.height > 0 {
            rects.append(fold.frame)
        }
        if let rail = poseFrames.rail, rail.intersects(poseFrames.controls) {
            rects.append(rail)
        }
        return rects
    }

    @ViewBuilder
    private func gamepadControls(
        _ session: MoonlightSession,
        pose: StreamPose,
        width: CGFloat,
        shape: OnScreenControlLayoutShape
    ) -> some View {
        let style = padStyle(pose: pose, width: width)
        if !isEditingControls,
           session.backgroundMode == .foreground,
           let level = StreamControlsPolicy.gamepadLevel(
            pose: pose,
            setting: model.settings.onScreenControls,
            streaming: session.state == .streaming,
            controllerCount: session.connectedControllerCount
        ) {
            OnScreenControlsView(
                level: level,
                style: style,
                savedLayout: model.settings.controlLayoutConfig.layout(for: shape),
                opacity: model.settings.controlLayoutConfig.opacity,
                swapABXY: model.settings.swapABXYButtons,
                gamepad: session.onScreenGamepad
            )
        }
    }

    private func padStyle(pose: StreamPose, width: CGFloat) -> OnScreenControlsStyle {
        switch pose {
        case .upright, .laptop: return .portraitDeck
        case .book: return .splitColumns(columnWidth: StreamBookMetrics.columnWidth(forWidth: width))
        case .overlay, .tent: return .overlay
        }
    }

    @ViewBuilder
    private func streamControlsContent(
        session: MoonlightSession,
        activePose: StreamPose,
        usesDeck: Bool,
        railVisible: Bool,
        availableModes: [StreamDeckMode],
        width: CGFloat,
        layoutShape: OnScreenControlLayoutShape
    ) -> some View {
        if usesDeck {
            StreamControlDeck(
                mode: $deckMode,
                showSoftwareKeyboard: $showSoftwareKeyboard,
                stats: session.stats,
                availableModes: availableModes,
                showsCornerToggle: !railVisible,
                gamepad: {
                    gamepadControls(session, pose: activePose, width: width, shape: layoutShape)
                },
                trackpad: {
                    trackpadSurface(session)
                }
            )
        } else if activePose == .book && model.hasHinge {
            StreamBookDeck(
                columnWidth: StreamBookMetrics.columnWidth(forWidth: width),
                stats: session.stats,
                availableModes: availableModes,
                mode: $deckMode,
                showSoftwareKeyboard: $showSoftwareKeyboard,
                gamepad: {
                    gamepadControls(session, pose: activePose, width: width, shape: layoutShape)
                },
                trackpad: {
                    trackpadSurface(session)
                }
            )
        } else if activePose == .tent && model.hasHinge {
            StreamTentExtrasOverlay(
                stats: session.stats,
                mode: deckMode,
                showSoftwareKeyboard: $showSoftwareKeyboard
            )
        } else {
            gamepadControls(session, pose: activePose, width: width, shape: layoutShape)
        }
    }

    @ViewBuilder
    private func tentSwitcherOverlay(
        activePose: StreamPose,
        railVisible: Bool,
        railRect: CGRect?,
        windowSize: CGSize,
        availableModes: [StreamDeckMode]
    ) -> some View {
        if activePose == .tent,
           model.hasHinge,
           railVisible,
           !isEditingControls,
           let railRect,
           !availableModes.isEmpty {
            let switcherWidth: CGFloat = 116
            let switcherHeight: CGFloat = 42
            let preferredX = railRect.maxX + 12
            let maxX = max(preferredX, windowSize.width - 20 - switcherWidth)
            let x = min(preferredX, maxX)
            let y = railRect.midY - switcherHeight / 2

            StreamDeckSwitcher(
                modes: availableModes,
                selection: Binding(
                    get: { deckMode },
                    set: { newMode in
                        revealRailTemporarily()
                        deckMode = newMode
                    }
                ),
                compact: true
            )
            .frame(width: switcherWidth, height: switcherHeight)
            .position(x: x + switcherWidth / 2, y: y + switcherHeight / 2)
        }
    }

    private func videoAspect(_ session: MoonlightSession) -> CGFloat {
        #if DEBUG
        if model.demoStream { return model.demoVideoAspect }
        #endif
        let width = session.stats.width
        let height = session.stats.height
        return width > 0 && height > 0 ? CGFloat(width) / CGFloat(height) : 16.0 / 9.0
    }

    private func trackpadSurface(_ session: MoonlightSession) -> some View {
        TouchMouseInputView(
            isEnabled: session.state == .streaming && !isEditingControls && session.backgroundMode == .foreground,
            touchMode: .trackpad,
            scalingMode: scalingMode,
            videoSize: CGSize(
                width: max(session.stats.width, 0),
                height: max(session.stats.height, 0)
            ),
            onEdgeSwipeDisconnect: {
                disconnect(session)
            },
            onTouchActivity: {
                revealRailTemporarily()
            }
        )
    }

    private func videoSurface(_ session: MoonlightSession, pose: StreamPose) -> some View {
        let scaling = StreamVideoScaling.effective(pose: pose, setting: scalingMode)
        return ZStack {
            VideoDisplayView(scalingMode: scaling) { layer in
                session.attach(displayLayer: layer)
            }

            #if DEBUG
            if model.demoStream {
                StreamDemoVideoCard(scalingMode: scaling, aspect: model.demoVideoAspect, frame: model.demoStreamFrame)
                    .allowsHitTesting(false)
            }
            #endif

            TouchMouseInputView(
                isEnabled: session.state == .streaming && !isEditingControls && session.backgroundMode == .foreground,
                touchMode: touchMode,
                scalingMode: scaling,
                videoSize: CGSize(
                    width: max(session.stats.width, 0),
                    height: max(session.stats.height, 0)
                ),
                tracksPointer: true,
                onEdgeSwipeDisconnect: {
                    disconnect(session)
                },
                onTouchActivity: {
                    revealRailTemporarily()
                }
            )

            SoftwareKeyboardBridge(isPresented: $showSoftwareKeyboard)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .clipped()
    }

    var body: some View {
        GeometryReader { proxy in
            let foldPresent = StreamOrientationPolicy.foldPresent(
                hingeReported: hingeReported,
                hingeStatus: StreamHingeStatus(hinge?.status),
                regionPresent: !proxy.reservedRegions(kind: .division, options: .includeInactive).isEmpty
            )
            ZStack {
                Color.black
                    .ignoresSafeArea()

                #if DEBUG
                if model.demoStream, !model.demoListing {
                    DebugOrientationMarker()
                        .zIndex(100)
                }
                #endif

                if let session {
                    let railMode = model.settings.railMode
                    let railState = StreamRailPolicy.displayState(
                        streamState: session.state,
                        mode: railMode,
                        controllerConnected: session.connectedControllerCount > 0,
                        controllerDriving: session.lastControllerInputDate != nil,
                        revealedByTouch: railRevealedByTouch
                    )

                    GeometryReader { full in
                        let camera = StreamCameraInputs(
                            leading: proxy.safeAreaInsets.leading,
                            trailing: proxy.safeAreaInsets.trailing,
                            scale: displayScale,
                            screen: model.hasHinge
                                ? StreamScreen.classify(nativePixels: CGSize(width: full.size.width * displayScale, height: full.size.height * displayScale))
                                : nil,
                            bigCornersOnTop: bigCornersOnTop,
                            clearsCorners: model.settingsForStream(
                                nativePixels: CGSize(width: full.size.width * displayScale, height: full.size.height * displayScale)
                            ).shape.clearsCorners
                        )
                        let inputs = StreamPoseInputs(proxy: full, hinge: hinge, camera: camera)
                        let rawPose = StreamPoseResolver.resolve(inputs, previous: pose)
                        let presetKey = DuoPosePresetKey.resolve(
                            pose: rawPose,
                            screen: camera.screen,
                            hasHinge: model.hasHinge,
                            size: full.size
                        )
                        let wholeScreen = DuoPosePresetPolicy.wholeScreen(for: presetKey, presets: model.settings.duoPosePresets)
                        let activePose = StreamPoseResolver.layoutPose(rawPose, wholeScreen: wholeScreen)
                        let railCanFloat = StreamControlsPolicy.railFloats(pose: activePose, mode: railMode)
                        let liveRailState = railCanFloat && railState == .dimmed ? StreamRailDisplayState.visible : railState
                        let railVisible = StreamControlsPolicy.showsRail(mode: railMode, railState: liveRailState)
                        let usesDeck = activePose == .upright || activePose == .laptop
                        let gamepadLevel = StreamControlsPolicy.gamepadLevel(
                            pose: activePose,
                            setting: model.settings.onScreenControls,
                            streaming: session.state == .streaming,
                            controllerCount: session.connectedControllerCount
                        )
                        let hasShoulders = deckMode == .gamepad && (gamepadLevel == .full || gamepadLevel == .auto)
                        let poseFrames = StreamPoseResolver.frames(
                            for: activePose,
                            inputs: inputs,
                            hasRail: railVisible,
                            railFloats: railCanFloat,
                            videoAspect: videoAspect(session),
                            hasShoulders: hasShoulders
                        )
                        let railFloating = railCanFloat && railVisible && poseFrames.stripEdge == nil
                        let railDrawn = railVisible && !(railFloating && railTucked)
                        let railHorizontal = poseFrames.railIsHorizontal
                        let layoutShape = OnScreenControlLayoutShape.resolve(
                            pose: activePose,
                            screen: camera.screen,
                            isPad: model.isPadDevice,
                            hasHinge: model.hasHinge,
                            size: full.size
                        )
                        let availableDeckModes = StreamDeckPolicy.availableModes(
                            for: activePose,
                            hasHinge: model.hasHinge
                        )
                        let layout = StreamPoseLayouts.make(
                            for: activePose,
                            fold: inputs.fold,
                            hasRail: railVisible,
                            railFloats: railCanFloat,
                            videoAspect: videoAspect(session),
                            hasShoulders: hasShoulders,
                            camera: camera
                        )

                        layout {
                            videoSurface(session, pose: activePose)
                                .streamRole(.video)

                            streamControlsContent(
                                session: session,
                                activePose: activePose,
                                usesDeck: usesDeck,
                                railVisible: railVisible,
                                availableModes: availableDeckModes,
                                width: full.size.width,
                                layoutShape: layoutShape
                            )
                            .streamRole(.controls)

                            StreamOverlayView(
                                session: session,
                                showStatsOverlay: showStatsOverlay,
                                onResumeAfterBackground: {
                                    session.resumeAfterBackground()
                                },
                                onDisconnect: {
                                    disconnect(session)
                                },
                                onQuitAndDisconnect: {
                                    quitAndDisconnect(session)
                                },
                                blockedByRunningTitle: blockedByRunningTitle(session),
                                onQuitRunningAndClose: {
                                    quitRunningAndClose(session)
                                }
                            )
                            .streamRole(.hud)

                            if railDrawn {
                                StreamSideRailView(
                                    displayState: liveRailState,
                                    showSoftwareKeyboard: $showSoftwareKeyboard,
                                    touchMode: $touchMode,
                                    deckMode: usesDeck ? $deckMode : nil,
                                    floating: activePose != .overlay || railFloating,
                                    horizontal: railHorizontal,
                                    showStatsOverlay: $showStatsOverlay,
                                    onTouchReveal: {
                                        revealRailTemporarily()
                                        if railFloating { scheduleRailTuck() }
                                    },
                                    onSendSpecialKey: { shortcut in
                                        shortcut.send()
                                    },
                                    onEditControls: activePose != .tent ? {
                                        beginEditingControls(session)
                                    } : nil,
                                    onRestartAtCurrentSize: restartAtCurrentSize(session: session, proxy: proxy),
                                    wholeScreen: DuoPosePresetPolicy.offersWholeScreen(presetKey) ? wholeScreen : nil,
                                    onToggleWholeScreen: presetKey.map { key in
                                        { model.updateDuoPosePreset(for: key, wholeScreen: !wholeScreen) }
                                    },
                                    onHide: railFloating ? { tuckRail() } : nil,
                                    onDisconnect: {
                                        disconnect(session)
                                    },
                                    onQuitAndDisconnect: {
                                        quitAndDisconnect(session)
                                    }
                                )
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                                .streamRole(.rail)
                            }
                        }
                        .overlay(alignment: .leading) {
                            if !isEditingControls, poseFrames.stripEdge?.isSide == true {
                                EdgeSwipeZone {
                                    disconnect(session)
                                }
                                .frame(width: 12)
                                .frame(maxHeight: .infinity)
                            } else if !isEditingControls, activePose != .book, poseFrames.stripEdge == nil, poseFrames.video.minX > 0.5 {
                                EdgeSwipeZone {
                                    disconnect(session)
                                }
                                .frame(width: 12, height: poseFrames.video.height)
                                .padding(.top, poseFrames.video.minY)
                                .frame(maxHeight: .infinity, alignment: .top)
                            }
                        }
                        .overlay(alignment: .trailing) {
                            if !isEditingControls, railFloating, railTucked {
                                ZStack(alignment: .trailing) {
                                    Capsule()
                                        .fill(.white.opacity(0.45))
                                        .frame(width: 5, height: 56)
                                        .padding(.trailing, 4)
                                        .opacity(railHandleShown ? 1 : 0)
                                        .allowsHitTesting(false)
                                    EdgeSwipeZone(edge: .right, distance: 40) {
                                        untuckRail()
                                    }
                                    .frame(width: 16)
                                    .accessibilityElement()
                                    .accessibilityLabel("Show Rail")
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityIdentifier("show-rail-edge")
                                    .accessibilityAction { untuckRail() }
                                }
                                .frame(maxHeight: .infinity)
                            }
                        }
                        .overlay {
                            tentSwitcherOverlay(
                                activePose: activePose,
                                railVisible: railDrawn,
                                railRect: poseFrames.rail,
                                windowSize: full.size,
                                availableModes: availableDeckModes
                            )
                        }
                        .overlay {
                            if isEditingControls {
                                OnScreenControlsEditorView(
                                    controlsRect: poseFrames.controls,
                                    windowSize: full.size,
                                    windowSafeInsets: proxy.safeAreaInsets,
                                    style: padStyle(pose: activePose, width: full.size.width),
                                    level: model.settings.onScreenControls,
                                    shape: layoutShape,
                                    avoidRectsInWindow: editorAvoidRects(inputs: inputs, poseFrames: poseFrames),
                                    initialConfig: model.settings.controlLayoutConfig,
                                    onCancel: {
                                        endEditingControls(session)
                                    },
                                    onSave: { updatedConfig in
                                        model.updateControlLayoutConfig(updatedConfig)
                                        endEditingControls(session)
                                    }
                                )
                            }
                        }
                        .overlay {
                            auditProbe(
                                pose: activePose,
                                frames: poseFrames,
                                inputs: inputs,
                                railVisible: railDrawn,
                                railFloats: railFloating,
                                session: session,
                                sizes: streamSizes(in: proxy)
                            )
                        }
                        .onChange(of: railFloating, initial: true) { _, floats in
                            railFloatsNow = floats
                            if floats {
                                if !railTucked { scheduleRailTuck() }
                            } else {
                                railTuckTask?.cancel()
                                railTucked = false
                                railHandleShown = false
                            }
                        }
                        .onChange(of: rawPose, initial: true) { _, newPose in
                            pose = newPose
                        }
                        .onChange(of: presetKey, initial: true) { _, newKey in
                            activePresetKey = newKey
                            let restoredDeck = DuoPosePresetPolicy.resolvedDeckMode(
                                for: newKey,
                                pose: activePose,
                                hasHinge: model.hasHinge,
                                presets: model.settings.duoPosePresets
                            )
                            let restoredTouch = DuoPosePresetPolicy.resolvedTouchMode(
                                for: newKey,
                                fallback: model.settings.touchMode,
                                presets: model.settings.duoPosePresets
                            )
                            if deckMode != restoredDeck {
                                lastRestoredDeckMode = restoredDeck
                                deckMode = restoredDeck
                            }
                            if touchMode != restoredTouch {
                                lastRestoredTouchMode = restoredTouch
                                touchMode = restoredTouch
                            }
                            if !isEditingControls && StreamDeckPolicy.showsSwitcher(for: activePose, hasHinge: model.hasHinge) {
                                showSoftwareKeyboard = StreamDeckPolicy.keyboardWanted(for: restoredDeck)
                            }
                        }
                    }
                    .ignoresSafeArea()
                    .onChange(of: session.lastControllerInputDate) { _, _ in
                        railDimTask?.cancel()
                        railRevealedByTouch = false
                        if railFloatsNow { tuckRail() }
                    }
                }
            }
            .onChange(of: showSoftwareKeyboard) { _, shown in
                guard StreamDeckPolicy.showsSwitcher(for: pose, hasHinge: model.hasHinge) else { return }
                let defaultMode = StreamDeckPolicy.defaultMode(for: pose)
                let next = StreamDeckPolicy.mode(keyboardShown: shown, current: deckMode, defaultMode: defaultMode)
                if deckMode != next {
                    deckMode = next
                }
            }
            .onChange(of: deckMode) { _, mode in
                if StreamDeckPolicy.showsSwitcher(for: pose, hasHinge: model.hasHinge) {
                    showSoftwareKeyboard = StreamDeckPolicy.keyboardWanted(for: mode)
                }
                if lastRestoredDeckMode == mode {
                    lastRestoredDeckMode = nil
                    return
                }
                if let key = activePresetKey,
                   StreamDeckPolicy.availableModes(for: pose, hasHinge: model.hasHinge).contains(mode) {
                    model.updateDuoPosePreset(for: key, deckMode: mode)
                }
            }
            .onChange(of: touchMode) { _, mode in
                if lastRestoredTouchMode == mode {
                    lastRestoredTouchMode = nil
                    return
                }
                if let key = activePresetKey {
                    model.updateDuoPosePreset(for: key, touchMode: mode)
                }
            }
            .background {
                SceneOrientationProbe { orientation in
                    if let top = StreamOrientationPolicy.bigCornersOnTop(interfaceOrientation: orientation) {
                        bigCornersOnTop = top
                    }
                }
            }
            .onHingeChange { _, new in
                hinge = new.hinge
                hingeReported = true
                if new.hinge != nil, !model.hasHinge { model.hasHinge = true }
            }
            .onChange(of: foldPresent, initial: true) { _, present in
                StarlightAppDelegate.lockLandscape(!present)
            }
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = true
                let activeSession = model.ensureSession(for: context)
                activeSession.setExternalDisplayActive(model.streamDisplayTarget == .externalDisplay)
                activeSession.updateBackgroundSettings(
                    pipEnabled: model.settings.enablePictureInPicture,
                    gracePeriod: model.settings.backgroundGracePeriod
                )
                session = activeSession
                if activeSession.state == .idle && !hasStarted {
                    hasStarted = true
                    #if DEBUG
                    if model.demoStream {
                        railRevealedByTouch = model.demoRailRevealed
                        railTucked = model.demoRailTucked
                        if model.demoRefused {
                            activeSession.enterDemoEnded(.serverError(code: 599, message: "MOONSHINE_SERVER_BUSY"))
                        } else if model.demoPortsBlocked {
                            activeSession.enterDemoEnded(
                                StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_TRAFFIC),
                                isRemoteOrTunnel: model.settings.networkMode == .remote
                            )
                        } else {
                            activeSession.enterDemoStreaming(
                                width: Int(model.demoStreamPixels.width),
                                height: Int(model.demoStreamPixels.height)
                            )
                            if model.demoEditControls {
                                beginEditingControls(activeSession)
                            }
                        }
                    }
                    #endif
                    if !model.demoStream {
                        let sizes = streamSizes(in: proxy)
                        model.recordStreamScene(sizes.metrics)
                        activeSession.start(
                            host: context.host,
                            app: context.app,
                            settings: model.settingsForStream(nativePixels: sizes.pixelSize),
                            nativeSize: sizes.nativeForStream,
                            safeAreaSize: sizes.safePixelSize,
                            displaySupportsHDR: model.displaySupportsHDR,
                            isResume: context.isResume
                        )
                    }
                } else {
                    hasStarted = true
                }
            }
            .onDisappear {
                railDimTask?.cancel()
                railTuckTask?.cancel()
                StarlightAppDelegate.lockLandscape(false)
                let movedToExternal = model.activeStream?.id == context.id && model.streamDisplayTarget == .externalDisplay
                if !movedToExternal {
                    UIApplication.shared.isIdleTimerDisabled = false
                    if let session, session.state != .idle {
                        session.disconnect()
                    }
                }
            }
            .onChange(of: model.streamDisplayTarget) { _, target in
                session?.setExternalDisplayActive(target == .externalDisplay)
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .background:
                    session?.handleDidEnterBackground()
                case .active:
                    session?.handleDidBecomeActive()
                default:
                    break
                }
            }
            .onChange(of: session?.state) { _, newState in
                if case .ended(let error?) = newState, error != .cancelled {
                    // tells the error card whether the host still holds a session
                    Task { await model.refreshHost(context.host.id) }
                }
                if case .ended(nil) = newState {
                    model.clearEndedStream(id: context.id)
                    closeStream()
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .confirmationDialog(
            model.pendingStreamReplacement.map { "End \($0.current.appTitle) and start \($0.targetApp.title)?" } ?? "",
            isPresented: Binding(
                get: { model.activeStream?.id == context.id && model.pendingStreamReplacement != nil },
                set: { if !$0 { model.pendingStreamReplacement = nil } }
            ),
            titleVisibility: .visible,
            presenting: model.pendingStreamReplacement
        ) { _ in
            Button("End Current Stream and Start", role: .destructive) {
                Task { await model.confirmPendingStreamReplacement() }
            }
            Button("Cancel", role: .cancel) {
                model.pendingStreamReplacement = nil
            }
        } message: { pending in
            Text("Starlight runs one stream at a time. Ending \(pending.current.appTitle) on \(pending.current.hostName) disconnects that window without quitting the app on the PC.")
        }
        .sceneAccessory {
            if model.isPadDevice && !model.hasHinge {
                ExternalNonInteractiveAccessory(
                    isEnabled: Binding(
                        get: { model.activeStream != nil && model.streamDisplayTarget == .externalDisplay },
                        set: { _ in }
                    )
                ) {
                    if let active = model.activeStream, let activeSession = model.activeSession {
                        ExternalStreamDisplayView(
                            context: active,
                            session: activeSession,
                            model: model
                        )
                    } else {
                        Color.black.ignoresSafeArea()
                    }
                }
                .onAvailabilityChange { available in
                    model.updateExternalDisplayAvailable(available)
                }
            }
        }
    }
}
