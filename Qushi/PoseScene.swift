import Foundation

/// Unified AI-recognizable photography scenes.
/// Every built-in pose template belongs to exactly one `aiScenes` bucket so the
/// Pose Gallery and real-time on-device AI scene recognition stay 100% aligned.
enum PoseScene: String, CaseIterable, Identifiable {
    case all = "全部"
    case favorite = "收藏"

    // 13 AI-recognizable scenes (9 environment + 4 camera/subject/pet)
    case park = "公园自然"
    case street = "街头街拍"
    case cafe = "咖啡探店"
    case home = "室内居家"
    case beach = "海边度假"
    case night = "夜景氛围"
    case travel = "旅行打卡"
    case snow = "冰雪冬日"
    case chinese = "中式国风"
    case selfie = "自拍特写"
    case couple = "情侣约会"
    case group = "多人合照"
    case pet = "萌宠萌拍"

    case custom = "自选"

    var id: String { rawValue }

    static let aiScenes: [PoseScene] = [
        .park, .street, .cafe, .home, .beach, .night, .travel,
        .snow, .chinese, .selfie, .couple, .group, .pet
    ]

    var isAIScene: Bool {
        Self.aiScenes.contains(self)
    }

    var symbolName: String {
        switch self {
        case .all: "square.grid.2x2"
        case .favorite: "heart.fill"
        case .park: "leaf"
        case .street: "figure.walk"
        case .cafe: "cup.and.saucer"
        case .home: "house"
        case .beach: "sun.horizon"
        case .night: "moon.stars"
        case .travel: "airplane"
        case .snow: "snowflake"
        case .chinese: "fan"
        case .selfie: "face.smiling"
        case .couple: "heart.circle"
        case .group: "person.2"
        case .pet: "pawprint"
        case .custom: "photo.badge.plus"
        }
    }

    func matches(_ template: PoseTemplate, favorites: Set<String>) -> Bool {
        switch self {
        case .all:
            return true
        case .favorite:
            return favorites.contains(template.id)
        case .custom:
            return template.category == "自选"
        default:
            return template.category == rawValue
        }
    }

    static func visibleScenes(for templates: [PoseTemplate], favorites: Set<String>) -> [PoseScene] {
        allCases.filter { scene in
            if scene == .all || scene == .favorite { return true }
            return templates.contains { scene.matches($0, favorites: favorites) }
        }
    }
}
