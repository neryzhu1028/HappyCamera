package studio.aceskills.qushi.camera

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.os.Build
import android.util.Log
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.Camera2Interop
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExtendableBuilder
import androidx.camera.extensions.ExtensionMode
import androidx.camera.extensions.ExtensionsManager
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.Quality
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * One selectable Leica-calibrated focal stop on Xiaomi 14 Ultra (or any Android flagship).
 */
data class LeicaLensStop(
    val label: String,
    val focalMm: Int,
    val lensTitle: String,
    val targetCameraId: String?,
    val cameraZoomRatio: Float,
    val isNativeOptical: Boolean,
    val apertureHint: String = "",
    val macroHint: String = ""
) {
    val badgeText: String
        get() = buildString {
            append("${focalMm}mm")
            if (apertureHint.isNotEmpty()) append(" · $apertureHint")
            if (macroHint.isNotEmpty()) append(" · $macroHint")
        }
}

enum class VariableApertureStop(val label: String, val fNumber: Float?) {
    AUTO("自动", null),
    F163("f/1.63", 1.63f),
    F20("f/2.0", 2.0f),
    F28("f/2.8", 2.8f),
    F40("f/4.0", 4.0f)
}

enum class XiaomiExtensionOption(val title: String, val mode: Int) {
    OFF("标准直出", ExtensionMode.NONE),
    AUTO("小米智能", ExtensionMode.AUTO),
    HDR("硬件 HDR", ExtensionMode.HDR),
    NIGHT("硬件夜景", ExtensionMode.NIGHT),
    BOKEH("人像虚化", ExtensionMode.BOKEH)
}

enum class VideoQualityOption(val title: String, val quality: Quality) {
    UHD_4K("4K 超清", Quality.UHD),
    FHD_1080P("1080p", Quality.FHD)
}

data class XiaomiHardwareProfile(
    val marketName: String = DeviceModelResolver.resolveMarketName(),
    val isXiaomi14Ultra: Boolean = DeviceModelResolver.isXiaomi14Ultra(),
    val rearStops: List<LeicaLensStop> = defaultXiaomi14UltraFallbackStops(),
    val frontStops: List<LeicaLensStop> = defaultFrontStops(),
    val supportsOis: Boolean = true,
    val supportsPreviewStabilization: Boolean = true,
    val supportsVariableAperture: Boolean = false,
    val availableVariableApertures: List<Float> = emptyList(),
    val supports4KVideo: Boolean = true,
    val supportedExtensions: List<XiaomiExtensionOption> = listOf(XiaomiExtensionOption.OFF),
    val hasDirectTelephoto75mm: Boolean = false,
    val hasDirectPeriscope120mm: Boolean = false,
    val evStep: Float = 1f / 6f,
    val hardwareSummary: String = "正在探测硬件…"
) {
    companion object {
        fun defaultXiaomi14UltraFallbackStops(): List<LeicaLensStop> = listOf(
            LeicaLensStop("0.5", 12, "12mm 超广角", null, 0.5f, true, "f/1.8", "5cm 微距"),
            LeicaLensStop("1", 23, "23mm 一英寸主摄", null, 1.0f, true, "f/1.63–4.0"),
            LeicaLensStop("2", 46, "46mm 人像", null, 2.0f, true, "f/1.63–4.0"),
            LeicaLensStop("3.2", 75, "75mm 经典长焦", null, 3.2f, false)
        )

        fun defaultFrontStops(): List<LeicaLensStop> = listOf(
            LeicaLensStop("1", 21, "21mm 前置广角", null, 1.0f, true, "f/2.0")
        )
    }
}

object DeviceModelResolver {
    private val xiaomi14UltraModelCodes = setOf(
        "24031PN0DC", // Xiaomi 14 Ultra CN / Titanium
        "24031PN0DG", // Xiaomi 14 Ultra Global
        "24030PN60C", // Xiaomi 14 Ultra CN standard
        "24030PN60G"  // Xiaomi 14 Ultra Global standard
    )

    fun mapModelName(rawModel: String?, marketNameProp: String? = null): String {
        val market = marketNameProp?.trim().orEmpty()
        if (market.isNotEmpty() && !market.equals("unknown", ignoreCase = true)) {
            return market
        }
        val model = rawModel?.trim().orEmpty()
        if (model.isEmpty()) return "Xiaomi 14 Ultra"
        val upper = model.uppercase(Locale.US)
        if (upper in xiaomi14UltraModelCodes || upper.startsWith("24031PN0D") || upper.startsWith("24030PN60")) {
            return "Xiaomi 14 Ultra"
        }
        return model
    }

    @SuppressLint("PrivateApi")
    fun readSystemProperty(key: String): String? = runCatching {
        val cls = Class.forName("android.os.SystemProperties")
        val method = cls.getMethod("get", String::class.java, String::class.java)
        (method.invoke(null, key, "") as? String)?.takeIf { it.isNotBlank() }
    }.getOrNull()

    fun resolveMarketName(): String = mapModelName(
        rawModel = Build.MODEL,
        marketNameProp = readSystemProperty("ro.product.marketname")
    )

    fun isXiaomi14Ultra(): Boolean {
        val resolved = resolveMarketName().lowercase(Locale.US)
        val device = (Build.DEVICE ?: "").lowercase(Locale.US)
        val product = (Build.PRODUCT ?: "").lowercase(Locale.US)
        return resolved.contains("14 ultra") || device.contains("aurora") || product.contains("aurora")
    }

    fun formatEvValue(index: Int, step: Float): String {
        if (index == 0) return "0.0 EV"
        val ev = index * step
        val rounded = (ev * 10f).roundToInt() / 10f
        return String.format(Locale.US, "%+.1f EV", rounded)
    }
}

object XiaomiHardwareProbe {
    private const val TAG = "LePaiX14U"

    @SuppressLint("UnsafeOptInUsageError")
    fun probe(
        context: Context,
        provider: ProcessCameraProvider,
        extensionsManager: ExtensionsManager?
    ): XiaomiHardwareProfile {
        val marketName = DeviceModelResolver.resolveMarketName()
        val isX14U = DeviceModelResolver.isXiaomi14Ultra()
        val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager

        data class BindableLens(
            val id: String,
            val info: CameraInfo,
            val facing: Int,
            val eqFocalMm: Double,
            val minZoom: Float,
            val maxZoom: Float,
            val minFocusDiopter: Float,
            val hasOis: Boolean,
            val hasPreviewStab: Boolean,
            val apertures: List<Float>,
            val xiaomiApertures: List<Float>,
            val evStep: Float
        )

        val bindable = mutableListOf<BindableLens>()
        for (info in provider.availableCameraInfos) {
            runCatching {
                val c2 = Camera2CameraInfo.from(info)
                val id = c2.cameraId
                val facing = c2.getCameraCharacteristic(CameraCharacteristics.LENS_FACING)
                    ?: CameraCharacteristics.LENS_FACING_BACK
                val focals = c2.getCameraCharacteristic(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
                val sensorSize = c2.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
                val eq35 = compute35mmEquivalent(focals?.firstOrNull(), sensorSize?.width, sensorSize?.height)
                val zRange = c2.getCameraCharacteristic(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
                val minZ = zRange?.lower ?: info.zoomState.value?.minZoomRatio ?: 1.0f
                val maxZ = zRange?.upper ?: info.zoomState.value?.maxZoomRatio ?: 8.0f
                val mfd = c2.getCameraCharacteristic(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
                val oisModes = c2.getCameraCharacteristic(CameraCharacteristics.LENS_INFO_AVAILABLE_OPTICAL_STABILIZATION)
                val hasOis = oisModes?.contains(CameraCharacteristics.LENS_OPTICAL_STABILIZATION_MODE_ON) == true
                val stabModes = c2.getCameraCharacteristic(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES)
                val hasPreviewStab = stabModes?.contains(2) == true // PREVIEW_STABILIZATION = 2
                val stdApertures = c2.getCameraCharacteristic(CameraCharacteristics.LENS_INFO_AVAILABLE_APERTURES)
                    ?.toList().orEmpty()
                val xiaomiApertures = readXiaomiAvailableApertures(cameraManager, id)
                val evStepRat = c2.getCameraCharacteristic(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)
                val evStep = evStepRat?.toFloat()?.takeIf { it > 0f } ?: (1f / 6f)

                bindable += BindableLens(
                    id = id,
                    info = info,
                    facing = facing,
                    eqFocalMm = eq35,
                    minZoom = minZ,
                    maxZoom = maxZ,
                    minFocusDiopter = mfd,
                    hasOis = hasOis,
                    hasPreviewStab = hasPreviewStab,
                    apertures = stdApertures,
                    xiaomiApertures = xiaomiApertures,
                    evStep = evStep
                )
                Log.i(
                    TAG,
                    "Bindable cam id=$id facing=$facing eq35=${eq35.roundToInt()}mm " +
                        "zoom=[$minZ..$maxZ] ois=$hasOis previewStab=$hasPreviewStab " +
                        "stdAp=$stdApertures miAp=$xiaomiApertures mfd=$mfd evStep=$evStep"
                )
            }
        }

        // Also log whether auxiliary Xiaomi physical IDs are readable via CameraManager
        for (auxId in listOf("2", "3", "4", "5", "6")) {
            if (bindable.none { it.id == auxId }) {
                runCatching {
                    val chars = cameraManager.getCameraCharacteristics(auxId)
                    val f = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull()
                    Log.i(TAG, "Aux cam id=$auxId characteristics readable (focal=$f) but not in CameraX public list")
                }
            }
        }

        val rearLenses = bindable.filter { it.facing == CameraCharacteristics.LENS_FACING_BACK }
        val primaryRear = rearLenses.firstOrNull { it.id == "6" }
            ?: rearLenses.firstOrNull { it.id == "0" }
            ?: rearLenses.firstOrNull()

        val tele75 = rearLenses.firstOrNull { it.id != primaryRear?.id && it.eqFocalMm in 65.0..90.0 }
        val periscope120 = rearLenses.firstOrNull { it.id != primaryRear?.id && it.eqFocalMm in 105.0..150.0 }
        val uw12 = rearLenses.firstOrNull { it.id != primaryRear?.id && it.eqFocalMm in 10.0..16.5 }

        val minZ = primaryRear?.minZoom ?: 0.5f
        val maxZ = primaryRear?.maxZoom ?: 8.0f
        val baseEq = primaryRear?.eqFocalMm?.takeIf { it in 18.0..30.0 } ?: 23.0

        val rearStops = mutableListOf<LeicaLensStop>()
        if (uw12 != null) {
            rearStops += LeicaLensStop("0.5", uw12.eqFocalMm.roundToInt(), "12mm 徕卡超广角", uw12.id, 1.0f, true, "f/1.8", "5cm 微距")
        } else if (minZ <= 0.65f) {
            val uwLabel = if (minZ <= 0.55f) "0.5" else "0.6"
            rearStops += LeicaLensStop(uwLabel, 12, "12mm 徕卡超广角", primaryRear?.id, minZ.coerceAtLeast(0.5f), true, "f/1.8", "5cm 微距")
        }

        val allVarAp = (primaryRear?.xiaomiApertures.orEmpty() + primaryRear?.apertures.orEmpty()).distinct().sorted()
        val hasVarAp = allVarAp.size >= 2 || isX14U
        val mainApHint = if (hasVarAp) "f/1.63–4.0" else primaryRear?.apertures?.firstOrNull()?.let { String.format(Locale.US, "f/%.1f", it) } ?: "f/1.8"
        rearStops += LeicaLensStop("1", baseEq.roundToInt(), "23mm 一英寸主摄", primaryRear?.id, 1.0f, true, mainApHint)

        if (maxZ >= 1.95f) {
            rearStops += LeicaLensStop("2", (baseEq * 2.0).roundToInt(), "46mm 无损人像", primaryRear?.id, 2.0f, true, mainApHint)
        }

        if (tele75 != null) {
            rearStops += LeicaLensStop("3.2", tele75.eqFocalMm.roundToInt(), "75mm 浮动长焦", tele75.id, 1.0f, true, "f/1.8", "10cm 微距")
        } else if (maxZ >= 3.15f) {
            rearStops += LeicaLensStop("3.2", (baseEq * 3.2).roundToInt(), "75mm 经典长焦", primaryRear?.id, 3.2f, false)
        }

        // Only add 5x when a true physical 120mm periscope is directly bindable; keeps bar clean at 4 golden stops
        if (periscope120 != null) {
            rearStops += LeicaLensStop("5", periscope120.eqFocalMm.roundToInt(), "120mm 潜望长焦", periscope120.id, 1.0f, true, "f/2.5", "30cm 微距")
        }

        // Front stops: keep clean single 1x (plus 0.8x only if physical wide front exists)
        val frontLens = bindable.firstOrNull { it.facing == CameraCharacteristics.LENS_FACING_FRONT }
        val frontStops = mutableListOf<LeicaLensStop>()
        if (frontLens != null) {
            if (frontLens.minZoom <= 0.85f) {
                frontStops += LeicaLensStop("0.8", 18, "前置超广自拍", frontLens.id, frontLens.minZoom, true, "f/2.0")
            }
            frontStops += LeicaLensStop("1", frontLens.eqFocalMm.roundToInt().coerceIn(18, 30), "21mm 前置广角", frontLens.id, 1.0f, true, "f/2.0")
        } else {
            frontStops += XiaomiHardwareProfile.defaultFrontStops()
        }

        // Probe Xiaomi OEM CameraX Extensions on default back camera
        val supportedExt = mutableListOf(XiaomiExtensionOption.OFF)
        if (extensionsManager != null) {
            val baseSelector = CameraSelector.DEFAULT_BACK_CAMERA
            for (opt in XiaomiExtensionOption.entries) {
                if (opt == XiaomiExtensionOption.OFF) continue
                val available = runCatching {
                    extensionsManager.isExtensionAvailable(baseSelector, opt.mode)
                }.getOrDefault(false)
                if (available) supportedExt += opt
            }
            Log.i(TAG, "Supported OEM CameraX Extensions: ${supportedExt.map { it.title }}")
        }

        val summaryParts = mutableListOf<String>()
        summaryParts += marketName
        if (primaryRear != null) {
            summaryParts += "${minZ}×–${maxZ.roundToInt()}×"
            if (primaryRear.hasOis) summaryParts += "OIS 光学防抖"
            if (primaryRear.hasPreviewStab) summaryParts += "预览防抖"
        }
        if (hasVarAp) summaryParts += "可变光圈 f/1.63–4.0"
        if (tele75 != null && periscope120 != null) {
            summaryParts += "四摄物理直连"
        } else if (isX14U) {
            summaryParts += "主摄+超广直连"
        }
        if (supportedExt.size > 1) {
            summaryParts += "小米扩展 ${supportedExt.size - 1} 项"
        }

        val profile = XiaomiHardwareProfile(
            marketName = marketName,
            isXiaomi14Ultra = isX14U,
            rearStops = rearStops.ifEmpty { XiaomiHardwareProfile.defaultXiaomi14UltraFallbackStops() },
            frontStops = frontStops,
            supportsOis = primaryRear?.hasOis ?: true,
            supportsPreviewStabilization = primaryRear?.hasPreviewStab ?: true,
            supportsVariableAperture = hasVarAp,
            availableVariableApertures = allVarAp,
            supports4KVideo = true,
            supportedExtensions = supportedExt,
            hasDirectTelephoto75mm = tele75 != null,
            hasDirectPeriscope120mm = periscope120 != null,
            evStep = primaryRear?.evStep ?: (1f / 6f),
            hardwareSummary = summaryParts.joinToString(" · ")
        )
        Log.i(TAG, "HardwareProfile ready: ${profile.hardwareSummary}")
        return profile
    }

    fun compute35mmEquivalent(focalMm: Float?, sensorW: Float?, sensorH: Float?): Double {
        if (focalMm == null || focalMm <= 0f || sensorW == null || sensorH == null || sensorW <= 0f || sensorH <= 0f) {
            return 23.0
        }
        val diag = sqrt((sensorW * sensorW + sensorH * sensorH).toDouble())
        if (diag < 0.5) return 23.0
        return focalMm * (43.2666 / diag)
    }

    @Suppress("UNCHECKED_CAST")
    private fun readXiaomiAvailableApertures(manager: CameraManager, cameraId: String): List<Float> = runCatching {
        val chars = manager.getCameraCharacteristics(cameraId)
        val key = chars.keys.firstOrNull { it.name == "com.xiaomi.lens.info.availableApertures" }
            ?: return emptyList()
        val raw = chars.get(key as CameraCharacteristics.Key<FloatArray>) ?: return emptyList()
        raw.toList().filter { it in 1.0f..8.0f }
    }.getOrDefault(emptyList())

    /**
     * Applies Xiaomi 14 Ultra hardware-level Camera2 capture tuning (OIS, high-quality ISP, variable aperture).
     */
    @SuppressLint("UnsafeOptInUsageError")
    fun <T> applyCamera2HardwareTuning(
        builder: ExtendableBuilder<T>,
        enableOis: Boolean,
        aperture: VariableApertureStop,
        isMainLens: Boolean,
        highQualityStill: Boolean = false
    ) {
        val ext = Camera2Interop.Extender(builder)
        if (enableOis) {
            ext.setCaptureRequestOption(
                CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE,
                CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE_ON
            )
        }
        if (highQualityStill) {
            ext.setCaptureRequestOption(CaptureRequest.EDGE_MODE, CaptureRequest.EDGE_MODE_HIGH_QUALITY)
            ext.setCaptureRequestOption(CaptureRequest.NOISE_REDUCTION_MODE, CaptureRequest.NOISE_REDUCTION_MODE_HIGH_QUALITY)
            ext.setCaptureRequestOption(CaptureRequest.JPEG_QUALITY, 97.toByte())
        }
        if (isMainLens && aperture.fNumber != null) {
            ext.setCaptureRequestOption(CaptureRequest.LENS_APERTURE, aperture.fNumber)
            runCatching {
                val ctor = CaptureRequest.Key::class.java.getDeclaredConstructor(String::class.java, Class::class.java)
                ctor.isAccessible = true
                @Suppress("UNCHECKED_CAST")
                val miKey = ctor.newInstance("com.xiaomi.lens.aperture", Float::class.javaPrimitiveType) as CaptureRequest.Key<Float>
                ext.setCaptureRequestOption(miKey, aperture.fNumber)
            }
        }
    }

    /**
     * Builds a CameraSelector that binds directly to a specific Camera2 ID if available, else default facing.
     */
    @SuppressLint("UnsafeOptInUsageError")
    fun selectorForCameraId(targetId: String?, frontFacing: Boolean): CameraSelector {
        if (targetId == null) {
            return if (frontFacing) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
        }
        return CameraSelector.Builder()
            .addCameraFilter { infos ->
                val exact = infos.filter { runCatching { Camera2CameraInfo.from(it).cameraId == targetId }.getOrDefault(false) }
                if (exact.isNotEmpty()) exact else infos.filter {
                    val facing = runCatching {
                        Camera2CameraInfo.from(it).getCameraCharacteristic(CameraCharacteristics.LENS_FACING)
                    }.getOrNull()
                    if (frontFacing) facing == CameraCharacteristics.LENS_FACING_FRONT
                    else facing == CameraCharacteristics.LENS_FACING_BACK
                }.take(1)
            }
            .build()
    }

    fun closestStop(stops: List<LeicaLensStop>, label: String): LeicaLensStop {
        stops.firstOrNull { it.label == label }?.let { return it }
        val target = label.toDoubleOrNull() ?: 1.0
        return stops.minByOrNull { abs((it.label.toDoubleOrNull() ?: 1.0) - target) }
            ?: stops.first()
    }
}
