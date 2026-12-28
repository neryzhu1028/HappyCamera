import CoreImage
import Foundation
import Vision

@main struct SceneChecks {
    static func main() throws {
        let context = CIContext()
        let catalogURL = URL(fileURLWithPath: "Qushi/Resources/Poses.json")
        let templates = try JSONDecoder().decode([PoseTemplate].self, from: Data(contentsOf: catalogURL))
        precondition(templates.count == 1000, "Expected 1000 templates, got \(templates.count)")

        // 0. Strict 1-to-1 AI-scene partition check across all 1,000 poses
        let expectedScenes = Set(PoseScene.aiScenes.map(\.rawValue))
        let actualCategories = Set(templates.map(\.category))
        precondition(actualCategories == expectedScenes,
                     "Poses.json categories must match the 13 AI scenes exactly. Diff: \(actualCategories.symmetricDifference(expectedScenes))")
        let partitionedTotal = PoseScene.aiScenes.reduce(0) { sum, scene in
            let count = templates.filter { scene.matches($0, favorites: []) }.count
            precondition(count >= 20, "AI scene \(scene.rawValue) has too few poses: \(count)")
            return sum + count
        }
        precondition(partitionedTotal == 1000, "Partition sum must equal 1000, got \(partitionedTotal)")

        // 1. Real Vision classification checks on representative photography assets
        let photoCases: [(String, String, Int, Set<PoseScene>)] = [
            ("公园野餐", "Qushi/Resources/park-hd-001.jpg", 1, [.park]),
            ("公园林荫", "Qushi/Resources/scene-park-03.jpg", 1, [.park]),
            ("海边度假", "Qushi/Resources/scene-beach-01.jpg", 1, [.beach]),
            ("咖啡探店", "Qushi/Resources/scene-cafe-01.jpg", 1, [.cafe]),
            ("街头街拍", "Qushi/Resources/scene-street-01.jpg", 1, [.street]),
            ("室内居家", "Qushi/Resources/scene-home-01.jpg", 1, [.home]),
            ("冰雪冬日", "Qushi/Resources/sample-05.jpg", 1, [.snow]),
            ("中式国风", "Qushi/Resources/pose-018.jpg", 1, [.chinese, .park]),
            ("情侣双人", "Qushi/Resources/scene-couple-01.jpg", 2, [.couple, .street]),
        ]

        for (label, path, people, allowed) in photoCases {
            let url = URL(fileURLWithPath: path)
            guard let ci = CIImage(contentsOf: url) else {
                fatalError("Missing test image: \(path)")
            }
            let handler = VNImageRequestHandler(url: url, options: [:])
            let labels = AISceneClassifier.extractLabels(from: handler)
            let luma = AISceneClassifier.meanLuminance(of: ci, context: context)
            let signal = SceneSignal(labels: labels, borderLuma: luma, iso: 100, frontFacing: false, detectedPeople: people)
            guard let detected = AISceneClassifier.classify(signal) else {
                fatalError("Failed to classify \(label)")
            }
            precondition(allowed.contains(detected.scene),
                         "Scene mismatch for \(label): got \(detected.scene.rawValue), expected one of \(allowed.map(\.rawValue))")
            let recs = PoseRecommender.recommend(for: detected, from: templates, favorites: [], aspect: 0.75, guide: .thirds)
            precondition(recs.count >= 3 && recs.first?.isRecordingReference == false,
                         "Expected HD recommendations for \(label)")
        }

        // 2. Dark ambient + high ISO must classify as Night Portrait
        let nightSignal = SceneSignal(labels: ["outdoor": 0.75, "sidewalk": 0.65], borderLuma: 0.14, iso: 800, frontFacing: false, detectedPeople: 1)
        let nightDetected = AISceneClassifier.classify(nightSignal)
        precondition(nightDetected?.scene == .night, "Dark high-ISO scene should resolve to 夜景氛围")

        // 3. Front-facing camera, pet recognition, and group detection
        let selfieSignal = SceneSignal(labels: [:], borderLuma: 0.5, iso: 100, frontFacing: true, detectedPeople: 1)
        let selfieDetected = AISceneClassifier.classify(selfieSignal)
        precondition(selfieDetected?.scene == .selfie, "Front camera should resolve to 自拍特写")

        let petSignal = SceneSignal(labels: ["cat": 0.85, "animal": 0.80], borderLuma: 0.45, iso: 100, frontFacing: false, detectedPeople: 0)
        precondition(AISceneClassifier.classify(petSignal)?.scene == .pet, "Pet signal should resolve to 萌宠萌拍")

        let groupSignal = SceneSignal(labels: ["people": 0.90], borderLuma: 0.5, iso: 100, frontFacing: false, detectedPeople: 3)
        precondition(AISceneClassifier.classify(groupSignal)?.scene == .group, "3+ people neutral scene should resolve to 多人合照")

        // 4. Stabilizer debounce & manual cooldown verification
        var stabilizer = AISceneStabilizer(requiredStreak: 2, manualCooldown: 12.0)
        let parkDet = AISceneDetection(scene: .park, confidence: 0.75, detectedPeople: 1, subtitle: "草坪")
        let beachDet = AISceneDetection(scene: .beach, confidence: 0.76, detectedPeople: 1, subtitle: "海边")
        let r1 = stabilizer.observe(parkDet, at: 1.0)
        precondition(r1.state == nil, "Low-confidence first frame should wait for streak confirmation")
        let r2 = stabilizer.observe(parkDet, at: 2.0)
        precondition(r2.state?.scene == .park && r2.sceneChanged, "Second consecutive frame should commit park")
        let r3 = stabilizer.observe(beachDet, at: 3.0)
        precondition(r3.state?.scene == .park && !r3.sceneChanged, "Single transient frame should not flip scene")
        let r4 = stabilizer.observe(beachDet, at: 4.0)
        precondition(r4.state?.scene == .beach && r4.sceneChanged, "Two consecutive frames should switch to beach")

        stabilizer.noteManualSelection(at: 10.0)
        precondition(!stabilizer.canAutoApply(at: 15.0), "Auto-apply should respect 12s manual cooldown")
        precondition(stabilizer.canAutoApply(at: 23.0), "Auto-apply should resume after cooldown")

        print("AI 识景检查通过。13 类 AI 场景全量 1000 组严密分区、真实场景、暗光夜景、前摄自拍、萌宠、多人、防抖冷静期及推荐排序均验证通过。")
    }
}
