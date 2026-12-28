package studio.aceskills.qushi.ai

import studio.aceskills.qushi.model.PoseScene
import studio.aceskills.qushi.model.PoseTemplate
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

data class SceneSignal(
    val labels: Map<String, Float>,
    val meanLuma: Double,
    val frontFacing: Boolean,
    val detectedPeople: Int
)

data class AISceneDetection(
    val scene: PoseScene,
    val confidence: Double,
    val detectedPeople: Int,
    val subtitle: String
) {
    val badgeText: String
        get() = when {
            detectedPeople >= 3 -> "${scene.title} · 多人"
            detectedPeople == 2 -> "${scene.title} · 双人"
            detectedPeople == 1 -> "${scene.title} · 单人"
            else -> scene.title
        }
}

data class AISceneRecipe(
    val filmName: String,
    val preferredZoom: String,
    val reason: String
) {
    val summaryBadge: String
        get() = "$filmName · ${preferredZoom}×"

    companion object {
        // Tuned specifically for Xiaomi 14 Ultra focal lengths (0.5x / 1x / 2x / 3.2x / 5x)
        fun forScene(scene: PoseScene): AISceneRecipe = when (scene) {
            PoseScene.PARK -> AISceneRecipe("富士负片", "2", "压缩花木背景")
            PoseScene.CAFE -> AISceneRecipe("复古暖咖", "2", "46mm 探店焦段")
            PoseScene.BEACH -> AISceneRecipe("富士冷蓝", "1", "清透海天色调")
            PoseScene.NIGHT -> AISceneRecipe("夜拍", "1", "一英寸主摄暗光提亮")
            PoseScene.STREET -> AISceneRecipe("徕卡经典", "3.2", "75mm 徕卡经典人文")
            PoseScene.HOME -> AISceneRecipe("柔光胶片", "1", "温柔室内光影")
            PoseScene.TRAVEL -> AISceneRecipe("徕卡生动", "1", "一英寸 23mm 生动风光")
            PoseScene.SNOW -> AISceneRecipe("冷调 CCD", "1", "通透冷白雪感")
            PoseScene.CHINESE -> AISceneRecipe("富士负片", "3.2", "75mm 古建质感")
            PoseScene.SELFIE -> AISceneRecipe("柔光胶片", "1", "柔光清透气色")
            PoseScene.COUPLE -> AISceneRecipe("暖调 CCD", "2", "甜蜜双人氛围")
            PoseScene.GROUP -> AISceneRecipe("原图", "1", "自然还原防畸变")
            PoseScene.PET -> AISceneRecipe("明艳 CCD", "2", "抓拍灵动萌宠")
            else -> AISceneRecipe("原图", "1", "自然平衡直出")
        }
    }
}

data class AISceneRecommendation(
    val detection: AISceneDetection,
    val pool: List<PoseTemplate>,
    val recipe: AISceneRecipe = AISceneRecipe.forScene(detection.scene),
    val pageIndex: Int = 0
) {
    val visibleCards: List<PoseTemplate>
        get() {
            if (pool.isEmpty()) return emptyList()
            val pageSize = 3
            val count = min(pageSize, pool.size)
            val start = (pageIndex * pageSize) % pool.size
            return (0 until count).map { offset -> pool[(start + offset) % pool.size] }
        }
}

object AISceneClassifier {
    fun classify(signal: SceneSignal): AISceneDetection? {
        if (signal.frontFacing) {
            val people = max(1, signal.detectedPeople)
            return AISceneDetection(
                scene = PoseScene.SELFIE,
                confidence = 0.92,
                detectedPeople = people,
                subtitle = if (people >= 2) "前置双人自拍" else "前置人像自拍"
            )
        }

        val normalized = signal.labels.entries.associate { (k, v) -> k.lowercase() to v }
        fun sum(vararg weights: Pair<String, Double>): Double {
            var total = 0.0
            for ((key, weight) in weights) {
                for ((label, conf) in normalized) {
                    if (label == key || label.contains(key)) {
                        total += conf.toDouble() * weight
                        break
                    }
                }
            }
            return total
        }

        val scores = mutableMapOf<PoseScene, Double>()

        scores[PoseScene.SNOW] = sum(
            "snow" to 1.6, "ice" to 1.0, "winter" to 1.3, "frost" to 1.1, "ski" to 1.0
        )
        scores[PoseScene.BEACH] = sum(
            "ocean" to 1.5, "sea" to 1.5, "beach" to 1.6, "sand" to 1.1,
            "coast" to 1.3, "shore" to 1.3, "wave" to 1.0, "water" to 0.7, "sky" to 0.3
        )
        scores[PoseScene.PARK] = sum(
            "grass" to 1.2, "lawn" to 1.3, "park" to 1.5, "garden" to 1.3,
            "tree" to 1.0, "plant" to 0.8, "flower" to 1.2, "forest" to 1.2,
            "leaf" to 0.9, "bench" to 0.8, "nature" to 0.9
        )
        scores[PoseScene.CAFE] = sum(
            "coffee" to 1.6, "cup" to 1.2, "mug" to 1.2, "cafe" to 1.6, "restaurant" to 1.5,
            "table" to 0.95, "food" to 1.0, "dessert" to 1.3, "cake" to 1.3,
            "drink" to 1.1, "beverage" to 1.1, "plate" to 0.9, "tableware" to 1.1
        )
        scores[PoseScene.HOME] = sum(
            "curtain" to 1.3, "sofa" to 1.5, "couch" to 1.5, "bed" to 1.4, "room" to 1.0,
            "furniture" to 0.85, "pillow" to 1.1, "cushion" to 1.1, "lamp" to 0.8,
            "indoor" to 0.7, "house" to 0.9, "home" to 1.1, "living" to 1.3
        )
        scores[PoseScene.CHINESE] = sum(
            "temple" to 1.5, "pagoda" to 1.6, "pavilion" to 1.5, "palace" to 1.3,
            "bamboo" to 1.4, "arch" to 1.1, "lantern" to 0.9
        )
        scores[PoseScene.TRAVEL] = sum(
            "mountain" to 1.5, "hill" to 1.1, "bridge" to 1.3, "landmark" to 1.5,
            "tower" to 1.2, "castle" to 1.3, "valley" to 1.2, "luggage" to 1.2, "train" to 1.0
        )
        scores[PoseScene.STREET] = sum(
            "street" to 1.4, "sidewalk" to 1.3, "road" to 1.0, "building" to 0.85,
            "city" to 1.1, "urban" to 1.1, "architecture" to 0.9, "shop" to 1.2,
            "store" to 1.2, "crosswalk" to 1.4, "brick" to 0.9
        )
        scores[PoseScene.PET] = sum(
            "cat" to 1.6, "dog" to 1.6, "pet" to 1.6, "kitten" to 1.5,
            "puppy" to 1.5, "animal" to 1.2, "feline" to 1.3, "canine" to 1.3
        )

        var nightScore = sum(
            "night" to 1.6, "neon" to 1.6, "fireworks" to 1.5, "darkness" to 1.2,
            "christmas" to 1.1, "candle" to 1.0
        )
        if (signal.meanLuma < 0.21) {
            nightScore += 1.35
        } else if (signal.meanLuma < 0.27) {
            nightScore += 0.85
        }
        scores[PoseScene.NIGHT] = nightScore

        // Mutual disambiguation
        if ((scores[PoseScene.SNOW] ?: 0.0) >= 1.1) scores[PoseScene.PARK] = (scores[PoseScene.PARK] ?: 0.0) * 0.4
        if ((scores[PoseScene.BEACH] ?: 0.0) >= 1.2) scores[PoseScene.PARK] = (scores[PoseScene.PARK] ?: 0.0) * 0.45
        if ((scores[PoseScene.PET] ?: 0.0) >= 1.2) {
            scores[PoseScene.PARK] = (scores[PoseScene.PARK] ?: 0.0) * 0.5
            scores[PoseScene.HOME] = (scores[PoseScene.HOME] ?: 0.0) * 0.5
        }
        if (nightScore >= 1.2) {
            scores[PoseScene.STREET] = (scores[PoseScene.STREET] ?: 0.0) * 0.65
            scores[PoseScene.PARK] = (scores[PoseScene.PARK] ?: 0.0) * 0.65
        }

        val best = scores.entries.maxByOrNull { it.value } ?: return null
        if (best.value < 0.55) {
            return when {
                signal.detectedPeople >= 3 -> AISceneDetection(PoseScene.GROUP, 0.72, signal.detectedPeople, "多人合影场景")
                signal.detectedPeople == 2 -> AISceneDetection(PoseScene.COUPLE, 0.72, 2, "双人互动场景")
                else -> null
            }
        }

        val conf = min(0.99, max(0.55, best.value / 2.0))
        if (signal.detectedPeople == 2 && best.key == PoseScene.STREET && best.value < 1.35) {
            return AISceneDetection(PoseScene.COUPLE, conf, 2, "街头双人约会")
        }

        return AISceneDetection(best.key, conf, signal.detectedPeople, subtitleFor(best.key))
    }

    private fun subtitleFor(scene: PoseScene): String = when (scene) {
        PoseScene.PARK -> "草坪花木自然光"
        PoseScene.BEACH -> "海风海岸线构图"
        PoseScene.CAFE -> "探店桌景氛围感"
        PoseScene.STREET -> "街头松弛抓拍"
        PoseScene.NIGHT -> "暗光夜景氛围"
        PoseScene.HOME -> "室内柔和居家光"
        PoseScene.SNOW -> "冬日雪景构图"
        PoseScene.CHINESE -> "古典园林国风"
        PoseScene.TRAVEL -> "风景旅拍打卡"
        PoseScene.COUPLE -> "双人甜蜜互动"
        PoseScene.GROUP -> "好友多人同框"
        PoseScene.SELFIE -> "前置清透自拍"
        PoseScene.PET -> "萌宠趣味互动"
        else -> "智能推荐场景"
    }
}

class AISceneStabilizer(
    private val requiredStreak: Int = 2,
    private val manualCooldownSec: Double = 12.0
) {
    private var committed: AISceneDetection? = null
    private var candidateScene: PoseScene? = null
    private var candidateCount = 0
    private var lastManualOverrideTime = Double.NEGATIVE_INFINITY

    fun reset() {
        committed = null
        candidateScene = null
        candidateCount = 0
    }

    fun noteManualSelection(timeSec: Double) {
        lastManualOverrideTime = timeSec
    }

    fun canAutoApply(timeSec: Double): Boolean = (timeSec - lastManualOverrideTime) >= manualCooldownSec

    fun observe(detection: AISceneDetection?, timeSec: Double): Pair<AISceneDetection?, Boolean> {
        if (detection == null) return committed to false
        val current = committed
        if (current != null && current.scene == detection.scene) {
            candidateScene = null
            candidateCount = 0
            val peopleChanged = current.detectedPeople != detection.detectedPeople
            committed = detection
            return detection to peopleChanged
        }
        if (candidateScene == detection.scene) {
            candidateCount += 1
        } else {
            candidateScene = detection.scene
            candidateCount = 1
        }
        if (candidateCount >= requiredStreak || (committed == null && detection.confidence >= 0.82)) {
            committed = detection
            candidateScene = null
            candidateCount = 0
            return detection to true
        }
        return committed to false
    }
}

object PoseRecommender {
    fun recommend(
        detection: AISceneDetection,
        templates: List<PoseTemplate>,
        favorites: Set<String>,
        limit: Int = 12
    ): List<PoseTemplate> {
        val candidates = templates.filter { detection.scene.matches(it, favorites) }.toMutableList()
        if (detection.detectedPeople == 2 && candidates.count { it.personCount == 2 } < 3) {
            val existing = candidates.map { it.id }.toSet()
            candidates += templates.filter {
                (it.category == PoseScene.COUPLE.title || it.category == PoseScene.GROUP.title) &&
                    it.personCount == 2 && it.id !in existing
            }
        } else if (detection.detectedPeople >= 3 && candidates.count { it.personCount >= 3 } < 3) {
            val existing = candidates.map { it.id }.toSet()
            candidates += templates.filter { it.personCount >= 3 && it.id !in existing }
        }
        val pool = if (candidates.isEmpty()) templates else candidates
        val targetPeople = if (detection.detectedPeople > 0) detection.detectedPeople else 1

        return pool.map { t ->
            var score = 0.0
            if (detection.scene.matches(t, favorites)) score += 4.0
            if (!t.isRecordingReference) score += 3.0
            if (t.canGuide) score += 2.0
            when {
                t.personCount == targetPeople -> score += 4.5
                targetPeople >= 3 && t.personCount >= 3 -> score += 3.5
                abs(t.personCount - targetPeople) == 1 -> score += 0.8
            }
            if (favorites.contains(t.id)) score += 0.6
            t to score
        }.sortedWith(compareByDescending<Pair<PoseTemplate, Double>> { it.second }.thenBy { it.first.id })
            .take(limit)
            .map { it.first }
    }
}
