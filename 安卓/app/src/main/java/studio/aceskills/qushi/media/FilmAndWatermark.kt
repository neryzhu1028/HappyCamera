package studio.aceskills.qushi.media

import android.content.ContentValues
import android.content.Context
import android.graphics.*
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.*
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

enum class Film(val title: String, val shortCode: String) {
    ORIGINAL("原图", "STD"),
    NIGHT("夜拍", "NITE"),
    LEICA_AUTH("徕卡经典", "LC-A"),
    LEICA_VIVID("徕卡生动", "LC-V"),
    FUJI_COOL("富士冷蓝", "FJ-C"),
    FUJI_NEG("富士负片", "NC-4"),
    CCD("冷调 CCD", "CCD-C"),
    CCD_WARM("暖调 CCD", "CCD-W"),
    CCD_VIVID("明艳 CCD", "CCD-V"),
    CCD_RETRO("复古暖咖", "IXUS"),
    AMBER("暖棕胶片", "GOLD"),
    MIST("柔光胶片", "MIST"),
    CINEMA("电影胶片", "CINE"),
    MONO("黑白胶片", "MONO");

    val isRetroBody: Boolean
        get() = this != ORIGINAL && this != NIGHT

    /** Returns a 4x5 Android ColorMatrix scaled by [intensity] (0..1). */
    fun colorMatrix(intensity: Float = 1f): ColorMatrix {
        val t = intensity.coerceIn(0f, 1f)
        if (this == ORIGINAL || t <= 0.01f) return ColorMatrix()

        val target = FloatArray(20)
        val identity = floatArrayOf(
            1f, 0f, 0f, 0f, 0f,
            0f, 1f, 0f, 0f, 0f,
            0f, 0f, 1f, 0f, 0f,
            0f, 0f, 0f, 1f, 0f
        )

        val raw = ColorMatrix()
        when (this) {
            ORIGINAL -> Unit
            NIGHT -> {
                raw.setSaturation(0.94f)
                raw.postConcat(contrastBrightness(1.04f, 16f))
            }
            LEICA_AUTH -> {
                // Leica Authentic inspired: rich micro-contrast, deeper shadows, subtle warm film depth
                raw.setSaturation(0.91f)
                raw.postConcat(rgbScale(1.05f, 1.00f, 0.94f, -4f))
                raw.postConcat(contrastBrightness(1.19f, -6f))
            }
            LEICA_VIVID -> {
                // Leica Vibrant inspired: clean bright highlights, crisp true-to-life color pop
                raw.setSaturation(1.14f)
                raw.postConcat(rgbScale(1.03f, 1.01f, 1.02f, 4f))
                raw.postConcat(contrastBrightness(1.09f, 3f))
            }
            FUJI_COOL -> {
                raw.setSaturation(0.90f)
                raw.postConcat(rgbScale(0.95f, 1.02f, 1.10f, 4f))
                raw.postConcat(contrastBrightness(1.08f, 4f))
            }
            FUJI_NEG -> {
                raw.setSaturation(0.96f)
                raw.postConcat(rgbScale(1.06f, 1.02f, 0.94f, -2f))
                raw.postConcat(contrastBrightness(1.16f, -4f))
            }
            CCD -> {
                raw.setSaturation(0.84f)
                raw.postConcat(rgbScale(0.94f, 1.00f, 1.12f, 3f))
                raw.postConcat(contrastBrightness(1.15f, 2f))
            }
            CCD_WARM -> {
                raw.setSaturation(0.93f)
                raw.postConcat(rgbScale(1.09f, 1.02f, 0.90f, 4f))
                raw.postConcat(contrastBrightness(1.10f, 3f))
            }
            CCD_VIVID -> {
                raw.setSaturation(1.20f)
                raw.postConcat(contrastBrightness(1.12f, 3f))
            }
            CCD_RETRO -> {
                raw.setSaturation(0.86f)
                raw.postConcat(rgbScale(1.12f, 1.00f, 0.85f, 2f))
                raw.postConcat(contrastBrightness(1.14f, -2f))
            }
            AMBER -> {
                raw.setSaturation(0.88f)
                raw.postConcat(rgbScale(1.14f, 1.01f, 0.84f, 5f))
                raw.postConcat(contrastBrightness(1.08f, 0f))
            }
            MIST -> {
                raw.setSaturation(0.88f)
                raw.postConcat(rgbScale(1.02f, 1.01f, 1.02f, 14f))
                raw.postConcat(contrastBrightness(0.94f, 8f))
            }
            CINEMA -> {
                raw.setSaturation(0.86f)
                raw.postConcat(rgbScale(1.04f, 0.99f, 0.96f, -4f))
                raw.postConcat(contrastBrightness(1.18f, -5f))
            }
            MONO -> {
                raw.setSaturation(0f)
                raw.postConcat(contrastBrightness(1.18f, -4f))
            }
        }
        val m = raw.array
        for (i in 0 until 20) {
            target[i] = identity[i] + (m[i] - identity[i]) * t
        }
        return ColorMatrix(target)
    }

    val vignetteAlpha: Float
        get() = when (this) {
            ORIGINAL, NIGHT -> 0f
            LEICA_VIVID, FUJI_COOL, MIST -> 0.20f
            FUJI_NEG, CCD, CCD_WARM, CCD_VIVID, AMBER -> 0.30f
            LEICA_AUTH, CCD_RETRO, CINEMA, MONO -> 0.40f
        }

    companion object {
        fun fromTitle(title: String): Film = entries.firstOrNull { it.title == title } ?: ORIGINAL

        private fun contrastBrightness(contrast: Float, brightness: Float): ColorMatrix {
            val t = (-0.5f * contrast + 0.5f) * 255f + brightness
            return ColorMatrix(
                floatArrayOf(
                    contrast, 0f, 0f, 0f, t,
                    0f, contrast, 0f, 0f, t,
                    0f, 0f, contrast, 0f, t,
                    0f, 0f, 0f, 1f, 0f
                )
            )
        }

        private fun rgbScale(r: Float, g: Float, b: Float, lift: Float): ColorMatrix = ColorMatrix(
            floatArrayOf(
                r, 0f, 0f, 0f, lift,
                0f, g, 0f, 0f, lift,
                0f, 0f, b, 0f, lift,
                0f, 0f, 0f, 1f, 0f
            )
        )
    }
}

enum class DateStampStyle(val title: String) {
    MINIMAL_BADGE("极简铭牌日期"),
    WARM_FILM("暖金胶片日期"),
    RETRO_LED("复古数码管")
}

enum class PhotoFrameStyle(val title: String) {
    NONE("原图"),
    MINIMAL_WHITE("极简白边"),
    FILM_BLACK("胶片黑边"),
    POLAROID("拍立得"),
    OVERLAY_STAMP("透明浮印")
}

data class PhotoExifSummary(
    val model: String,
    val focalLength: String,
    val aperture: String,
    val shutterSpeed: String,
    val iso: String,
    val filmName: String,
    val dateText: String
) {
    val parameterLine: String
        get() = listOf(focalLength, aperture, shutterSpeed, iso).filter { it.isNotEmpty() }.joinToString(" ")

    val compactSubtitle: String
        get() {
            val base = parameterLine.ifEmpty { model }
            return "$base · $dateText"
        }

    companion object {
        fun extract(
            jpegBytes: ByteArray?,
            filmName: String,
            fallbackFocalMm: Int? = null,
            fallbackAperture: String? = null,
            date: Date = Date()
        ): PhotoExifSummary {
            val dateText = SimpleDateFormat("yyyy.MM.dd", Locale.US).format(date)
            var model = studio.aceskills.qushi.camera.DeviceModelResolver.resolveMarketName()
            var focal = ""
            var aperture = ""
            var shutter = ""
            var iso = ""

            if (jpegBytes != null && jpegBytes.isNotEmpty()) {
                runCatching {
                    val exif = ExifInterface(ByteArrayInputStream(jpegBytes))
                    val rawModel = exif.getAttribute(ExifInterface.TAG_MODEL)?.trim()
                    if (!rawModel.isNullOrEmpty()) {
                        val mapped = studio.aceskills.qushi.camera.DeviceModelResolver.mapModelName(rawModel)
                        if (mapped.isNotBlank()) model = mapped
                    }
                    val fl35 = exif.getAttributeInt(ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM, 0)
                    if (fl35 > 0) {
                        focal = "${fl35}mm"
                    } else if (fallbackFocalMm != null && fallbackFocalMm > 0) {
                        focal = "${fallbackFocalMm}mm"
                    } else {
                        val fl = exif.getAttributeDouble(ExifInterface.TAG_FOCAL_LENGTH, 0.0)
                        if (fl > 0.0) focal = String.format(Locale.US, "%.1fmm", fl)
                    }
                    val fnum = exif.getAttributeDouble(ExifInterface.TAG_F_NUMBER, 0.0)
                    if (fnum > 0.0) {
                        aperture = String.format(Locale.US, "f/%.2g", fnum)
                    } else if (!fallbackAperture.isNullOrBlank()) {
                        aperture = fallbackAperture
                    }
                    val exp = exif.getAttributeDouble(ExifInterface.TAG_EXPOSURE_TIME, 0.0)
                    if (exp > 0.0) {
                        shutter = if (exp >= 0.5) {
                            String.format(Locale.US, "%.1fs", exp)
                        } else {
                            "1/${max(1, (1.0 / exp).roundToInt())}s"
                        }
                    }
                    val isoVal = exif.getAttribute(ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY)
                    if (!isoVal.isNullOrBlank()) {
                        iso = "ISO ${isoVal.split(",").first().trim()}"
                    }
                }
            }
            if (focal.isEmpty() && fallbackFocalMm != null && fallbackFocalMm > 0) {
                focal = "${fallbackFocalMm}mm"
            }
            if (aperture.isEmpty() && !fallbackAperture.isNullOrBlank()) {
                aperture = fallbackAperture
            }

            return PhotoExifSummary(
                model = model,
                focalLength = focal,
                aperture = aperture,
                shutterSpeed = shutter,
                iso = iso,
                filmName = filmName,
                dateText = dateText
            )
        }
    }
}

object PhotoProcessor {
    fun dateStampLabel(date: Date, style: DateStampStyle): String {
        val cal = Calendar.getInstance().apply { time = date }
        val y = cal.get(Calendar.YEAR)
        val m = cal.get(Calendar.MONTH) + 1
        val d = cal.get(Calendar.DAY_OF_MONTH)
        return when (style) {
            DateStampStyle.MINIMAL_BADGE -> String.format(Locale.US, "%04d.%02d.%02d", y, m, d)
            DateStampStyle.WARM_FILM -> String.format(Locale.US, "%04d · %02d · %02d", y, m, d)
            DateStampStyle.RETRO_LED -> String.format(Locale.US, "'%02d %02d %02d", y % 100, m, d)
        }
    }

    fun cropCentered(source: Bitmap, targetAspect: Double?): Bitmap {
        if (targetAspect == null || targetAspect <= 0.0) return source
        val srcW = source.width.toDouble()
        val srcH = source.height.toDouble()
        val outW = floor(min(srcW, srcH * targetAspect)).toInt().coerceAtLeast(1)
        val outH = floor(min(srcH, srcW / targetAspect)).toInt().coerceAtLeast(1)
        if (outW == source.width && outH == source.height) return source
        val x = ((source.width - outW) / 2).coerceAtLeast(0)
        val y = ((source.height - outH) / 2).coerceAtLeast(0)
        return Bitmap.createBitmap(source, x, y, outW, outH)
    }

    fun applyFilmAndStamp(
        source: Bitmap,
        film: Film,
        intensity: Float,
        dateStamp: Boolean,
        dateStampStyle: DateStampStyle,
        date: Date = Date()
    ): Bitmap {
        val out = Bitmap.createBitmap(source.width, source.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        if (film != Film.ORIGINAL && intensity > 0.01f) {
            paint.colorFilter = ColorMatrixColorFilter(film.colorMatrix(intensity))
        }
        canvas.drawBitmap(source, 0f, 0f, paint)

        // Subtle film vignette
        val vigAlpha = film.vignetteAlpha * intensity.coerceIn(0f, 1f)
        if (vigAlpha > 0.02f) {
            val cx = out.width * 0.5f
            val cy = out.height * 0.5f
            val radius = max(out.width, out.height) * 0.72f
            val shader = RadialGradient(
                cx, cy, radius,
                intArrayOf(Color.TRANSPARENT, Color.TRANSPARENT, Color.argb((vigAlpha * 255).toInt(), 0, 0, 0)),
                floatArrayOf(0f, 0.58f, 1f),
                Shader.TileMode.CLAMP
            )
            val vigPaint = Paint().apply { this.shader = shader }
            canvas.drawRect(0f, 0f, out.width.toFloat(), out.height.toFloat(), vigPaint)
        }

        if (dateStamp) {
            drawDateStamp(canvas, out.width.toFloat(), out.height.toFloat(), date, dateStampStyle)
        }
        return out
    }

    private fun drawDateStamp(canvas: Canvas, width: Float, height: Float, date: Date, style: DateStampStyle) {
        val shortSide = min(width, height)
        if (shortSide < 120f) return
        val marginX = max(16f, shortSide * 0.042f)
        val marginY = max(14f, shortSide * 0.036f)
        val label = dateStampLabel(date, style)

        if (style == DateStampStyle.RETRO_LED) {
            drawSevenSegmentDate(canvas, label, width - marginX, height - marginY, shortSide)
            return
        }

        val textSize = max(15f, shortSide * 0.031f)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.textSize = textSize
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            letterSpacing = 0.06f
            color = if (style == DateStampStyle.MINIMAL_BADGE) Color.argb(242, 255, 255, 255)
            else Color.argb(244, 255, 205, 108)
            setShadowLayer(max(3f, textSize * 0.22f), 0f, 1.5f, Color.argb(150, 0, 0, 0))
        }
        val textW = paint.measureText(label)
        val baselineY = height - marginY
        val textX = width - marginX - textW
        canvas.drawText(label, textX, baselineY, paint)

        // Sleek geometric camera aperture dot + divider before the date
        val dotRadius = textSize * 0.28f
        val sepX = textX - textSize * 0.42f
        val midY = baselineY - textSize * 0.34f
        val divPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = paint.color
            alpha = 175
            strokeWidth = max(1.5f, textSize * 0.07f)
        }
        canvas.drawLine(sepX, midY - textSize * 0.36f, sepX, midY + textSize * 0.36f, divPaint)

        val dotX = sepX - textSize * 0.56f
        val accentPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = if (style == DateStampStyle.MINIMAL_BADGE) Color.rgb(225, 45, 40) else Color.rgb(245, 165, 45)
            setShadowLayer(max(2f, textSize * 0.16f), 0f, 1f, Color.argb(140, 0, 0, 0))
        }
        canvas.drawCircle(dotX, midY, dotRadius, accentPaint)
    }

    private fun drawSevenSegmentDate(canvas: Canvas, text: String, rightX: Float, bottomY: Float, shortSide: Float) {
        val digitH = max(16f, shortSide * 0.036f)
        val digitW = digitH * 0.56f
        val spacing = digitH * 0.22f
        val stroke = max(1.8f, digitH * 0.13f)

        var totalW = 0f
        for (ch in text) {
            totalW += when (ch) {
                ' ' -> digitW * 0.55f
                '\'' -> digitW * 0.36f
                else -> digitW
            } + spacing
        }
        val startX = rightX - totalW
        val topY = bottomY - digitH

        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            strokeWidth = stroke
            color = Color.argb(242, 255, 102, 36)
            setShadowLayer(stroke * 1.4f, 0f, 0f, Color.argb(145, 255, 115, 20))
        }

        val segMap = mapOf(
            '0' to "abcdef", '1' to "bc", '2' to "abged", '3' to "abgcd", '4' to "fgbc",
            '5' to "afgcd", '6' to "afgecd", '7' to "abc", '8' to "abcdefg", '9' to "abcdfg"
        )

        var x = startX
        for (ch in text) {
            if (ch == ' ') {
                x += digitW * 0.55f + spacing
                continue
            }
            if (ch == '\'') {
                canvas.drawLine(x + digitW * 0.2f, topY, x + digitW * 0.12f, topY + digitH * 0.28f, paint)
                x += digitW * 0.36f + spacing
                continue
            }
            val segs = segMap[ch]
            if (segs != null) {
                val inset = digitW * 0.08f
                val l = x + inset
                val r = x + digitW - inset
                val t = topY + inset
                val m = topY + digitH * 0.5f
                val b = topY + digitH - inset
                val g = digitW * 0.09f
                if ('a' in segs) canvas.drawLine(l + g, t, r - g, t, paint)
                if ('b' in segs) canvas.drawLine(r, t + g, r, m - g, paint)
                if ('c' in segs) canvas.drawLine(r, m + g, r, b - g, paint)
                if ('d' in segs) canvas.drawLine(l + g, b, r - g, b, paint)
                if ('e' in segs) canvas.drawLine(l, m + g, l, b - g, paint)
                if ('f' in segs) canvas.drawLine(l, t + g, l, m - g, paint)
                if ('g' in segs) canvas.drawLine(l + g, m, r - g, m, paint)
            }
            x += digitW + spacing
        }
    }

    fun renderExifFrame(
        source: Bitmap,
        exif: PhotoExifSummary,
        style: PhotoFrameStyle,
        maxDimension: Int = 3840
    ): Bitmap {
        if (style == PhotoFrameStyle.NONE) return source

        val scale = min(1f, maxDimension.toFloat() / max(source.width, source.height).toFloat())
        val photoW = (source.width * scale).roundToInt().coerceAtLeast(1)
        val photoH = (source.height * scale).roundToInt().coerceAtLeast(1)
        val scaled = if (scale < 0.999f) Bitmap.createScaledBitmap(source, photoW, photoH, true) else source
        val shortSide = min(photoW, photoH).toFloat()

        if (style == PhotoFrameStyle.OVERLAY_STAMP) {
            val out = scaled.copy(Bitmap.Config.ARGB_8888, true)
            val canvas = Canvas(out)
            val marginX = max(20f, shortSide * 0.042f)
            val marginY = max(18f, shortSide * 0.036f)
            val titleSize = max(14f, shortSide * 0.026f)
            val subSize = max(11f, shortSide * 0.019f)

            val pTitle = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = titleSize
                typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
                color = Color.argb(245, 255, 255, 255)
                textAlign = Paint.Align.RIGHT
                setShadowLayer(max(4f, shortSide * 0.008f), 0f, 1.5f, Color.argb(165, 0, 0, 0))
            }
            val pSub = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = subSize
                typeface = Typeface.MONOSPACE
                color = Color.argb(215, 255, 255, 255)
                textAlign = Paint.Align.RIGHT
                setShadowLayer(max(4f, shortSide * 0.008f), 0f, 1.5f, Color.argb(165, 0, 0, 0))
            }
            val topText = "${exif.model}  |  ${exif.dateText}"
            val botText = if (exif.parameterLine.isEmpty()) exif.filmName else "${exif.parameterLine}  ·  ${exif.filmName}"
            canvas.drawText(botText, photoW - marginX, photoH - marginY, pSub)
            canvas.drawText(topText, photoW - marginX, photoH - marginY - subSize * 1.45f, pTitle)
            return out
        }

        val sidePad: Int
        val topPad: Int
        val bottomBand: Int
        val bgColor: Int
        val primaryColor: Int
        val secondaryColor: Int
        val dotColor: Int

        when (style) {
            PhotoFrameStyle.MINIMAL_WHITE -> {
                sidePad = (shortSide * 0.032f).roundToInt()
                topPad = sidePad
                bottomBand = (shortSide * 0.145f).roundToInt()
                bgColor = Color.rgb(253, 252, 250)
                primaryColor = Color.rgb(26, 26, 28)
                secondaryColor = Color.rgb(112, 112, 118)
                dotColor = Color.rgb(220, 44, 40)
            }
            PhotoFrameStyle.FILM_BLACK -> {
                sidePad = (shortSide * 0.036f).roundToInt()
                topPad = sidePad
                bottomBand = (shortSide * 0.15f).roundToInt()
                bgColor = Color.rgb(19, 18, 18)
                primaryColor = Color.rgb(245, 240, 230)
                secondaryColor = Color.rgb(225, 162, 78)
                dotColor = Color.rgb(244, 155, 56)
            }
            PhotoFrameStyle.POLAROID -> {
                sidePad = (shortSide * 0.056f).roundToInt()
                topPad = sidePad
                bottomBand = (shortSide * 0.22f).roundToInt()
                bgColor = Color.rgb(249, 246, 240)
                primaryColor = Color.rgb(36, 33, 30)
                secondaryColor = Color.rgb(116, 108, 98)
                dotColor = Color.rgb(242, 180, 50)
            }
            else -> return scaled
        }

        val canvasW = photoW + sidePad * 2
        val canvasH = photoH + topPad + bottomBand
        val out = Bitmap.createBitmap(canvasW, canvasH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(bgColor)
        canvas.drawBitmap(scaled, sidePad.toFloat(), topPad.toFloat(), Paint(Paint.FILTER_BITMAP_FLAG))

        if (style != PhotoFrameStyle.FILM_BLACK) {
            val borderPaint = Paint().apply {
                this.style = Paint.Style.STROKE
                strokeWidth = max(1f, shortSide * 0.0014f)
                color = Color.argb(18, 0, 0, 0)
            }
            canvas.drawRect(
                sidePad.toFloat(),
                topPad.toFloat(),
                (sidePad + photoW).toFloat(),
                (topPad + photoH).toFloat(),
                borderPaint
            )
        }

        val bandCenterY = topPad + photoH + bottomBand * 0.52f
        val titleSize = max(14f, shortSide * if (style == PhotoFrameStyle.POLAROID) 0.031f else 0.027f)
        val subSize = max(10f, shortSide * 0.019f)
        val paramSize = max(11f, shortSide * 0.022f)

        val pTitle = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = titleSize
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            color = primaryColor
        }
        val pSub = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = subSize
            typeface = Typeface.SANS_SERIF
            color = secondaryColor
        }
        val pParam = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = paramSize
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            color = primaryColor
            textAlign = Paint.Align.RIGHT
        }

        if (style == PhotoFrameStyle.POLAROID) {
            pTitle.textAlign = Paint.Align.CENTER
            pSub.textAlign = Paint.Align.CENTER
            val headline = "${exif.model}  ·  ${exif.filmName}"
            val detail = if (exif.parameterLine.isEmpty()) exif.dateText else "${exif.parameterLine}   |   ${exif.dateText}"
            canvas.drawText(headline, canvasW * 0.5f, bandCenterY - subSize * 0.35f, pTitle)
            canvas.drawText(detail, canvasW * 0.5f, bandCenterY + subSize * 1.25f, pSub)
        } else {
            val leftX = sidePad + shortSide * 0.008f
            val rightX = canvasW - sidePad - shortSide * 0.008f
            val dotR = max(4f, shortSide * 0.009f)

            // Signature red/amber Leica-style badge dot on left + Model name
            canvas.drawCircle(leftX + dotR, bandCenterY - subSize * 0.58f, dotR, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = dotColor })
            canvas.drawText(exif.model, leftX + dotR * 2.8f, bandCenterY - subSize * 0.25f, pTitle)
            canvas.drawText("${exif.filmName}  ·  ${exif.dateText}", leftX, bandCenterY + subSize * 1.15f, pSub)

            val params = exif.parameterLine.ifEmpty { "LEPAI CAMERA" }
            canvas.drawText(params, rightX, bandCenterY - subSize * 0.25f, pParam)
            val pDateRight = Paint(pSub).apply {
                typeface = Typeface.MONOSPACE
                textAlign = Paint.Align.RIGHT
            }
            canvas.drawText(exif.dateText, rightX, bandCenterY + subSize * 1.15f, pDateRight)

            val paramW = pParam.measureText(params)
            val sepX = rightX - paramW - shortSide * 0.022f
            if (sepX > leftX + shortSide * 0.38f) {
                val sepPaint = Paint().apply {
                    color = Color.argb(65, 128, 128, 128)
                    strokeWidth = max(1.5f, shortSide * 0.0018f)
                }
                canvas.drawLine(sepX, bandCenterY - bottomBand * 0.24f, sepX, bandCenterY + bottomBand * 0.24f, sepPaint)
            }
        }
        return out
    }

    fun renderCollage(
        photos: List<Bitmap>,
        layout: CollageLayout,
        palette: CollagePalette,
        headline: String,
        subtitle: String,
        includeDate: Boolean,
        width: Int = 1600
    ): Bitmap {
        val height = (width / layout.canvasAspect).roundToInt()
        val out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(palette.bgColor)

        val pad = width * 0.055f
        val gap = width * 0.022f
        val footerH = height * 0.16f
        val contentH = height - pad - footerH
        val contentW = width - pad * 2

        val slots = when (layout) {
            CollageLayout.POLAROID -> listOf(RectF(pad, pad, pad + contentW, pad + contentH))
            CollageLayout.DUO -> {
                val h = (contentH - gap) / 2f
                listOf(
                    RectF(pad, pad, pad + contentW, pad + h),
                    RectF(pad, pad + h + gap, pad + contentW, pad + contentH)
                )
            }
            CollageLayout.FILMSTRIP -> {
                val h = (contentH - gap * 2) / 3f
                (0..2).map { i -> RectF(pad, pad + i * (h + gap), pad + contentW, pad + i * (h + gap) + h) }
            }
            CollageLayout.GRID4 -> {
                val w = (contentW - gap) / 2f
                val h = (contentH - gap) / 2f
                listOf(
                    RectF(pad, pad, pad + w, pad + h),
                    RectF(pad + w + gap, pad, pad + contentW, pad + h),
                    RectF(pad, pad + h + gap, pad + w, pad + contentH),
                    RectF(pad + w + gap, pad + h + gap, pad + contentW, pad + contentH)
                )
            }
        }

        val imgPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        for ((idx, slot) in slots.withIndex()) {
            val bmp = photos.getOrNull(idx % max(1, photos.size)) ?: continue
            drawCenterCropped(canvas, bmp, slot, imgPaint)
        }

        val textY = height - footerH * 0.52f
        val pHead = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = width * 0.038f
            typeface = Typeface.create(Typeface.SERIF, Typeface.BOLD)
            color = palette.textColor
            textAlign = Paint.Align.CENTER
        }
        val pSub = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = width * 0.022f
            typeface = Typeface.SANS_SERIF
            color = palette.textColor
            alpha = 185
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(headline.ifBlank { "BEAUTIFUL MOMENTS" }, width * 0.5f, textY, pHead)
        val dateStr = if (includeDate) SimpleDateFormat("yyyy.MM.dd", Locale.US).format(Date()) else ""
        val subLine = listOf(subtitle, dateStr).filter { it.isNotBlank() }.joinToString("  ·  ")
        if (subLine.isNotBlank()) {
            canvas.drawText(subLine, width * 0.5f, textY + width * 0.036f, pSub)
        }
        return out
    }

    private fun drawCenterCropped(canvas: Canvas, bmp: Bitmap, dst: RectF, paint: Paint) {
        val srcAspect = bmp.width.toFloat() / max(1, bmp.height).toFloat()
        val dstAspect = dst.width() / max(1f, dst.height())
        val srcRect = if (srcAspect > dstAspect) {
            val w = (bmp.height * dstAspect).roundToInt()
            val x = (bmp.width - w) / 2
            Rect(x, 0, x + w, bmp.height)
        } else {
            val h = (bmp.width / dstAspect).roundToInt()
            val y = (bmp.height - h) / 2
            Rect(0, y, bmp.width, y + h)
        }
        canvas.drawBitmap(bmp, srcRect, dst, paint)
    }

    fun saveBitmapToGallery(
        context: Context,
        bitmap: Bitmap,
        prefix: String = "LePai",
        sourceExifBytes: ByteArray? = null,
        exifSummary: PhotoExifSummary? = null
    ): Uri? {
        val name = "${prefix}_${SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())}.jpg"
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/乐拍")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return null
        return runCatching {
            resolver.openOutputStream(uri)?.use { stream ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 95, stream)
            }
            // Write authentic Xiaomi 14 Ultra EXIF tags back to the saved JPEG
            runCatching {
                resolver.openFileDescriptor(uri, "rw")?.use { pfd ->
                    val dst = ExifInterface(pfd.fileDescriptor)
                    if (sourceExifBytes != null && sourceExifBytes.isNotEmpty()) {
                        val src = ExifInterface(ByteArrayInputStream(sourceExifBytes))
                        val tagsToCopy = listOf(
                            ExifInterface.TAG_DATETIME,
                            ExifInterface.TAG_DATETIME_ORIGINAL,
                            ExifInterface.TAG_DATETIME_DIGITIZED,
                            ExifInterface.TAG_EXPOSURE_TIME,
                            ExifInterface.TAG_F_NUMBER,
                            ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY,
                            ExifInterface.TAG_FOCAL_LENGTH,
                            ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM,
                            ExifInterface.TAG_WHITE_BALANCE,
                            ExifInterface.TAG_FLASH,
                            ExifInterface.TAG_EXPOSURE_BIAS_VALUE
                        )
                        for (tag in tagsToCopy) {
                            src.getAttribute(tag)?.let { dst.setAttribute(tag, it) }
                        }
                    }
                    val nowExif = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US).format(Date())
                    if (dst.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL).isNullOrBlank()) {
                        dst.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, nowExif)
                    }
                    dst.setAttribute(ExifInterface.TAG_MAKE, Build.MANUFACTURER ?: "Xiaomi")
                    dst.setAttribute(
                        ExifInterface.TAG_MODEL,
                        exifSummary?.model ?: studio.aceskills.qushi.camera.DeviceModelResolver.resolveMarketName()
                    )
                    dst.setAttribute(ExifInterface.TAG_SOFTWARE, "HappyCamera LePai 0.7.0")
                    dst.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
                    dst.saveAttributes()
                }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
            uri
        }.getOrElse {
            resolver.delete(uri, null, null)
            null
        }
    }

    fun writeCacheJpegForShare(context: Context, bitmap: Bitmap): File {
        val dir = File(context.cacheDir, "shared").apply { mkdirs() }
        val file = File(dir, "lepai_share_${System.currentTimeMillis()}.jpg")
        FileOutputStream(file).use { bitmap.compress(Bitmap.CompressFormat.JPEG, 94, it) }
        return file
    }

    fun toJpegBytes(bitmap: Bitmap, quality: Int = 94): ByteArray {
        val baos = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, quality, baos)
        return baos.toByteArray()
    }
}

enum class CollageLayout(val title: String, val canvasAspect: Float) {
    POLAROID("拍立得", 0.80f),
    DUO("双图杂志", 0.72f),
    FILMSTRIP("三联胶片", 0.56f),
    GRID4("四宫格", 0.75f)
}

enum class CollagePalette(val title: String, val bgColor: Int, val textColor: Int) {
    CREAM("奶油白", Color.rgb(249, 245, 236), Color.rgb(36, 33, 28)),
    FILM_BLACK("胶片黑", Color.rgb(24, 23, 22), Color.rgb(242, 237, 225)),
    KRAFT("复古纸", Color.rgb(231, 218, 197), Color.rgb(64, 48, 36)),
    MIST_BLUE("冷蓝调", Color.rgb(220, 229, 236), Color.rgb(36, 51, 66))
}
