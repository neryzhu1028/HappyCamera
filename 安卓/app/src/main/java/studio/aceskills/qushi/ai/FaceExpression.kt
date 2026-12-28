package studio.aceskills.qushi.ai

import com.google.mlkit.vision.face.Face

data class FaceExpressionState(
    val faceCount: Int,
    val allEyesOpen: Boolean,
    val smilingCount: Int,
    val averageSmileScore: Double
) {
    val hasClosedEye: Boolean get() = faceCount > 0 && !allEyesOpen
    val allSmiling: Boolean get() = faceCount > 0 && smilingCount == faceCount

    companion object {
        val EMPTY = FaceExpressionState(0, true, 0, 0.0)

        fun fromMlKitFaces(faces: List<Face>): FaceExpressionState {
            if (faces.isEmpty()) return EMPTY
            var allOpen = true
            var smiling = 0
            var totalSmile = 0.0
            for (face in faces) {
                val leftOpen = face.leftEyeOpenProbability
                val rightOpen = face.rightEyeOpenProbability
                val open = when {
                    leftOpen != null && rightOpen != null ->
                        maxOf(leftOpen, rightOpen) >= 0.35f && (leftOpen + rightOpen) * 0.5f >= 0.30f
                    leftOpen != null -> leftOpen >= 0.32f
                    rightOpen != null -> rightOpen >= 0.32f
                    else -> true
                }
                if (!open) allOpen = false
                val smileProb = (face.smilingProbability ?: 0f).toDouble()
                totalSmile += smileProb
                if (smileProb >= 0.62) smiling += 1
            }
            return FaceExpressionState(
                faceCount = faces.size,
                allEyesOpen = allOpen,
                smilingCount = smiling,
                averageSmileScore = totalSmile / faces.size
            )
        }
    }
}

class SmileShutterGate(private val requiredFrames: Int = 2) {
    private var consecutive = 0

    fun reset() {
        consecutive = 0
    }

    fun observe(state: FaceExpressionState): Boolean {
        if (state.faceCount <= 0 || !state.allEyesOpen || !state.allSmiling) {
            consecutive = 0
            return false
        }
        consecutive += 1
        if (consecutive >= requiredFrames) {
            consecutive = 0
            return true
        }
        return false
    }
}
