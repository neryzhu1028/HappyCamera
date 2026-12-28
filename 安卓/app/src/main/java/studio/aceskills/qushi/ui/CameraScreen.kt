package studio.aceskills.qushi.ui

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.ColorMatrixColorFilter
import android.graphics.RenderEffect
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.view.PreviewView
import androidx.compose.animation.*
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.viewmodel.compose.viewModel
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import studio.aceskills.qushi.ai.AISceneRecommendation
import studio.aceskills.qushi.camera.CameraController
import studio.aceskills.qushi.camera.CameraUiState
import studio.aceskills.qushi.camera.CameraViewModel
import studio.aceskills.qushi.media.Film
import studio.aceskills.qushi.model.*
import studio.aceskills.qushi.sensor.MotionLevelMonitor
import studio.aceskills.qushi.sensor.PitchHint
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

private enum class ActiveSheet { GALLERY, SETTINGS, REVIEW, COLLAGE }

@Composable
fun CameraScreen(viewModel: CameraViewModel = viewModel()) {
    val state by viewModel.state.collectAsState()
    val appearance = remember(state.film) { CameraAppearance.forFilm(state.film) }
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current

    var hasCameraPerm by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        )
    }
    var hasAudioPerm by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        )
    }
    val permLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { result ->
        hasCameraPerm = result[Manifest.permission.CAMERA] == true || hasCameraPerm
        hasAudioPerm = result[Manifest.permission.RECORD_AUDIO] == true || hasAudioPerm
    }

    LaunchedEffect(Unit) {
        if (!hasCameraPerm) {
            permLauncher.launch(arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO))
        }
    }

    var activeSheet by remember { mutableStateOf<ActiveSheet?>(null) }
    var showIntensitySlider by remember { mutableStateOf(false) }
    var focusPoint by remember { mutableStateOf<Offset?>(null) }

    val controller = remember { CameraController(context, viewModel) }
    val previewView = remember {
        PreviewView(context).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
    }

    val levelMonitor = remember {
        MotionLevelMonitor(context) { reading, settled, haptic ->
            viewModel.updateLevel(reading, settled, haptic)
        }
    }

    DisposableEffect(Unit) {
        viewModel.onRequestCapturePhoto = { controller.takePhoto() }
        onDispose {
            viewModel.onRequestCapturePhoto = null
            levelMonitor.stop()
            controller.release()
        }
    }

    // Bind CameraX whenever lens / physical cameraId / mode / hardware tuning / permission changes
    val activeCameraId = state.activeStop.targetCameraId
    LaunchedEffect(
        hasCameraPerm,
        state.frontFacing,
        state.videoMode,
        activeCameraId,
        state.extensionOption,
        state.videoQuality,
        state.oisEnabled,
        state.variableAperture
    ) {
        if (hasCameraPerm) {
            controller.bind(
                lifecycleOwner = lifecycleOwner,
                previewView = previewView,
                frontFacing = state.frontFacing,
                videoMode = state.videoMode,
                targetCameraId = activeCameraId,
                extensionOption = state.extensionOption,
                videoQuality = state.videoQuality,
                oisEnabled = state.oisEnabled,
                variableAperture = state.variableAperture
            )
        }
    }

    // Sync real-time camera controls & GPU live film preview on Android 12+ (Xiaomi 14 Ultra)
    LaunchedEffect(state.currentZoomLabel, state.flashOn, state.torchOn, state.exposureIndex) {
        controller.applyCameraParams()
    }
    LaunchedEffect(state.film, state.filmIntensity) {
        if (state.film == Film.ORIGINAL) showIntensitySlider = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            if (state.film == Film.ORIGINAL || state.filmIntensity <= 0.02f) {
                previewView.setRenderEffect(null)
            } else {
                val filter = ColorMatrixColorFilter(state.film.colorMatrix(state.filmIntensity))
                previewView.setRenderEffect(RenderEffect.createColorFilterEffect(filter))
            }
        }
    }

    // Sync gyroscope level sensor
    LaunchedEffect(state.levelGuideEnabled, activeSheet, state.poseEnabled, state.selectedPose?.id) {
        val active = state.levelGuideEnabled && activeSheet == null && hasCameraPerm
        val fullBody = state.poseEnabled && state.referenceVisible && (state.selectedPose?.isFullBodyCandidate == true)
        levelMonitor.configure(active, fullBody)
    }

    LaunchedEffect(focusPoint) {
        if (focusPoint != null) {
            delay(1000)
            focusPoint = null
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(appearance.canvasBackground)
    ) {
        // 1. Live Camera Viewfinder + Ratio Mask + Overlays
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black),
            contentAlignment = Alignment.Center
        ) {
            val ratioModifier = state.photoRatio.portraitRatio?.let { r ->
                Modifier.aspectRatio(r.toFloat())
            } ?: Modifier.fillMaxSize()

            Box(
                modifier = ratioModifier
                    .fillMaxWidth()
                    .clip(RectangleShape)
            ) {
                if (hasCameraPerm) {
                    AndroidView(
                        factory = { previewView },
                        modifier = Modifier
                            .fillMaxSize()
                            .blur(if (state.lensSwitching) 10.dp else 0.dp)
                            .alpha(if (state.lensSwitching) 0.78f else 1f)
                    )
                } else {
                    Box(
                        modifier = Modifier.fillMaxSize().background(Color(0xFF181818)),
                        contentAlignment = Alignment.Center
                    ) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Icons.Rounded.CameraAlt, contentDescription = null, tint = appearance.accent, modifier = Modifier.size(40.dp))
                            Spacer(Modifier.height(10.dp))
                            Text("请授予相机权限以开启乐拍", color = Color.White, fontSize = 14.sp)
                            Spacer(Modifier.height(10.dp))
                            Button(
                                onClick = { permLauncher.launch(arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)) },
                                colors = ButtonDefaults.buttonColors(containerColor = appearance.accent, contentColor = appearance.accentText)
                            ) {
                                Text("授权相机", fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }

                // Subtle vignette overlay for live CCD/Film preview
                val vig = state.film.vignetteAlpha * state.filmIntensity
                if (vig > 0.02f) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        drawRect(
                            brush = Brush.radialGradient(
                                0f to Color.Transparent,
                                0.58f to Color.Transparent,
                                1f to Color.Black.copy(alpha = vig),
                                center = center,
                                radius = size.maxDimension * 0.72f
                            )
                        )
                    }
                }

                // Pose reference photo & outline overlay
                if (state.poseEnabled && state.referenceVisible && state.selectedPose != null) {
                    val pose = state.selectedPose!!
                    val outlineTint = appearance.outlineColor(
                        state.guidanceState.level,
                        state.guidanceEnabled && !state.videoMode
                    )
                    val adj = state.poseAdjustment
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer {
                                scaleX = (if (state.mirrored) -1f else 1f) * adj.scale.toFloat()
                                scaleY = adj.scale.toFloat()
                                translationX = (adj.offsetX * size.width).toFloat()
                                translationY = (adj.offsetY * size.height).toFloat()
                            }
                    ) {
                        if (state.opacity > 0.01f) {
                            AsyncImage(
                                model = viewModel.resolveAssetFileOrPath(pose.image),
                                contentDescription = null,
                                contentScale = ContentScale.Fit,
                                modifier = Modifier
                                    .fillMaxSize()
                                    .alpha(state.opacity)
                            )
                        }
                        if (state.outlineVisible && pose.mask != null) {
                            AsyncImage(
                                model = viewModel.resolveAssetFileOrPath(pose.mask),
                                contentDescription = null,
                                contentScale = ContentScale.Fit,
                                colorFilter = ColorFilter.tint(outlineTint),
                                modifier = Modifier.fillMaxSize()
                            )
                        }
                    }
                }

                // Framing guide (Rule of thirds / Golden spiral)
                if (state.framingGuide != FramingGuide.OFF) {
                    FramingGuideOverlay(state.framingGuide, appearance.accent)
                }

                // Central Horizon Level + Low-Angle Long-Legs Pitch Hint
                if (state.levelGuideEnabled && hasCameraPerm) {
                    HorizonLevelOverlay(
                        reading = state.levelReading,
                        settled = state.levelSettled,
                        appearance = appearance,
                        modifier = Modifier.align(Alignment.Center)
                    )
                }

                // Viewfinder interaction layer: either Pose Micro-Adjust OR Pinch-Zoom / Focus / Double-Tap Flip
                if (state.poseEnabled && state.adjustingPose && state.selectedPose != null) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .pointerInput(Unit) {
                                detectTransformGestures { _, pan, zoom, _ ->
                                    val cur = viewModel.state.value.poseAdjustment
                                    viewModel.setPoseAdjustment(
                                        PoseAdjustment(
                                            scale = cur.scale * zoom,
                                            offsetX = cur.offsetX + pan.x / size.width.coerceAtLeast(1),
                                            offsetY = cur.offsetY + pan.y / size.height.coerceAtLeast(1)
                                        )
                                    )
                                }
                            }
                            .pointerInput(Unit) {
                                detectTapGestures(onDoubleTap = {
                                    viewModel.playTick()
                                    viewModel.setPoseAdjustment(PoseAdjustment.IDENTITY)
                                })
                            }
                    )
                } else if (hasCameraPerm) {
                    var pinchStart by remember { mutableStateOf<String?>(null) }
                    var cumulativeZoom by remember { mutableFloatStateOf(1f) }
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .pointerInput(state.zoomLabels) {
                                detectTransformGestures { _, _, zoom, _ ->
                                    if (zoom != 1f) {
                                        if (pinchStart == null) {
                                            pinchStart = viewModel.state.value.currentZoomLabel
                                            cumulativeZoom = 1f
                                        }
                                        cumulativeZoom *= zoom
                                        pinchStart?.let { viewModel.applyPinchZoom(it, cumulativeZoom) }
                                    } else {
                                        pinchStart = null
                                        cumulativeZoom = 1f
                                    }
                                }
                            }
                            .pointerInput(Unit) {
                                detectTapGestures(
                                    onTap = { offset ->
                                        focusPoint = offset
                                        controller.focusAt(previewView, offset.x, offset.y)
                                    },
                                    onDoubleTap = {
                                        viewModel.switchCamera()
                                    }
                                )
                            }
                    )
                }

                // Focus indicator box (DPI-centered)
                val halfFocusPx = with(LocalDensity.current) { 26.dp.toPx() }
                focusPoint?.let { pt ->
                    Box(
                        modifier = Modifier
                            .offset { IntOffset((pt.x - halfFocusPx).roundToInt(), (pt.y - halfFocusPx).roundToInt()) }
                            .size(52.dp)
                            .border(1.6.dp, appearance.accent, RoundedCornerShape(10.dp))
                    )
                }

                // 90ms shutter blink flash
                AnimatedVisibility(
                    visible = state.captureFlash,
                    enter = fadeIn(),
                    exit = fadeOut()
                ) {
                    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.65f)))
                }

                // Countdown number
                if (state.countdown > 0) {
                    Text(
                        text = "${state.countdown}",
                        fontSize = 86.sp,
                        fontWeight = FontWeight.Light,
                        fontFamily = FontFamily.Monospace,
                        color = appearance.accent,
                        modifier = Modifier.align(Alignment.Center)
                    )
                }
            }
        }

        // 2. Top-Free Floating Overlay (ONLY transient status / pose guidance / optional PiP)
        Column(
            modifier = Modifier
                .fillMaxSize()
                .windowInsetsPadding(WindowInsets.safeDrawing)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                if (state.recording) {
                    Row(
                        modifier = Modifier
                            .background(Color.Black.copy(alpha = 0.7f), CircleShape)
                            .padding(horizontal = 12.dp, vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp)
                    ) {
                        Box(Modifier.size(8.dp).background(Color.Red, CircleShape))
                        Text("录制中", color = Color.White, fontSize = 11.5.sp, fontWeight = FontWeight.Bold)
                    }
                }

                val showGuidance = state.poseEnabled && state.referenceVisible &&
                    state.guidanceState.message.isNotEmpty() && state.guidanceEnabled &&
                    !state.videoMode && !state.aiSceneExpanded
                AnimatedVisibility(
                    visible = showGuidance,
                    enter = fadeIn() + slideInVertically { -it / 2 },
                    exit = fadeOut() + slideOutVertically { -it / 2 }
                ) {
                    SmartGuidancePill(state.guidanceState, appearance, state.voiceEnabled, state.autoShutter)
                }

                if (state.poseEnabled && state.referenceVisible && state.pipVisible && state.selectedPose != null) {
                    Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.TopStart) {
                        PosePiPCard(
                            model = viewModel.resolveAssetFileOrPath(state.selectedPose!!.image),
                            mirrored = state.mirrored,
                            appearance = appearance,
                            onClose = { viewModel.setPipVisible(false) }
                        )
                    }
                }
            }

            // 3. Bottom Thumb-Zone Floating Pills + Integrated Collapsible Deck
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(7.dp)
            ) {
                AnimatedVisibility(
                    visible = !state.deckMinimized,
                    enter = fadeIn() + expandVertically(expandFrom = Alignment.Bottom),
                    exit = fadeOut() + shrinkVertically(shrinkTowards = Alignment.Bottom)
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(7.dp)
                    ) {
                        val rec = state.sceneRecommendation
                        if (state.poseEnabled && state.aiSceneEnabled && !state.videoMode && rec != null) {
                            AISceneBanner(
                                recommendation = rec,
                                selectedPoseId = state.selectedPose?.id,
                                recipeApplied = viewModel.isRecipeApplied(rec),
                                expanded = state.aiSceneExpanded,
                                appearance = appearance,
                                resolveModel = viewModel::resolveAssetFileOrPath,
                                onToggleExpand = { viewModel.setAiSceneExpanded(!state.aiSceneExpanded) },
                                onSelectPose = viewModel::applyRecommendedPose,
                                onToggleRecipe = { viewModel.toggleSceneRecipe(rec) },
                                onShuffle = viewModel::shuffleSceneRecommendations,
                                onDismiss = viewModel::dismissSceneRecommendation
                            )
                        }

                        if (state.poseEnabled && state.adjustingPose && state.selectedPose != null) {
                            AdjustModePill(
                                isIdentity = state.poseAdjustment.isIdentity,
                                appearance = appearance,
                                onReset = { viewModel.setPoseAdjustment(PoseAdjustment.IDENTITY) },
                                onDone = { viewModel.setAdjustingPose(false) }
                            )
                        }

                        if (showIntensitySlider && state.film != Film.ORIGINAL) {
                            FilterIntensityBar(
                                film = state.film,
                                intensity = state.filmIntensity,
                                appearance = appearance,
                                onChange = viewModel::setFilmIntensity
                            )
                        }

                        ZoomBar(
                            labels = state.zoomLabels,
                            selected = state.currentZoomLabel,
                            activeFocalBadge = buildString {
                                append(state.activeStop.badgeText)
                                if (!state.frontFacing && !state.videoMode && state.variableAperture.fNumber != null && state.currentZoomLabel in setOf("1", "2")) {
                                    append(" · 锁定 ${state.variableAperture.label}")
                                }
                                if (!state.frontFacing && !state.videoMode && state.extensionOption != studio.aceskills.qushi.camera.XiaomiExtensionOption.OFF) {
                                    append(" · ${state.extensionOption.title}")
                                }
                                if (state.videoMode) {
                                    append(" · ${state.videoQuality.title}")
                                }
                            },
                            appearance = appearance,
                            enabled = !state.recording && !state.busy,
                            onSelect = viewModel::setZoomLabel
                        )
                    }
                }

                // Bottom Control Deck with opacity + vertical drag minimize/expand
                val deckBg = appearance.chromeBarBackground.copy(alpha = appearance.chromeBarBackground.alpha * state.deckOpacity)
                val deckBorder = appearance.border.copy(alpha = (appearance.border.alpha * state.deckOpacity).coerceAtLeast(0.18f))

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .widthIn(max = 485.dp)
                        .clip(RoundedCornerShape(24.dp))
                        .background(deckBg)
                        .border(1.dp, deckBorder, RoundedCornerShape(24.dp))
                        .pointerInput(state.deckMinimized) {
                            var dragSum = 0f
                            detectVerticalDragGestures(
                                onDragStart = { dragSum = 0f },
                                onVerticalDrag = { _, dragAmount -> dragSum += dragAmount },
                                onDragEnd = {
                                    if (dragSum > 55f && !state.deckMinimized) {
                                        viewModel.setDeckMinimized(true)
                                    } else if (dragSum < -55f && state.deckMinimized) {
                                        viewModel.setDeckMinimized(false)
                                    }
                                }
                            )
                        }
                        .animateContentSize(animationSpec = spring(stiffness = Spring.StiffnessMediumLow))
                        .padding(horizontal = 12.dp, vertical = if (state.deckMinimized) 8.dp else 10.dp)
                ) {
                    if (state.deckMinimized) {
                        MinimizedBottomDeck(
                            state = state,
                            appearance = appearance,
                            onExpand = { viewModel.setDeckMinimized(false) },
                            onShutter = {
                                if (state.videoMode) controller.toggleVideoRecording(hasAudioPerm)
                                else viewModel.onManualShutterPressed()
                            },
                            onOpenReview = { activeSheet = ActiveSheet.REVIEW },
                            onSwitchLens = viewModel::switchCamera
                        )
                    } else {
                        FullBottomDeck(
                            state = state,
                            appearance = appearance,
                            showIntensitySlider = showIntensitySlider,
                            resolveModel = viewModel::resolveAssetFileOrPath,
                            onTogglePose = { viewModel.togglePoseEnabled() },
                            onCycleRatio = viewModel::cycleRatio,
                            onOpenSettings = { viewModel.playTick(); activeSheet = ActiveSheet.SETTINGS },
                            onSwitchLens = viewModel::switchCamera,
                            onMinimize = { viewModel.setDeckMinimized(true) },
                            onSelectFilm = viewModel::setFilm,
                            onToggleIntensity = { showIntensitySlider = !showIntensitySlider },
                            onToggleRef = { viewModel.playTick(); viewModel.setReferenceVisible(!state.referenceVisible) },
                            onToggleMirror = { viewModel.playTick(); viewModel.setMirrored(!state.mirrored) },
                            onOpacityChange = viewModel::setOpacity,
                            onToggleOutline = { viewModel.playTick(); viewModel.setOutlineVisible(!state.outlineVisible) },
                            onToggleAdjust = { viewModel.playTick(); viewModel.setAdjustingPose(!state.adjustingPose) },
                            onTogglePip = { viewModel.playTick(); viewModel.setPipVisible(!state.pipVisible) },
                            onStepPose = viewModel::stepPose,
                            onOpenGallery = { viewModel.playTick(); activeSheet = ActiveSheet.GALLERY },
                            onShutter = {
                                if (state.videoMode) controller.toggleVideoRecording(hasAudioPerm)
                                else viewModel.onManualShutterPressed()
                            },
                            onToggleAuto = {
                                viewModel.playTick()
                                if (state.videoMode) {
                                    viewModel.showToast("录像模式不支持自动快门")
                                } else {
                                    val canAutoPose = state.poseEnabled && state.referenceVisible &&
                                        state.guidanceEnabled && state.selectedPose?.canGuide == true
                                    if (!canAutoPose) {
                                        val nextSmile = !state.smileShutterEnabled
                                        viewModel.setSmileShutterEnabled(nextSmile)
                                        viewModel.showToast(if (nextSmile) "已开启微笑自动抓拍" else "已关闭微笑自动抓拍")
                                    } else {
                                        viewModel.setAutoShutter(!state.autoShutter)
                                    }
                                }
                            },
                            onOpenReview = { viewModel.playTick(); activeSheet = ActiveSheet.REVIEW },
                            onSelectVideoMode = viewModel::setVideoMode
                        )
                    }
                }
            }
        }

        // Save / Blink Toast pill
        AnimatedVisibility(
            visible = state.toastMessage.isNotEmpty(),
            enter = fadeIn() + slideInVertically { it },
            exit = fadeOut() + slideOutVertically { it },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .windowInsetsPadding(WindowInsets.navigationBars)
                .padding(bottom = 12.dp)
        ) {
            Text(
                text = state.toastMessage,
                color = appearance.accentText,
                fontSize = 12.5.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .background(appearance.accent, CircleShape)
                    .padding(horizontal = 16.dp, vertical = 8.dp)
            )
        }
    }

    // Modal Sheets
    when (activeSheet) {
        ActiveSheet.GALLERY -> PoseGallerySheet(
            viewModel = viewModel,
            appearance = appearance,
            onDismiss = { activeSheet = null }
        )
        ActiveSheet.SETTINGS -> SettingsSheet(
            viewModel = viewModel,
            appearance = appearance,
            onOpenCollage = { activeSheet = ActiveSheet.COLLAGE },
            onDismiss = { activeSheet = null }
        )
        ActiveSheet.REVIEW -> CaptureReviewSheet(
            thumbnail = state.lastThumbnail,
            exif = state.lastExif,
            blinkWarning = state.lastBlinkWarning,
            appearance = appearance,
            onOpenCollage = { activeSheet = ActiveSheet.COLLAGE },
            onDismiss = { activeSheet = null }
        )
        ActiveSheet.COLLAGE -> CollageStudioSheet(
            initialPhotos = state.recentPhotos,
            latestExif = state.lastExif,
            appearance = appearance,
            onDismiss = { activeSheet = null }
        )
        null -> Unit
    }
}

@Composable
private fun FullBottomDeck(
    state: CameraUiState,
    appearance: CameraAppearance,
    showIntensitySlider: Boolean,
    resolveModel: (String?) -> Any?,
    onTogglePose: () -> Unit,
    onCycleRatio: () -> Unit,
    onOpenSettings: () -> Unit,
    onSwitchLens: () -> Unit,
    onMinimize: () -> Unit,
    onSelectFilm: (Film) -> Unit,
    onToggleIntensity: () -> Unit,
    onToggleRef: () -> Unit,
    onToggleMirror: () -> Unit,
    onOpacityChange: (Float) -> Unit,
    onToggleOutline: () -> Unit,
    onToggleAdjust: () -> Unit,
    onTogglePip: () -> Unit,
    onStepPose: (Int) -> Unit,
    onOpenGallery: () -> Unit,
    onShutter: () -> Unit,
    onToggleAuto: () -> Unit,
    onOpenReview: () -> Unit,
    onSelectVideoMode: (Boolean) -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        // Row 1: Integrated Quick Bar (replaces old top bar cleanly)
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp)
        ) {
            Row(
                modifier = Modifier
                    .height(31.dp)
                    .clip(CircleShape)
                    .background(if (state.poseEnabled) appearance.accent else appearance.panelSurface)
                    .clickable(onClick = onTogglePose)
                    .padding(horizontal = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Icon(
                    if (state.poseEnabled) Icons.Rounded.AccessibilityNew else Icons.Rounded.VisibilityOff,
                    contentDescription = null,
                    tint = if (state.poseEnabled) appearance.accentText else appearance.secondaryText,
                    modifier = Modifier.size(13.dp)
                )
                Text(
                    if (state.poseEnabled) "姿势" else "姿势关",
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.Bold,
                    color = if (state.poseEnabled) appearance.accentText else appearance.secondaryText
                )
            }

            if (state.showDeckQuickShortcuts && !state.videoMode) {
                Box(
                    modifier = Modifier
                        .height(31.dp)
                        .clip(CircleShape)
                        .background(appearance.panelSurface)
                        .border(0.6.dp, appearance.border, CircleShape)
                        .clickable(onClick = onCycleRatio)
                        .padding(horizontal = 10.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Text(state.photoRatio.label, fontSize = 11.sp, fontWeight = FontWeight.Bold, color = appearance.primaryText)
                }
            }

            Spacer(Modifier.weight(1f))

            SmallCircleButton(Icons.Rounded.Tune, false, appearance, onOpenSettings)
            SmallCircleButton(Icons.Rounded.Cameraswitch, false, appearance, onSwitchLens)
            SmallCircleButton(Icons.Rounded.KeyboardArrowDown, false, appearance, onMinimize)
        }

        // Row 2: 12 Films Horizontal Strip + Intensity Dial
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            LazyRow(
                modifier = Modifier.weight(1f),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                items(Film.entries) { film ->
                    val selected = state.film == film
                    Box(
                        modifier = Modifier
                            .height(30.dp)
                            .clip(CircleShape)
                            .background(if (selected) appearance.accent else appearance.panelSurface)
                            .border(0.6.dp, if (selected) Color.Transparent else appearance.border, CircleShape)
                            .clickable(enabled = !state.recording && !state.busy) { onSelectFilm(film) }
                            .padding(horizontal = 12.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            film.title,
                            fontSize = 11.5.sp,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                            color = if (selected) appearance.accentText else appearance.primaryText,
                            maxLines = 1
                        )
                    }
                }
            }
            if (state.film != Film.ORIGINAL) {
                SmallCircleButton(Icons.Rounded.AutoFixHigh, showIntensitySlider, appearance, onToggleIntensity)
            }
        }

        // Row 3: Pose micro-controls (auto-hides smoothly when poseEnabled == false)
        AnimatedVisibility(visible = state.poseEnabled) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                SmallCircleButton(
                    if (state.referenceVisible) Icons.Rounded.Person else Icons.Rounded.VisibilityOff,
                    state.referenceVisible, appearance, onToggleRef
                )
                SmallCircleButton(Icons.Rounded.SwapHoriz, state.mirrored, appearance, onToggleMirror)
                Slider(
                    value = state.opacity,
                    onValueChange = onOpacityChange,
                    valueRange = 0f..1f,
                    modifier = Modifier.weight(1f).height(28.dp),
                    colors = SliderDefaults.colors(
                        thumbColor = Color.White,
                        activeTrackColor = appearance.accent,
                        inactiveTrackColor = appearance.panelSurface
                    )
                )
                SmallCircleButton(Icons.Rounded.AccessibilityNew, state.outlineVisible, appearance, onToggleOutline)
                SmallCircleButton(
                    Icons.Rounded.OpenWith,
                    state.adjustingPose || !state.poseAdjustment.isIdentity,
                    appearance,
                    onToggleAdjust
                )
                SmallCircleButton(Icons.Rounded.PictureInPictureAlt, state.pipVisible, appearance, onTogglePip)
            }
        }

        // Row 4: Core Shutter Row
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            // Left: < Pose Library >
            Row(
                modifier = Modifier.weight(1f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center
            ) {
                if (state.poseEnabled) {
                    Box(
                        modifier = Modifier
                            .size(width = 24.dp, height = 42.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(appearance.panelSurface)
                            .clickable { onStepPose(-1) },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(Icons.Rounded.ChevronLeft, null, tint = appearance.primaryText, modifier = Modifier.size(16.dp))
                    }
                    Spacer(Modifier.width(4.dp))
                }
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    modifier = Modifier.clickable(onClick = onOpenGallery)
                ) {
                    Box(
                        modifier = Modifier
                            .size(width = 48.dp, height = 42.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(appearance.panelSurface)
                            .border(0.8.dp, appearance.border, RoundedCornerShape(10.dp)),
                        contentAlignment = Alignment.Center
                    ) {
                        if (state.poseEnabled && state.selectedPose != null) {
                            AsyncImage(
                                model = resolveModel(state.selectedPose.image),
                                contentDescription = "姿势库",
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize()
                            )
                        } else {
                            Icon(
                                if (state.poseEnabled) Icons.Rounded.GridView else Icons.Rounded.VisibilityOff,
                                null,
                                tint = appearance.primaryText
                            )
                        }
                    }
                    Spacer(Modifier.height(3.dp))
                    Text("姿势库", fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold, color = appearance.primaryText)
                }
                if (state.poseEnabled) {
                    Spacer(Modifier.width(4.dp))
                    Box(
                        modifier = Modifier
                            .size(width = 24.dp, height = 42.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(appearance.panelSurface)
                            .clickable { onStepPose(1) },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(Icons.Rounded.ChevronRight, null, tint = appearance.primaryText, modifier = Modifier.size(16.dp))
                    }
                }
            }

            // Center: Tactile Shutter Button
            ShutterButton(
                videoMode = state.videoMode,
                recording = state.recording,
                busy = state.busy,
                flash = state.captureFlash,
                appearance = appearance,
                sizeDp = 66,
                onClick = onShutter
            )

            // Right: Auto/Smile Shutter + Recent Capture Thumbnail
            Row(
                modifier = Modifier.weight(1f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center
            ) {
                val smartActive = state.autoShutter || state.smileShutterEnabled
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    modifier = Modifier.clickable(onClick = onToggleAuto)
                ) {
                    Box(
                        modifier = Modifier
                            .size(width = if (state.lastThumbnail != null) 42.dp else 48.dp, height = 42.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(if (smartActive) appearance.accent else appearance.panelSurface)
                            .border(0.8.dp, if (smartActive) Color.Transparent else appearance.border, RoundedCornerShape(12.dp)),
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            if (state.smileShutterEnabled && !state.autoShutter) Icons.Rounded.SentimentSatisfiedAlt else Icons.Rounded.AutoAwesome,
                            null,
                            tint = if (smartActive) appearance.accentText else appearance.primaryText,
                            modifier = Modifier.size(19.dp)
                        )
                    }
                    Spacer(Modifier.height(3.dp))
                    Text(
                        when {
                            state.autoShutter -> "等待姿势"
                            state.smileShutterEnabled -> "微笑抓拍"
                            else -> "自动快门"
                        },
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = appearance.primaryText,
                        maxLines = 1
                    )
                }

                if (state.lastThumbnail != null) {
                    Spacer(Modifier.width(8.dp))
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        modifier = Modifier.clickable(onClick = onOpenReview)
                    ) {
                        Image(
                            bitmap = state.lastThumbnail.asImageBitmap(),
                            contentDescription = "最近成片",
                            contentScale = ContentScale.Crop,
                            modifier = Modifier
                                .size(42.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .border(1.5.dp, appearance.accent, RoundedCornerShape(10.dp))
                        )
                        Spacer(Modifier.height(3.dp))
                        Text("成片", fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = appearance.primaryText)
                    }
                }
            }
        }

        // Row 5: Photo | Video Mode Selector
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(28.dp, Alignment.CenterHorizontally)
        ) {
            ModeTab("拍照", !state.videoMode, appearance) { onSelectVideoMode(false) }
            ModeTab("录像", state.videoMode, appearance) { onSelectVideoMode(true) }
        }
    }
}

@Composable
private fun MinimizedBottomDeck(
    state: CameraUiState,
    appearance: CameraAppearance,
    onExpand: () -> Unit,
    onShutter: () -> Unit,
    onOpenReview: () -> Unit,
    onSwitchLens: () -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            Row(
                modifier = Modifier
                    .height(38.dp)
                    .clip(CircleShape)
                    .background(appearance.panelSurface.copy(alpha = maxOf(0.55f, state.deckOpacity)))
                    .border(0.6.dp, appearance.border, CircleShape)
                    .clickable(onClick = onExpand)
                    .padding(horizontal = 13.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Icon(Icons.Rounded.KeyboardArrowUp, null, tint = appearance.primaryText, modifier = Modifier.size(16.dp))
                Text("展开", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = appearance.primaryText)
            }
        }

        ShutterButton(
            videoMode = state.videoMode,
            recording = state.recording,
            busy = state.busy,
            flash = state.captureFlash,
            appearance = appearance,
            sizeDp = 58,
            onClick = onShutter
        )

        Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
            if (state.lastThumbnail != null) {
                Image(
                    bitmap = state.lastThumbnail.asImageBitmap(),
                    contentDescription = "最近成片",
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .size(38.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .border(1.4.dp, appearance.accent, RoundedCornerShape(10.dp))
                        .clickable(onClick = onOpenReview)
                )
            } else {
                SmallCircleButton(Icons.Rounded.Cameraswitch, false, appearance, onSwitchLens, sizeDp = 38)
            }
        }
    }
}

@Composable
private fun ShutterButton(
    videoMode: Boolean,
    recording: Boolean,
    busy: Boolean,
    flash: Boolean,
    appearance: CameraAppearance,
    sizeDp: Int,
    onClick: () -> Unit
) {
    val scale by animateFloatAsState(
        targetValue = if (flash) 0.91f else 1f,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = 500f),
        label = "shutter_scale"
    )
    Box(
        modifier = Modifier
            .size(sizeDp.dp)
            .scale(scale)
            .clip(CircleShape)
            .border(3.dp, if (videoMode) Color.Red.copy(alpha = 0.92f) else appearance.shutterOuter, CircleShape)
            .clickable(enabled = !busy, onClick = onClick)
            .padding(if (recording) 18.dp else 6.dp),
        contentAlignment = Alignment.Center
    ) {
        if (busy) {
            CircularProgressIndicator(modifier = Modifier.size(22.dp), strokeWidth = 2.5.dp, color = appearance.accent)
        } else {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .clip(RoundedCornerShape(if (recording) 8.dp else 40.dp))
                    .background(if (videoMode) Color.Red else appearance.accent)
            )
        }
    }
}

@Composable
private fun ModeTab(label: String, selected: Boolean, appearance: CameraAppearance, onClick: () -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 2.dp)
    ) {
        Text(
            text = label,
            fontSize = 13.sp,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
            color = if (selected) appearance.primaryText else appearance.secondaryText
        )
        Spacer(Modifier.height(3.dp))
        Box(
            modifier = Modifier
                .width(20.dp)
                .height(2.5.dp)
                .clip(CircleShape)
                .background(if (selected) appearance.accent else Color.Transparent)
        )
    }
}

@Composable
private fun SmallCircleButton(
    icon: ImageVector,
    active: Boolean,
    appearance: CameraAppearance,
    onClick: () -> Unit,
    sizeDp: Int = 31
) {
    Box(
        modifier = Modifier
            .size(sizeDp.dp)
            .clip(CircleShape)
            .background(if (active) appearance.accent else appearance.panelSurface)
            .border(0.6.dp, if (active) Color.Transparent else appearance.border, CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = if (active) appearance.accentText else appearance.primaryText,
            modifier = Modifier.size((sizeDp * 0.48f).dp)
        )
    }
}

@Composable
private fun ZoomBar(
    labels: List<String>,
    selected: String,
    activeFocalBadge: String,
    appearance: CameraAppearance,
    enabled: Boolean,
    onSelect: (String) -> Unit
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        if (activeFocalBadge.isNotEmpty()) {
            Text(
                text = activeFocalBadge,
                fontSize = 10.sp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.SemiBold,
                color = Color.White.copy(alpha = 0.92f),
                modifier = Modifier
                    .background(Color.Black.copy(alpha = 0.42f), CircleShape)
                    .padding(horizontal = 9.dp, vertical = 2.dp)
            )
        }
        if (labels.size > 1) {
            Row(
                modifier = Modifier
                    .background(Color.Black.copy(alpha = 0.34f), CircleShape)
                    .padding(3.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                for (label in labels) {
                    val active = label == selected
                    Box(
                        modifier = Modifier
                            .height(28.dp)
                            .clip(CircleShape)
                            .background(if (active) appearance.accent else Color.Black.copy(alpha = 0.50f))
                            .clickable(enabled = enabled) { onSelect(label) }
                            .padding(horizontal = 10.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            "${label}×",
                            fontSize = 11.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = if (active) FontWeight.Bold else FontWeight.SemiBold,
                            color = if (active) appearance.accentText else Color.White
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SmartGuidancePill(
    state: GuidanceState,
    appearance: CameraAppearance,
    voiceEnabled: Boolean,
    autoShutter: Boolean
) {
    val tint = when (state.level) {
        GuidanceLevel.ALIGNED -> appearance.alignedGreen
        GuidanceLevel.ALMOST -> appearance.almostGold
        GuidanceLevel.ADJUSTING -> appearance.adjustingAmber
        else -> Color.White.copy(alpha = 0.85f)
    }
    Row(
        modifier = Modifier
            .background(Color.Black.copy(alpha = 0.74f), CircleShape)
            .border(if (state.ready) 1.4.dp else 0.9.dp, tint.copy(alpha = 0.6f), CircleShape)
            .padding(horizontal = 12.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Icon(
            if (state.ready) Icons.Rounded.CheckCircle else Icons.Rounded.AutoAwesome,
            null,
            tint = tint,
            modifier = Modifier.size(16.dp)
        )
        Column(modifier = Modifier.widthIn(min = 90.dp, max = 185.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(state.message, color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                if (state.score > 0.05) {
                    Text(
                        "${(state.score * 100).roundToInt()}%",
                        color = tint,
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Bold
                    )
                }
                if (voiceEnabled) {
                    Icon(Icons.Rounded.GraphicEq, null, tint = appearance.accent, modifier = Modifier.size(11.dp))
                }
            }
            Spacer(Modifier.height(3.dp))
            LinearProgressIndicator(
                progress = { state.score.toFloat().coerceIn(0.04f, 1f) },
                modifier = Modifier.fillMaxWidth().height(3.dp).clip(CircleShape),
                color = tint,
                trackColor = Color.White.copy(alpha = 0.2f)
            )
        }
        if (autoShutter) {
            Text(
                "自动",
                color = Color.Black,
                fontSize = 9.5.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier
                    .background(appearance.accent, CircleShape)
                    .padding(horizontal = 6.dp, vertical = 2.dp)
            )
        }
    }
}

@Composable
private fun AISceneBanner(
    recommendation: AISceneRecommendation,
    selectedPoseId: String?,
    recipeApplied: Boolean,
    expanded: Boolean,
    appearance: CameraAppearance,
    resolveModel: (String?) -> Any?,
    onToggleExpand: () -> Unit,
    onSelectPose: (PoseTemplate) -> Unit,
    onToggleRecipe: () -> Unit,
    onShuffle: () -> Unit,
    onDismiss: () -> Unit
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        AnimatedVisibility(
            visible = expanded,
            enter = fadeIn() + expandVertically(expandFrom = Alignment.Bottom),
            exit = fadeOut() + shrinkVertically(shrinkTowards = Alignment.Bottom)
        ) {
            Column(
                modifier = Modifier
                    .widthIn(max = 310.dp)
                    .clip(RoundedCornerShape(18.dp))
                    .background(appearance.chromeBarBackground)
                    .border(0.9.dp, appearance.border, RoundedCornerShape(18.dp))
                    .padding(10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                    Text(
                        recommendation.detection.subtitle,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = appearance.secondaryText,
                        modifier = Modifier.weight(1f),
                        maxLines = 1
                    )
                    if (recommendation.pool.size > 3) {
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(appearance.accent)
                                .clickable(onClick = onShuffle)
                                .padding(horizontal = 9.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(3.dp)
                        ) {
                            Icon(Icons.Rounded.Refresh, null, tint = appearance.accentText, modifier = Modifier.size(11.dp))
                            Text("换一组", fontSize = 10.5.sp, fontWeight = FontWeight.Bold, color = appearance.accentText)
                        }
                    }
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    for (card in recommendation.visibleCards) {
                        val isChosen = card.id == selectedPoseId
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .clickable { onSelectPose(card) },
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(88.dp)
                                    .clip(RoundedCornerShape(11.dp))
                                    .background(appearance.panelSurface)
                                    .border(if (isChosen) 2.dp else 0.7.dp, if (isChosen) appearance.accent else appearance.border, RoundedCornerShape(11.dp))
                            ) {
                                AsyncImage(
                                    model = resolveModel(card.image),
                                    contentDescription = card.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize()
                                )
                            }
                            Spacer(Modifier.height(4.dp))
                            Text(
                                card.title,
                                fontSize = 10.sp,
                                fontWeight = if (isChosen) FontWeight.Bold else FontWeight.Medium,
                                color = if (isChosen) appearance.accent else appearance.primaryText,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                }

                // 1-tap AI Film + Focal Recipe strip
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(appearance.elevatedSurface.copy(alpha = 0.88f))
                        .border(0.6.dp, appearance.border, RoundedCornerShape(12.dp))
                        .padding(horizontal = 9.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Rounded.AutoFixHigh, null, tint = appearance.accent, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(7.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            "推荐配方 · ${recommendation.recipe.summaryBadge}",
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = appearance.primaryText,
                            maxLines = 1
                        )
                        Text(
                            recommendation.recipe.reason,
                            fontSize = 9.5.sp,
                            color = appearance.secondaryText,
                            maxLines = 1
                        )
                    }
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (recipeApplied) appearance.panelSurface else appearance.accent)
                            .clickable(onClick = onToggleRecipe)
                            .padding(horizontal = 10.dp, vertical = 5.dp)
                    ) {
                        Text(
                            if (recipeApplied) "已套用 ✓" else "套用配方",
                            fontSize = 10.5.sp,
                            fontWeight = FontWeight.Bold,
                            color = if (recipeApplied) appearance.primaryText else appearance.accentText
                        )
                    }
                }
            }
        }

        // Compact floating pill
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(appearance.chromeBarBackground)
                .border(0.85.dp, appearance.border, CircleShape)
                .padding(start = 11.dp, end = 5.dp, top = 5.dp, bottom = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier.clickable(onClick = onToggleExpand)
            ) {
                Icon(Icons.Rounded.AutoAwesome, null, tint = appearance.accent, modifier = Modifier.size(13.dp))
                Text(
                    "AI 识景 · ${recommendation.detection.badgeText}",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = appearance.primaryText
                )
                Icon(
                    if (expanded) Icons.Rounded.KeyboardArrowDown else Icons.Rounded.KeyboardArrowUp,
                    null,
                    tint = appearance.secondaryText,
                    modifier = Modifier.size(15.dp)
                )
            }
            Box(
                modifier = Modifier
                    .size(22.dp)
                    .clip(CircleShape)
                    .background(appearance.panelSurface)
                    .clickable(onClick = onDismiss),
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Rounded.Close, null, tint = appearance.secondaryText, modifier = Modifier.size(12.dp))
            }
        }
    }
}

@Composable
private fun HorizonLevelOverlay(
    reading: studio.aceskills.qushi.sensor.LevelReading,
    settled: Boolean,
    appearance: CameraAppearance,
    modifier: Modifier = Modifier
) {
    val showBar = reading.isActive && abs(reading.rollDegrees) <= 22.0
    val showPitch = reading.isActive && reading.pitchHint != PitchHint.NEUTRAL
    val barAlpha by animateFloatAsState(
        targetValue = if (!showBar) 0f else if (reading.isLevel) (if (settled) 0.24f else 0.92f) else 0.88f,
        label = "level_alpha"
    )
    val tint = if (reading.isLevel) appearance.accent else Color.White.copy(alpha = 0.92f)

    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        if (showBar) {
            Row(
                modifier = Modifier.alpha(barAlpha),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Box(Modifier.width(18.dp).height(1.5.dp).background(tint.copy(alpha = 0.55f), CircleShape))
                Box(
                    Modifier
                        .width(68.dp)
                        .height(if (reading.isLevel) 2.2.dp else 1.6.dp)
                        .rotate(if (reading.isLevel) 0f else (-reading.rollDegrees).toFloat())
                        .background(tint, CircleShape)
                )
                Box(Modifier.width(18.dp).height(1.5.dp).background(tint.copy(alpha = 0.55f), CircleShape))
            }
        }
        if (showPitch) {
            val ideal = reading.pitchHint == PitchHint.IDEAL_LOW_ANGLE
            Row(
                modifier = Modifier
                    .background(if (ideal) appearance.accent.copy(alpha = 0.92f) else Color.Black.copy(alpha = 0.62f), CircleShape)
                    .padding(horizontal = 10.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Icon(
                    if (ideal) Icons.Rounded.CheckCircle else Icons.Rounded.ArrowUpward,
                    null,
                    tint = if (ideal) appearance.accentText else Color.White,
                    modifier = Modifier.size(12.dp)
                )
                Text(
                    reading.pitchHint.message,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (ideal) appearance.accentText else Color.White
                )
            }
        }
    }
}

@Composable
private fun FramingGuideOverlay(guide: FramingGuide, accent: Color) {
    Canvas(modifier = Modifier.fillMaxSize()) {
        if (guide == FramingGuide.THIRDS) {
            val color = Color.White.copy(alpha = 0.28f)
            for (m in listOf(1f / 3f, 2f / 3f)) {
                drawLine(color, Offset(size.width * m, 0f), Offset(size.width * m, size.height), strokeWidth = 1.2f)
                drawLine(color, Offset(0f, size.height * m), Offset(size.width, size.height * m), strokeWidth = 1.2f)
            }
        } else if (guide == FramingGuide.GOLDEN) {
            val center = Offset(size.width * 0.382f, size.height * 0.382f)
            val phi = (1.0 + sqrt(5.0)) / 2.0
            val path = Path()
            val scale = size.minDimension * 0.19f
            for (i in 0..110) {
                val angle = (i / 110.0 - 1.0) * 4.0 * Math.PI
                val r = phi.pow(2.0 * angle / Math.PI) * scale
                val x = (center.x + r * cos(angle - 0.35)).toFloat()
                val y = (center.y + r * sin(angle - 0.35)).toFloat()
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(
                path,
                color = accent.copy(alpha = 0.72f),
                style = Stroke(width = 2.2f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(12f, 10f)))
            )
        }
    }
}

@Composable
private fun PosePiPCard(model: Any?, mirrored: Boolean, appearance: CameraAppearance, onClose: () -> Unit) {
    Box(
        modifier = Modifier
            .size(width = 96.dp, height = 128.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(Color.Black.copy(alpha = 0.5f))
            .border(1.4.dp, appearance.accent, RoundedCornerShape(14.dp))
    ) {
        AsyncImage(
            model = model,
            contentDescription = "小窗示范",
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { scaleX = if (mirrored) -1f else 1f }
        )
        Box(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(5.dp)
                .size(22.dp)
                .clip(CircleShape)
                .background(Color.Black.copy(alpha = 0.65f))
                .clickable(onClick = onClose),
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Rounded.Close, null, tint = Color.White, modifier = Modifier.size(13.dp))
        }
    }
}

@Composable
private fun AdjustModePill(isIdentity: Boolean, appearance: CameraAppearance, onReset: () -> Unit, onDone: () -> Unit) {
    Row(
        modifier = Modifier
            .background(Color.Black.copy(alpha = 0.74f), CircleShape)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text("拖动或双指缩放轮廓", color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
        if (!isIdentity) {
            Text(
                "复位",
                color = appearance.accentText,
                fontSize = 11.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier
                    .background(appearance.accent, CircleShape)
                    .clickable(onClick = onReset)
                    .padding(horizontal = 8.dp, vertical = 2.dp)
            )
        }
        Text("完成", color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clickable(onClick = onDone))
    }
}

@Composable
private fun FilterIntensityBar(film: Film, intensity: Float, appearance: CameraAppearance, onChange: (Float) -> Unit) {
    Row(
        modifier = Modifier
            .widthIn(max = 310.dp)
            .background(Color.Black.copy(alpha = 0.72f), CircleShape)
            .padding(horizontal = 12.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text(film.title, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
        Slider(
            value = intensity,
            onValueChange = onChange,
            valueRange = 0.2f..1.0f,
            modifier = Modifier.weight(1f).height(28.dp),
            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = appearance.accent)
        )
        Text("${(intensity * 100).roundToInt()}%", color = appearance.accent, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
    }
}
