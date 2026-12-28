package studio.aceskills.qushi.camera

import android.app.Application
import android.content.Context
import android.graphics.*
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.pose.PoseDetection
import com.google.mlkit.vision.pose.PoseLandmark
import com.google.mlkit.vision.pose.defaults.PoseDetectorOptions
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import studio.aceskills.qushi.ai.*
import studio.aceskills.qushi.media.*
import studio.aceskills.qushi.model.*
import studio.aceskills.qushi.sensor.LevelReading
import java.io.File
import java.io.FileOutputStream
import java.util.*
import kotlin.coroutines.resume
import kotlin.math.abs
import kotlin.math.ln

data class CameraUiState(
    val templates: List<PoseTemplate> = emptyList(),
    val favorites: Set<String> = emptySet(),
    val selectedPose: PoseTemplate? = null,
    val poseEnabled: Boolean = true,
    val referenceVisible: Boolean = true,
    val outlineVisible: Boolean = true,
    val mirrored: Boolean = false,
    val opacity: Float = 0.35f,
    val adjustingPose: Boolean = false,
    val poseAdjustment: PoseAdjustment = PoseAdjustment.IDENTITY,
    val pipVisible: Boolean = false,
    val guidanceEnabled: Boolean = true,
    val voiceEnabled: Boolean = false,
    val autoShutter: Boolean = false,
    val shutterMode: ShutterMode = ShutterMode.PRECISION,
    val guidanceState: GuidanceState = GuidanceState.IDLE,
    val film: Film = Film.ORIGINAL,
    val filmIntensity: Float = 1.0f,
    val dateStampEnabled: Boolean = false,
    val dateStampStyle: DateStampStyle = DateStampStyle.MINIMAL_BADGE,
    val autoExifFrameStyle: PhotoFrameStyle = PhotoFrameStyle.NONE,
    val aiSceneEnabled: Boolean = true,
    val aiAutoApplyPose: Boolean = false,
    val sceneRecommendation: AISceneRecommendation? = null,
    val aiSceneExpanded: Boolean = false,
    val levelGuideEnabled: Boolean = true,
    val levelReading: LevelReading = LevelReading.IDLE,
    val levelSettled: Boolean = false,
    val blinkGuardEnabled: Boolean = true,
    val smileShutterEnabled: Boolean = false,
    val faceExpression: FaceExpressionState = FaceExpressionState.EMPTY,
    val showDeckQuickShortcuts: Boolean = true,
    val deckOpacity: Float = 0.88f,
    val deckMinimized: Boolean = false,
    val framingGuide: FramingGuide = FramingGuide.THIRDS,
    val photoRatio: PhotoRatio = PhotoRatio.SCREEN,
    val frontFacing: Boolean = false,
    val videoMode: Boolean = false,
    val recording: Boolean = false,
    val busy: Boolean = false,
    val flashOn: Boolean = false,
    val torchOn: Boolean = false,
    val exposureIndex: Int = 0,
    val exposureRange: IntRange = -24..24,
    val exposureStep: Float = 1f / 6f,
    val timerSeconds: Int = 0,
    val countdown: Int = 0,
    val hardwareProfile: XiaomiHardwareProfile = XiaomiHardwareProfile(),
    val activeStops: List<LeicaLensStop> = XiaomiHardwareProfile.defaultXiaomi14UltraFallbackStops(),
    val zoomLabels: List<String> = XiaomiHardwareProfile.defaultXiaomi14UltraFallbackStops().map { it.label },
    val currentZoomLabel: String = "1",
    val variableAperture: VariableApertureStop = VariableApertureStop.AUTO,
    val extensionOption: XiaomiExtensionOption = XiaomiExtensionOption.OFF,
    val videoQuality: VideoQualityOption = VideoQualityOption.UHD_4K,
    val oisEnabled: Boolean = true,
    val captureFlash: Boolean = false,
    val lensSwitching: Boolean = false,
    val lastThumbnail: Bitmap? = null,
    val lastExif: PhotoExifSummary? = null,
    val lastBlinkWarning: Boolean = false,
    val recentPhotos: List<Bitmap> = emptyList(),
    val toastMessage: String = ""
) {
    val activeStop: LeicaLensStop
        get() = XiaomiHardwareProbe.closestStop(activeStops, currentZoomLabel)
}

class CameraViewModel(application: Application) : AndroidViewModel(application), TextToSpeech.OnInitListener {
    private val prefs = application.getSharedPreferences("lepai_prefs", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val importsDir = File(application.filesDir, "PoseImports").apply { mkdirs() }

    private val _state = MutableStateFlow(loadInitialState())
    val state: StateFlow<CameraUiState> = _state.asStateFlow()

    private val guidanceStabilizer = GuidanceStabilizer()
    private val shutterGate = AutoShutterGate()
    private val sceneStabilizer = AISceneStabilizer()
    private val smileGate = SmileShutterGate()

    private var recipeUndo: Pair<Film, String>? = null
    private var aiDismissedUntilSec = 0.0
    private var aiDismissedScene: PoseScene? = null
    private var lastShotMs = 0L
    private var lastSpokenMessage = ""
    private var lastSpokenMs = 0L
    private var wasAligned = false

    private var tts: TextToSpeech? = null
    private var ttsReady = false

    var onRequestCapturePhoto: (() -> Unit)? = null

    init {
        tts = TextToSpeech(application, this)
        loadCatalogAsync()
    }

    override fun onInit(status: Int) {
        if (status == TextToSpeech.SUCCESS) {
            tts?.language = Locale.SIMPLIFIED_CHINESE
            ttsReady = true
        }
    }

    override fun onCleared() {
        tts?.stop()
        tts?.shutdown()
        super.onCleared()
    }

    private fun loadInitialState(): CameraUiState {
        val favs = prefs.getStringSet("favorites", emptySet()) ?: emptySet()
        val framing = FramingGuide.entries.firstOrNull { it.name == prefs.getString("framing", null) } ?: FramingGuide.THIRDS
        val stampStyle = DateStampStyle.entries.firstOrNull { it.name == prefs.getString("dateStampStyle", null) } ?: DateStampStyle.MINIMAL_BADGE
        val frameStyle = PhotoFrameStyle.entries.firstOrNull { it.name == prefs.getString("autoExifFrame", null) } ?: PhotoFrameStyle.NONE
        val varAperture = VariableApertureStop.entries.firstOrNull { it.name == prefs.getString("variableAperture", null) } ?: VariableApertureStop.AUTO
        val extOption = XiaomiExtensionOption.entries.firstOrNull { it.name == prefs.getString("extensionOption", null) } ?: XiaomiExtensionOption.OFF
        val vidQuality = VideoQualityOption.entries.firstOrNull { it.name == prefs.getString("videoQuality", null) } ?: VideoQualityOption.UHD_4K
        return CameraUiState(
            favorites = favs,
            poseEnabled = prefs.getBoolean("poseEnabled", true),
            voiceEnabled = prefs.getBoolean("voiceEnabled", false),
            dateStampEnabled = prefs.getBoolean("dateStampEnabled", false),
            dateStampStyle = stampStyle,
            autoExifFrameStyle = frameStyle,
            aiSceneEnabled = prefs.getBoolean("aiSceneEnabled", true),
            aiAutoApplyPose = prefs.getBoolean("aiAutoApplyPose", false),
            levelGuideEnabled = prefs.getBoolean("levelGuideEnabled", true),
            blinkGuardEnabled = prefs.getBoolean("blinkGuardEnabled", true),
            smileShutterEnabled = prefs.getBoolean("smileShutterEnabled", false),
            showDeckQuickShortcuts = prefs.getBoolean("showDeckQuickShortcuts", true),
            deckOpacity = prefs.getFloat("deckOpacity", 0.88f).coerceIn(0.15f, 1.0f),
            framingGuide = framing,
            variableAperture = varAperture,
            extensionOption = extOption,
            videoQuality = vidQuality,
            oisEnabled = prefs.getBoolean("oisEnabled", true)
        )
    }

    private fun loadCatalogAsync() {
        viewModelScope.launch(Dispatchers.IO) {
            val builtIn = runCatching {
                val raw = getApplication<Application>().assets.open("poses/Poses.json").bufferedReader().use { it.readText() }
                json.decodeFromString<List<PoseTemplate>>(raw)
            }.getOrDefault(emptyList())

            val imported = importsDir.listFiles { f -> f.extension == "json" }?.mapNotNull { file ->
                runCatching { json.decodeFromString<PoseTemplate>(file.readText()) }.getOrNull()
            } ?: emptyList()

            val all = builtIn + imported
            _state.update { s ->
                s.copy(
                    templates = all,
                    selectedPose = s.selectedPose ?: all.firstOrNull()
                )
            }
        }
    }

    fun playTick(heavy: Boolean = false) {
        val ctx = getApplication<Application>()
        val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            ctx.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        } ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val effect = VibrationEffect.createPredefined(
                if (heavy) VibrationEffect.EFFECT_HEAVY_CLICK else VibrationEffect.EFFECT_TICK
            )
            vib.vibrate(effect)
        } else {
            @Suppress("DEPRECATION")
            vib.vibrate(if (heavy) 24L else 10L)
        }
    }

    fun showToast(msg: String) {
        _state.update { it.copy(toastMessage = msg) }
        viewModelScope.launch {
            delay(2800)
            _state.update { if (it.toastMessage == msg) it.copy(toastMessage = "") else it }
        }
    }

    fun togglePoseEnabled(enabled: Boolean? = null) {
        val next = enabled ?: !_state.value.poseEnabled
        prefs.edit().putBoolean("poseEnabled", next).apply()
        playTick()
        if (!next) {
            guidanceStabilizer.reset()
            shutterGate.reset()
            sceneStabilizer.reset()
            tts?.stop()
        }
        _state.update { s ->
            s.copy(
                poseEnabled = next,
                selectedPose = if (next && s.selectedPose == null) s.templates.firstOrNull() else s.selectedPose,
                referenceVisible = if (next) true else s.referenceVisible,
                autoShutter = if (!next) false else s.autoShutter,
                adjustingPose = if (!next) false else s.adjustingPose,
                pipVisible = if (!next) false else s.pipVisible,
                sceneRecommendation = if (!next) null else s.sceneRecommendation,
                aiSceneExpanded = if (!next) false else s.aiSceneExpanded,
                guidanceState = if (!next) GuidanceState.IDLE else s.guidanceState
            )
        }
    }

    fun selectPose(template: PoseTemplate?, manual: Boolean = true) {
        if (manual) sceneStabilizer.noteManualSelection(nowSec())
        guidanceStabilizer.reset()
        shutterGate.reset()
        _state.update { s ->
            s.copy(
                selectedPose = template,
                poseEnabled = if (template != null) true else s.poseEnabled,
                referenceVisible = if (template != null) true else s.referenceVisible,
                mirrored = false,
                adjustingPose = false,
                poseAdjustment = PoseAdjustment.IDENTITY,
                autoShutter = false,
                pipVisible = if (template == null) false else s.pipVisible,
                guidanceState = if (template?.referenceOnly == true)
                    GuidanceState("手动对照参考图", GuidanceLevel.IDLE, 0.0, false)
                else GuidanceState.IDLE
            )
        }
        if (template != null) prefs.edit().putBoolean("poseEnabled", true).apply()
    }

    fun stepPose(delta: Int) {
        val s = _state.value
        if (s.templates.isEmpty()) return
        val cur = s.selectedPose
        val sameCat = if (cur != null) s.templates.filter { it.category == cur.category } else emptyList()
        val pool = if (sameCat.size > 1) sameCat else s.templates
        val idx = cur?.let { c -> pool.indexOfFirst { it.id == c.id } }?.takeIf { it >= 0 } ?: 0
        val next = pool[(idx + delta + pool.size) % pool.size]
        playTick()
        selectPose(next, manual = true)
    }

    fun toggleFavorite(template: PoseTemplate) {
        val updated = _state.value.favorites.toMutableSet()
        if (!updated.add(template.id)) updated.remove(template.id)
        prefs.edit().putStringSet("favorites", updated).apply()
        _state.update { it.copy(favorites = updated) }
    }

    fun setFilm(film: Film) {
        playTick()
        _state.update { it.copy(film = film) }
    }

    fun setFilmIntensity(value: Float) {
        _state.update { it.copy(filmIntensity = value.coerceIn(0.2f, 1.0f)) }
    }

    fun setZoomLabel(label: String) {
        if (_state.value.currentZoomLabel == label) return
        playTick()
        guidanceStabilizer.reset()
        shutterGate.reset()
        _state.update { it.copy(currentZoomLabel = label) }
    }

    fun updateHardwareProfile(profile: XiaomiHardwareProfile) {
        _state.update { s ->
            val stops = if (s.frontFacing) profile.frontStops else profile.rearStops
            val labels = stops.map { it.label }
            val safeExt = if (s.extensionOption in profile.supportedExtensions) s.extensionOption else XiaomiExtensionOption.OFF
            s.copy(
                hardwareProfile = profile,
                activeStops = stops,
                zoomLabels = labels,
                currentZoomLabel = if (s.currentZoomLabel in labels) s.currentZoomLabel else "1",
                extensionOption = safeExt,
                exposureStep = profile.evStep
            )
        }
    }

    fun setVariableAperture(stop: VariableApertureStop) {
        prefs.edit().putString("variableAperture", stop.name).apply()
        playTick()
        _state.update { it.copy(variableAperture = stop) }
    }

    fun setExtensionOption(option: XiaomiExtensionOption) {
        prefs.edit().putString("extensionOption", option.name).apply()
        playTick()
        _state.update { it.copy(extensionOption = option) }
    }

    fun setVideoQuality(quality: VideoQualityOption) {
        prefs.edit().putString("videoQuality", quality.name).apply()
        playTick()
        _state.update { it.copy(videoQuality = quality) }
    }

    fun setOisEnabled(enabled: Boolean) {
        prefs.edit().putBoolean("oisEnabled", enabled).apply()
        _state.update { it.copy(oisEnabled = enabled) }
    }

    fun applyPinchZoom(startLabel: String, scale: Float) {
        val s = _state.value
        if (s.frontFacing || s.recording || s.busy || s.zoomLabels.size <= 1) return
        val base = startLabel.toDoubleOrNull() ?: 1.0
        val target = base * scale.toDouble()
        val best = s.zoomLabels.minByOrNull { label ->
            val v = label.toDoubleOrNull() ?: 1.0
            abs(ln(target / v.coerceAtLeast(0.1)))
        } ?: return
        if (best != s.currentZoomLabel) {
            setZoomLabel(best)
        }
    }

    fun switchCamera() {
        val s = _state.value
        if (s.busy || s.recording) return
        playTick()
        sceneStabilizer.reset()
        aiDismissedScene = null
        aiDismissedUntilSec = 0.0
        recipeUndo = null
        _state.update {
            val nextFront = !it.frontFacing
            val stops = if (nextFront) it.hardwareProfile.frontStops else it.hardwareProfile.rearStops
            it.copy(
                frontFacing = nextFront,
                torchOn = false,
                activeStops = stops,
                zoomLabels = stops.map { st -> st.label },
                currentZoomLabel = "1",
                lensSwitching = true
            )
        }
        viewModelScope.launch {
            delay(260)
            _state.update { it.copy(lensSwitching = false) }
        }
    }

    fun setVideoMode(video: Boolean) {
        val s = _state.value
        if (s.recording || s.busy || s.videoMode == video) return
        playTick()
        _state.update {
            it.copy(
                videoMode = video,
                autoShutter = if (video) false else it.autoShutter,
                sceneRecommendation = if (video) null else it.sceneRecommendation,
                aiSceneExpanded = false
            )
        }
    }

    fun cycleRatio() {
        if (_state.value.videoMode) return
        playTick()
        _state.update { it.copy(photoRatio = it.photoRatio.next()) }
    }

    fun setPhotoRatio(ratio: PhotoRatio) = _state.update { it.copy(photoRatio = ratio) }
    fun setFramingGuide(guide: FramingGuide) {
        prefs.edit().putString("framing", guide.name).apply()
        _state.update { it.copy(framingGuide = guide) }
    }
    fun setReferenceVisible(v: Boolean) = _state.update { it.copy(referenceVisible = v, autoShutter = if (!v) false else it.autoShutter) }
    fun setMirrored(v: Boolean) = _state.update { it.copy(mirrored = v) }
    fun setOutlineVisible(v: Boolean) = _state.update { it.copy(outlineVisible = v) }
    fun setOpacity(v: Float) = _state.update { it.copy(opacity = v.coerceIn(0f, 1f)) }
    fun setAdjustingPose(v: Boolean) = _state.update { it.copy(adjustingPose = v) }
    fun setPoseAdjustment(adj: PoseAdjustment) = _state.update { it.copy(poseAdjustment = adj.clamped()) }
    fun setPipVisible(v: Boolean) = _state.update { it.copy(pipVisible = v) }
    fun setGuidanceEnabled(v: Boolean) = _state.update { it.copy(guidanceEnabled = v, autoShutter = if (!v) false else it.autoShutter) }
    fun setVoiceEnabled(v: Boolean) {
        prefs.edit().putBoolean("voiceEnabled", v).apply()
        if (!v) tts?.stop()
        _state.update { it.copy(voiceEnabled = v) }
    }
    fun setAutoShutter(v: Boolean) {
        shutterGate.reset()
        _state.update { it.copy(autoShutter = v) }
    }
    fun setShutterMode(mode: ShutterMode) {
        shutterGate.reset()
        _state.update { it.copy(shutterMode = mode) }
    }
    fun setDateStampEnabled(v: Boolean) {
        prefs.edit().putBoolean("dateStampEnabled", v).apply()
        _state.update { it.copy(dateStampEnabled = v) }
    }
    fun setDateStampStyle(style: DateStampStyle) {
        prefs.edit().putString("dateStampStyle", style.name).apply()
        _state.update { it.copy(dateStampStyle = style) }
    }
    fun setAutoExifFrameStyle(style: PhotoFrameStyle) {
        prefs.edit().putString("autoExifFrame", style.name).apply()
        _state.update { it.copy(autoExifFrameStyle = style) }
    }
    fun setAiSceneEnabled(v: Boolean) {
        prefs.edit().putBoolean("aiSceneEnabled", v).apply()
        if (!v) sceneStabilizer.reset()
        _state.update { it.copy(aiSceneEnabled = v, sceneRecommendation = if (!v) null else it.sceneRecommendation, aiSceneExpanded = false) }
    }
    fun setAiAutoApplyPose(v: Boolean) {
        prefs.edit().putBoolean("aiAutoApplyPose", v).apply()
        _state.update { it.copy(aiAutoApplyPose = v) }
    }
    fun setAiSceneExpanded(v: Boolean) = _state.update { it.copy(aiSceneExpanded = v) }
    fun setLevelGuideEnabled(v: Boolean) {
        prefs.edit().putBoolean("levelGuideEnabled", v).apply()
        _state.update { it.copy(levelGuideEnabled = v, levelReading = if (!v) LevelReading.IDLE else it.levelReading) }
    }
    fun setBlinkGuardEnabled(v: Boolean) {
        prefs.edit().putBoolean("blinkGuardEnabled", v).apply()
        _state.update { it.copy(blinkGuardEnabled = v) }
    }
    fun setSmileShutterEnabled(v: Boolean) {
        prefs.edit().putBoolean("smileShutterEnabled", v).apply()
        smileGate.reset()
        _state.update { it.copy(smileShutterEnabled = v) }
    }
    fun setShowDeckQuickShortcuts(v: Boolean) {
        prefs.edit().putBoolean("showDeckQuickShortcuts", v).apply()
        _state.update { it.copy(showDeckQuickShortcuts = v) }
    }
    fun setDeckOpacity(v: Float) {
        val clamped = v.coerceIn(0.15f, 1.0f)
        prefs.edit().putFloat("deckOpacity", clamped).apply()
        _state.update { it.copy(deckOpacity = clamped) }
    }
    fun setDeckMinimized(v: Boolean) {
        playTick()
        _state.update { it.copy(deckMinimized = v) }
    }
    fun setFlashOn(v: Boolean) = _state.update { it.copy(flashOn = v) }
    fun setTorchOn(v: Boolean) = _state.update { it.copy(torchOn = v) }
    fun setExposureIndex(v: Int) = _state.update { it.copy(exposureIndex = v.coerceIn(it.exposureRange.first, it.exposureRange.last)) }
    fun setExposureCapabilities(range: IntRange, step: Float) = _state.update {
        it.copy(
            exposureRange = range,
            exposureStep = step,
            exposureIndex = it.exposureIndex.coerceIn(range.first, range.last)
        )
    }
    fun setTimerSeconds(sec: Int) = _state.update { it.copy(timerSeconds = sec) }
    fun setRecording(v: Boolean) = _state.update { it.copy(recording = v) }
    fun setBusy(v: Boolean) = _state.update { it.copy(busy = v) }

    fun updateLevel(reading: LevelReading, settled: Boolean, triggerHaptic: Boolean) {
        if (triggerHaptic) playTick(heavy = false)
        _state.update { it.copy(levelReading = reading, levelSettled = settled) }
    }

    // MARK: - AI Scene Actions

    fun isRecipeApplied(rec: AISceneRecommendation): Boolean {
        val s = _state.value
        val filmOk = s.film.title == rec.recipe.filmName
        val zoomOk = s.frontFacing || rec.recipe.preferredZoom !in s.zoomLabels || s.currentZoomLabel == rec.recipe.preferredZoom
        return filmOk && zoomOk
    }

    fun toggleSceneRecipe(rec: AISceneRecommendation) {
        val s = _state.value
        playTick()
        if (isRecipeApplied(rec) && recipeUndo != null) {
            val (oldFilm, oldZoom) = recipeUndo!!
            recipeUndo = null
            _state.update {
                it.copy(
                    film = oldFilm,
                    currentZoomLabel = if (oldZoom in it.zoomLabels) oldZoom else it.currentZoomLabel
                )
            }
            return
        }
        recipeUndo = s.film to s.currentZoomLabel
        val targetFilm = Film.fromTitle(rec.recipe.filmName)
        _state.update {
            it.copy(
                film = targetFilm,
                currentZoomLabel = if (!it.frontFacing && rec.recipe.preferredZoom in it.zoomLabels)
                    rec.recipe.preferredZoom else it.currentZoomLabel
            )
        }
    }

    fun applyRecommendedPose(template: PoseTemplate) {
        playTick()
        selectPose(template, manual = true)
        _state.update { it.copy(aiSceneExpanded = false) }
    }

    fun shuffleSceneRecommendations() {
        val rec = _state.value.sceneRecommendation ?: return
        if (rec.pool.size <= 3) return
        playTick()
        _state.update { it.copy(sceneRecommendation = rec.copy(pageIndex = rec.pageIndex + 1)) }
    }

    fun dismissSceneRecommendation() {
        val rec = _state.value.sceneRecommendation
        aiDismissedScene = rec?.detection?.scene
        aiDismissedUntilSec = nowSec() + 25.0
        _state.update { it.copy(sceneRecommendation = null, aiSceneExpanded = false) }
    }

    // MARK: - Live AI Feeds

    fun onPoseObserved(observed: List<PersonPose>) {
        val s = _state.value
        val pose = s.selectedPose
        if (!s.poseEnabled || !s.referenceVisible || s.videoMode || !s.guidanceEnabled || pose == null || !pose.canGuide) {
            return
        }
        val targets = pose.people.map { person ->
            val p = if (s.mirrored) person.mirrored() else person
            PersonPose(p.joints.mapValues { (_, pt) -> s.poseAdjustment.apply(pt) })
        }
        val result = PoseMatcher.evaluate(targets, observed, s.shutterMode)
        val now = nowSec()
        val stable = guidanceStabilizer.observe(result, now)
        _state.update { it.copy(guidanceState = stable) }
        handleVoiceAndHaptic(stable)

        if (s.autoShutter && !s.busy && s.countdown == 0) {
            val fire = shutterGate.observe(result, s.shutterMode, now)
            if (fire && SystemClock.elapsedRealtime() - lastShotMs >= 2500L) {
                if (s.blinkGuardEnabled && s.faceExpression.hasClosedEye) {
                    _state.update { it.copy(guidanceState = stable.copy(message = "请睁眼看镜头", ready = false)) }
                    return
                }
                _state.update { it.copy(autoShutter = false) }
                triggerCaptureNow()
            }
        }
    }

    fun onFaceExpressionObserved(faceState: FaceExpressionState) {
        _state.update { it.copy(faceExpression = faceState) }
        val s = _state.value
        if (s.smileShutterEnabled && !s.videoMode && !s.busy && s.countdown == 0) {
            if (smileGate.observe(faceState) && SystemClock.elapsedRealtime() - lastShotMs >= 2500L) {
                triggerCaptureNow()
            }
        }
    }

    fun onSceneSignalObserved(signal: SceneSignal) {
        val s = _state.value
        if (!s.poseEnabled || !s.aiSceneEnabled || s.videoMode) return
        val now = nowSec()
        val raw = AISceneClassifier.classify(signal)
        val (stable, changed) = sceneStabilizer.observe(raw, now)
        if (stable == null) return

        if (!changed && aiDismissedScene == stable.scene && now < aiDismissedUntilSec) return
        if (changed && aiDismissedScene != stable.scene) {
            aiDismissedScene = null
            aiDismissedUntilSec = 0.0
        }

        val current = s.sceneRecommendation
        val needRebuild = current == null || current.detection.scene != stable.scene ||
            current.detection.detectedPeople != stable.detectedPeople

        if (needRebuild) {
            val pool = PoseRecommender.recommend(stable, s.templates, s.favorites, limit = 12)
            if (pool.isEmpty()) return
            _state.update { it.copy(sceneRecommendation = AISceneRecommendation(stable, pool)) }
            if (s.aiAutoApplyPose && changed && sceneStabilizer.canAutoApply(now)) {
                val first = pool.first()
                if (s.selectedPose?.id != first.id) {
                    selectPose(first, manual = false)
                }
            }
        } else if (current.detection != stable) {
            _state.update { it.copy(sceneRecommendation = current.copy(detection = stable)) }
        }
    }

    private fun handleVoiceAndHaptic(state: GuidanceState) {
        if (state.ready && !wasAligned) {
            wasAligned = true
            playTick(heavy = true)
        } else if (!state.ready) {
            wasAligned = false
        }
        if (!_state.value.voiceEnabled || !ttsReady || state.message.isBlank()) return
        val nowMs = SystemClock.elapsedRealtime()
        val changed = state.message != lastSpokenMessage
        val cooldown = if (state.ready) 1600L else 2400L
        if ((changed && nowMs - lastSpokenMs >= 1200L) || (!changed && nowMs - lastSpokenMs >= cooldown * 2)) {
            lastSpokenMessage = state.message
            lastSpokenMs = nowMs
            tts?.speak(state.message, TextToSpeech.QUEUE_FLUSH, null, "lepai_guide")
        }
    }

    // MARK: - Shutter & Photo Post-Processing

    fun onManualShutterPressed() {
        val s = _state.value
        if (s.busy) return
        if (s.countdown > 0) {
            _state.update { it.copy(countdown = 0) }
            return
        }
        _state.update { it.copy(autoShutter = false) }
        if (s.timerSeconds <= 0) {
            triggerCaptureNow()
        } else {
            viewModelScope.launch {
                for (sec in s.timerSeconds downTo 1) {
                    _state.update { it.copy(countdown = sec) }
                    delay(1000)
                    if (_state.value.countdown == 0) return@launch
                }
                _state.update { it.copy(countdown = 0) }
                triggerCaptureNow()
            }
        }
    }

    private fun triggerCaptureNow() {
        lastShotMs = SystemClock.elapsedRealtime()
        playTick(heavy = true)
        _state.update { it.copy(captureFlash = true) }
        viewModelScope.launch {
            delay(95)
            _state.update { it.copy(captureFlash = false) }
        }
        onRequestCapturePhoto?.invoke()
    }

    fun processCapturedPhoto(rawJpegBytes: ByteArray, rotationDegrees: Int) {
        val snapshot = _state.value
        _state.update { it.copy(busy = true) }
        viewModelScope.launch(Dispatchers.Default) {
            try {
                val fallbackAp = snapshot.variableAperture.fNumber?.let { String.format(Locale.US, "f/%.2g", it) }
                    ?: snapshot.activeStop.apertureHint.takeIf { it.isNotEmpty() && !it.contains("–") }
                val exif = PhotoExifSummary.extract(
                    jpegBytes = rawJpegBytes,
                    filmName = snapshot.film.title,
                    fallbackFocalMm = snapshot.activeStop.focalMm,
                    fallbackAperture = fallbackAp
                )
                val decoded = BitmapFactory.decodeByteArray(rawJpegBytes, 0, rawJpegBytes.size)
                    ?: throw IllegalStateException("解码失败")
                val upright = if (rotationDegrees != 0 || snapshot.frontFacing) {
                    val matrix = Matrix().apply {
                        if (rotationDegrees != 0) postRotate(rotationDegrees.toFloat())
                        if (snapshot.frontFacing) postScale(-1f, 1f)
                    }
                    Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
                } else decoded
                if (upright !== decoded) decoded.recycle()

                val cropped = PhotoProcessor.cropCentered(upright, snapshot.photoRatio.portraitRatio)
                if (cropped !== upright) upright.recycle()

                val styled = PhotoProcessor.applyFilmAndStamp(
                    source = cropped,
                    film = snapshot.film,
                    intensity = snapshot.filmIntensity,
                    dateStamp = snapshot.dateStampEnabled,
                    dateStampStyle = snapshot.dateStampStyle
                )
                if (styled !== cropped) cropped.recycle()

                val finalBitmap = if (snapshot.autoExifFrameStyle != PhotoFrameStyle.NONE) {
                    PhotoProcessor.renderExifFrame(styled, exif, snapshot.autoExifFrameStyle)
                } else styled

                val savedUri = PhotoProcessor.saveBitmapToGallery(
                    context = getApplication(),
                    bitmap = finalBitmap,
                    sourceExifBytes = rawJpegBytes,
                    exifSummary = exif
                )
                if (finalBitmap !== styled) finalBitmap.recycle()
                if (savedUri == null) {
                    styled.recycle()
                    throw IllegalStateException("相册写入失败")
                }

                // Build crisp 1400px thumbnail for instant Review & Collage, then release full-size bitmap
                val scale = minOf(1f, 1400f / maxOf(styled.width, styled.height))
                val thumb = if (scale < 0.99f) {
                    Bitmap.createScaledBitmap(styled, (styled.width * scale).toInt(), (styled.height * scale).toInt(), true)
                } else styled.copy(Bitmap.Config.ARGB_8888, false)
                styled.recycle()

                // Post-shot blink detection on the captured image
                val blinkWarning = if (snapshot.blinkGuardEnabled) {
                    detectBlinkOnBitmap(thumb)
                } else false

                withContext(Dispatchers.Main) {
                    _state.update { s ->
                        val updatedRecent = (listOf(thumb) + s.recentPhotos).take(8)
                        s.copy(
                            busy = false,
                            lastThumbnail = thumb,
                            lastExif = exif,
                            lastBlinkWarning = blinkWarning,
                            recentPhotos = updatedRecent
                        )
                    }
                    showToast(if (blinkWarning) "已存入相册 · 可能有人眨眼，建议补拍" else "已存入相册")
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    _state.update { it.copy(busy = false) }
                    showToast("保存失败：${e.localizedMessage ?: "请重试"}")
                }
            }
        }
    }

    private suspend fun detectBlinkOnBitmap(bitmap: Bitmap): Boolean {
        val opts = FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
            .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_ALL)
            .build()
        val detector = FaceDetection.getClient(opts)
        return suspendCancellableCoroutine { cont ->
            detector.process(InputImage.fromBitmap(bitmap, 0))
                .addOnSuccessListener { faces ->
                    detector.close()
                    cont.resume(FaceExpressionState.fromMlKitFaces(faces).hasClosedEye)
                }
                .addOnFailureListener {
                    detector.close()
                    cont.resume(false)
                }
        }
    }

    // MARK: - Custom Album Pose Import

    fun importPoseFromUri(uri: Uri) {
        viewModelScope.launch(Dispatchers.IO) {
            try {
                val resolver = getApplication<Application>().contentResolver
                val rawBmp = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) }
                    ?: throw IllegalStateException("无法读取图片")
                val scale = minOf(1f, 1080f / maxOf(rawBmp.width, rawBmp.height))
                val bmp = if (scale < 0.99f) {
                    Bitmap.createScaledBitmap(rawBmp, (rawBmp.width * scale).toInt(), (rawBmp.height * scale).toInt(), true)
                } else rawBmp

                val id = UUID.randomUUID().toString()
                val imgFile = File(importsDir, "$id.jpg")
                FileOutputStream(imgFile).use { bmp.compress(Bitmap.CompressFormat.JPEG, 86, it) }

                val people = detectPosesOnBitmap(bmp)
                val maskName = extractOutlineMask(bmp, File(importsDir, "$id-outline.png"))

                val template = PoseTemplate(
                    id = id,
                    title = "相册参考",
                    category = "自选",
                    direction = if (people.isEmpty()) "手动对照示范图" else "对照轮廓调整站位与动作",
                    aspect = bmp.width.toDouble() / bmp.height.coerceAtLeast(1).toDouble(),
                    people = people,
                    image = "import:${imgFile.name}",
                    mask = maskName?.let { "import:$it" },
                    tags = listOf("自选", "相册"),
                    referenceOnly = people.isEmpty(),
                    visiblePeople = people.size
                )
                File(importsDir, "$id.json").writeText(json.encodeToString(template))

                withContext(Dispatchers.Main) {
                    _state.update { it.copy(templates = it.templates + template) }
                    selectPose(template, manual = true)
                    showToast(if (people.isEmpty()) "已添加手动自选姿势" else "已添加智能自选姿势")
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    showToast("导入失败：${e.localizedMessage ?: "请换一张图片"}")
                }
            }
        }
    }

    fun removeImportedPose(template: PoseTemplate) {
        if (template.category != "自选") return
        File(importsDir, "${template.id}.json").delete()
        File(importsDir, "${template.id}.jpg").delete()
        File(importsDir, "${template.id}-outline.png").delete()
        _state.update { s ->
            s.copy(
                templates = s.templates.filterNot { it.id == template.id },
                selectedPose = if (s.selectedPose?.id == template.id) null else s.selectedPose
            )
        }
    }

    fun resolveAssetFileOrPath(identifier: String?): Any? {
        if (identifier == null) return null
        return if (identifier.startsWith("import:")) {
            File(importsDir, identifier.removePrefix("import:"))
        } else {
            "file:///android_asset/poses/$identifier"
        }
    }

    private suspend fun detectPosesOnBitmap(bmp: Bitmap): List<PersonPose> {
        val opts = PoseDetectorOptions.Builder()
            .setDetectorMode(PoseDetectorOptions.SINGLE_IMAGE_MODE)
            .build()
        val detector = PoseDetection.getClient(opts)
        return suspendCancellableCoroutine { cont ->
            detector.process(InputImage.fromBitmap(bmp, 0))
                .addOnSuccessListener { pose ->
                    detector.close()
                    val mapped = mlKitPoseToPersonPose(pose, bmp.width.toDouble(), bmp.height.toDouble())
                    cont.resume(if (mapped != null) listOf(mapped) else emptyList())
                }
                .addOnFailureListener {
                    detector.close()
                    cont.resume(emptyList())
                }
        }
    }

    private suspend fun extractOutlineMask(bmp: Bitmap, outFile: File): String? {
        val opts = SelfieSegmenterOptions.Builder()
            .setDetectorMode(SelfieSegmenterOptions.SINGLE_IMAGE_MODE)
            .build()
        val seg = Segmentation.getClient(opts)
        return suspendCancellableCoroutine { cont ->
            seg.process(InputImage.fromBitmap(bmp, 0))
                .addOnSuccessListener { mask ->
                    seg.close()
                    val mw = mask.width
                    val mh = mask.height
                    val buf = mask.buffer
                    buf.rewind()
                    val binary = BooleanArray(mw * mh)
                    for (i in 0 until mw * mh) {
                        binary[i] = buf.float >= 0.5f
                    }
                    val pixels = IntArray(mw * mh)
                    for (y in 1 until mh - 1) {
                        for (x in 1 until mw - 1) {
                            val idx = y * mw + x
                            if (binary[idx]) {
                                val edge = !binary[idx - 1] || !binary[idx + 1] || !binary[idx - mw] || !binary[idx + mw]
                                if (edge) pixels[idx] = Color.WHITE
                            }
                        }
                    }
                    val outlineBmp = Bitmap.createBitmap(pixels, mw, mh, Bitmap.Config.ARGB_8888)
                    runCatching {
                        FileOutputStream(outFile).use { outlineBmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
                        outFile.name
                    }.onSuccess { cont.resume(it) }.onFailure { cont.resume(null) }
                }
                .addOnFailureListener {
                    seg.close()
                    cont.resume(null)
                }
        }
    }

    private fun nowSec(): Double = SystemClock.elapsedRealtime() / 1000.0

    companion object {
        fun mlKitPoseToPersonPose(
            pose: com.google.mlkit.vision.pose.Pose,
            width: Double,
            height: Double
        ): PersonPose? {
            if (width <= 1.0 || height <= 1.0) return null
            val mapping = listOf(
                PoseLandmark.NOSE to "nose",
                PoseLandmark.LEFT_SHOULDER to "leftShoulder",
                PoseLandmark.RIGHT_SHOULDER to "rightShoulder",
                PoseLandmark.LEFT_ELBOW to "leftElbow",
                PoseLandmark.RIGHT_ELBOW to "rightElbow",
                PoseLandmark.LEFT_WRIST to "leftWrist",
                PoseLandmark.RIGHT_WRIST to "rightWrist",
                PoseLandmark.LEFT_HIP to "leftHip",
                PoseLandmark.RIGHT_HIP to "rightHip",
                PoseLandmark.LEFT_KNEE to "leftKnee",
                PoseLandmark.RIGHT_KNEE to "rightKnee",
                PoseLandmark.LEFT_ANKLE to "leftAnkle",
                PoseLandmark.RIGHT_ANKLE to "rightAnkle"
            )
            val joints = mutableMapOf<String, PosePoint>()
            for ((type, name) in mapping) {
                val lm = pose.getPoseLandmark(type) ?: continue
                if (lm.inFrameLikelihood >= 0.45f) {
                    joints[name] = PosePoint(
                        x = (lm.position.x / width).coerceIn(0.0, 1.0),
                        y = (lm.position.y / height).coerceIn(0.0, 1.0)
                    )
                }
            }
            val ls = joints["leftShoulder"]
            val rs = joints["rightShoulder"]
            if (ls != null && rs != null) {
                joints["neck"] = PosePoint((ls.x + rs.x) * 0.5, (ls.y + rs.y) * 0.5)
            }
            val lh = joints["leftHip"]
            val rh = joints["rightHip"]
            if (lh != null && rh != null) {
                joints["root"] = PosePoint((lh.x + rh.x) * 0.5, (lh.y + rh.y) * 0.5)
            }
            if (joints.size < 6 || (joints["root"] == null && joints["neck"] == null)) return null
            return PersonPose(joints)
        }
    }
}
