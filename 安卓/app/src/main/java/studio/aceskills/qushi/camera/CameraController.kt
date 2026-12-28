package studio.aceskills.qushi.camera

import android.annotation.SuppressLint
import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Log
import androidx.camera.core.*
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.extensions.ExtensionsManager
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.*
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.defaults.ImageLabelerOptions
import com.google.mlkit.vision.pose.PoseDetection
import com.google.mlkit.vision.pose.defaults.PoseDetectorOptions
import studio.aceskills.qushi.ai.FaceExpressionState
import studio.aceskills.qushi.ai.SceneSignal
import java.text.SimpleDateFormat
import java.util.*
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class CameraController(
    private val context: Context,
    private val viewModel: CameraViewModel
) {
    companion object {
        private const val TAG = "LePaiX14U"
    }

    private val analysisExecutor = Executors.newSingleThreadExecutor()
    private var cameraProvider: ProcessCameraProvider? = null
    private var extensionsManager: ExtensionsManager? = null
    private var hardwareProbed = false
    private var lastBoundSignature: String? = null
    private var camera: Camera? = null
    private var imageCapture: ImageCapture? = null
    private var videoCapture: VideoCapture<Recorder>? = null
    private var activeRecording: Recording? = null

    private val poseDetector = PoseDetection.getClient(
        PoseDetectorOptions.Builder().setDetectorMode(PoseDetectorOptions.STREAM_MODE).build()
    )
    private val faceDetector = FaceDetection.getClient(
        FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
            .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_ALL)
            .build()
    )
    private val imageLabeler = ImageLabeling.getClient(
        ImageLabelerOptions.Builder().setConfidenceThreshold(0.30f).build()
    )

    private var lastPoseMs = 0L
    private var lastFaceMs = 0L
    private var lastSceneMs = 0L
    private var lastPeopleCount = 0
    private val busyVision = AtomicBoolean(false)

    fun bind(
        lifecycleOwner: LifecycleOwner,
        previewView: PreviewView,
        frontFacing: Boolean,
        videoMode: Boolean,
        targetCameraId: String?,
        extensionOption: XiaomiExtensionOption,
        videoQuality: VideoQualityOption,
        oisEnabled: Boolean,
        variableAperture: VariableApertureStop
    ) {
        val mainExec = ContextCompat.getMainExecutor(context)
        val cachedProvider = cameraProvider
        if (cachedProvider != null && hardwareProbed) {
            rebindInternal(
                cachedProvider, lifecycleOwner, previewView, frontFacing, videoMode,
                targetCameraId, extensionOption, videoQuality, oisEnabled, variableAperture
            )
            return
        }

        val providerFuture = ProcessCameraProvider.getInstance(context)
        providerFuture.addListener({
            val provider = runCatching { providerFuture.get() }.getOrNull() ?: return@addListener
            cameraProvider = provider
            val extFuture = ExtensionsManager.getInstanceAsync(context, provider)
            extFuture.addListener({
                val extMgr = runCatching { extFuture.get() }.getOrNull()
                extensionsManager = extMgr
                if (!hardwareProbed) {
                    hardwareProbed = true
                    val profile = XiaomiHardwareProbe.probe(context, provider, extMgr)
                    viewModel.updateHardwareProfile(profile)
                }
                val latest = viewModel.state.value
                rebindInternal(
                    provider,
                    lifecycleOwner,
                    previewView,
                    latest.frontFacing,
                    latest.videoMode,
                    latest.activeStop.targetCameraId,
                    latest.extensionOption,
                    latest.videoQuality,
                    latest.oisEnabled,
                    latest.variableAperture
                )
            }, mainExec)
        }, mainExec)
    }

    @SuppressLint("UnsafeOptInUsageError")
    private fun rebindInternal(
        provider: ProcessCameraProvider,
        lifecycleOwner: LifecycleOwner,
        previewView: PreviewView,
        frontFacing: Boolean,
        videoMode: Boolean,
        targetCameraId: String?,
        extensionOption: XiaomiExtensionOption,
        videoQuality: VideoQualityOption,
        oisEnabled: Boolean,
        variableAperture: VariableApertureStop
    ) {
        val effectiveId = targetCameraId ?: if (frontFacing) "1" else "0"
        val signature = "$effectiveId|$frontFacing|$videoMode|${extensionOption.name}|${videoQuality.name}|$oisEnabled|${variableAperture.name}"
        if (signature == lastBoundSignature && camera != null) {
            applyCameraParams()
            return
        }
        lastBoundSignature = signature

        provider.unbindAll()
        val profile = viewModel.state.value.hardwareProfile
        val baseSelector = XiaomiHardwareProbe.selectorForCameraId(targetCameraId, frontFacing)
        val isMainLens = !frontFacing && (targetCameraId == null || targetCameraId == "0" || targetCameraId == "2" || targetCameraId == "6")

        // Check Xiaomi OEM CameraX Extension availability cleanly
        val extMgr = extensionsManager
        val useExt = !videoMode && !frontFacing && extensionOption != XiaomiExtensionOption.OFF &&
            extMgr != null && runCatching { extMgr.isExtensionAvailable(baseSelector, extensionOption.mode) }.getOrDefault(false)
        val selector = if (useExt) {
            runCatching { extMgr!!.getExtensionEnabledCameraSelector(baseSelector, extensionOption.mode) }
                .getOrElse { baseSelector }
        } else {
            baseSelector
        }
        val allowAnalysis = if (useExt) {
            runCatching { extMgr!!.isImageAnalysisSupported(baseSelector, extensionOption.mode) }.getOrDefault(false)
        } else {
            true
        }

        // PreviewStabilization is only supported in 2-stream Video mode on Xiaomi 14 Ultra;
        // Photo mode uses true hardware OIS (LENS_OPTICAL_STABILIZATION_MODE_ON) for 3-stream AI analysis!
        val previewBuilder = Preview.Builder().apply {
            if (videoMode && oisEnabled && profile.supportsPreviewStabilization) {
                setPreviewStabilizationEnabled(true)
            }
        }
        if (!useExt) {
            XiaomiHardwareProbe.applyCamera2HardwareTuning(
                builder = previewBuilder,
                enableOis = oisEnabled && profile.supportsOis,
                aperture = variableAperture,
                isMainLens = isMainLens,
                highQualityStill = false
            )
        }
        val preview = previewBuilder.build().also {
            it.surfaceProvider = previewView.surfaceProvider
        }

        val analysis = ImageAnalysis.Builder()
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .build().also {
                it.setAnalyzer(analysisExecutor) { proxy -> analyzeFrame(proxy) }
            }

        val boundCamera = try {
            if (videoMode) {
                val recorder = Recorder.Builder()
                    .setQualitySelector(
                        QualitySelector.from(
                            videoQuality.quality,
                            FallbackStrategy.lowerQualityOrHigherThan(Quality.FHD)
                        )
                    )
                    .build()
                val videoBuilder = VideoCapture.Builder(recorder).apply {
                    if (oisEnabled) setVideoStabilizationEnabled(true)
                }
                val video = videoBuilder.build()
                videoCapture = video
                imageCapture = null
                provider.bindToLifecycle(lifecycleOwner, selector, preview, video)
            } else {
                val resSelector = ResolutionSelector.Builder()
                    .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                    .setResolutionStrategy(ResolutionStrategy.HIGHEST_AVAILABLE_STRATEGY)
                    .build()
                val captureBuilder = ImageCapture.Builder()
                    .setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY)
                    .setJpegQuality(97)
                    .setResolutionSelector(resSelector)
                if (!useExt) {
                    XiaomiHardwareProbe.applyCamera2HardwareTuning(
                        builder = captureBuilder,
                        enableOis = oisEnabled && profile.supportsOis,
                        aperture = variableAperture,
                        isMainLens = isMainLens,
                        highQualityStill = true
                    )
                }
                val capture = captureBuilder.build()
                imageCapture = capture
                videoCapture = null
                if (allowAnalysis) {
                    provider.bindToLifecycle(lifecycleOwner, selector, preview, capture, analysis)
                } else {
                    provider.bindToLifecycle(lifecycleOwner, selector, preview, capture)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Bind with preferred config failed (${e.message}), falling back to clean default selector")
            val effectiveId = targetCameraId ?: if (frontFacing) "1" else "0"
        val signature = "$effectiveId|$frontFacing|$videoMode|${extensionOption.name}|${videoQuality.name}|$oisEnabled|${variableAperture.name}"
        if (signature == lastBoundSignature && camera != null) {
            applyCameraParams()
            return
        }
        lastBoundSignature = signature

        provider.unbindAll()
            val fallbackSel = if (frontFacing) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
            val fallbackPreview = Preview.Builder().build().also { it.surfaceProvider = previewView.surfaceProvider }
            if (videoMode) {
                val recorder = Recorder.Builder()
                    .setQualitySelector(QualitySelector.from(Quality.FHD, FallbackStrategy.lowerQualityOrHigherThan(Quality.HD)))
                    .build()
                val video = VideoCapture.withOutput(recorder)
                videoCapture = video
                imageCapture = null
                provider.bindToLifecycle(lifecycleOwner, fallbackSel, fallbackPreview, video)
            } else {
                val fallbackCap = ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY).build()
                imageCapture = fallbackCap
                videoCapture = null
                provider.bindToLifecycle(lifecycleOwner, fallbackSel, fallbackPreview, fallbackCap, analysis)
            }
        }

        camera = boundCamera
        val expRange = boundCamera.cameraInfo.exposureState.exposureCompensationRange
        val expStep = boundCamera.cameraInfo.exposureState.exposureCompensationStep.toFloat().takeIf { it > 0f } ?: (1f / 6f)
        viewModel.setExposureCapabilities(expRange.lower..expRange.upper, expStep)
        applyCameraParams()

        val zs = boundCamera.cameraInfo.zoomState.value
        val boundId = runCatching { androidx.camera.camera2.interop.Camera2CameraInfo.from(boundCamera.cameraInfo).cameraId }.getOrNull()
        Log.i(
            TAG,
            "Bound camId=$boundId front=$frontFacing video=$videoMode ext=${if (useExt) extensionOption.title else "OFF"} " +
                "analysis=$allowAnalysis ois=$oisEnabled ap=${variableAperture.label} " +
                "zoomRange=[${zs?.minZoomRatio}..${zs?.maxZoomRatio}] evRange=[${expRange.lower}..${expRange.upper}] step=$expStep"
        )
    }

    fun applyCameraParams() {
        val cam = camera ?: return
        val s = viewModel.state.value
        val targetZoom = s.activeStop.cameraZoomRatio
        val zs = cam.cameraInfo.zoomState.value
        if (zs != null) {
            cam.cameraControl.setZoomRatio(targetZoom.coerceIn(zs.minZoomRatio, zs.maxZoomRatio))
        }
        if (cam.cameraInfo.hasFlashUnit()) {
            cam.cameraControl.enableTorch(s.torchOn)
        }
        imageCapture?.flashMode = if (s.flashOn) ImageCapture.FLASH_MODE_ON else ImageCapture.FLASH_MODE_OFF
        val range = cam.cameraInfo.exposureState.exposureCompensationRange
        if (s.exposureIndex in range.lower..range.upper) {
            cam.cameraControl.setExposureCompensationIndex(s.exposureIndex)
        }
    }

    fun focusAt(previewView: PreviewView, x: Float, y: Float) {
        val cam = camera ?: return
        val point = previewView.meteringPointFactory.createPoint(x, y)
        val action = FocusMeteringAction.Builder(point, FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE).build()
        cam.cameraControl.startFocusAndMetering(action)
    }

    fun takePhoto() {
        val capture = imageCapture ?: return
        capture.takePicture(
            ContextCompat.getMainExecutor(context),
            object : ImageCapture.OnImageCapturedCallback() {
                override fun onCaptureSuccess(image: ImageProxy) {
                    val rotation = image.imageInfo.rotationDegrees
                    val buffer = image.planes[0].buffer
                    val bytes = ByteArray(buffer.remaining())
                    buffer.get(bytes)
                    image.close()
                    viewModel.processCapturedPhoto(bytes, rotation)
                }

                override fun onError(exception: ImageCaptureException) {
                    viewModel.showToast("拍照失败：${exception.localizedMessage ?: "请重试"}")
                }
            }
        )
    }

    @SuppressLint("MissingPermission")
    fun toggleVideoRecording(hasAudioPermission: Boolean) {
        val current = activeRecording
        if (current != null) {
            current.stop()
            activeRecording = null
            viewModel.setRecording(false)
            return
        }
        val capture = videoCapture ?: return
        val name = "LePai_${SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())}.mp4"
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/乐拍")
            }
        }
        val options = MediaStoreOutputOptions.Builder(context.contentResolver, MediaStore.Video.Media.EXTERNAL_CONTENT_URI)
            .setContentValues(values)
            .build()
        var pending = capture.output.prepareRecording(context, options)
        if (hasAudioPermission) {
            pending = pending.withAudioEnabled()
        }
        viewModel.setRecording(true)
        activeRecording = pending.start(ContextCompat.getMainExecutor(context)) { event ->
            if (event is VideoRecordEvent.Finalize) {
                activeRecording = null
                viewModel.setRecording(false)
                if (event.hasError()) {
                    viewModel.showToast("录像未保存：错误码 ${event.error}")
                } else {
                    val q = viewModel.state.value.videoQuality.title
                    viewModel.showToast("$q 视频已存入相册")
                }
            }
        }
    }

    @SuppressLint("UnsafeOptInUsageError")
    private fun analyzeFrame(proxy: ImageProxy) {
        val mediaImage = proxy.image
        if (mediaImage == null) {
            proxy.close()
            return
        }
        val s = viewModel.state.value
        val now = SystemClock.elapsedRealtime()
        val needPose = s.poseEnabled && s.referenceVisible && s.guidanceEnabled &&
            !s.videoMode && s.selectedPose?.canGuide == true
        val needFace = !s.videoMode && (s.smileShutterEnabled || (s.autoShutter && s.blinkGuardEnabled))
        val needScene = s.poseEnabled && s.aiSceneEnabled && !s.videoMode

        if (!busyVision.compareAndSet(false, true)) {
            proxy.close()
            return
        }

        val rotation = proxy.imageInfo.rotationDegrees
        val uprightW = if (rotation == 90 || rotation == 270) proxy.height.toDouble() else proxy.width.toDouble()
        val uprightH = if (rotation == 90 || rotation == 270) proxy.width.toDouble() else proxy.height.toDouble()

        // Staggered 1-task-per-frame schedule for zero frame drop and cool thermals
        when {
            needPose && now - lastPoseMs >= 150L -> {
                lastPoseMs = now
                val input = InputImage.fromMediaImage(mediaImage, rotation)
                poseDetector.process(input)
                    .addOnSuccessListener { pose ->
                        val mapped = CameraViewModel.mlKitPoseToPersonPose(pose, uprightW, uprightH)
                        val list = if (mapped != null) listOf(mapped) else emptyList()
                        lastPeopleCount = list.size
                        viewModel.onPoseObserved(list)
                    }
                    .addOnCompleteListener {
                        busyVision.set(false)
                        proxy.close()
                    }
            }
            needFace && now - lastFaceMs >= 240L -> {
                lastFaceMs = now
                val input = InputImage.fromMediaImage(mediaImage, rotation)
                faceDetector.process(input)
                    .addOnSuccessListener { faces ->
                        viewModel.onFaceExpressionObserved(FaceExpressionState.fromMlKitFaces(faces))
                    }
                    .addOnCompleteListener {
                        busyVision.set(false)
                        proxy.close()
                    }
            }
            needScene && now - lastSceneMs >= 900L -> {
                lastSceneMs = now
                val luma = estimateMeanLuma(proxy)
                val input = InputImage.fromMediaImage(mediaImage, rotation)
                imageLabeler.process(input)
                    .addOnSuccessListener { labels ->
                        val map = labels.associate { it.text to it.confidence }
                        viewModel.onSceneSignalObserved(
                            SceneSignal(
                                labels = map,
                                meanLuma = luma,
                                frontFacing = s.frontFacing,
                                detectedPeople = if (needPose) lastPeopleCount else 0
                            )
                        )
                    }
                    .addOnCompleteListener {
                        busyVision.set(false)
                        proxy.close()
                    }
            }
            else -> {
                busyVision.set(false)
                proxy.close()
            }
        }
    }

    private fun estimateMeanLuma(proxy: ImageProxy): Double {
        return runCatching {
            val yPlane = proxy.planes[0].buffer
            yPlane.rewind()
            val len = yPlane.remaining()
            if (len <= 0) return 0.5
            val step = maxOf(1, len / 256)
            var sum = 0L
            var count = 0
            var i = 0
            while (i < len) {
                sum += (yPlane.get(i).toInt() and 0xFF)
                count += 1
                i += step
            }
            if (count == 0) 0.5 else (sum.toDouble() / count) / 255.0
        }.getOrDefault(0.5)
    }

    fun release() {
        activeRecording?.stop()
        lastBoundSignature = null
        cameraProvider?.unbindAll()
        poseDetector.close()
        faceDetector.close()
        imageLabeler.close()
        analysisExecutor.shutdown()
    }
}
