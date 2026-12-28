import CoreImage
import Foundation
import Vision

@main
struct ReclassifyPosesByAIScene {
    static func main() throws {
        let jsonURL = URL(fileURLWithPath: "Qushi/Resources/Poses.json")
        let templates = try JSONDecoder().decode([PoseTemplate].self, from: Data(contentsOf: jsonURL))
        let context = CIContext()

        // Direct 1-to-1 mappings for categories that already denote an exact AI-recognizable scene
        let directMap: [String: PoseScene] = [
            "公园自然": .park,
            "银杏": .park,
            "海边度假": .beach,
            "海边": .beach,
            "街头街拍": .street,
            "日常人像": .street,
            "超市": .street,
            "咖啡探店": .cafe,
            "餐厅": .cafe,
            "氛围写真": .cafe,
            "室内居家": .home,
            "夜景氛围": .night,
            "旅行打卡": .travel,
            "旅游": .travel,
            "新疆": .travel,
            "雪地": .snow,
            "冰雪冬日": .snow,
            "中式国风": .chinese,
            "中式": .chinese,
            "中式美学": .chinese,
            "自拍特写": .selfie,
            "自拍": .selfie,
            "情侣约会": .couple,
            "情侣互动": .couple,
            "闺蜜合照": .group,
            "好友合照": .group,
            "合照": .group,
            "多人合照": .group,
            "动物拼图": .pet,
            "萌宠萌拍": .pet
        ]

        var mapping: [String: String] = [:]
        var dist: [String: Int] = [:]

        for template in templates {
            let assigned: PoseScene
            if let direct = directMap[template.category] {
                assigned = direct
            } else {
                // Use Vision AI + luminance + person count for style/holiday/specialty categories
                // (甜妹, 御姐, 小韩, 圣诞, 万圣节, 孕妇照, 亲子, 家庭亲子)
                var visionScene: PoseScene?
                var luma = 0.5
                if let imgName = template.image {
                    let imgURL = URL(fileURLWithPath: "Qushi/Resources").appendingPathComponent(imgName)
                    if let ci = CIImage(contentsOf: imgURL) {
                        let scale = min(1, 240 / max(ci.extent.width, ci.extent.height))
                        let small = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                        luma = AISceneClassifier.meanLuminance(of: small, context: context)
                        let handler = VNImageRequestHandler(url: imgURL, orientation: .up)
                        let labels = AISceneClassifier.extractLabels(from: handler)
                        let sig = SceneSignal(
                            labels: labels,
                            borderLuma: luma,
                            iso: luma < 0.24 ? 800 : 100,
                            frontFacing: false,
                            detectedPeople: template.personCount
                        )
                        visionScene = AISceneClassifier.classify(sig)?.scene
                    }
                }

                switch template.category {
                case "亲子", "家庭亲子":
                    if template.personCount >= 3 {
                        assigned = .group
                    } else if let s = visionScene, s == .park || s == .beach || s == .home || s == .travel {
                        assigned = s
                    } else {
                        assigned = .group
                    }
                case "圣诞":
                    if template.personCount >= 3 {
                        assigned = .group
                    } else if luma < 0.36 || visionScene == .night {
                        assigned = .night
                    } else if template.personCount == 2 || (template.tags ?? []).contains("情侣互动") {
                        assigned = .couple
                    } else {
                        assigned = visionScene ?? .night
                    }
                case "万圣节":
                    if luma < 0.36 || visionScene == .night {
                        assigned = .night
                    } else if let s = visionScene, s != .couple && s != .group {
                        assigned = s
                    } else {
                        assigned = .night
                    }
                case "御姐":
                    if luma < 0.36 || visionScene == .night {
                        assigned = .night
                    } else if let s = visionScene {
                        assigned = s
                    } else {
                        assigned = .home
                    }
                case "小韩":
                    if let s = visionScene {
                        assigned = s
                    } else {
                        assigned = .cafe
                    }
                case "甜妹":
                    if let s = visionScene {
                        assigned = s
                    } else {
                        assigned = .street
                    }
                case "孕妇照":
                    if let s = visionScene, s == .park || s == .home || s == .couple || s == .group {
                        assigned = s
                    } else if template.personCount >= 3 {
                        assigned = .group
                    } else {
                        assigned = .home
                    }
                default:
                    assigned = visionScene ?? (template.personCount >= 3 ? .group : template.personCount == 2 ? .couple : .street)
                }
            }

            mapping[template.id] = assigned.rawValue
            dist[assigned.rawValue, default: 0] += 1
        }

        let outURL = URL(fileURLWithPath: "/tmp/ai_scene_mapping.json")
        let encoded = try JSONEncoder().encode(mapping)
        try encoded.write(to: outURL, options: .atomic)

        print("Reclassified \(templates.count) poses into \(dist.count) AI scenes:")
        for scene in PoseScene.aiScenes {
            print("  \(scene.rawValue): \(dist[scene.rawValue, default: 0])")
        }
        let sum = dist.values.reduce(0, +)
        print("Sum check: \(sum) / \(templates.count)")
    }
}
