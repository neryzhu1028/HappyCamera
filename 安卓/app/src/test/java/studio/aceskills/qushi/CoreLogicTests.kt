package studio.aceskills.qushi

import org.junit.Assert.*
import org.junit.Test
import studio.aceskills.qushi.ai.*
import studio.aceskills.qushi.media.*
import studio.aceskills.qushi.model.*
import studio.aceskills.qushi.sensor.*
import java.util.*

class CoreLogicTests {

    private fun samplePerson(
        cx: Double = 0.5,
        cy: Double = 0.5,
        height: Double = 0.5
    ): PersonPose {
        val topY = cy - height * 0.5
        val botY = cy + height * 0.5
        return PersonPose(
            joints = mapOf(
                "nose" to PosePoint(cx, topY),
                "neck" to PosePoint(cx, topY + height * 0.18),
                "leftShoulder" to PosePoint(cx - 0.08, topY + height * 0.22),
                "rightShoulder" to PosePoint(cx + 0.08, topY + height * 0.22),
                "root" to PosePoint(cx, cy),
                "leftHip" to PosePoint(cx - 0.06, cy + height * 0.06),
                "rightHip" to PosePoint(cx + 0.06, cy + height * 0.06),
                "leftAnkle" to PosePoint(cx - 0.06, botY),
                "rightAnkle" to PosePoint(cx + 0.06, botY)
            )
        )
    }

    @Test
    fun poseMatcherAlignedAndMissingPerson() {
        val target = samplePerson(0.5, 0.5, 0.55)
        val emptyRes = PoseMatcher.evaluate(listOf(target), emptyList(), ShutterMode.PRECISION)
        assertFalse(emptyRes.ready)
        assertEquals("请让人物进入取景框", emptyRes.message)

        val exactRes = PoseMatcher.evaluate(listOf(target), listOf(target), ShutterMode.PRECISION)
        assertTrue("Exact pose must be ready", exactRes.ready)
        assertTrue(exactRes.score >= 0.95)
        assertEquals("姿势已对齐", exactRes.message)

        val farRes = PoseMatcher.evaluate(listOf(target), listOf(samplePerson(0.5, 0.5, 0.30)), ShutterMode.PRECISION)
        assertFalse(farRes.ready)
        assertEquals("走近一点", farRes.message)
    }

    @Test
    fun poseMirrorAndAdjustmentRoundTrip() {
        val orig = samplePerson(0.35, 0.5, 0.5)
        val mirrored = orig.mirrored()
        assertEquals(0.65, mirrored.joints["nose"]!!.x, 1e-6)
        assertEquals(1.0 - orig.joints["leftShoulder"]!!.x, mirrored.joints["rightShoulder"]!!.x, 1e-6)

        val adj = PoseAdjustment(scale = 2.0, offsetX = 0.9, offsetY = -0.9).clamped()
        assertEquals(1.6, adj.scale, 1e-6)
        assertEquals(0.35, adj.offsetX, 1e-6)
        assertEquals(-0.35, adj.offsetY, 1e-6)
    }

    @Test
    fun guidanceStabilizerDebouncesMessages() {
        val stab = GuidanceStabilizer(holdSeconds = 0.30)
        val s1 = stab.observe(PoseMatcher.Result("走近一点", false, 0.4), 1.0)
        assertEquals("走近一点", s1.message)

        val s2 = stab.observe(PoseMatcher.Result("人物往左一点", false, 0.45), 1.1)
        assertEquals("Should debounce rapid switch", "走近一点", s2.message)

        val s3 = stab.observe(PoseMatcher.Result("人物往左一点", false, 0.48), 1.45)
        assertEquals("Should commit after holdSeconds", "人物往左一点", s3.message)

        val s4 = stab.observe(PoseMatcher.Result("姿势已对齐", true, 0.9), 1.5)
        assertEquals("Ready commits immediately", "姿势已对齐", s4.message)
        assertEquals(GuidanceLevel.ALIGNED, s4.level)
    }

    @Test
    fun autoShutterGateRequiresConsecutiveFrames() {
        val gate = AutoShutterGate()
        val ok = PoseMatcher.Result("姿势已对齐", true, 0.9)
        assertFalse(gate.observe(ok, ShutterMode.RELAXED, 0.1))
        assertFalse(gate.observe(ok, ShutterMode.RELAXED, 0.2))
        assertTrue(gate.observe(ok, ShutterMode.RELAXED, 0.3))
    }

    @Test
    fun aiSceneClassifierAndAll13RecipesValid() {
        val front = AISceneClassifier.classify(SceneSignal(emptyMap(), 0.5, frontFacing = true, detectedPeople = 1))
        assertEquals(PoseScene.SELFIE, front?.scene)

        val park = AISceneClassifier.classify(
            SceneSignal(mapOf("Park" to 0.85f, "Tree" to 0.8f, "Grass" to 0.7f), 0.6, false, 1)
        )
        assertEquals(PoseScene.PARK, park?.scene)

        val night = AISceneClassifier.classify(SceneSignal(mapOf("Neon" to 0.8f), 0.14, false, 1))
        assertEquals(PoseScene.NIGHT, night?.scene)

        val validFilms = Film.entries.map { it.title }.toSet()
        val validZooms = setOf("0.5", "1", "2", "3.2", "5", "10")
        for (scene in PoseScene.aiScenes) {
            val recipe = AISceneRecipe.forScene(scene)
            assertTrue("Unknown film ${recipe.filmName} for $scene", validFilms.contains(recipe.filmName))
            assertTrue("Unknown zoom ${recipe.preferredZoom} for $scene", validZooms.contains(recipe.preferredZoom))
        }
    }

    @Test
    fun aiSceneStabilizerDebounceAndManualCooldown() {
        val stab = AISceneStabilizer(requiredStreak = 2, manualCooldownSec = 12.0)
        val cafe = AISceneDetection(PoseScene.CAFE, 0.72, 1, "探店")
        val (d1, changed1) = stab.observe(cafe, 1.0)
        assertNull(d1)
        assertFalse(changed1)

        val (d2, changed2) = stab.observe(cafe, 2.0)
        assertEquals(PoseScene.CAFE, d2?.scene)
        assertTrue(changed2)

        stab.noteManualSelection(10.0)
        assertFalse(stab.canAutoApply(15.0))
        assertTrue(stab.canAutoApply(23.0))
    }

    @Test
    fun levelGeometryUprightTiltFlatAndLongLegs() {
        // Upright portrait: gravity ~ (0, +9.81, 0)
        val upright = LevelGeometry.evaluate(0.0, 9.81, 0.0, wasLevel = false, fullBodyPoseActive = false)
        assertTrue(upright.isActive)
        assertTrue(upright.isLevel)
        assertEquals(0.0, upright.rollDegrees, 0.1)

        // Tilted 15 deg
        val tilted = LevelGeometry.evaluate(2.5, 9.48, 0.0, wasLevel = false, fullBodyPoseActive = false)
        assertTrue(tilted.isActive)
        assertFalse(tilted.isLevel)

        // Held flat (overhead food shot): |nz| >= 0.82
        val flat = LevelGeometry.evaluate(0.0, 1.0, 9.7, wasLevel = true, fullBodyPoseActive = true)
        assertFalse(flat.isActive)

        // Full-body downward tilt (gz > 0 -> negative pitch -> prompt tilt up for long legs)
        val downward = LevelGeometry.evaluate(0.0, 9.5, 2.2, wasLevel = true, fullBodyPoseActive = true)
        assertEquals(PitchHint.TILT_UP_FOR_LONG_LEGS, downward.pitchHint)

        // Full-body slight low-angle upward tilt (gz < 0 -> +10 deg pitch -> ideal long legs)
        val lowAngle = LevelGeometry.evaluate(0.0, 9.65, -1.7, wasLevel = true, fullBodyPoseActive = true)
        assertEquals(PitchHint.IDEAL_LOW_ANGLE, lowAngle.pitchHint)
    }

    @Test
    fun smileShutterGateBlocksClosedEyes() {
        val gate = SmileShutterGate(requiredFrames = 2)
        val closedEyeSmile = FaceExpressionState(faceCount = 1, allEyesOpen = false, smilingCount = 1, averageSmileScore = 0.85)
        val openEyeSmile = FaceExpressionState(faceCount = 1, allEyesOpen = true, smilingCount = 1, averageSmileScore = 0.85)

        assertFalse(gate.observe(openEyeSmile))
        assertFalse("Closed eye must reset streak", gate.observe(closedEyeSmile))
        assertFalse(gate.observe(openEyeSmile))
        assertTrue("2 consecutive open-eye smiles trigger shutter", gate.observe(openEyeSmile))
    }

    @Test
    fun filmAndDateStampFormatting() {
        assertEquals(14, Film.entries.size)
        assertFalse(Film.ORIGINAL.isRetroBody)
        assertFalse(Film.NIGHT.isRetroBody)
        assertTrue(Film.LEICA_AUTH.isRetroBody)
        assertTrue(Film.LEICA_VIVID.isRetroBody)
        assertTrue(Film.FUJI_NEG.isRetroBody)
        assertEquals(Film.CINEMA, Film.fromTitle("电影胶片"))
        assertEquals(Film.LEICA_AUTH, Film.fromTitle("徕卡经典"))

        val cal = Calendar.getInstance().apply { set(2026, Calendar.DECEMBER, 21, 12, 0, 0) }
        assertEquals("2026.12.21", PhotoProcessor.dateStampLabel(cal.time, DateStampStyle.MINIMAL_BADGE))
        assertEquals("2026 · 12 · 21", PhotoProcessor.dateStampLabel(cal.time, DateStampStyle.WARM_FILM))
        assertEquals("'26 12 21", PhotoProcessor.dateStampLabel(cal.time, DateStampStyle.RETRO_LED))
    }

    @Test
    fun xiaomi14UltraHardwareModelFocalAndEvMapping() {
        assertEquals("Xiaomi 14 Ultra", studio.aceskills.qushi.camera.DeviceModelResolver.mapModelName("24031PN0DC"))
        assertEquals("Xiaomi 14 Ultra", studio.aceskills.qushi.camera.DeviceModelResolver.mapModelName("24030PN60G"))
        assertEquals("Xiaomi 14 Ultra", studio.aceskills.qushi.camera.DeviceModelResolver.mapModelName("unknown", "Xiaomi 14 Ultra"))

        // 1-inch LYT-900: 8.72mm on 13.107 x 9.830 mm sensor -> ~23mm 35mm eq
        val eqMain = studio.aceskills.qushi.camera.XiaomiHardwareProbe.compute35mmEquivalent(8.72f, 13.1072f, 9.8304f)
        assertEquals(23.0, eqMain, 0.8)

        // 75mm floating tele: 12.28mm on 5.734 x 4.301 mm sensor -> ~74mm 35mm eq
        val eqTele = studio.aceskills.qushi.camera.XiaomiHardwareProbe.compute35mmEquivalent(12.28f, 5.7344f, 4.3008f)
        assertEquals(74.0, eqTele, 1.5)

        // 1/6 EV step display
        assertEquals("0.0 EV", studio.aceskills.qushi.camera.DeviceModelResolver.formatEvValue(0, 1f / 6f))
        assertEquals("+1.0 EV", studio.aceskills.qushi.camera.DeviceModelResolver.formatEvValue(6, 1f / 6f))
        assertEquals("-0.5 EV", studio.aceskills.qushi.camera.DeviceModelResolver.formatEvValue(-3, 1f / 6f))
        assertEquals("+4.0 EV", studio.aceskills.qushi.camera.DeviceModelResolver.formatEvValue(24, 1f / 6f))

        // Default fallback stops match Xiaomi 14 Ultra 4 golden focal stops
        val stops = studio.aceskills.qushi.camera.XiaomiHardwareProfile.defaultXiaomi14UltraFallbackStops()
        assertEquals(listOf("0.5", "1", "2", "3.2"), stops.map { it.label })
        assertEquals(12, stops.first().focalMm)
        assertEquals("5cm 微距", stops.first().macroHint)
    }
}
