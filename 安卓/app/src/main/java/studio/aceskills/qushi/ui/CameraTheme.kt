package studio.aceskills.qushi.ui

import androidx.compose.ui.graphics.Color
import studio.aceskills.qushi.media.Film
import studio.aceskills.qushi.model.GuidanceLevel

data class CameraAppearance(val isRetroBody: Boolean) {
    val canvasBackground: Color
        get() = if (isRetroBody) Color(0xFF24211C) else Color(0xFFF7F4EC)

    val chromeBarBackground: Color
        get() = if (isRetroBody) Color(0xE6302D27) else Color(0xEBF9F6EE)

    val panelSurface: Color
        get() = if (isRetroBody) Color(0xFF403B34) else Color(0xFFECE6DB)

    val elevatedSurface: Color
        get() = if (isRetroBody) Color(0xFF524B44) else Color(0xFFFFFDF9)

    val primaryText: Color
        get() = if (isRetroBody) Color(0xFFF6F1E7) else Color(0xFF1E1B18)

    val secondaryText: Color
        get() = if (isRetroBody) Color(0xFFC2B9AC) else Color(0xFF70675B)

    val accent: Color
        get() = if (isRetroBody) Color(0xFFF39B38) else Color(0xFFF7B731)

    val accentText: Color
        get() = Color(0xFF1E1B18)

    val border: Color
        get() = if (isRetroBody) Color(0x3DD6CCBD) else Color(0x73C2B8A6)

    val shutterOuter: Color
        get() = if (isRetroBody) Color(0xFFEDE6D6) else Color(0xFF292521)

    val alignedGreen: Color get() = Color(0xFF34D399)
    val almostGold: Color get() = Color(0xFFFFD04C)
    val adjustingAmber: Color get() = Color(0xFFF9B238)

    fun outlineColor(level: GuidanceLevel, guidanceActive: Boolean): Color {
        if (!guidanceActive) {
            return if (isRetroBody) Color(0xFFFAE0AD) else Color(0xFFFAF5E6)
        }
        return when (level) {
            GuidanceLevel.ALIGNED -> alignedGreen
            GuidanceLevel.ALMOST -> almostGold
            GuidanceLevel.ADJUSTING -> adjustingAmber
            GuidanceLevel.IDLE, GuidanceLevel.SEARCHING -> Color(0xFFFCF7EB)
        }
    }

    companion object {
        fun forFilm(film: Film) = CameraAppearance(film.isRetroBody)
    }
}
