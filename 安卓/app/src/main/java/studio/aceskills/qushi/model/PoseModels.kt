package studio.aceskills.qushi.model

import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

@Serializable
data class PosePoint(val x: Double, val y: Double)

@Serializable
data class PoseSubjectBounds(
    val x: Double,
    val y: Double,
    val width: Double,
    val height: Double
)

@Serializable
data class PersonPose(val joints: Map<String, PosePoint> = emptyMap()) {
    val center: PosePoint?
        get() = joints["faceCenter"] ?: joints["root"] ?: joints["neck"]

    val boundsWidth: Double
        get() {
            if (joints.isEmpty()) return 0.0
            val xs = joints.values.map { it.x }
            return (xs.maxOrNull() ?: 0.0) - (xs.minOrNull() ?: 0.0)
        }

    val boundsHeight: Double
        get() {
            if (joints.isEmpty()) return 0.0
            val ys = joints.values.map { it.y }
            return (ys.maxOrNull() ?: 0.0) - (ys.minOrNull() ?: 0.0)
        }

    val matchingHeight: Double
        get() {
            val top = joints["faceTop"]
            val bottom = joints["faceBottom"]
            if (top != null && bottom != null) {
                return max(abs(bottom.y - top.y), 0.08)
            }
            return max(boundsHeight, 0.08)
        }

    fun mirrored(): PersonPose {
        val pairs = listOf("Shoulder", "Elbow", "Wrist", "Hip", "Knee", "Ankle", "Eye", "Ear", "Hand")
        val swaps = mutableMapOf<String, String>()
        for (p in pairs) {
            swaps["left$p"] = "right$p"
            swaps["right$p"] = "left$p"
        }
        swaps["faceLeft"] = "faceRight"
        swaps["faceRight"] = "faceLeft"
        return PersonPose(
            joints = joints.entries.associate { (k, v) ->
                (swaps[k] ?: k) to PosePoint(1.0 - v.x, v.y)
            }
        )
    }

    companion object {
        val connections = listOf(
            "nose" to "neck", "neck" to "leftShoulder", "neck" to "rightShoulder",
            "leftShoulder" to "leftElbow", "leftElbow" to "leftWrist",
            "rightShoulder" to "rightElbow", "rightElbow" to "rightWrist",
            "neck" to "root", "root" to "leftHip", "root" to "rightHip",
            "leftHip" to "leftKnee", "leftKnee" to "leftAnkle",
            "rightHip" to "rightKnee", "rightKnee" to "rightAnkle"
        )
    }
}

@Serializable
data class PoseTemplate(
    val id: String,
    val title: String,
    val category: String,
    val direction: String,
    val aspect: Double = 0.75,
    val people: List<PersonPose> = emptyList(),
    val image: String? = null,
    val mask: String? = null,
    val sample: Boolean? = null,
    val tags: List<String>? = null,
    val source: String? = null,
    val analysis: String? = null,
    val referenceOnly: Boolean? = null,
    val visiblePeople: Int? = null,
    val subjectBounds: PoseSubjectBounds? = null
) {
    val canGuide: Boolean
        get() = people.isNotEmpty() && referenceOnly != true

    val personCount: Int
        get() = visiblePeople ?: people.size

    val isRecordingReference: Boolean
        get() = source?.startsWith("用户提供录屏") == true

    val isFullBodyCandidate: Boolean
        get() {
            if (tags?.any { it.contains("全身") || it.contains("站姿") || it.contains("走路") } == true) {
                return true
            }
            return people.any { p ->
                (p.joints.containsKey("leftAnkle") || p.joints.containsKey("rightAnkle")) && p.boundsHeight >= 0.56
            }
        }

    fun matchesQuery(terms: List<String>): Boolean {
        if (terms.isEmpty()) return true
        val haystack = (listOf(title, category, direction) + (tags ?: emptyList())).joinToString(" ").lowercase()
        return terms.all { haystack.contains(it.lowercase()) }
    }
}

enum class PoseScene(val title: String) {
    ALL("全部"),
    FAVORITE("收藏"),
    PARK("公园自然"),
    STREET("街头街拍"),
    CAFE("咖啡探店"),
    HOME("室内居家"),
    BEACH("海边度假"),
    NIGHT("夜景氛围"),
    TRAVEL("旅行打卡"),
    SNOW("冰雪冬日"),
    CHINESE("中式国风"),
    SELFIE("自拍特写"),
    COUPLE("情侣约会"),
    GROUP("多人合照"),
    PET("萌宠萌拍"),
    CUSTOM("自选");

    fun matches(template: PoseTemplate, favorites: Set<String>): Boolean = when (this) {
        ALL -> true
        FAVORITE -> favorites.contains(template.id)
        CUSTOM -> template.category == "自选"
        else -> template.category == title
    }

    companion object {
        val aiScenes = listOf(
            PARK, STREET, CAFE, HOME, BEACH, NIGHT, TRAVEL,
            SNOW, CHINESE, SELFIE, COUPLE, GROUP, PET
        )

        val topRowOrder = listOf(ALL, FAVORITE, PARK, COUPLE, CAFE, STREET, BEACH, NIGHT)
        val bottomRowOrder = listOf(HOME, GROUP, TRAVEL, SELFIE, SNOW, CHINESE, PET, CUSTOM)
    }
}

enum class PhotoRatio(val label: String, val portraitRatio: Double?) {
    SCREEN("满屏", null),
    STANDARD("3:4", 0.75),
    SQUARE("1:1", 1.0),
    WIDE("9:16", 9.0 / 16.0);

    fun next(): PhotoRatio {
        val list = entries
        return list[(ordinal + 1) % list.size]
    }
}

enum class FramingGuide(val label: String) {
    OFF("关闭"),
    THIRDS("九宫格"),
    GOLDEN("黄金曲线")
}

enum class ShutterMode(val label: String) {
    PRECISION("精准"),
    RELAXED("宽松"),
    CANDID("抓拍")
}

data class PoseAdjustment(
    val scale: Double = 1.0,
    val offsetX: Double = 0.0,
    val offsetY: Double = 0.0
) {
    val isIdentity: Boolean
        get() = abs(scale - 1.0) < 0.005 && abs(offsetX) < 0.004 && abs(offsetY) < 0.004

    fun clamped(): PoseAdjustment = PoseAdjustment(
        scale = scale.coerceIn(0.6, 1.6),
        offsetX = offsetX.coerceIn(-0.35, 0.35),
        offsetY = offsetY.coerceIn(-0.35, 0.35)
    )

    fun apply(point: PosePoint): PosePoint {
        val c = clamped()
        return PosePoint(
            x = (point.x - 0.5) * c.scale + 0.5 + c.offsetX,
            y = (point.y - 0.5) * c.scale + 0.5 + c.offsetY
        )
    }

    companion object {
        val IDENTITY = PoseAdjustment()
    }
}

enum class GuidanceLevel { IDLE, SEARCHING, ADJUSTING, ALMOST, ALIGNED }

data class GuidanceState(
    val message: String = "",
    val level: GuidanceLevel = GuidanceLevel.IDLE,
    val score: Double = 0.0,
    val ready: Boolean = false
) {
    companion object {
        val IDLE = GuidanceState()
    }
}

object PoseMatcher {
    data class Result(val message: String, val ready: Boolean, val score: Double)

    fun evaluate(
        targets: List<PersonPose>,
        actual: List<PersonPose>,
        mode: ShutterMode
    ): Result {
        if (targets.isEmpty()) return Result("", false, 0.0)
        if (actual.isEmpty()) return Result("请让人物进入取景框", false, 0.0)

        // Greedy best-match pairing for 1..6 people
        val used = mutableSetOf<Int>()
        val scores = mutableListOf<Double>()
        var firstHint: String? = null

        for (target in targets) {
            val tCenter = target.center ?: continue
            var bestIdx = -1
            var bestDist = Double.MAX_VALUE
            for (i in actual.indices) {
                if (used.contains(i)) continue
                val aCenter = actual[i].center ?: continue
                val d = hypot(tCenter.x - aCenter.x, tCenter.y - aCenter.y)
                if (d < bestDist) {
                    bestDist = d
                    bestIdx = i
                }
            }
            if (bestIdx == -1) {
                scores.add(0.0)
                if (firstHint == null) firstHint = "还差 ${targets.size - actual.size} 人入镜"
                continue
            }
            used.add(bestIdx)
            val obs = actual[bestIdx]
            val aCenter = obs.center!!
            val dx = tCenter.x - aCenter.x
            val dy = tCenter.y - aCenter.y
            val scaleRatio = obs.matchingHeight / max(0.08, target.matchingHeight)

            // Directional hint priority: distance -> horizontal -> vertical -> limb match
            if (firstHint == null) {
                when {
                    scaleRatio < 0.78 -> firstHint = "走近一点"
                    scaleRatio > 1.28 -> firstHint = "后退一点"
                    dx < -0.09 -> firstHint = "人物往左一点"
                    dx > 0.09 -> firstHint = "人物往右一点"
                    dy < -0.09 -> firstHint = "镜头放低一点"
                    dy > 0.09 -> firstHint = "镜头抬高一点"
                }
            }

            val posScore = (1.0 - hypot(dx, dy) / 0.34).coerceIn(0.0, 1.0)
            val scaleScore = (1.0 - abs(1.0 - scaleRatio) / 0.45).coerceIn(0.0, 1.0)

            val common = target.joints.keys.filter { obs.joints.containsKey(it) }
            val limbScore = if (common.size >= 4) {
                val avgErr = common.sumOf { key ->
                    val tp = target.joints[key]!!
                    val ap = obs.joints[key]!!
                    hypot(tp.x - ap.x, tp.y - ap.y)
                } / common.size
                (1.0 - avgErr / 0.28).coerceIn(0.0, 1.0)
            } else {
                posScore * 0.85
            }

            val combined = posScore * 0.42 + scaleScore * 0.23 + limbScore * 0.35
            scores.add(combined)
        }

        if (scores.isEmpty()) return Result("请让人物进入取景框", false, 0.0)
        val mean = scores.average()
        val allPresent = actual.size >= targets.size && scores.all { it > 0.1 }
        val ready = when (mode) {
            ShutterMode.PRECISION -> allPresent && scores.all { it >= 0.78 }
            ShutterMode.RELAXED -> allPresent && mean >= 0.68
            ShutterMode.CANDID -> allPresent && mean >= 0.60
        }
        val msg = if (ready) "姿势已对齐" else (firstHint ?: "微调动作贴合轮廓")
        return Result(msg, ready, mean)
    }
}

class GuidanceStabilizer(private val holdSeconds: Double = 0.32) {
    private var committedMessage = ""
    private var pendingMessage: String? = null
    private var pendingSince: Double? = null
    private var smoothedScore = 0.0

    fun reset() {
        committedMessage = ""
        pendingMessage = null
        pendingSince = null
        smoothedScore = 0.0
    }

    fun observe(result: PoseMatcher.Result, timeSec: Double): GuidanceState {
        smoothedScore = if (smoothedScore == 0.0) result.score else smoothedScore * 0.65 + result.score * 0.35
        val incoming = result.message
        if (result.ready || committedMessage.isEmpty()) {
            committedMessage = incoming
            pendingMessage = null
            pendingSince = null
        } else if (incoming == committedMessage) {
            pendingMessage = null
            pendingSince = null
        } else if (pendingMessage == incoming) {
            val since = pendingSince
            if (since != null && timeSec - since >= holdSeconds) {
                committedMessage = incoming
                pendingMessage = null
                pendingSince = null
            }
        } else {
            pendingMessage = incoming
            pendingSince = timeSec
        }

        val level = when {
            result.ready -> GuidanceLevel.ALIGNED
            smoothedScore >= 0.68 -> GuidanceLevel.ALMOST
            smoothedScore >= 0.25 -> GuidanceLevel.ADJUSTING
            else -> GuidanceLevel.SEARCHING
        }

        return GuidanceState(
            message = committedMessage,
            level = level,
            score = smoothedScore.coerceIn(0.0, 1.0),
            ready = result.ready
        )
    }
}

class AutoShutterGate {
    private var consecutiveMatches = 0
    private var candidStart: Double? = null
    private var candidBest = 0.0

    fun reset() {
        consecutiveMatches = 0
        candidStart = null
        candidBest = 0.0
    }

    fun observe(result: PoseMatcher.Result, mode: ShutterMode, timeSec: Double): Boolean {
        if (!result.ready) {
            reset()
            return false
        }
        consecutiveMatches += 1
        return when (mode) {
            ShutterMode.PRECISION -> consecutiveMatches >= 4
            ShutterMode.RELAXED -> consecutiveMatches >= 3
            ShutterMode.CANDID -> {
                val prevBest = candidBest
                candidBest = max(candidBest, result.score)
                val started = candidStart
                if (started == null) {
                    candidStart = timeSec
                    return false
                }
                val elapsed = timeSec - started
                val steadyPeak = elapsed >= 0.12 && prevBest >= 0.77 &&
                    result.score >= prevBest - 0.035 && result.score <= prevBest + 0.015
                val goodEnough = elapsed >= 0.42 && result.score >= 0.67
                steadyPeak || goodEnough
            }
        }
    }
}
