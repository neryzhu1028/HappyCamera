import SwiftUI
import PhotosUI

@main struct QushiApp: App {
    var body: some Scene {
        WindowGroup {
            CameraScreen()
        }
    }
}

struct CameraScreen: View {
    private enum Sheet: String, Identifiable {
        case library, settings, localResult, collage
        var id: String { rawValue }
    }

    @StateObject private var camera = CameraModel()
    @StateObject private var levelMonitor = MotionLevelMonitor()
    @Environment(\.scenePhase) private var phase
    @Namespace private var zoomNamespace
    @Namespace private var modeNamespace
    @State private var sheet: Sheet?
    @State private var focusMarker: CGPoint?
    @State private var focusTask: Task<Void, Never>?
    @State private var pinchStartZoom: String?
    @State private var showIntensitySlider = false
    @State private var systemOrientation = UIInterfaceOrientation.portrait
    @State private var deviceOrientation: UIInterfaceOrientation?
    @State private var captureOrientationLock: UIInterfaceOrientation?

    private var appearance: CameraAppearance {
        CameraAppearance.forFilm(camera.film)
    }

    private var cameraOrientation: UIInterfaceOrientation {
        captureOrientationLock ?? deviceOrientation ?? systemOrientation
    }

    var body: some View {
        GeometryReader { safeSpace in
            GeometryReader { screen in
                let physical = cameraOrientation
                let system = layoutOrientation(for: screen.size)
                // The system rotates the window when the axes agree. A manually
                // rotated canvas is only needed while the interface is locked.
                let quarter = system.isLandscape == physical.isLandscape ? 0
                    : OrientationReader.relativeQuarterTurns(from: system, to: physical)
                let swapped = abs(quarter) % 2 == 1
                let size = swapped ? CGSize(width: screen.size.height, height: screen.size.width) : screen.size
                let landscape = size.width > size.height
                let aspect = captureAspect(landscape: landscape, screenAspect: size.width / max(size.height, 1))
                let safe = OrientationReader.rotatedInsets(safeSpace.safeAreaInsets, quarter: quarter)

                ZStack {
                    finder(aspect: aspect, landscape: landscape)
                    floatingControls(landscape: landscape, width: size.width, safe: safe)
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .rotationEffect(.degrees(Double(quarter) * 90))
                .frame(width: screen.size.width, height: screen.size.height)
                .onChange(of: aspect, initial: true) { _, value in
                    camera.viewAspect = value
                }
                .background(OrientationReader { orientation in
                    systemOrientation = orientation
                }.frame(width: 0, height: 0))
            }
            .ignoresSafeArea()
        }
        .statusBarHidden(true)
        .background(appearance.canvasBackground.ignoresSafeArea())
        .foregroundStyle(appearance.primaryText)
        .preferredColorScheme(appearance.colorScheme)
        .animation(.easeInOut(duration: 0.25), value: appearance.isRetroBody)
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            syncOrientation()
            syncLevelMonitor()
        }
        .onDisappear {
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
            levelMonitor.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            readDeviceOrientation()
        }
        .onChange(of: cameraOrientation, initial: true) { _, orientation in
            camera.engine.setRotation(OrientationReader.angle(for: orientation))
            camera.invalidateComposition()
            focusMarker = nil
            syncLevelMonitor()
        }
        .onChange(of: camera.recording || camera.busy) { _, lock in
            captureOrientationLock = lock ? cameraOrientation : nil
        }
        .onChange(of: camera.film) { _, newFilm in
            if newFilm == .original { showIntensitySlider = false }
        }
        .onChange(of: camera.levelGuideEnabled) { _, _ in syncLevelMonitor() }
        .onChange(of: camera.poseEnabled) { _, _ in syncLevelMonitor() }
        .onChange(of: camera.selected?.id) { _, _ in syncLevelMonitor() }
        .onChange(of: camera.ready) { _, _ in syncLevelMonitor() }
        .task {
            await camera.start()
            syncLevelMonitor()
            #if DEBUG
            let debugCheck = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--qushi-") && $0.hasSuffix("-check") }
            if debugCheck { UIApplication.shared.isIdleTimerDisabled = true }
            defer { if debugCheck { UIApplication.shared.isIdleTimerDisabled = false } }
            await camera.runPhysicalCheckIfRequested()
            await DeviceMediaCheck.runPoseCheckIfRequested()
            await DeviceMediaCheck.runImportCheckIfRequested()
            await DeviceMediaCheck.runCameraControlsIfRequested(camera)
            await DeviceMediaCheck.runFrontCameraIfRequested(camera)
            await DeviceMediaCheck.runIfRequested(camera)
            await DeviceMediaCheck.runAISceneCheckIfRequested(camera)
            await DeviceMediaCheck.runV060CheckIfRequested(camera)
            await DeviceMediaCheck.runStressCheckIfRequested(camera)
            await DeviceMediaCheck.runEnduranceIfRequested(camera)
            #endif
        }
        .onChange(of: phase) { _, value in
            if value == .background {
                camera.pause()
                levelMonitor.stop()
            }
            if value == .active {
                Task { await camera.start() }
                syncOrientation()
                syncLevelMonitor()
            }
        }
        .onChange(of: sheet) { _, presented in
            if presented != nil { camera.auto = false; camera.cancelCountdown() }
            camera.setLibraryVisible(presented == .library || presented == .localResult || presented == .collage)
            syncLevelMonitor()
        }
        .sheet(item: $sheet) { current in
            Group {
                switch current {
                case .library:
                    PoseGalleryView(camera: camera, appearance: appearance)
                case .settings:
                    settings
                case .localResult:
                    CaptureReviewView(thumbnail: camera.thumbnail,
                                      identifier: camera.lastAssetIdentifier,
                                      kind: camera.lastCaptureKind,
                                      exif: camera.lastExifSummary,
                                      blinkWarning: camera.lastShotBlinkWarning,
                                      appearance: appearance) {
                        sheet = .collage
                    }
                case .collage:
                    CollageStudioView(initialPhotos: camera.recentPhotos,
                                      latestExif: camera.lastExifSummary,
                                      appearance: appearance)
                }
            }
            .presentationDragIndicator(.visible)
            .preferredColorScheme(appearance.colorScheme)
            .presentationBackground(appearance.canvasBackground)
        }
        .overlay(alignment: .bottom) {
            if camera.notice.contains("已存入") || camera.notice == "已添加自选姿势" {
                Text(camera.notice)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(appearance.accentText)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(appearance.accent, in: Capsule())
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                    .padding(.bottom, 6)
                    .accessibilityIdentifier("save-feedback")
                    .allowsHitTesting(false)
                    .task(id: camera.notice) {
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        camera.notice = ""
                    }
            }
        }
        .alert("拍摄提示", isPresented: Binding(
            get: { !camera.notice.isEmpty && !camera.notice.contains("已存入") && camera.notice != "已添加自选姿势" },
            set: { if !$0 { camera.notice = "" } }
        )) {
            Button("好") { camera.notice = "" }
        } message: {
            Text(camera.notice)
        }
    }

    private func captureAspect(landscape: Bool, screenAspect: CGFloat) -> CGFloat {
        let sensor = camera.orientedAspect(landscape: landscape)
        if camera.videoMode || camera.live { return sensor }
        if camera.ratio == .screen { return screenAspect }
        return camera.ratio.value(landscape: landscape) ?? sensor
    }

    // MARK: - Bottom-Integrated Single-Hand Floating Controls

    private func syncLevelMonitor() {
        let active = camera.levelGuideEnabled && camera.ready && sheet == nil && phase == .active
        let fullBody = camera.poseEnabled && camera.referenceVisible && (camera.selected?.isFullBodyCandidate == true)
        levelMonitor.configure(enabled: active, orientation: cameraOrientation, fullBodyPose: fullBody)
    }

    private func floatingControls(landscape: Bool, width: CGFloat, safe: EdgeInsets) -> some View {
        VStack(spacing: 8) {
            // Top area is completely free of toolbars — only transient status / pose guidance / optional PiP
            if !landscape {
                let showGuidance = camera.poseEnabled && camera.referenceVisible && !camera.instruction.isEmpty
                    && camera.ready && camera.guidance && !camera.videoMode && !camera.aiSceneExpanded
                let showPiP = camera.poseEnabled && camera.referenceVisible && camera.pipReferenceVisible && camera.selected != nil

                VStack(alignment: .leading, spacing: 6) {
                    if camera.recording {
                        HStack {
                            Spacer()
                            Label("录制中", systemImage: "record.circle.fill")
                                .foregroundStyle(.red)
                                .font(.system(size: 11.5, weight: .bold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.68), in: Capsule())
                            Spacer()
                        }
                    }

                    if showGuidance {
                        SmartGuidanceBanner(
                            state: camera.guidanceState,
                            appearance: appearance,
                            voiceEnabled: camera.voiceGuidanceEnabled,
                            isAutoShutter: camera.auto
                        )
                        .frame(maxWidth: .infinity)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if showPiP, let selected = camera.selected {
                        PosePiPCard(template: selected, mirrored: camera.mirrored, appearance: appearance) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                camera.pipReferenceVisible = false
                            }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .topLeading)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .animation(.spring(response: 0.28, dampingFraction: 0.84), value: showGuidance)
            }

            Spacer(minLength: 0)

            if landscape {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(spacing: 6) {
                        if camera.recording {
                            Label("录制中", systemImage: "record.circle.fill")
                                .foregroundStyle(.red)
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.68), in: Capsule())
                        }
                        if camera.poseEnabled, camera.referenceVisible, !camera.instruction.isEmpty, camera.ready, camera.guidance, !camera.videoMode {
                            SmartGuidanceBanner(
                                state: camera.guidanceState,
                                appearance: appearance,
                                voiceEnabled: camera.voiceGuidanceEnabled,
                                isAutoShutter: camera.auto
                            )
                        }
                        zoomBar
                    }
                    .frame(maxWidth: .infinity)

                    controls(landscape: true)
                        .padding(10)
                        .background(chromeDeckBackground)
                        .frame(width: min(274, max(232, width * 0.31)))
                }
            } else {
                // Bottom thumb-zone floating pills (hidden while minimized for unobstructed pure framing)
                if !camera.deckMinimized {
                    VStack(spacing: 7) {
                        if camera.poseEnabled, camera.aiSceneEnabled, !camera.videoMode, camera.ready,
                           let rec = camera.sceneRecommendation {
                            AISceneBannerView(
                                recommendation: rec,
                                selectedPoseId: camera.selected?.id,
                                recipeApplied: camera.isRecipeApplied(for: rec),
                                appearance: appearance,
                                expanded: $camera.aiSceneExpanded,
                                onSelect: { camera.applyRecommendedPose($0) },
                                onToggleRecipe: { camera.toggleSceneRecipe(rec) },
                                onShuffle: { camera.shuffleSceneRecommendations() },
                                onDismiss: { camera.dismissSceneRecommendation() }
                            )
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                        if camera.poseEnabled && camera.adjustingPose && camera.selected != nil {
                            adjustModePill
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }
                        if showIntensitySlider && camera.film != .original {
                            intensityBar
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }
                        zoomBar
                    }
                    .animation(.spring(response: 0.30, dampingFraction: 0.84), value: camera.sceneRecommendation?.detection.scene)
                    .animation(.spring(response: 0.28, dampingFraction: 0.84), value: camera.adjustingPose)
                    .animation(.spring(response: 0.28, dampingFraction: 0.84), value: showIntensitySlider)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                Group {
                    if camera.deckMinimized {
                        minimizedDeck
                    } else {
                        controls(landscape: false)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, camera.deckMinimized ? 8 : 10)
                .background(chromeDeckBackground)
                .gesture(
                    DragGesture(minimumDistance: 20)
                        .onEnded { value in
                            guard abs(value.translation.height) > abs(value.translation.width) else { return }
                            if value.translation.height > 28 && !camera.deckMinimized {
                                camera.playDialTick()
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                    camera.deckMinimized = true
                                }
                            } else if value.translation.height < -28 && camera.deckMinimized {
                                camera.playDialTick()
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                    camera.deckMinimized = false
                                }
                            }
                        }
                )
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: camera.deckMinimized)
        .padding(.top, max(safe.top, 8))
        .padding(.bottom, max(safe.bottom, 8))
        .padding(.leading, max(safe.leading, 12))
        .padding(.trailing, max(safe.trailing, 12))
    }

    private var chromeDeckBackground: some View {
        let opacity = camera.deckOpacity
        return ZStack {
            if opacity < 0.78 && opacity > 0.16 {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .opacity(min(0.65, opacity))
            }
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(appearance.chromeBarBackground.opacity(opacity))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(appearance.border.opacity(max(0.22, opacity)), lineWidth: 1)
        )
        .shadow(color: .black.opacity((appearance.isRetroBody ? 0.36 : 0.14) * opacity), radius: 14, y: 4)
    }

    /// Ultra-slim pure-framing bottom bar when user minimizes the control deck.
    private var minimizedDeck: some View {
        HStack(spacing: 12) {
            Button {
                camera.playDialTick()
                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                    camera.deckMinimized = false
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("展开")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(appearance.primaryText)
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(appearance.panelSurface.opacity(max(0.55, camera.deckOpacity)), in: Capsule())
                .overlay(Capsule().strokeBorder(appearance.border, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("deck-minimize-toggle")
            .accessibilityLabel("展开底部控制面板")
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { camera.manualShutter() } label: {
                ZStack {
                    Circle()
                        .strokeBorder(camera.videoMode ? Color.red.opacity(0.92) : appearance.shutterOuter,
                                      lineWidth: 3)
                    if camera.busy {
                        ProgressView().tint(appearance.accent)
                    } else {
                        RoundedRectangle(cornerRadius: camera.recording ? 8 : 40)
                            .fill(camera.videoMode ? Color.red : appearance.shutterInner)
                            .padding(camera.recording ? 16 : 5)
                    }
                }
                .frame(width: 58, height: 58)
                .scaleEffect(camera.lastCaptureFlash ? 0.92 : 1.0)
                .animation(.spring(response: 0.18, dampingFraction: 0.72), value: camera.lastCaptureFlash)
            }
            .disabled(camera.busy || !camera.ready || camera.preview == nil)
            .buttonStyle(.plain)
            .accessibilityIdentifier("camera-shutter")
            .accessibilityLabel(camera.countdown > 0 ? "取消倒计时" : camera.videoMode ? (camera.recording ? "停止录像" : "开始录像") : "拍照")

            HStack(spacing: 8) {
                if let thumbnail = camera.thumbnail {
                    Button {
                        camera.playDialTick()
                        sheet = .localResult
                    } label: {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 38, height: 38)
                            .clipShape(.rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(appearance.accent, lineWidth: 1.4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("最近成片")
                } else if camera.ready {
                    compactChip("camera.rotate", active: false, size: 38, label: "切换前后镜头") {
                        camera.switchLens()
                    }
                    .disabled(camera.busy || camera.recording)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: 485)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera-controls")
    }

    private var adjustModePill: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(appearance.accent)
            Text("拖动或双指缩放参考轮廓")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
            if !camera.poseAdjustment.isIdentity {
                Button("复位") {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        camera.resetPoseAdjustment()
                    }
                }
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(appearance.accentText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(appearance.accent, in: Capsule())
            }
            Button("完成") {
                camera.adjustingPose = false
            }
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.72), in: Capsule())
        .buttonStyle(.plain)
    }

    private var intensityBar: some View {
        HStack(spacing: 10) {
            Text(camera.film.rawValue)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
            Slider(value: $camera.filmIntensity, in: 0.2...1.0)
                .tint(appearance.accent)
                .accessibilityLabel("滤镜强度")
            Text("\(Int((camera.filmIntensity * 100).rounded()))%")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(appearance.accent)
                .frame(width: 36, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.68), in: Capsule())
        .frame(maxWidth: 320)
    }

    private var zoomBar: some View {
        Group {
            if camera.ready {
                HStack(spacing: 4) {
                    ForEach(camera.labels, id: \.self) { label in
                        let selected = camera.zoom == label
                        Button {
                            camera.playDialTick()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                                camera.setZoom(label)
                            }
                        } label: {
                            Text(label + "×")
                                .font(.system(size: 11, weight: selected ? .bold : .semibold, design: .monospaced))
                                .padding(.horizontal, 9.5)
                                .frame(height: 29)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(appearance.accent)
                                            .matchedGeometryEffect(id: "zoom-active-pill", in: zoomNamespace)
                                    } else {
                                        Capsule().fill(.black.opacity(0.52))
                                    }
                                }
                                .foregroundStyle(selected ? appearance.accentText : .white)
                        }
                        .disabled(camera.recording || camera.busy)
                        .accessibilityLabel(label + " 倍变焦")
                    }
                }
                .padding(3)
                .background(.black.opacity(0.28), in: Capsule())
                .buttonStyle(.plain)
            }
        }
    }

    /// Compact quick-control row integrated into the top of the bottom/side deck (zero top-bar clutter).
    private func integratedQuickBar(landscape: Bool) -> some View {
        HStack(spacing: 7) {
            Button {
                camera.playDialTick()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                    camera.poseEnabled.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: camera.poseEnabled ? "figure.stand" : "eye.slash")
                        .font(.system(size: 11, weight: .bold))
                    Text(camera.poseEnabled ? "姿势" : "姿势关")
                        .font(.system(size: 11.5, weight: .bold))
                        .lineLimit(1)
                }
                .foregroundStyle(camera.poseEnabled ? appearance.accentText : appearance.secondaryText)
                .padding(.horizontal, 10)
                .frame(height: 31)
                .background(camera.poseEnabled ? appearance.accent : appearance.panelSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(camera.poseEnabled ? .clear : appearance.border, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pose-master-toggle")
            .accessibilityLabel(camera.poseEnabled ? "关闭姿势参考" : "开启姿势参考")
            .accessibilityValue(camera.poseEnabled ? "开启" : "关闭")

            if !landscape && camera.showDeckQuickShortcuts {
                if !camera.videoMode && !camera.live {
                    Button {
                        camera.playDialTick()
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            camera.cycleRatio()
                        }
                    } label: {
                        Text(camera.ratio.label(landscape: false))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(appearance.primaryText)
                            .padding(.horizontal, 9.5)
                            .frame(height: 31)
                            .background(appearance.panelSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(appearance.border, lineWidth: 0.6))
                    }
                    .accessibilityLabel("切换画幅比例")
                }

                if camera.supportsLive && !camera.videoMode {
                    compactChip("livephoto",
                                active: camera.live,
                                size: 31,
                                label: camera.live ? "关闭实况照片" : "开启实况照片") {
                        camera.playDialTick()
                        Task { await camera.toggleLive() }
                    }
                    .disabled(camera.busy)
                }
            }

            Spacer(minLength: 4)

            compactChip("slider.horizontal.3", active: false, size: 31, label: "拍摄设置") {
                camera.playDialTick()
                sheet = .settings
            }

            if camera.ready {
                compactChip("camera.rotate", active: false, size: 31, label: "切换前后镜头") {
                    camera.switchLens()
                }
                .disabled(camera.busy || camera.recording)
                .accessibilityIdentifier("camera-lens")
                .accessibilityValue(camera.frontFacing ? "前置" : "后置")
            }

            if !landscape {
                compactChip("chevron.down", active: false, size: 31, label: "收起底部控制面板") {
                    camera.playDialTick()
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        camera.deckMinimized = true
                    }
                }
                .accessibilityIdentifier("deck-minimize-toggle")
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera-toolbar")
        .accessibilityValue(landscape ? "横向" : "竖向")
    }

    private func compactChip(_ icon: String, active: Bool, size: CGFloat = 34, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size <= 32 ? 13 : 14, weight: .semibold))
                .foregroundStyle(active ? appearance.accentText : appearance.primaryText)
                .frame(width: size, height: size)
                .background(active ? appearance.accent : appearance.panelSurface, in: Circle())
                .overlay(Circle().strokeBorder(active ? .clear : appearance.border, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Viewfinder

    private func previewImage(landscape: Bool) -> UIImage? {
        guard camera.ready, let image = camera.preview,
              (image.size.width > image.size.height) == landscape else { return nil }
        return image
    }

    private func finder(aspect: CGFloat, landscape: Bool) -> some View {
        GeometryReader { geo in
            let ratio = max(0.2, aspect)
            let width = min(geo.size.width, geo.size.height * ratio)
            let height = min(geo.size.height, geo.size.width / ratio)
            let size = CGSize(width: width, height: height)
            let inset = abs(width - geo.size.width) > 1 || abs(height - geo.size.height) > 1
            ZStack {
                if inset, let image = previewImage(landscape: landscape) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped().blur(radius: 26)
                        .overlay(appearance.canvasBackground.opacity(appearance.isRetroBody ? 0.58 : 0.45))
                        .accessibilityHidden(true)
                } else {
                    appearance.canvasBackground
                }
                viewfinder(size: size, landscape: landscape)
                    .frame(width: width, height: height)
                    .clipped()
                    .overlay {
                        if inset {
                            Rectangle()
                                .strokeBorder(appearance.accent.opacity(0.62), lineWidth: 1.2)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .overlay {
                Rectangle().fill(.clear)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("相机取景框")
                    .accessibilityIdentifier("camera-finder")
                    .accessibilityValue(inset ? "指定比例取景" : "满屏取景")
                    .allowsHitTesting(false)
            }
        }
    }

    private func viewfinder(size: CGSize, landscape: Bool) -> some View {
        let guide = camera.framingGuide
        let dynamicOutlineColor = appearance.outlineColor(
            for: camera.guidanceState.level,
            guidanceActive: camera.guidance && !camera.videoMode && camera.ready
        )
        return ZStack {
            Color(red: 0.10, green: 0.10, blue: 0.10)
            if let image = previewImage(landscape: landscape) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height).clipped()
                    .blur(radius: camera.lensSwitching ? 8 : 0)
                    .opacity(camera.lensSwitching ? 0.78 : 1.0)
                    .animation(.easeInOut(duration: 0.22), value: camera.lensSwitching)
                    .accessibilityHidden(true)
            } else {
                LinearGradient(
                    colors: appearance.isRetroBody
                        ? [Color(red: 0.22, green: 0.20, blue: 0.18), Color(red: 0.11, green: 0.10, blue: 0.09)]
                        : [Color(red: 0.88, green: 0.85, blue: 0.79), Color(red: 0.76, green: 0.73, blue: 0.67)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if camera.poseEnabled, camera.referenceVisible, let selected = camera.selected {
                PoseArtwork(
                    template: selected,
                    outline: camera.outline,
                    mirrored: camera.mirrored,
                    photoOpacity: camera.opacity,
                    fitToFrame: true,
                    framingGuide: guide,
                    adjustment: camera.poseAdjustment,
                    outlineColor: dynamicOutlineColor,
                    alignedPulse: camera.guidanceState.ready
                )
                .accessibilityHidden(true)
                .allowsHitTesting(false)

                Rectangle().fill(.clear)
                    .frame(width: size.width, height: size.height)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("姿势参考")
                    .accessibilityValue(selected.title)
                    .accessibilityIdentifier("pose-guide")
                    .allowsHitTesting(false)
            }

            if guide != .off {
                Group {
                    if guide == .thirds {
                        ThirdsGrid().stroke(.white.opacity(0.28), lineWidth: 0.7)
                    } else {
                        let point = camera.selected.map {
                            PoseComposition(template: $0, aspect: size.width / max(size.height, 1), guide: guide).focalPoint
                        } ?? CGPoint(x: 0.382, y: 0.382)
                        let focus = CGPoint(x: camera.mirrored ? 1 - point.x : point.x, y: point.y)
                        GoldenSpiral(focalPoint: focus)
                            .stroke(appearance.accent.opacity(0.78), style: StrokeStyle(lineWidth: 1.0, dash: [5, 4]))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(guide.rawValue)
                .accessibilityIdentifier("framing-overlay")
                .allowsHitTesting(false)
            }

            if camera.levelGuideEnabled && camera.ready {
                HorizonLevelOverlayView(
                    reading: levelMonitor.reading,
                    settled: levelMonitor.settledLevel,
                    appearance: appearance
                )
            }

            if camera.poseEnabled && camera.adjustingPose && camera.referenceVisible && camera.selected != nil {
                PoseAdjustmentGestureLayer(
                    frameSize: size,
                    adjustment: $camera.poseAdjustment,
                    accentColor: appearance.accent,
                    onReset: { camera.resetPoseAdjustment() }
                )
            } else if previewImage(landscape: landscape) != nil {
                Color.clear.contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                if pinchStartZoom == nil { pinchStartZoom = camera.zoom }
                                if let base = pinchStartZoom {
                                    camera.applyPinchZoom(from: base, scale: value)
                                }
                            }
                            .onEnded { _ in pinchStartZoom = nil }
                    )
                    .simultaneousGesture(
                        TapGesture(count: 2).onEnded {
                            if !camera.busy && !camera.recording {
                                camera.switchLens()
                            }
                        }
                    )
                    .gesture(SpatialTapGesture().onEnded { tap in
                        let frame = CameraModel.framing(source: camera.cameraAspect,
                                                        output: size.width / max(size.height, 1), fill: true)
                        let x = ((tap.location.x / max(size.width, 1)) - 0.5) / frame.width + 0.5
                        let y = ((tap.location.y / max(size.height, 1)) - 0.5) / frame.height + 0.5
                        camera.engine.focus(at: CGPoint(x: x, y: y))
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                            focusMarker = tap.location
                        }
                        focusTask?.cancel()
                        focusTask = Task {
                            do { try await Task.sleep(for: .seconds(1)) } catch { return }
                            withAnimation(.easeOut(duration: 0.2)) { focusMarker = nil }
                        }
                    })
                if let focusMarker {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(appearance.accent, lineWidth: 1.5)
                        .frame(width: 48, height: 48)
                        .position(focusMarker)
                        .transition(.scale(scale: 1.25).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }

            if camera.lastCaptureFlash {
                Color.black.opacity(0.65)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if !camera.ready {
                VStack(spacing: 8) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(appearance.accent)
                    Text(camera.cameraNotice.isEmpty ? "正在打开相机" : camera.cameraNotice)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if !camera.cameraNotice.isEmpty {
                        Button("重新打开") { Task { await camera.start() } }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(appearance.accent)
                    }
                }
                .padding(14)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
            }

            if camera.countdown > 0 {
                Text("\(camera.countdown)")
                    .font(.system(size: 88, weight: .light, design: .monospaced))
                    .foregroundStyle(appearance.accent)
                    .accessibilityLabel("倒计时 \(camera.countdown) 秒")
                    .shadow(color: .black.opacity(0.45), radius: 14)
            }
        }
    }

    // MARK: - Bottom Camera Deck

    private func controls(landscape: Bool) -> some View {
        VStack(spacing: landscape ? 8 : 9) {
            integratedQuickBar(landscape: landscape)

            HStack(spacing: 6) {
                FilmSelector(film: $camera.film, appearance: appearance, locked: camera.recording || camera.busy) {
                    camera.playDialTick()
                }
                if !landscape && camera.film != .original {
                    Button {
                        camera.playDialTick()
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            showIntensitySlider.toggle()
                        }
                    } label: {
                        Image(systemName: "dial.medium")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(showIntensitySlider ? appearance.accentText : appearance.primaryText)
                            .frame(width: 30, height: 30)
                            .background(showIntensitySlider ? appearance.accent : appearance.panelSurface, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("调节滤镜强度")
                }
            }

            if camera.poseEnabled {
                HStack(spacing: 7) {
                    round(camera.referenceVisible ? "person.crop.rectangle" : "eye.slash",
                          active: camera.referenceVisible,
                          label: "显示或隐藏参考") {
                        camera.playDialTick()
                        camera.referenceVisible.toggle()
                    }
                    round("arrow.left.and.right",
                          active: camera.mirrored,
                          label: "左右翻转示范") {
                        camera.playDialTick()
                        camera.mirrored.toggle()
                    }
                    Slider(value: $camera.opacity)
                        .tint(appearance.accent)
                        .accessibilityLabel("参考图透明度")
                    round("figure.stand",
                          active: camera.outline,
                          label: "显示或隐藏轮廓") {
                        camera.playDialTick()
                        camera.outline.toggle()
                    }
                    if !landscape {
                        round("arrow.up.and.down.and.arrow.left.and.right",
                              active: camera.adjustingPose || !camera.poseAdjustment.isIdentity,
                              label: "微调参考位置") {
                            camera.playDialTick()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                camera.adjustingPose.toggle()
                            }
                        }
                        round("pip",
                              active: camera.pipReferenceVisible,
                              label: "小窗示范") {
                            camera.playDialTick()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                camera.pipReferenceVisible.toggle()
                            }
                        }
                    }
                }
                .disabled(camera.selected == nil)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            HStack(spacing: landscape ? 8 : 10) {
                // Left: Pose Library + Quick Prev/Next pose switch
                HStack(spacing: 4) {
                    if !landscape && camera.poseEnabled {
                        Button { camera.stepPose(by: -1) } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(appearance.primaryText)
                                .frame(width: 24, height: 42)
                                .background(appearance.panelSurface, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .accessibilityLabel("上一张姿势")
                    }

                    Button {
                        camera.playDialTick()
                        sheet = .library
                    } label: {
                        VStack(spacing: 4) {
                            Group {
                                if camera.poseEnabled, let pose = camera.selected {
                                    PoseArtwork(template: pose, outline: true, mirrored: false,
                                                photoOpacity: 1, outlineColor: appearance.accent)
                                } else {
                                    Image(systemName: camera.poseEnabled ? "square.grid.2x2" : "eye.slash")
                                        .font(.system(size: 18))
                                        .foregroundStyle(camera.poseEnabled ? appearance.primaryText : appearance.secondaryText)
                                }
                            }
                            .frame(width: 48, height: 42)
                            .background(appearance.panelSurface)
                            .clipShape(.rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(appearance.border, lineWidth: 0.8))
                            Text("姿势库")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(appearance.primaryText)
                        }
                    }
                    .accessibilityLabel("姿势库")

                    if !landscape && camera.poseEnabled {
                        Button { camera.stepPose(by: 1) } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(appearance.primaryText)
                                .frame(width: 24, height: 42)
                                .background(appearance.panelSurface, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .accessibilityLabel("下一张姿势")
                    }
                }
                .frame(maxWidth: .infinity)

                // Center: Tactile Cream / Retro CCD Shutter
                Button { camera.manualShutter() } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(camera.videoMode ? Color.red.opacity(0.92) : appearance.shutterOuter,
                                          lineWidth: 3)
                        if camera.busy {
                            ProgressView().tint(appearance.accent)
                        } else {
                            RoundedRectangle(cornerRadius: camera.recording ? 9 : 45)
                                .fill(camera.videoMode ? Color.red : appearance.shutterInner)
                                .padding(camera.recording ? 20 : 6)
                                .shadow(color: appearance.accent.opacity(0.35), radius: 5, y: 1)
                        }
                    }
                    .frame(width: landscape ? 56 : 66, height: landscape ? 56 : 66)
                    .scaleEffect(camera.lastCaptureFlash ? 0.92 : 1.0)
                    .animation(.spring(response: 0.18, dampingFraction: 0.72), value: camera.lastCaptureFlash)
                }
                .disabled(camera.busy || !camera.ready || camera.preview == nil)
                .accessibilityIdentifier("camera-shutter")
                .accessibilityLabel(camera.countdown > 0 ? "取消倒计时" : camera.videoMode ? (camera.recording ? "停止录像" : "开始录像") : "拍照")

                // Right: Auto / Smile Shutter + Recent Capture Thumbnail
                HStack(spacing: 8) {
                    let smartActive = camera.auto || camera.smileShutterEnabled
                    let canAutoPose = camera.poseEnabled && camera.referenceVisible && !camera.videoMode
                        && camera.ready && camera.guidance && camera.selected?.canGuide == true
                    Button {
                        camera.playDialTick()
                        if camera.smileShutterEnabled && !canAutoPose {
                            camera.smileShutterEnabled = false
                        } else {
                            camera.auto.toggle()
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: camera.smileShutterEnabled && !camera.auto ? "face.smiling" : "sparkles")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: camera.thumbnail != nil && !landscape ? 42 : 48, height: 42)
                                .background(smartActive ? appearance.accent : appearance.panelSurface, in: .rect(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(smartActive ? .clear : appearance.border, lineWidth: 0.8))
                                .foregroundStyle(smartActive ? appearance.accentText : appearance.primaryText)
                            Text(camera.auto ? "等待姿势" : (camera.smileShutterEnabled ? "微笑抓拍" : "自动快门"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(appearance.primaryText)
                                .lineLimit(1)
                        }
                    }
                    .disabled(!canAutoPose && !camera.smileShutterEnabled)

                    if let thumbnail = camera.thumbnail, !landscape {
                        Button {
                            camera.playDialTick()
                            sheet = .localResult
                        } label: {
                            VStack(spacing: 4) {
                                Image(uiImage: thumbnail)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 42, height: 42)
                                    .clipShape(.rect(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(appearance.accent, lineWidth: 1.5))
                                Text("成片")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(appearance.primaryText)
                            }
                        }
                        .accessibilityLabel("最近成片")
                        .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity)
                .animation(.spring(response: 0.34, dampingFraction: 0.74), value: camera.thumbnail != nil)
            }
            .buttonStyle(.plain)

            HStack(spacing: 28) {
                modeLabel("拍照", chosen: !camera.videoMode) { await camera.changeMode(toVideo: false) }
                modeLabel("录像", chosen: camera.videoMode) { await camera.changeMode(toVideo: true) }
            }
            .disabled(camera.recording || camera.busy)
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: camera.poseEnabled)
        .frame(maxWidth: 485)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera-controls")
    }

    private func modeLabel(_ text: String, chosen: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            camera.playDialTick()
            Task {
                await action()
            }
        } label: {
            VStack(spacing: 4) {
                Text(text)
                    .font(.system(size: 13, weight: chosen ? .bold : .medium))
                    .foregroundStyle(chosen ? appearance.primaryText : appearance.secondaryText)
                ZStack {
                    Capsule().fill(.clear).frame(width: 20, height: 2.5)
                    if chosen {
                        Capsule()
                            .fill(appearance.accent)
                            .frame(width: 20, height: 2.5)
                            .matchedGeometryEffect(id: "mode-indicator", in: modeNamespace)
                    }
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: chosen)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func round(_ icon: String, active: Bool = false, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? appearance.accentText : appearance.primaryText)
                .frame(width: 36, height: 36)
                .background(active ? appearance.accent : appearance.panelSurface, in: Circle())
                .overlay(Circle().strokeBorder(active ? .clear : appearance.border, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Settings Sheet

    private var settings: some View {
        NavigationStack {
            Form {
                Section("创意工具") {
                    Button {
                        sheet = .collage
                    } label: {
                        Label("美丽时刻 · 拼图工坊", systemImage: "rectangle.grid.2x2")
                    }
                    .accessibilityLabel("拼图工坊")
                }
                Section("AI 智能辅助") {
                    Toggle("显示姿势参考", isOn: $camera.poseEnabled)
                    Toggle("AI 智能识景推荐", isOn: $camera.aiSceneEnabled)
                        .disabled(!camera.poseEnabled || camera.videoMode)
                    Toggle("AI 自动切换姿势", isOn: $camera.aiAutoApplyPose)
                        .disabled(!camera.poseEnabled || !camera.aiSceneEnabled || camera.videoMode)
                    Picker("构图辅助", selection: $camera.framingGuide) {
                        ForEach(FramingGuide.allCases) { item in Text(item.rawValue).tag(item) }
                    }
                    .accessibilityIdentifier("framing-guide")
                    Picker("比例", selection: $camera.ratio) {
                        ForEach(PhotoRatio.allCases) { item in
                            Text(item.label(landscape: cameraOrientation.isLandscape)).tag(item)
                        }
                    }
                    .accessibilityIdentifier("photo-ratio")
                    .disabled(camera.live || camera.videoMode)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("自动快门模式")
                        Picker("自动快门模式", selection: $camera.shutterMode) {
                            ForEach(ShutterMode.allCases) { item in Text(item.rawValue).tag(item) }
                        }
                        .pickerStyle(.segmented)
                        .disabled(!camera.guidance || camera.videoMode)
                    }
                    Toggle("水平仪与仰拍引导", isOn: $camera.levelGuideEnabled)
                    Toggle("闭眼防废片检测", isOn: $camera.blinkGuardEnabled)
                        .disabled(camera.videoMode)
                    Toggle("微笑自动抓拍", isOn: $camera.smileShutterEnabled)
                        .disabled(camera.videoMode)
                    Toggle("智能姿势提示", isOn: $camera.guidance)
                    Toggle("语音播报引导（帮拍推荐）", isOn: $camera.voiceGuidanceEnabled)
                        .disabled(!camera.guidance || camera.videoMode)
                }
                Section("CCD 胶片与水印边框") {
                    Toggle("日期水印（\(RetroDateStamp.label(for: .now, style: camera.dateStampStyle))）",
                           isOn: $camera.dateStampEnabled)
                    Picker("日期水印样式", selection: $camera.dateStampStyle) {
                        ForEach(DateStampStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .disabled(!camera.dateStampEnabled)
                    Picker("拍照自动 EXIF 边框", selection: $camera.autoExifFrameStyle) {
                        ForEach(PhotoFrameStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .disabled(camera.live || camera.videoMode)
                    if camera.film != .original {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("当前滤镜强度（\(camera.film.rawValue)）")
                                Spacer()
                                Text("\(Int((camera.filmIntensity * 100).rounded()))%").monospacedDigit()
                            }
                            Slider(value: $camera.filmIntensity, in: 0.2...1.0, step: 0.05)
                        }
                    }
                }
                Section("界面与画质") {
                    Toggle("底栏显示画幅与实况快捷钮", isOn: $camera.showDeckQuickShortcuts)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("底栏面板透明度")
                            Spacer()
                            Text("\(Int((camera.deckOpacity * 100).rounded()))%").monospacedDigit()
                        }
                        Slider(value: $camera.deckOpacity, in: 0.15...1.0, step: 0.05)
                            .accessibilityLabel("底栏面板透明度")
                        HStack(spacing: 8) {
                            ForEach([("极透 25%", 0.25), ("通透 60%", 0.60), ("经典 88%", 0.88)], id: \.0) { preset in
                                let active = abs(camera.deckOpacity - preset.1) < 0.04
                                Button(preset.0) {
                                    camera.playDialTick()
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        camera.deckOpacity = preset.1
                                    }
                                }
                                .font(.system(size: 11.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? appearance.accentText : appearance.primaryText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? appearance.accent : appearance.panelSurface, in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Picker("照片分辨率", selection: $camera.photoResolution) {
                        ForEach(PhotoResolution.allCases) { resolution in
                            let mp = resolution == .standard ? camera.photoCapabilities.standardMP : camera.photoCapabilities.maximumMP
                            Text(mp > 0 ? "\(resolution.rawValue) · 约 \(mp) MP" : resolution.rawValue).tag(resolution)
                        }
                    }
                    .disabled(camera.live || camera.videoMode || camera.busy)
                    Picker("照片格式", selection: $camera.photoFormat) {
                        Text("HEIF").tag(PhotoFormat.heif)
                        Text("JPEG").tag(PhotoFormat.jpeg)
                    }
                    .disabled(camera.videoMode || camera.busy)
                    if camera.ready && !camera.photoCapabilities.supportsHEIF && camera.photoFormat == .heif {
                        Text("当前镜头使用 JPEG 格式。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if camera.photoCapabilities.maximumExposure > camera.photoCapabilities.minimumExposure {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("曝光补偿")
                                Spacer()
                                Text(String(format: "%+.1f EV", camera.exposureBias)).monospacedDigit()
                                Button("重置") { camera.exposureBias = 0 }.buttonStyle(.borderless)
                            }
                            Slider(value: $camera.exposureBias,
                                   in: camera.photoCapabilities.minimumExposure...camera.photoCapabilities.maximumExposure,
                                   step: 0.3)
                        }
                    }
                    Text("最高像素随镜头与拍摄条件变化。选择原始比例保留完整感光画面。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("拍摄") {
                    Toggle("闪光灯", isOn: $camera.flash).disabled(!camera.supportsFlash || camera.videoMode)
                    Toggle("夜间补光", isOn: Binding(get: { camera.torch }, set: { _ in camera.toggleTorch() }))
                        .disabled(!camera.supportsTorch)
                    Toggle("实况照片", isOn: Binding(get: { camera.live }, set: { _ in Task { await camera.toggleLive() } }))
                        .disabled(!camera.supportsLive || camera.videoMode || camera.busy)
                    Picker("倒计时", selection: $camera.timer) {
                        Text("关闭").tag(0)
                        Text("3 秒").tag(3)
                        Text("5 秒").tag(5)
                        Text("10 秒").tag(10)
                    }
                }
            }
            .navigationTitle("拍摄设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { sheet = nil } } }
            .tint(appearance.accent)
        }
    }

    // MARK: - Orientation

    private func readDeviceOrientation() {
        if let value = OrientationReader.cameraInterfaceOrientation(for: UIDevice.current.orientation) {
            deviceOrientation = value
        }
    }

    private func syncOrientation() {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        if let orientation = window?.windowScene?.interfaceOrientation, orientation != .unknown {
            systemOrientation = orientation
        }
        readDeviceOrientation()
    }

    private func layoutOrientation(for size: CGSize) -> UIInterfaceOrientation {
        if size.width > size.height {
            if systemOrientation.isLandscape { return systemOrientation }
            if let deviceOrientation, deviceOrientation.isLandscape { return deviceOrientation }
            return .landscapeRight
        }
        return systemOrientation.isPortrait ? systemOrientation : .portrait
    }
}

private struct OrientationReader: UIViewControllerRepresentable {
    var changed: (UIInterfaceOrientation) -> Void

    static func cameraInterfaceOrientation(for device: UIDeviceOrientation) -> UIInterfaceOrientation? {
        switch device {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return nil
        }
    }

    static func displayQuarterTurns(_ orientation: UIInterfaceOrientation) -> Int {
        switch orientation {
        case .landscapeRight: 1
        case .portraitUpsideDown: 2
        case .landscapeLeft: 3
        default: 0
        }
    }

    static func relativeQuarterTurns(from system: UIInterfaceOrientation, to physical: UIInterfaceOrientation) -> Int {
        let delta = (displayQuarterTurns(physical) - displayQuarterTurns(system) + 4) % 4
        return delta > 2 ? delta - 4 : delta
    }

    static func rotatedInsets(_ insets: EdgeInsets, quarter: Int) -> EdgeInsets {
        switch quarter {
        case 1: EdgeInsets(top: insets.trailing, leading: insets.top,
                           bottom: insets.leading, trailing: insets.bottom)
        case -1: EdgeInsets(top: insets.leading, leading: insets.bottom,
                            bottom: insets.trailing, trailing: insets.top)
        default: insets
        }
    }

    static func angle(for orientation: UIInterfaceOrientation) -> CGFloat {
        switch orientation {
        case .landscapeLeft: 180
        case .landscapeRight: 0
        case .portraitUpsideDown: 270
        default: 90
        }
    }

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.changed = changed
        return observer
    }

    func updateUIViewController(_ uiViewController: Observer, context: Context) {
        uiViewController.changed = changed
    }

    final class Observer: UIViewController {
        var changed: ((UIInterfaceOrientation) -> Void)?
        private var last: UIInterfaceOrientation?

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            guard let orientation = view.window?.windowScene?.interfaceOrientation else { return }
            guard orientation != .unknown, orientation != last else { return }
            last = orientation
            DispatchQueue.main.async { [weak self] in self?.changed?(orientation) }
        }
    }
}

private struct ThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for multiplier in [1.0 / 3, 2.0 / 3] {
            let x = rect.width * multiplier
            let y = rect.height * multiplier
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rect.height))
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return path
    }
}

private struct GoldenSpiral: Shape {
    let focalPoint: CGPoint

    func path(in rect: CGRect) -> Path {
        let x = min(0.84, max(0.16, focalPoint.x))
        let y = min(0.84, max(0.16, focalPoint.y))
        let center = CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        let direction: CGFloat = x > 0.5 ? -1 : 1
        let phi = (1 + sqrt(5.0)) / 2
        let offsets = (0...120).map { index -> CGPoint in
            let angle = (Double(index) / 120 - 1) * 4 * .pi
            let radius = pow(phi, 2 * angle / .pi)
            return CGPoint(x: direction * radius * cos(angle - 0.35), y: radius * sin(angle - 0.35))
        }
        let edge = rect.insetBy(dx: rect.width * 0.035, dy: rect.height * 0.035)
        let scale = offsets.reduce(CGFloat.greatestFiniteMagnitude) { limit, point in
            let horizontal = point.x < 0 ? center.x - edge.minX : edge.maxX - center.x
            let vertical = point.y < 0 ? center.y - edge.minY : edge.maxY - center.y
            return min(limit, horizontal / max(abs(point.x), 0.0001), vertical / max(abs(point.y), 0.0001))
        }
        var path = Path()
        path.move(to: center)
        for offset in offsets {
            path.addLine(to: CGPoint(x: center.x + scale * offset.x, y: center.y + scale * offset.y))
        }
        return path
    }
}

private struct FilmSelector: View {
    @Binding var film: Film
    let appearance: CameraAppearance
    var locked: Bool
    var onSelect: () -> Void = {}

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Film.allCases) { value in
                        let selected = film == value
                        Button {
                            onSelect()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                film = value
                            }
                        } label: {
                            Text(value.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .foregroundStyle(selected ? appearance.accentText : appearance.primaryText)
                                .background(selected ? appearance.accent : appearance.panelSurface, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(selected ? .clear : appearance.border, lineWidth: 0.6)
                                )
                        }
                        .id(value.id)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .buttonStyle(.plain)
            }
            .onChange(of: film) { _, selected in
                withAnimation(.easeOut(duration: 0.20)) { reader.scrollTo(selected.id, anchor: .center) }
            }
        }
        .disabled(locked)
    }
}
