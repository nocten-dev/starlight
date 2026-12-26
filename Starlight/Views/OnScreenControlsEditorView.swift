import SwiftUI

struct OnScreenControlsEditorView: View {
    let controlsRect: CGRect
    let windowSize: CGSize
    let windowSafeInsets: EdgeInsets
    let style: OnScreenControlsStyle
    let level: OnScreenControlsLevel
    let shape: OnScreenControlLayoutShape
    let availableShapes: [OnScreenControlLayoutShape]
    let onSelectShape: ((OnScreenControlLayoutShape) -> Void)?
    let avoidRectsInWindow: [CGRect]
    let initialConfig: OnScreenControlsConfiguration
    let onCancel: () -> Void
    let onSave: (OnScreenControlsConfiguration) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var workingConfig: OnScreenControlsConfiguration
    @State private var selectedID: OnScreenControlID?
    @State private var dragStartCenter: CGPoint?
    @State private var dragActiveID: OnScreenControlID?
    @State private var pinchStartScale: Double?
    @State private var snapGuides: (vertical: CGFloat?, horizontal: CGFloat?) = (nil, nil)

    init(
        controlsRect: CGRect,
        windowSize: CGSize,
        windowSafeInsets: EdgeInsets,
        style: OnScreenControlsStyle,
        level: OnScreenControlsLevel,
        shape: OnScreenControlLayoutShape,
        availableShapes: [OnScreenControlLayoutShape] = [],
        onSelectShape: ((OnScreenControlLayoutShape) -> Void)? = nil,
        avoidRectsInWindow: [CGRect] = [],
        initialConfig: OnScreenControlsConfiguration,
        onCancel: @escaping () -> Void,
        onSave: @escaping (OnScreenControlsConfiguration) -> Void
    ) {
        self.controlsRect = controlsRect
        self.windowSize = windowSize
        self.windowSafeInsets = windowSafeInsets
        self.style = style
        self.level = level
        self.shape = shape
        self.availableShapes = availableShapes
        self.onSelectShape = onSelectShape
        self.avoidRectsInWindow = avoidRectsInWindow
        self.initialConfig = initialConfig
        self.onCancel = onCancel
        self.onSave = onSave
        self._workingConfig = State(initialValue: initialConfig)
    }

    private var effectiveLevel: OnScreenControlsLevel {
        level == .simple ? .simple : .full
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.58)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedID = nil
                }

            controlsCanvas
                .frame(width: controlsRect.width, height: controlsRect.height)
                .offset(x: controlsRect.minX, y: controlsRect.minY)

            VStack(spacing: 8) {
                topBar
                    .frame(maxWidth: 540)
                inspectorBar
                    .frame(maxWidth: 540)
                Spacer(minLength: 0)
            }
            .padding(.top, max(16, windowSafeInsets.top))
            .padding(.leading, max(12, windowSafeInsets.leading))
            .padding(.trailing, max(12, windowSafeInsets.trailing))
            .frame(width: windowSize.width, height: windowSize.height, alignment: .top)
        }
        .frame(width: windowSize.width, height: windowSize.height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("controls-editor")
        .onChange(of: shape) { _, _ in
            selectedID = nil
            dragStartCenter = nil
            dragActiveID = nil
            pinchStartScale = nil
            snapGuides = (nil, nil)
        }
    }

    private var controlsCanvas: some View {
        GeometryReader { proxy in
            let reserved = ReservedRegionInsets.compute(from: proxy)
            let safeBounds = localSafeBounds(for: proxy.size, reserved: reserved)
            let avoidRects = localAvoidRects(from: proxy)
            let resolved = OnScreenControlsDefaultLayout.resolvedLayout(
                saved: workingConfig.layout(for: shape),
                style: style,
                level: effectiveLevel,
                containerSize: proxy.size,
                reserved: reserved
            )
            let baseScale = OnScreenControlsDefaultLayout.baseScale(for: style, containerSize: proxy.size)
            let controls = OnScreenControlID.controls(for: effectiveLevel)

            ZStack(alignment: .topLeading) {
                editorGridOverlay(safeBounds: safeBounds, avoidRects: avoidRects)
                    .allowsHitTesting(false)

                OnScreenControlsCanvasLayout {
                    ForEach(controls) { id in
                        if let placement = resolved.placements[id] {
                            let frame = OnScreenControlsDefaultLayout.frame(
                                for: placement,
                                style: style,
                                containerSize: proxy.size
                            )
                            let effectiveScale = baseScale * CGFloat(placement.scale)
                            editorControlItem(
                                id: id,
                                placement: placement,
                                frame: frame,
                                effectiveScale: effectiveScale,
                                containerSize: proxy.size,
                                safeBounds: safeBounds,
                                avoidRects: avoidRects,
                                resolved: resolved
                            )
                            .onScreenControlFrame(frame)
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .coordinateSpace(name: "controls-editor-canvas")
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        guard let id = selectedID else { return }
                        var layout = editableLayout(from: resolved)
                        guard var placement = layout.placements[id] else { return }
                        if pinchStartScale == nil {
                            pinchStartScale = placement.scale
                        }
                        let start = pinchStartScale ?? placement.scale
                        placement.scale = OnScreenControlPlacement.clampScale(start * Double(value.magnification))
                        let clampedCenter = clampedCenterForPlacement(
                            placement,
                            containerSize: proxy.size,
                            safeBounds: safeBounds,
                            avoidRects: avoidRects
                        )
                        let normalized = OnScreenControlsLayoutGeometry.normalizedCenter(for: clampedCenter, in: proxy.size)
                        placement.x = normalized.x
                        placement.y = normalized.y
                        layout.placements[id] = placement
                        workingConfig.setLayout(layout, for: shape)
                    }
                    .onEnded { _ in
                        pinchStartScale = nil
                    }
            )
        }
    }

    @ViewBuilder
    private func editorControlItem(
        id: OnScreenControlID,
        placement: OnScreenControlPlacement,
        frame: CGRect,
        effectiveScale: CGFloat,
        containerSize: CGSize,
        safeBounds: CGRect,
        avoidRects: [CGRect],
        resolved: OnScreenControlsLayout
    ) -> some View {
        let isSelected = selectedID == id
        let controlOpacity = placement.isHidden ? 0.28 : workingConfig.opacity

        ZStack {
            Group {
                if id.isThumbstick {
                    VirtualThumbstick(
                        value: .constant(.zero),
                        scale: effectiveScale,
                        reduceTransparency: reduceTransparency,
                        isInteractive: false
                    )
                } else {
                    OSCButtonSurface(
                        title: id.accessibilityLabel,
                        symbol: id.symbolName,
                        scale: effectiveScale,
                        isPressed: false,
                        reduceTransparency: reduceTransparency,
                        isInteractive: false
                    )
                }
            }
            .opacity(controlOpacity)

            if placement.isHidden {
                Circle()
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.white.opacity(0.6))
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: max(10, 12 * effectiveScale), weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(Circle().fill(Color.black.opacity(0.7)))
            }

            if isSelected {
                Circle()
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    .padding(-3)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .contentShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(id.accessibilityLabel)
        .accessibilityValue(placement.isHidden ? "Hidden" : "Shown, \(Int((placement.scale * 100).rounded()))%")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("editor-control-\(id.rawValue)")
        .onTapGesture {
            selectedID = id
        }
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named("controls-editor-canvas"))
                .onChanged { drag in
                    if dragActiveID != id {
                        dragActiveID = id
                        dragStartCenter = CGPoint(x: frame.midX, y: frame.midY)
                        selectedID = id
                    }
                    let start = dragStartCenter ?? CGPoint(x: frame.midX, y: frame.midY)
                    let raw = CGPoint(
                        x: start.x + drag.translation.width,
                        y: start.y + drag.translation.height
                    )
                    let snapped = OnScreenControlsLayoutGeometry.snapAndClamp(
                        center: raw,
                        controlSize: frame.size,
                        safeBounds: safeBounds,
                        avoidRects: avoidRects
                    )
                    snapGuides = (snapped.snappedVerticalGuide, snapped.snappedHorizontalGuide)
                    let normalized = OnScreenControlsLayoutGeometry.normalizedCenter(for: snapped.center, in: containerSize)
                    var layout = editableLayout(from: resolved)
                    var updated = layout.placements[id] ?? placement
                    updated.x = normalized.x
                    updated.y = normalized.y
                    layout.placements[id] = updated
                    workingConfig.setLayout(layout, for: shape)
                }
                .onEnded { _ in
                    dragActiveID = nil
                    dragStartCenter = nil
                    snapGuides = (nil, nil)
                }
        )
    }

    private func editorGridOverlay(safeBounds: CGRect, avoidRects: [CGRect]) -> some View {
        Canvas { context, _ in
            let step = OnScreenControlsLayoutGeometry.gridStep
            if safeBounds.width > step && safeBounds.height > step {
                var gridPath = Path()
                var x = safeBounds.minX + step
                while x < safeBounds.maxX {
                    gridPath.move(to: CGPoint(x: x, y: safeBounds.minY))
                    gridPath.addLine(to: CGPoint(x: x, y: safeBounds.maxY))
                    x += step
                }
                var y = safeBounds.minY + step
                while y < safeBounds.maxY {
                    gridPath.move(to: CGPoint(x: safeBounds.minX, y: y))
                    gridPath.addLine(to: CGPoint(x: safeBounds.maxX, y: y))
                    y += step
                }
                context.stroke(gridPath, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
            }

            let border = Path(roundedRect: safeBounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8)
            context.stroke(
                border,
                with: .color(.white.opacity(0.24)),
                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
            )

            for avoid in avoidRects where avoid.width > 0 && avoid.height > 0 {
                let rectPath = Path(avoid)
                context.fill(rectPath, with: .color(.orange.opacity(0.16)))
                context.stroke(
                    rectPath,
                    with: .color(.orange.opacity(0.55)),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
            }

            if let vx = snapGuides.vertical {
                var line = Path()
                line.move(to: CGPoint(x: vx, y: safeBounds.minY))
                line.addLine(to: CGPoint(x: vx, y: safeBounds.maxY))
                context.stroke(line, with: .color(.accentColor.opacity(0.9)), lineWidth: 1.5)
            }

            if let hy = snapGuides.horizontal {
                var line = Path()
                line.move(to: CGPoint(x: safeBounds.minX, y: hy))
                line.addLine(to: CGPoint(x: safeBounds.maxX, y: hy))
                context.stroke(line, with: .color(.accentColor.opacity(0.9)), lineWidth: 1.5)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button("Cancel") {
                onCancel()
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)
            .accessibilityIdentifier("editor-cancel")

            Button("Reset") {
                workingConfig.resetLayout(for: shape)
                selectedID = nil
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)
            .accessibilityIdentifier("editor-reset")

            Spacer(minLength: 4)

            if availableShapes.count > 1, let onSelectShape {
                Menu {
                    ForEach(availableShapes) { option in
                        Button {
                            onSelectShape(option)
                        } label: {
                            if option == shape {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(shape.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                }
                .accessibilityIdentifier("editor-shape-picker")
            } else {
                Text(shape.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("Done") {
                onSave(workingConfig)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("editor-done")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.black.opacity(reduceTransparency ? 0.92 : 0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
        )
    }

    private var inspectorBar: some View {
        let resolved = OnScreenControlsDefaultLayout.resolvedLayout(
            saved: workingConfig.layout(for: shape),
            style: style,
            level: effectiveLevel,
            containerSize: controlsRect.size
        )

        return Group {
            if let id = selectedID, let placement = resolved.placements[id] {
                selectedControlInspector(id: id, placement: placement, resolved: resolved)
            } else {
                opacityInspector
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.black.opacity(reduceTransparency ? 0.92 : 0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
        )
    }

    private func selectedControlInspector(
        id: OnScreenControlID,
        placement: OnScreenControlPlacement,
        resolved: OnScreenControlsLayout
    ) -> some View {
        HStack(spacing: 10) {
            Text(id.displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Text("Size")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))

            Slider(
                value: Binding(
                    get: { placement.scale },
                    set: { newScale in
                        var layout = editableLayout(from: resolved)
                        var updated = layout.placements[id] ?? placement
                        updated.scale = OnScreenControlPlacement.clampScale(newScale)
                        let safeBounds = localSafeBounds(for: controlsRect.size, reserved: ReservedRegionInsets())
                        let avoidRects = localAvoidRectsFromWindow()
                        let clampedCenter = clampedCenterForPlacement(
                            updated,
                            containerSize: controlsRect.size,
                            safeBounds: safeBounds,
                            avoidRects: avoidRects
                        )
                        let normalized = OnScreenControlsLayoutGeometry.normalizedCenter(for: clampedCenter, in: controlsRect.size)
                        updated.x = normalized.x
                        updated.y = normalized.y
                        layout.placements[id] = updated
                        workingConfig.setLayout(layout, for: shape)
                    }
                ),
                in: OnScreenControlPlacement.minScale...OnScreenControlPlacement.maxScale,
                step: 0.05
            )
            .frame(minWidth: 90, maxWidth: 180)
            .accessibilityLabel("\(id.displayName) size")
            .accessibilityIdentifier("editor-scale-slider")

            Text("\(Int((placement.scale * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .frame(minWidth: 38, alignment: .trailing)

            Button {
                var layout = editableLayout(from: resolved)
                var updated = layout.placements[id] ?? placement
                updated.isHidden.toggle()
                layout.placements[id] = updated
                workingConfig.setLayout(layout, for: shape)
            } label: {
                Label(
                    placement.isHidden ? "Show" : "Hide",
                    systemImage: placement.isHidden ? "eye" : "eye.slash"
                )
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)
            .accessibilityIdentifier("editor-toggle-hide")

            Button {
                selectedID = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.white.opacity(0.7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Deselect Control")
        }
    }

    private var opacityInspector: some View {
        HStack(spacing: 10) {
            Text("Opacity")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)

            Slider(
                value: Binding(
                    get: { workingConfig.opacity },
                    set: { workingConfig.opacity = OnScreenControlsConfiguration.clampOpacity($0) }
                ),
                in: OnScreenControlsConfiguration.minOpacity...OnScreenControlsConfiguration.maxOpacity,
                step: 0.05
            )
            .frame(minWidth: 100, maxWidth: 200)
            .accessibilityLabel("Controls opacity")
            .accessibilityIdentifier("editor-opacity-slider")

            Text("\(Int((workingConfig.opacity * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .frame(minWidth: 38, alignment: .trailing)

            if windowSize.width >= 540 {
                Text("Drag to move, tap to resize or hide")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
        }
    }

    private func editableLayout(from resolved: OnScreenControlsLayout) -> OnScreenControlsLayout {
        workingConfig.layout(for: shape) ?? resolved
    }

    private func localSafeBounds(for size: CGSize, reserved: ReservedRegionInsets) -> CGRect {
        let topOverlap = max(0, windowSafeInsets.top - controlsRect.minY)
        let leadingOverlap = max(0, windowSafeInsets.leading - controlsRect.minX)
        let bottomEdge = windowSize.height - windowSafeInsets.bottom
        let bottomOverlap = max(0, controlsRect.maxY - bottomEdge)
        let trailingEdge = windowSize.width - windowSafeInsets.trailing
        let trailingOverlap = max(0, controlsRect.maxX - trailingEdge)

        return OnScreenControlsLayoutGeometry.safeBounds(
            in: size,
            insets: (
                top: max(reserved.topExtra, topOverlap),
                leading: max(reserved.leadingExtra, leadingOverlap),
                bottom: max(reserved.bottomExtra, bottomOverlap),
                trailing: max(reserved.trailingExtra, trailingOverlap)
            )
        )
    }

    private func localAvoidRectsFromWindow() -> [CGRect] {
        let localBounds = CGRect(origin: .zero, size: controlsRect.size)
        return avoidRectsInWindow.compactMap { rect in
            let shifted = rect.offsetBy(dx: -controlsRect.minX, dy: -controlsRect.minY)
            let clipped = shifted.intersection(localBounds)
            return (!clipped.isNull && clipped.width > 0.5 && clipped.height > 0.5) ? clipped : nil
        }
    }

    private func localAvoidRects(from proxy: GeometryProxy) -> [CGRect] {
        var rects = localAvoidRectsFromWindow()
        let occlusions = proxy.reservedRegions(kind: .occlusion)
        for region in occlusions where region.isActive && region.frame.width > 0 && region.frame.height > 0 {
            rects.append(region.frame)
        }
        let divisions = proxy.reservedRegions(kind: .division)
        for region in divisions where region.isActive && region.frame.width > 0 && region.frame.height > 0 {
            rects.append(region.frame)
        }
        return rects
    }

    private func clampedCenterForPlacement(
        _ placement: OnScreenControlPlacement,
        containerSize: CGSize,
        safeBounds: CGRect,
        avoidRects: [CGRect]
    ) -> CGPoint {
        let frame = OnScreenControlsDefaultLayout.frame(for: placement, style: style, containerSize: containerSize)
        return OnScreenControlsLayoutGeometry.clamp(
            center: CGPoint(x: frame.midX, y: frame.midY),
            controlSize: frame.size,
            safeBounds: safeBounds,
            avoidRects: avoidRects
        )
    }
}

struct SettingsControlsEditorView: View {
    @Bindable var model: AppModel
    @Binding var settings: StreamSettings
    @Environment(\.dismiss) private var dismiss

    @State private var selectedShape: OnScreenControlLayoutShape?

    var body: some View {
        GeometryReader { proxy in
            let fullSize = CGSize(
                width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            )
            let defaultShape = OnScreenControlLayoutShape.resolve(
                pose: defaultPose(for: fullSize),
                screen: model.hasHinge ? StreamScreen.classify(nativePixels: model.scenePixelSize) : nil,
                isPad: model.isPadDevice,
                hasHinge: model.hasHinge,
                size: fullSize
            )
            let activeShape = selectedShape ?? defaultShape
            let availableShapes = OnScreenControlLayoutShape.editableShapes(
                isPad: model.isPadDevice,
                hasHinge: model.hasHinge
            )
            let preview = previewGeometry(for: activeShape, in: fullSize)

            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()

                placeholderPicture(in: preview.videoRect)
                    .frame(width: preview.videoRect.width, height: preview.videoRect.height)
                    .offset(x: preview.videoRect.minX, y: preview.videoRect.minY)

                OnScreenControlsEditorView(
                    controlsRect: preview.controlsRect,
                    windowSize: fullSize,
                    windowSafeInsets: proxy.safeAreaInsets,
                    style: preview.style,
                    level: settings.onScreenControls,
                    shape: activeShape,
                    availableShapes: availableShapes,
                    onSelectShape: { newShape in
                        selectedShape = newShape
                    },
                    avoidRectsInWindow: preview.avoidRects,
                    initialConfig: settings.controlLayoutConfig,
                    onCancel: {
                        dismiss()
                    },
                    onSave: { updatedConfig in
                        settings.controlLayoutConfig = updatedConfig
                        model.updateSettings(settings)
                        dismiss()
                    }
                )
            }
            .ignoresSafeArea()
        }
        .statusBarHidden(true)
    }

    private func defaultPose(for size: CGSize) -> StreamPose {
        guard model.hasHinge else { return .overlay }
        return size.height > size.width ? .upright : .overlay
    }

    private struct PreviewGeometry {
        var videoRect: CGRect
        var controlsRect: CGRect
        var style: OnScreenControlsStyle
        var avoidRects: [CGRect]
    }

    private func previewGeometry(for shape: OnScreenControlLayoutShape, in size: CGSize) -> PreviewGeometry {
        let bounds = CGRect(origin: .zero, size: size)
        switch shape {
        case .duoUpright, .duoLaptop:
            let top = CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.5)
            let bottom = CGRect(x: 0, y: size.height * 0.5, width: size.width, height: size.height * 0.5)
            let fittedVideo = fitted16x9(in: top.insetBy(dx: 16, dy: 16))
            return PreviewGeometry(videoRect: fittedVideo, controlsRect: bottom, style: .portraitDeck, avoidRects: [])
        case .duoBook:
            let col = StreamBookMetrics.columnWidth(forWidth: size.width)
            let centerArea = CGRect(x: col, y: 0, width: max(0, size.width - 2 * col), height: size.height)
            let fittedVideo = fitted16x9(in: centerArea)
            let hingeBand = CGRect(x: size.width / 2 - 10, y: 0, width: 20, height: size.height)
            return PreviewGeometry(
                videoRect: fittedVideo,
                controlsRect: bounds,
                style: .splitColumns(columnWidth: col),
                avoidRects: [hingeBand]
            )
        case .iPhonePortrait, .iPhoneLandscape, .iPad, .duoOuter, .duoFlat:
            let fittedVideo = fitted16x9(in: bounds)
            return PreviewGeometry(videoRect: fittedVideo, controlsRect: bounds, style: .overlay, avoidRects: [])
        }
    }

    private func fitted16x9(in area: CGRect) -> CGRect {
        let aspect: CGFloat = 16.0 / 9.0
        guard area.width > 0, area.height > 0 else { return area }
        let width = min(area.width, area.height * aspect)
        let height = min(area.height, width / aspect)
        return CGRect(
            x: area.minX + (area.width - width) / 2,
            y: area.minY + (area.height - height) / 2,
            width: width,
            height: height
        )
    }

    private func placeholderPicture(in rect: CGRect) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(white: 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
            VStack(spacing: 6) {
                Image(systemName: "gamecontroller")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.45))
                Text("Stream Preview")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}
