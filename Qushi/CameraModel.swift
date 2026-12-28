import SwiftUI
import PhotosUI
import Vision
import CoreImage

enum PhotoRatio: String, CaseIterable, Identifiable {
    case screen = "满屏"
    case sensor = "原始"
    case standard = "3:4"
    case square = "1:1"
    case wide = "9:16"

    var id: String { rawValue }

    func label(landscape: Bool) -> String {
        guard landscape else { return rawValue }
        switch self {
        case .standard: return "4:3"
        case .wide: return "16:9"
        default: return rawValue
        }
    }

    func value(landscape: Bool) -> CGFloat? {
        let portrait: CGFloat
        switch self {
        case .screen, .sensor: return nil
        case .standard: portrait = 0.75
        case .square: portrait = 1
        case .wide: portrait = 9.0 / 16.0
        }
        return landscape ? 1 / portrait : portrait
    }
}

@MainActor final class CameraModel: ObservableObject {
    let engine = CameraEngine()

    @Published var templates = PoseLibrary.builtIn
    @Published private(set) var favorites = Set(UserDefaults.standard.stringArray(forKey: "QushiFavoritePoses") ?? [])
    @Published var selected: PoseTemplate?
    @Published var preview: UIImage?
    @Published var thumbnail: UIImage?
    @Published var lastAssetIdentifier: String?
    @Published var lastCaptureKind: CaptureReviewKind = .photo
    @Published var ready = false
    @Published var busy = false
    @Published var recording = false
    @Published var videoMode = false
    @Published var film: Film = .original {
        didSet {
            engine.setNightMode(film == .night)
            updateAnalysis()
        }
    }
    @Published var filmIntensity: Double = 1.0 {
        didSet { updateAnalysis() }
    }
    @Published var dateStampEnabled: Bool = UserDefaults.standard.bool(forKey: "QushiDateStamp") {
        didSet {
            UserDefaults.standard.set(dateStampEnabled, forKey: "QushiDateStamp")
            updateAnalysis()
        }
    }
    @Published var dateStampStyle: DateStampStyle = DateStampStyle(rawValue: UserDefaults.standard.string(forKey: "QushiDateStampStyle") ?? "") ?? .appleMinimal {
        didSet {
            UserDefaults.standard.set(dateStampStyle.rawValue, forKey: "QushiDateStampStyle")
            updateAnalysis()
        }
    }
    @Published var levelGuideEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "QushiLevelGuideEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "QushiLevelGuideEnabled")
    }() {
        didSet { UserDefaults.standard.set(levelGuideEnabled, forKey: "QushiLevelGuideEnabled") }
    }
    @Published var blinkGuardEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "QushiBlinkGuardEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "QushiBlinkGuardEnabled")
    }() {
        didSet {
            UserDefaults.standard.set(blinkGuardEnabled, forKey: "QushiBlinkGuardEnabled")
            updateAnalysis()
        }
    }
    @Published var smileShutterEnabled: Bool = UserDefaults.standard.bool(forKey: "QushiSmileShutterEnabled") {
        didSet {
            UserDefaults.standard.set(smileShutterEnabled, forKey: "QushiSmileShutterEnabled")
            smileGate.reset()
            updateAnalysis()
        }
    }
    @Published var autoExifFrameStyle: PhotoFrameStyle = PhotoFrameStyle(rawValue: UserDefaults.standard.string(forKey: "QushiAutoExifFrameStyle") ?? "") ?? .none {
        didSet { UserDefaults.standard.set(autoExifFrameStyle.rawValue, forKey: "QushiAutoExifFrameStyle") }
    }
    @Published var showDeckQuickShortcuts: Bool = {
        if UserDefaults.standard.object(forKey: "QushiShowDeckQuickShortcuts") == nil { return true }
        return UserDefaults.standard.bool(forKey: "QushiShowDeckQuickShortcuts")
    }() {
        didSet { UserDefaults.standard.set(showDeckQuickShortcuts, forKey: "QushiShowDeckQuickShortcuts") }
    }
    @Published var deckOpacity: Double = {
        if UserDefaults.standard.object(forKey: "QushiDeckOpacity") == nil { return 0.88 }
        return min(1.0, max(0.15, UserDefaults.standard.double(forKey: "QushiDeckOpacity")))
    }() {
        didSet { UserDefaults.standard.set(deckOpacity, forKey: "QushiDeckOpacity") }
    }
    @Published var deckMinimized = false
    @Published var lastExifSummary: PhotoExifSummary?
    @Published var lastShotBlinkWarning = false
    @Published var lastCaptureFlash = false
    @Published var lensSwitching = false
    @Published var faceExpression: FaceExpressionState = .empty
    @Published var appliedRecipeScene: PoseScene?
    @Published var voiceGuidanceEnabled: Bool = UserDefaults.standard.bool(forKey: "QushiVoiceGuidance") {
        didSet {
            UserDefaults.standard.set(voiceGuidanceEnabled, forKey: "QushiVoiceGuidance")
            if !voiceGuidanceEnabled { speaker.stop() }
        }
    }
    @Published var pipReferenceVisible = false
    @Published var adjustingPose = false
    @Published var poseAdjustment = PoseAdjustment.identity {
        didSet { if oldValue != poseAdjustment { resetMatch() } }
    }
    @Published var guidanceState = GuidanceState.idle
    @Published private(set) var recentPhotos: [UIImage] = []
    @Published var ratio: PhotoRatio = .screen
    @Published var photoResolution: PhotoResolution = .maximum
    @Published var photoFormat: PhotoFormat = .heif
    @Published var photoCapabilities = PhotoCapabilities()
    @Published var exposureBias: Float = 0 {
        didSet { engine.setExposureBias(exposureBias) }
    }
    @Published var viewAspect: CGFloat? {
        didSet { if oldValue != viewAspect { resetMatch() } }
    }
    @Published var framingGuide = FramingGuide(rawValue: UserDefaults.standard.string(forKey: "QushiFramingGuide") ?? "") ?? .thirds {
        didSet {
            UserDefaults.standard.set(framingGuide.rawValue, forKey: "QushiFramingGuide")
            if oldValue != framingGuide { resetMatch() }
        }
    }
    @Published var mirrored = false {
        didSet { if oldValue != mirrored { resetMatch() } }
    }
    @Published var poseEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "QushiPoseEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "QushiPoseEnabled")
    }() {
        didSet {
            UserDefaults.standard.set(poseEnabled, forKey: "QushiPoseEnabled")
            if !poseEnabled {
                auto = false
                adjustingPose = false
                pipReferenceVisible = false
                sceneRecommendation = nil
                aiSceneExpanded = false
                sceneStabilizer.reset()
                speaker.stop()
                resetMatch()
            } else {
                if selected == nil { selected = templates.first }
                referenceVisible = true
            }
            updateAnalysis()
        }
    }
    @Published var aiSceneEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "QushiAISceneEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "QushiAISceneEnabled")
    }() {
        didSet {
            UserDefaults.standard.set(aiSceneEnabled, forKey: "QushiAISceneEnabled")
            if !aiSceneEnabled {
                sceneRecommendation = nil
                aiSceneExpanded = false
                sceneStabilizer.reset()
            }
            updateAnalysis()
        }
    }
    @Published var aiAutoApplyPose: Bool = UserDefaults.standard.bool(forKey: "QushiAIAutoApplyPose") {
        didSet {
            UserDefaults.standard.set(aiAutoApplyPose, forKey: "QushiAIAutoApplyPose")
        }
    }
    @Published var sceneRecommendation: AISceneRecommendation?
    @Published var aiSceneExpanded = false
    @Published var outline = true
    @Published var referenceVisible = true {
        didSet {
            if !referenceVisible {
                auto = false
                adjustingPose = false
                pipReferenceVisible = false
                speaker.stop()
                resetMatch()
            }
            updateAnalysis()
        }
    }
    @Published var opacity = 0.35
    @Published var guidance = true {
        didSet {
            if !guidance { auto = false }
            updateAnalysis()
        }
    }
    @Published var auto = false {
        didSet {
            resetMatch()
            updateAnalysis()
        }
    }
    @Published var shutterMode = ShutterMode.precision { didSet { resetMatch() } }
    @Published var instruction = ""
    @Published var cameraNotice = ""
    @Published var notice = ""
    @Published var labels = ["1"]
    @Published var zoom = "1"
    @Published var supportsLive = false
    @Published var supportsFlash = false
    @Published var supportsTorch = false
    @Published var frontFacing = false
    @Published var live = false
    @Published var flash = false
    @Published var torch = false
    @Published var timer = 0
    @Published var countdown = 0
    private var shutterGate = AutoShutterGate()
    private var guidanceStabilizer = GuidanceStabilizer()
    private var sceneStabilizer = AISceneStabilizer()
    private var smileGate = SmileShutterGate()
    private var recipeUndoState: (film: Film, zoom: String)?
    private var aiDismissedUntil: TimeInterval = 0
    private var aiDismissedScene: PoseScene?
    private let speaker = GuidanceSpeaker()
    private let dialHaptic = UISelectionFeedbackGenerator()
    private let shutterHaptic = UIImpactFeedbackGenerator(style: .rigid)
    private var lastShot: Date = .distantPast
    private var countdownTask: Task<Void, Never>?
    private var sessionStarted = false
    private var libraryIsVisible = false
    #if DEBUG
    private(set) var debugPreviewFrames = 0
    private(set) var debugAnalysisFrames = 0
    private(set) var debugSceneSignals = 0
    private(set) var debugFaceChecks = 0
    #endif

    init() {
        selected = templates.first
        engine.onPreview = { [weak self] image in
            Task { @MainActor in
                guard let self else { return }
                #if DEBUG
                self.debugPreviewFrames += 1
                #endif
                if !self.libraryIsVisible { self.preview = image }
            }
        }
        engine.onPositions = { [weak self] poses, aspect in
            Task { @MainActor in
                guard let self else { return }
                #if DEBUG
                self.debugAnalysisFrames += 1
                #endif
                self.assess(poses, sensorAspect: aspect)
            }
        }
        engine.onFaceExpression = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                #if DEBUG
                self.debugFaceChecks += 1
                #endif
                self.handleFaceExpression(state)
            }
        }
        engine.onSceneSignal = { [weak self] signal in
            Task { @MainActor in
                guard let self else { return }
                #if DEBUG
                self.debugSceneSignals += 1
                #endif
                self.handleSceneSignal(signal)
            }
        }
        engine.onCamera = { [weak self] labels, liveSupport, flashSupport, torchSupport, frontFacing in
            Task { @MainActor in
                guard let self else { return }
                self.labels = labels
                self.supportsLive = liveSupport
                self.supportsFlash = flashSupport
                self.supportsTorch = torchSupport
                if self.frontFacing != frontFacing && !liveSupport { self.live = false }
                self.frontFacing = frontFacing
                if !torchSupport { self.torch = false }
                if !labels.contains(self.zoom) { self.zoom = "1" }
            }
        }
        engine.onPhotoCapabilities = { [weak self] capabilities in
            Task { @MainActor in
                guard let self else { return }
                self.photoCapabilities = capabilities
                let bounded = min(capabilities.maximumExposure, max(capabilities.minimumExposure, self.exposureBias))
                if self.exposureBias != bounded { self.exposureBias = bounded }
            }
        }
        if let items = try? FileManager.default.contentsOfDirectory(at: Self.importDirectory,
                                                                   includingPropertiesForKeys: nil) {
            for item in items where item.pathExtension == "json" {
                if let data = try? Data(contentsOf: item),
                   let item = try? JSONDecoder().decode(PoseTemplate.self, from: data) {
                    templates.append(item)
                }
            }
        }
    }

    func toggleFavorite(_ template: PoseTemplate) {
        if favorites.contains(template.id) { favorites.remove(template.id) }
        else { favorites.insert(template.id) }
        UserDefaults.standard.set(favorites.sorted(), forKey: "QushiFavoritePoses")
    }

    static var importDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("PoseImports", isDirectory: true)
    }

    func playDialTick() {
        dialHaptic.selectionChanged()
    }

    func switchLens() {
        if torch { engine.setTorch(false); torch = false }
        playDialTick()
        lensSwitching = true
        sceneStabilizer.reset()
        aiDismissedScene = nil
        aiDismissedUntil = 0
        recipeUndoState = nil
        appliedRecipeScene = nil
        engine.switchCamera()
        setZoom("1")
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            lensSwitching = false
        }
    }

    func isRecipeApplied(for rec: AISceneRecommendation) -> Bool {
        let filmMatches = film.rawValue == rec.recipe.filmRawValue
        let targetZoom = rec.recipe.preferredZoom
        let zoomMatches = frontFacing || !labels.contains(targetZoom) || zoom == targetZoom
        return filmMatches && zoomMatches
    }

    func toggleSceneRecipe(_ rec: AISceneRecommendation) {
        playDialTick()
        if isRecipeApplied(for: rec), let undo = recipeUndoState {
            film = undo.film
            if !frontFacing, labels.contains(undo.zoom) {
                setZoom(undo.zoom)
            }
            recipeUndoState = nil
            appliedRecipeScene = nil
            return
        }
        recipeUndoState = (film, zoom)
        if let targetFilm = Film(rawValue: rec.recipe.filmRawValue) {
            film = targetFilm
        }
        if !frontFacing, labels.contains(rec.recipe.preferredZoom) {
            setZoom(rec.recipe.preferredZoom)
        }
        appliedRecipeScene = rec.detection.scene
    }

    func applyPinchZoom(from startZoomLabel: String, scale: CGFloat) {
        guard !frontFacing, !recording, !busy, labels.count > 1,
              let base = Double(startZoomLabel) else { return }
        let target = base * Double(scale)
        var bestLabel = zoom
        var bestDist = Double.greatestFiniteMagnitude
        for label in labels {
            guard let value = Double(label), value > 0 else { continue }
            let dist = abs(log(target / value))
            if dist < bestDist {
                bestDist = dist
                bestLabel = label
            }
        }
        if bestLabel != zoom {
            playDialTick()
            setZoom(bestLabel)
        }
    }

    var cameraAspect: CGFloat { (preview?.size.width ?? 3) / max(preview?.size.height ?? 4, 1) }

    func orientedAspect(landscape: Bool) -> CGFloat {
        let raw = preview == nil ? (videoMode ? 16.0 / 9.0 : 4.0 / 3.0) : cameraAspect
        let wide = max(raw, 1 / max(raw, 0.01))
        return landscape ? wide : 1 / wide
    }

    func start() async {
        guard !sessionStarted else { return }
        sessionStarted = true
        do {
            try await engine.start()
            ready = true
            cameraNotice = ""
            updateAnalysis()
            engine.setZoom(zoom)
        } catch {
            sessionStarted = false
            ready = false
            cameraNotice = error.localizedDescription
        }
    }

    func pause() {
        cancelCountdown()
        auto = false
        sceneStabilizer.reset()
        speaker.stop()
        if recording { engine.stopRecording() }
        if torch { engine.setTorch(false); torch = false }
        if sessionStarted { engine.stop() }
        sessionStarted = false
        ready = false
    }

    func select(_ template: PoseTemplate?) {
        applyTemplate(template, manual: true)
    }

    private func applyTemplate(_ template: PoseTemplate?, manual: Bool) {
        if manual {
            sceneStabilizer.noteManualSelection(at: ProcessInfo.processInfo.systemUptime)
        }
        selected = template
        auto = false
        mirrored = false
        adjustingPose = false
        poseAdjustment = .identity
        if template != nil {
            poseEnabled = true
            referenceVisible = true
        } else {
            pipReferenceVisible = false
        }
        resetMatch()
        updateAnalysis()
    }

    func applyRecommendedPose(_ template: PoseTemplate) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        applyTemplate(template, manual: true)
        aiSceneExpanded = false
    }

    func shuffleSceneRecommendations() {
        guard var rec = sceneRecommendation, rec.pool.count > 3 else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        rec.pageIndex += 1
        sceneRecommendation = rec
    }

    func dismissSceneRecommendation() {
        let now = ProcessInfo.processInfo.systemUptime
        aiDismissedScene = sceneRecommendation?.detection.scene
        aiDismissedUntil = now + 25.0
        aiSceneExpanded = false
        sceneRecommendation = nil
    }

    func resetPoseAdjustment() {
        poseAdjustment = .identity
    }

    func stepPose(by delta: Int) {
        guard !templates.isEmpty else { return }
        let pool: [PoseTemplate]
        if let current = selected {
            let sameCategory = templates.filter { $0.category == current.category }
            pool = sameCategory.count > 1 ? sameCategory : templates
        } else {
            pool = templates
        }
        guard !pool.isEmpty else { return }
        let currentIndex = selected.flatMap { current in pool.firstIndex { $0.id == current.id } } ?? 0
        let nextIndex = (currentIndex + delta + pool.count) % pool.count
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        select(pool[nextIndex])
    }

    func cycleRatio() {
        guard !live, !videoMode else { return }
        let order: [PhotoRatio] = [.screen, .standard, .square, .wide, .sensor]
        guard let idx = order.firstIndex(of: ratio) else { ratio = .screen; return }
        ratio = order[(idx + 1) % order.count]
    }

    func cycleTimer() {
        let options = [0, 3, 5, 10]
        guard let idx = options.firstIndex(of: timer) else { timer = 0; return }
        timer = options[(idx + 1) % options.count]
    }

    func setLibraryVisible(_ visible: Bool) {
        libraryIsVisible = visible
        if visible { speaker.stop() }
        updateAnalysis()
    }

    func updateAnalysis() {
        let activeReference = poseEnabled && referenceVisible && selected != nil
        let sceneActive = poseEnabled && aiSceneEnabled && !videoMode && !libraryIsVisible
        let faceActive = !videoMode && !libraryIsVisible && (smileShutterEnabled || (auto && blinkGuardEnabled))
        engine.setAnalysis(film: film, intensity: filmIntensity, dateStamp: dateStampEnabled,
                           dateStampStyle: dateStampStyle,
                           enabled: activeReference && guidance && !videoMode && !libraryIsVisible && selected?.canGuide == true,
                           analysis: selected?.analysis ?? .body,
                           sceneRecognition: sceneActive,
                           faceExpression: faceActive)
        if !sceneActive {
            sceneRecommendation = nil
            aiSceneExpanded = false
            sceneStabilizer.reset()
        }
        if !faceActive {
            faceExpression = .empty
            smileGate.reset()
        }
        if activeReference && selected?.referenceOnly == true && guidance && !videoMode {
            instruction = "手动对照参考图"
            guidanceState = GuidanceState(message: "手动对照参考图", direction: .manual, level: .idle, score: 0, ready: false)
        }
        if !activeReference || !guidance || videoMode {
            instruction = ""
            guidanceState = .idle
            speaker.stop()
        }
    }

    private func handleFaceExpression(_ state: FaceExpressionState) {
        faceExpression = state
        guard smileShutterEnabled, !videoMode, !libraryIsVisible, ready, !busy, countdownTask == nil else {
            smileGate.reset()
            return
        }
        if smileGate.observe(state), Date().timeIntervalSince(lastShot) >= 2.5 {
            takePhoto()
        }
    }

    private func handleSceneSignal(_ signal: SceneSignal) {
        guard poseEnabled, aiSceneEnabled, !videoMode, !libraryIsVisible else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let rawDetection = AISceneClassifier.classify(signal)
        let (stable, sceneChanged) = sceneStabilizer.observe(rawDetection, at: now)
        guard let stable else { return }

        if !sceneChanged, aiDismissedScene == stable.scene, now < aiDismissedUntil {
            return
        }
        if sceneChanged, aiDismissedScene != stable.scene {
            aiDismissedScene = nil
            aiDismissedUntil = 0
        }

        let currentAspect = viewAspect ?? cameraAspect
        let shouldRebuildPool = sceneRecommendation == nil
            || sceneRecommendation?.detection.scene != stable.scene
            || sceneRecommendation?.detection.detectedPeople != stable.detectedPeople

        if shouldRebuildPool {
            let pool = PoseRecommender.recommend(
                for: stable,
                from: templates,
                favorites: favorites,
                aspect: currentAspect,
                guide: framingGuide,
                limit: 12
            )
            guard !pool.isEmpty else { return }
            sceneRecommendation = AISceneRecommendation(detection: stable, pool: pool, pageIndex: 0)

            if aiAutoApplyPose, sceneChanged, sceneStabilizer.canAutoApply(at: now),
               let first = pool.first, selected?.id != first.id {
                applyTemplate(first, manual: false)
            }
        } else if let existing = sceneRecommendation, existing.detection != stable {
            sceneRecommendation = AISceneRecommendation(
                detection: stable,
                pool: existing.pool,
                pageIndex: existing.pageIndex
            )
        }
    }

    func invalidateComposition() {
        resetMatch()
    }

    private func resetMatch() {
        shutterGate.reset()
        guidanceStabilizer.reset()
        speaker.reset()
        instruction = ""
        guidanceState = .idle
    }

    private func assess(_ poses: [PersonPose], sensorAspect: CGFloat) {
        guard poseEnabled, referenceVisible, !videoMode, !libraryIsVisible, guidance, let selected, selected.canGuide else { return }
        let aspect = viewAspect ?? sensorAspect
        let actual = poses.map { Self.convert($0, from: sensorAspect, to: aspect, fill: true) }
        let composition = PoseComposition(template: selected, aspect: aspect, guide: framingGuide)
        let targets = selected.people.map { composition.project($0, mirrored: mirrored, adjustment: poseAdjustment) }
        let result = PoseMatcher.evaluate(targets: targets, actual: actual, mode: shutterMode)
        let now = ProcessInfo.processInfo.systemUptime
        let stabilized = guidanceStabilizer.observe(result, at: now)
        if guidanceState != stabilized { guidanceState = stabilized }
        if instruction != stabilized.message { instruction = stabilized.message }
        speaker.handle(stabilized, voiceEnabled: voiceGuidanceEnabled, at: now)
        guard auto, ready, !busy, countdownTask == nil else { shutterGate.reset(); return }
        let shouldCapture = shutterGate.observe(result, mode: shutterMode, at: now)
        if shouldCapture, Date().timeIntervalSince(lastShot) >= 2.5 {
            if blinkGuardEnabled && faceExpression.hasClosedEye {
                instruction = "请睁眼看镜头"
                return
            }
            auto = false
            takePhoto()
        }
    }

    #if DEBUG
    private var ranPhysicalCheck = false

    func runPhysicalCheckIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("--qushi-camera-check"), !ranPhysicalCheck else { return }
        ranPhysicalCheck = true
        let report = URL.cachesDirectory.appendingPathComponent("QushiDeviceCheck.json")
        var results: [String: String] = ["system": UIDevice.current.systemVersion]
        defer {
            if let data = try? JSONEncoder().encode(results) {
                try? data.write(to: report, options: .atomic)
            }
        }
        results["result"] = "failed"
        guard await waitForPhysicalState({ self.ready && self.preview != nil && !self.frontFacing }) else {
            results["details"] = cameraNotice.isEmpty ? "后置镜头未收到画面" : cameraNotice
            return
        }
        results["rearPreview"] = "passed"
        switchLens()
        guard await waitForPhysicalState({ self.frontFacing }) else {
            results["details"] = "切换前置镜头失败"
            return
        }
        results["frontSwitch"] = "passed"
        switchLens()
        guard await waitForPhysicalState({ !self.frontFacing }) else {
            results["details"] = "切回后置镜头失败"
            return
        }
        results["rearSwitch"] = "passed"
        // Exercise the normal capture and Photos save path without exporting the image from the phone.
        takePhoto()
        guard await waitForPhysicalState({ !self.busy }, timeout: 45) else {
            results["details"] = "等待拍照或相册授权超时"
            return
        }
        guard notice == "已存入相册" else {
            results["details"] = notice.isEmpty ? "未收到相册写入确认" : notice
            return
        }
        results["photoAlbumSave"] = "passed"
        results["recentCapture"] = thumbnail != nil && lastAssetIdentifier != nil ? "passed" : "failed"
        results["result"] = results["recentCapture"] == "passed" ? "passed" : "failed"
    }

    private func waitForPhysicalState(_ condition: () -> Bool, timeout: Double = 10) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        } while Date() < deadline
        return condition()
    }
    #endif

    static func convert(_ pose: PersonPose, from source: CGFloat, to output: CGFloat, fill: Bool) -> PersonPose {
        let transform = framing(source: source, output: output, fill: fill)
        return PersonPose(joints: pose.joints.mapValues { point in
            PosePoint(x: (point.x - 0.5) * transform.width + 0.5,
                      y: (point.y - 0.5) * transform.height + 0.5)
        }.filter { (0...1).contains($0.value.x) && (0...1).contains($0.value.y) })
    }

    static func framing(source: CGFloat, output: CGFloat, fill: Bool) -> CGSize {
        let factor = source / max(output, 0.01)
        if (factor > 1) == fill { return CGSize(width: factor, height: 1) }
        return CGSize(width: 1, height: 1 / max(factor, 0.01))
    }

    func setZoom(_ value: String) { zoom = value; engine.setZoom(value); resetMatch() }

    func toggleLive() async {
        if live { live = false; return }
        guard supportsLive else { notice = CameraProblem.unsupportedLive.localizedDescription; return }
        guard await engine.enableAudio() else { notice = "允许麦克风访问后可拍摄有声实况。"; return }
        live = true
    }

    func toggleTorch() {
        guard supportsTorch else { return }
        torch.toggle()
        engine.setTorch(torch)
    }

    func changeMode(toVideo: Bool) async {
        guard !busy, !recording, videoMode != toVideo else { return }
        if !ready { return }
        busy = true
        defer { busy = false }
        cancelCountdown()
        if toVideo { auto = false }
        if await engine.setVideoMode(toVideo) {
            videoMode = toVideo
            updateAnalysis()
        } else {
            notice = "相机无法切换模式，请重试。"
        }
    }

    func manualShutter() {
        guard ready else { return }
        if videoMode { record(); return }
        if countdownTask != nil { cancelCountdown(); return }
        guard !busy else { return }
        auto = false
        if timer == 0 {
            takePhoto()
        } else {
            countdown = timer
            countdownTask = Task {
                for value in stride(from: timer, through: 1, by: -1) {
                    countdown = value
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
                countdownTask = nil
                countdown = 0
                takePhoto()
            }
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = 0
    }

    private func takePhoto() {
        guard ready, !busy, !videoMode, countdownTask == nil else { return }
        lastShot = .now
        notice = ""
        busy = true
        let filter = film
        let intensity = filmIntensity
        let dateStamp = dateStampEnabled
        let stampStyle = dateStampStyle
        let frameStyle = autoExifFrameStyle
        let checkBlink = blinkGuardEnabled
        let isLive = live
        let intendedAspect = ratio == .sensor ? nil : viewAspect
        shutterHaptic.impactOccurred(intensity: 0.85)
        lastCaptureFlash = true
        Task {
            try? await Task.sleep(for: .milliseconds(95))
            lastCaptureFlash = false
        }
        Task {
            defer { busy = false }
            do {
                let capture = try await engine.take(film: filter, live: isLive, flash: flash, aspect: intendedAspect,
                                                    resolution: photoResolution, format: photoFormat,
                                                    intensity: intensity, dateStamp: dateStamp,
                                                    dateStampStyle: stampStyle,
                                                    frameStyle: isLive ? .none : frameStyle)
                defer { capture.removeTemporaryFiles() }
                let exif = PhotoExifSummary.extract(from: capture.data, filmName: filter.rawValue,
                                                    captureDate: capture.captureDate)
                do {
                    lastAssetIdentifier = try await MediaLibrary.save(capture)
                } catch CameraProblem.originalSaved {
                    notice = "滤镜处理未完成，原始实况已保存。"
                    return
                }
                let (savedPreview, detectedBlink) = await Task.detached(priority: .userInitiated) { () -> (CGImage?, Bool) in
                    let previewCG = MediaLibrary.reviewPhoto(capture)
                    let blink = checkBlink && !isLive && (previewCG.map { FaceExpressionAnalyzer.inspectCapturedImage($0).hasClosedEye } ?? false)
                    return (previewCG, blink)
                }.value
                if let savedPreview {
                    let previewUI = UIImage(cgImage: savedPreview)
                    thumbnail = previewUI
                    recentPhotos.insert(previewUI, at: 0)
                    if recentPhotos.count > 8 { recentPhotos.removeLast(recentPhotos.count - 8) }
                }
                lastExifSummary = exif
                lastShotBlinkWarning = detectedBlink
                lastCaptureKind = capture.movie == nil ? .photo : .livePhoto
                notice = detectedBlink ? "已存入相册 · 可能有人眨眼，建议补拍一张" : "已存入相册"
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    private func record() {
        if recording { engine.stopRecording(); return }
        guard !busy, videoMode else { return }
        busy = true
        Task { [self] in
            let audio = await engine.enableAudio()
            guard ready else { busy = false; return }
            if !audio { notice = "麦克风未授权，本段录像没有声音。" }
            recording = true
            busy = false
            let filter = film
            let options = FilmRenderOptions(intensity: filmIntensity, dateStamp: dateStampEnabled,
                                            dateStampStyle: dateStampStyle, date: .now, lightWeight: true)
            engine.record { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.recording = false
                    self.busy = true
                    defer { self.busy = false }
                    do {
                        let url = try result.get()
                        defer { try? FileManager.default.removeItem(at: url) }
                        self.lastAssetIdentifier = try await MediaLibrary.saveVideo(url, film: filter, options: options)
                        self.thumbnail = await MediaLibrary.reviewVideo(url, film: filter, options: options).map { UIImage(cgImage: $0) }
                        self.lastCaptureKind = .video
                        self.notice = "视频已存入相册"
                    } catch {
                        self.notice = error.localizedDescription
                    }
                }
            }
        }
    }

    func importPose(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CameraProblem.processing }
            let imported = try await Task.detached(priority: .userInitiated) {
                try Self.makeImportedTemplate(data)
            }.value
            templates.append(imported)
            select(imported)
            notice = imported.people.isEmpty ? "未识别到身体关键点，可使用原图手动对照。" : "已添加自选姿势"
        } catch {
            notice = "未能读取照片。若照片储存在 iCloud，请下载后再试。"
        }
    }

    nonisolated static func makeImportedTemplate(_ data: Data, directory: URL = URL.applicationSupportDirectory.appendingPathComponent("PoseImports", isDirectory: true)) throws -> PoseTemplate {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1340
              ] as CFDictionary), let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.86) else {
            throw CameraProblem.processing
        }
        let id = UUID().uuidString
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let imageURL = directory.appendingPathComponent(id + ".jpg")
        let maskURL = directory.appendingPathComponent(id + "-outline.png")
        let jsonURL = directory.appendingPathComponent(id + ".json")
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        let body = ((try? PoseLibrary.observed(in: handler, analysis: .body)) ?? [])
            .filter { $0.center != nil && $0.joints.count >= 6 }
        let closeUps = ((try? PoseLibrary.observed(in: handler, analysis: .closeUp)) ?? [])
            .filter { $0.center != nil && $0.joints.count >= 6 }
        let segmentation = VNGeneratePersonInstanceMaskRequest()
        try? handler.perform([segmentation])
        let instance = segmentation.results?.first
        let detectedCount = instance?.allInstances.count ?? 0
        var analysis = PoseAnalysis.body
        var people: [PersonPose] = []
        let isLargeGroup = body.count >= 5 && body.count >= closeUps.count &&
            body.allSatisfy { $0.joints.count >= 8 }
        if !body.isEmpty && (body.count == detectedCount || isLargeGroup) && body.count >= closeUps.count {
            people = body
        } else if !closeUps.isEmpty && closeUps.count == detectedCount {
            people = closeUps
            analysis = .closeUp
        }
        var mask: String?
        var subjectBounds: PoseSubjectBounds?
        var pixels: CVPixelBuffer?
        if isLargeGroup && detectedCount < body.count {
            // A single semantic foreground matte can include adjacent people that
            // the per-instance mask failed to separate.
            let group = VNGeneratePersonSegmentationRequest()
            group.qualityLevel = .accurate
            group.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try? handler.perform([group])
            pixels = group.results?.first?.pixelBuffer
        }
        if pixels == nil, let instance, !instance.allInstances.isEmpty {
            pixels = try? instance.generateScaledMaskForImage(forInstances: instance.allInstances, from: handler)
        }
        if pixels == nil {
            let foreground = VNGenerateForegroundInstanceMaskRequest()
            try? handler.perform([foreground])
            if let result = foreground.results?.first, !result.allInstances.isEmpty {
                pixels = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
            }
        }
        if let pixels, let outline = Self.personOutline(pixels, width: image.width, height: image.height),
           let data = UIImage(cgImage: outline).pngData() {
            try data.write(to: maskURL, options: .atomic)
            mask = "import:" + maskURL.lastPathComponent
            subjectBounds = PoseSubjectBounds.outline(outline)
        }
        try jpeg.write(to: imageURL, options: .atomic)
        let item = PoseTemplate(id: id, title: "相册参考", category: "自选",
                                direction: people.isEmpty ? "手动对照示范图" : "对照轮廓调整站位与动作",
                                aspect: Double(image.width) / Double(image.height), people: people,
                                image: "import:" + imageURL.lastPathComponent, mask: mask, tags: ["自选", "相册"],
                                analysis: analysis, referenceOnly: people.isEmpty,
                                visiblePeople: max(detectedCount, body.count, closeUps.count),
                                subjectBounds: subjectBounds)
        try JSONEncoder().encode(item).write(to: jsonURL, options: .atomic)
        return item
    }

    nonisolated private static func personOutline(_ pixelBuffer: CVPixelBuffer, width: Int, height: Int) -> CGImage? {
        let raw = CIImage(cvPixelBuffer: pixelBuffer)
        let image = raw.transformed(by: CGAffineTransform(scaleX: CGFloat(width) / raw.extent.width,
                                                           y: CGFloat(height) / raw.extent.height))
        let grow = image.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 3])
        let shrink = image.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 3])
        let border = shrink.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: grow])
            .applyingFilter("CIMaskToAlpha").cropped(to: image.extent)
        return MediaLibrary.context.createCGImage(border, from: image.extent)
    }

    func removeImported(_ template: PoseTemplate) {
        guard template.category == "自选", template.image?.hasPrefix("import:") == true,
              UUID(uuidString: template.id) != nil else { return }
        let directory = Self.importDirectory
        let manifest = directory.appendingPathComponent(template.id + ".json")
        do {
            // The manifest controls visibility. Remove it first so a partial file
            // cleanup cannot reintroduce the deleted entry on the next launch.
            try FileManager.default.removeItem(at: manifest)
            templates.removeAll { $0.id == template.id }
            if selected?.id == template.id { select(nil) }
            if favorites.contains(template.id) { toggleFavorite(template) }
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(template.id + ".jpg"))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(template.id + "-outline.png"))
            Self.artworkCache.removeAllObjects()
        } catch {
            notice = "未能移除自选参考，请重试。"
        }
    }

    private static let artworkCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    static func image(at identifier: String?, pixels: Int = 1340) -> UIImage? {
        guard let identifier else { return nil }
        let limit = pixels <= 192 ? 192 : pixels <= 480 ? 480 : 1340
        let key = "\(limit):\(identifier)" as NSString
        if let cached = artworkCache.object(forKey: key) { return cached }
        let url: URL?
        if identifier.hasPrefix("import:") {
            let name = String(identifier.dropFirst(7))
            guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\") else { return nil }
            url = importDirectory.appendingPathComponent(name)
        } else {
            url = Bundle.main.url(forResource: identifier, withExtension: nil)
        }
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary), let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { return nil }
        let image = UIImage(cgImage: bitmap)
        artworkCache.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
        return image
    }
}
