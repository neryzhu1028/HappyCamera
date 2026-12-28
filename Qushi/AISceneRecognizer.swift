import CoreImage
import Foundation
import Vision

struct SceneSignal: Sendable {
    let labels: [String: Float]
    let borderLuma: Double
    let iso: Float
    let frontFacing: Bool
    let detectedPeople: Int
}

struct AISceneDetection: Equatable {
    let scene: PoseScene
    let confidence: Double
    let detectedPeople: Int
    let subtitle: String

    var badgeText: String {
        if detectedPeople >= 3 {
            return "\(scene.rawValue) · 多人"
        } else if detectedPeople == 2 {
            return "\(scene.rawValue) · 双人"
        } else if detectedPeople == 1 {
            return "\(scene.rawValue) · 单人"
        }
        return scene.rawValue
    }
}

struct AISceneRecipe: Equatable, Sendable {
    let filmRawValue: String
    let preferredZoom: String
    let reason: String

    var summaryBadge: String {
        "\(filmRawValue) · \(preferredZoom)×"
    }

    static func forScene(_ scene: PoseScene) -> AISceneRecipe {
        switch scene {
        case .park: AISceneRecipe(filmRawValue: "富士负片", preferredZoom: "2", reason: "压缩花木背景")
        case .cafe: AISceneRecipe(filmRawValue: "复古暖咖", preferredZoom: "2", reason: "48mm 探店焦段")
        case .beach: AISceneRecipe(filmRawValue: "富士冷蓝", preferredZoom: "1", reason: "清透海天色调")
        case .night: AISceneRecipe(filmRawValue: "夜拍", preferredZoom: "1", reason: "暗光提亮降噪")
        case .street: AISceneRecipe(filmRawValue: "电影胶片", preferredZoom: "2", reason: "街头叙事氛围")
        case .home: AISceneRecipe(filmRawValue: "柔光胶片", preferredZoom: "1", reason: "温柔室内光影")
        case .travel: AISceneRecipe(filmRawValue: "暖棕胶片", preferredZoom: "1", reason: "暖调风光记录")
        case .snow: AISceneRecipe(filmRawValue: "冷调 CCD", preferredZoom: "1", reason: "通透冷白雪感")
        case .chinese: AISceneRecipe(filmRawValue: "富士负片", preferredZoom: "2", reason: "古建层次质感")
        case .selfie: AISceneRecipe(filmRawValue: "柔光胶片", preferredZoom: "1", reason: "柔光清透气色")
        case .couple: AISceneRecipe(filmRawValue: "暖调 CCD", preferredZoom: "2", reason: "甜蜜双人氛围")
        case .group: AISceneRecipe(filmRawValue: "原图", preferredZoom: "1", reason: "自然还原防畸变")
        case .pet: AISceneRecipe(filmRawValue: "明艳 CCD", preferredZoom: "2", reason: "灵动萌宠质感")
        default: AISceneRecipe(filmRawValue: "原图", preferredZoom: "1", reason: "自然平衡直出")
        }
    }
}

struct AISceneRecommendation: Equatable {
    let detection: AISceneDetection
    let pool: [PoseTemplate]
    let recipe: AISceneRecipe
    var pageIndex: Int = 0

    init(detection: AISceneDetection, pool: [PoseTemplate], recipe: AISceneRecipe? = nil, pageIndex: Int = 0) {
        self.detection = detection
        self.pool = pool
        self.recipe = recipe ?? AISceneRecipe.forScene(detection.scene)
        self.pageIndex = pageIndex
    }

    var visibleCards: [PoseTemplate] {
        guard !pool.isEmpty else { return [] }
        let pageSize = 3
        let count = min(pageSize, pool.count)
        let start = (pageIndex * pageSize) % pool.count
        return (0..<count).map { offset in
            pool[(start + offset) % pool.count]
        }
    }

    static func == (lhs: AISceneRecommendation, rhs: AISceneRecommendation) -> Bool {
        lhs.detection == rhs.detection
            && lhs.recipe == rhs.recipe
            && lhs.pageIndex == rhs.pageIndex
            && lhs.pool.map(\.id) == rhs.pool.map(\.id)
    }
}

enum AISceneClassifier {
    static func classify(_ signal: SceneSignal) -> AISceneDetection? {
        // 1. Front camera defaults strongly to selfie close-up portraits
        if signal.frontFacing {
            let people = max(1, signal.detectedPeople)
            return AISceneDetection(
                scene: .selfie,
                confidence: 0.92,
                detectedPeople: people,
                subtitle: people >= 2 ? "前置双人自拍" : "前置人像自拍"
            )
        }

        let labels = signal.labels
        func sum(_ weights: [(String, Double)]) -> Double {
            var total = 0.0
            for (key, weight) in weights {
                if let conf = labels[key] {
                    total += Double(conf) * weight
                }
            }
            return total
        }

        var scores: [PoseScene: Double] = [:]

        // Snow / Winter
        scores[.snow] = sum([
            ("snow", 1.5), ("frozen", 1.0), ("ice", 0.8), ("winter", 1.2), ("ski", 1.0), ("snowboard", 0.9)
        ])

        // Beach / Ocean
        scores[.beach] = sum([
            ("ocean", 1.5), ("sea", 1.4), ("beach", 1.6), ("shore", 1.3), ("coast", 1.3),
            ("sand", 1.0), ("water_body", 0.9), ("wave", 0.9), ("sky", 0.35), ("blue_sky", 0.35)
        ])

        // Park / Nature
        scores[.park] = sum([
            ("grass", 1.15), ("lawn", 1.2), ("park", 1.4), ("garden", 1.25), ("tree", 1.0),
            ("foliage", 0.95), ("flower", 1.1), ("forest", 1.1), ("meadow", 1.2), ("bench", 0.8),
            ("basket_container", 0.55), ("path", 0.45), ("plant", 0.45), ("outdoor", 0.35)
        ])

        // Cafe / Restaurant
        scores[.cafe] = sum([
            ("coffee", 1.6), ("cup", 1.2), ("mug", 1.2), ("cafe", 1.6), ("restaurant", 1.5),
            ("dining_table", 1.3), ("table", 0.95), ("food", 0.9), ("dessert", 1.2), ("cake", 1.2),
            ("pastry", 1.2), ("beverage", 1.1), ("plate", 0.9), ("drinking_glass", 1.1),
            ("drink", 1.0), ("utensil", 0.8), ("furniture", 0.45), ("window", 0.45)
        ])

        // Cozy Indoor / Home
        scores[.home] = sum([
            ("curtain", 1.3), ("sofa", 1.5), ("couch", 1.5), ("bed", 1.4), ("bedroom", 1.4),
            ("living_room", 1.5), ("bookshelf", 1.3), ("rug", 1.1), ("carpet", 1.0),
            ("pillow", 1.1), ("cushion", 1.1), ("lamp", 0.8), ("indoor", 0.65),
            ("interior_room", 0.95), ("room", 0.8), ("decorative_plant", 0.85),
            ("painting", 0.75), ("frame", 0.65), ("decoration", 0.55), ("bathrobe", 0.7)
        ])

        // Chinese Traditional Style
        scores[.chinese] = sum([
            ("arch", 1.15), ("temple", 1.5), ("pagoda", 1.6), ("pavilion", 1.5),
            ("palace", 1.3), ("bamboo", 1.3), ("lantern", 0.8)
        ])

        // Travel / Scenic Landmarks
        scores[.travel] = sum([
            ("mountain", 1.4), ("hill", 1.1), ("bridge", 1.3), ("landmark", 1.4),
            ("tower", 1.2), ("castle", 1.3), ("valley", 1.2), ("highway", 1.1),
            ("luggage", 1.1), ("suitcase", 1.2), ("airport", 1.2), ("train", 1.0)
        ])

        // Street / Citywalk / Urban Shop
        scores[.street] = sum([
            ("sidewalk", 1.25), ("street", 1.35), ("road", 1.0), ("crosswalk", 1.4),
            ("brick", 0.95), ("building", 0.75), ("architecture", 0.8), ("urban", 1.1),
            ("city", 0.95), ("storefront", 1.2), ("interior_shop", 1.35), ("supermarket", 1.4),
            ("alley", 1.2), ("path", 0.35), ("outdoor", 0.25)
        ])

        // Pet / Cute Animals
        scores[.pet] = sum([
            ("cat", 1.6), ("dog", 1.6), ("feline", 1.35), ("canine", 1.35),
            ("pet", 1.6), ("kitten", 1.5), ("puppy", 1.5), ("animal", 1.25), ("mammal", 0.85)
        ])

        // Night Portrait (semantic labels + low ambient luminance / high camera ISO fusion)
        var nightScore = sum([
            ("night", 1.6), ("neon", 1.6), ("city_at_night", 1.7), ("fireworks", 1.5),
            ("street_light", 1.1), ("night_sky", 1.5), ("candlestick", 1.0),
            ("christmas_tree", 1.1), ("christmas_decoration", 1.0), ("celebration", 0.75)
        ])
        if signal.borderLuma < 0.24 && signal.iso >= 500 {
            nightScore += 1.35
        } else if signal.borderLuma < 0.17 {
            nightScore += 1.25
        } else if signal.borderLuma < 0.25 && (labels["outdoor"] ?? 0) > 0.4 {
            nightScore += 0.95
        }
        scores[.night] = nightScore

        // Mutual disambiguation:
        // If strong snow, ocean, or pet is present, reduce generic outdoor/indoor scores
        if (scores[.snow] ?? 0) >= 1.1 { scores[.park] = (scores[.park] ?? 0) * 0.4 }
        if (scores[.beach] ?? 0) >= 1.2 { scores[.park] = (scores[.park] ?? 0) * 0.45 }
        if (scores[.pet] ?? 0) >= 1.2 {
            scores[.park] = (scores[.park] ?? 0) * 0.5
            scores[.home] = (scores[.home] ?? 0) * 0.5
        }
        // Strong night signal overrides daytime street/cafe when ambient light is genuinely dark
        if nightScore >= 1.2 {
            scores[.street] = (scores[.street] ?? 0) * 0.65
            scores[.park] = (scores[.park] ?? 0) * 0.65
        }
        // Shop interior shouldn't be misclassified as home
        if (labels["interior_shop"] ?? 0) >= 0.5 {
            scores[.home] = (scores[.home] ?? 0) * 0.4
        }

        let ranked = scores.sorted { $0.value > $1.value }
        guard let best = ranked.first else { return nil }

        // If environment is neutral/uncertain, fall back to people-count driven scene (couple / group)
        if best.value < 0.55 {
            if signal.detectedPeople >= 3 {
                return AISceneDetection(scene: .group, confidence: 0.72, detectedPeople: signal.detectedPeople, subtitle: "多人合影场景")
            } else if signal.detectedPeople == 2 {
                return AISceneDetection(scene: .couple, confidence: 0.72, detectedPeople: 2, subtitle: "双人互动场景")
            }
            return nil
        }

        let normalizedConfidence = min(0.99, max(0.55, best.value / 2.0))
        // If street/generic outdoor with 2 people and no dominant landmark, surface Couple Date / Bestie smoothly
        if signal.detectedPeople == 2 && best.key == .street && best.value < 1.35 {
            return AISceneDetection(scene: .couple, confidence: normalizedConfidence, detectedPeople: 2, subtitle: "街头双人约会")
        }

        return AISceneDetection(
            scene: best.key,
            confidence: normalizedConfidence,
            detectedPeople: signal.detectedPeople,
            subtitle: sceneSubtitle(for: best.key)
        )
    }

    static func extractLabels(from handler: VNImageRequestHandler) -> [String: Float] {
        let request = VNClassifyImageRequest()
        do {
            try handler.perform([request])
        } catch {
            return [:]
        }
        var output: [String: Float] = [:]
        for obs in request.results ?? [] where obs.confidence >= 0.12 {
            output[obs.identifier] = obs.confidence
        }
        return output
    }

    static func meanLuminance(of image: CIImage, context: CIContext) -> Double {
        let extent = image.extent
        guard extent.width > 8, extent.height > 8 else { return 0.5 }
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: image,
            kCIInputExtentKey: CIVector(cgRect: extent)
        ])
        guard let output = filter?.outputImage else { return 0.5 }
        var bitmap = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &bitmap, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let r = Double(bitmap[0]) / 255.0
        let g = Double(bitmap[1]) / 255.0
        let b = Double(bitmap[2]) / 255.0
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private static func sceneSubtitle(for scene: PoseScene) -> String {
        switch scene {
        case .park: "草坪花木自然光"
        case .beach: "海风海岸线构图"
        case .cafe: "探店桌景氛围感"
        case .street: "街头松弛抓拍"
        case .night: "暗光夜景氛围"
        case .home: "室内柔和居家光"
        case .snow: "冬日雪景构图"
        case .chinese: "古典园林国风"
        case .travel: "风景旅拍打卡"
        case .couple: "双人甜蜜互动"
        case .group: "好友多人同框"
        case .selfie: "前置清透自拍"
        case .pet: "萌宠趣味互动"
        default: "智能推荐场景"
        }
    }
}

struct AISceneStabilizer {
    private var committed: AISceneDetection?
    private var candidateScene: PoseScene?
    private var candidateCount = 0
    private var lastManualOverrideTime: TimeInterval = -.infinity
    private let requiredStreak: Int
    private let manualCooldown: TimeInterval

    init(requiredStreak: Int = 2, manualCooldown: TimeInterval = 12.0) {
        self.requiredStreak = requiredStreak
        self.manualCooldown = manualCooldown
    }

    mutating func reset() {
        committed = nil
        candidateScene = nil
        candidateCount = 0
    }

    mutating func noteManualSelection(at time: TimeInterval) {
        lastManualOverrideTime = time
    }

    func canAutoApply(at time: TimeInterval) -> Bool {
        time - lastManualOverrideTime >= manualCooldown
    }

    mutating func observe(_ detection: AISceneDetection?, at time: TimeInterval) -> (state: AISceneDetection?, sceneChanged: Bool) {
        guard let detection else {
            return (committed, false)
        }
        if let current = committed, current.scene == detection.scene {
            candidateScene = nil
            candidateCount = 0
            let updated = AISceneDetection(
                scene: detection.scene,
                confidence: detection.confidence,
                detectedPeople: detection.detectedPeople,
                subtitle: detection.subtitle
            )
            let peopleChanged = current.detectedPeople != detection.detectedPeople
            committed = updated
            return (updated, peopleChanged)
        }

        if candidateScene == detection.scene {
            candidateCount += 1
        } else {
            candidateScene = detection.scene
            candidateCount = 1
        }

        if candidateCount >= requiredStreak || (committed == nil && detection.confidence >= 0.82) {
            committed = detection
            candidateScene = nil
            candidateCount = 0
            return (detection, true)
        }
        return (committed, false)
    }
}

enum PoseRecommender {
    static func recommend(
        for detection: AISceneDetection,
        from templates: [PoseTemplate],
        favorites: Set<String>,
        aspect: CGFloat,
        guide: FramingGuide,
        limit: Int = 12
    ) -> [PoseTemplate] {
        var candidates = templates.filter { detection.scene.matches($0, favorites: favorites) }
        if detection.detectedPeople == 2 {
            // Also blend in Couple/Bestie HD poses if the primary scene has few 2-person shots
            let twoPersonInScene = candidates.filter { $0.personCount == 2 }
            if twoPersonInScene.count < 3 {
                let duoPool = templates.filter {
                    ($0.category == PoseScene.couple.rawValue || $0.category == PoseScene.group.rawValue) && $0.personCount == 2
                }
                let existing = Set(candidates.map(\.id))
                candidates.append(contentsOf: duoPool.filter { !existing.contains($0.id) })
            }
        } else if detection.detectedPeople >= 3 {
            let groupInScene = candidates.filter { $0.personCount >= 3 }
            if groupInScene.count < 3 {
                let groupPool = templates.filter { $0.personCount >= 3 }
                let existing = Set(candidates.map(\.id))
                candidates.append(contentsOf: groupPool.filter { !existing.contains($0.id) })
            }
        }

        if candidates.isEmpty {
            candidates = templates
        }

        let targetPeople = detection.detectedPeople > 0 ? detection.detectedPeople : 1
        let scored = candidates.map { template -> (PoseTemplate, Double) in
            var score = 0.0
            // 1. Primary scene direct match bonus
            if detection.scene.matches(template, favorites: favorites) { score += 4.0 }
            // 2. HD original / upgraded priority
            if !template.isRecordingReference { score += 3.0 }
            // 3. Smart Vision-guided priority
            if template.canGuide { score += 2.0 }
            // 4. Exact person-count alignment
            if template.personCount == targetPeople {
                score += 4.5
            } else if targetPeople >= 3 && template.personCount >= 3 {
                score += 3.5
            } else if abs(template.personCount - targetPeople) == 1 {
                score += 0.8
            }
            // 5. Framing aspect fit
            let fit = PoseComposition(template: template, aspect: max(0.25, aspect), guide: guide).subjectFrame
            if fit.height >= 0.66 { score += 1.6 }
            // 6. Favorite tie-breaker
            if favorites.contains(template.id) { score += 0.6 }
            return (template, score)
        }

        return scored
            .sorted { lhs, rhs in
                if abs(lhs.1 - rhs.1) > 0.001 { return lhs.1 > rhs.1 }
                return lhs.0.id < rhs.0.id
            }
            .prefix(limit)
            .map(\.0)
    }
}
