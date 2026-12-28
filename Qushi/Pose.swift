import SwiftUI
import Vision
import ImageIO

struct PosePoint: Codable, Equatable {
    let x: Double
    let y: Double
    var point: CGPoint { CGPoint(x: x, y: y) }
}

struct PersonPose: Codable {
    let joints: [String: PosePoint]

    var center: CGPoint? {
        guard let midsection = joints["faceCenter"] ?? joints["root"] ?? joints["neck"] else { return nil }
        return midsection.point
    }

    var bounds: CGRect {
        guard let first = joints.values.first else { return .null }
        return joints.values.reduce(CGRect(origin: first.point, size: .zero)) {
            $0.union(CGRect(origin: $1.point, size: .zero))
        }
    }

    var matchingHeight: Double {
        if let top = joints["faceTop"], let bottom = joints["faceBottom"] {
            return max(abs(bottom.y - top.y), 0.08)
        }
        return max(bounds.height, 0.08)
    }

    static let connections = [
        ("nose", "neck"), ("neck", "leftShoulder"), ("neck", "rightShoulder"),
        ("leftShoulder", "leftElbow"), ("leftElbow", "leftWrist"),
        ("rightShoulder", "rightElbow"), ("rightElbow", "rightWrist"),
        ("neck", "root"), ("root", "leftHip"), ("root", "rightHip"),
        ("leftHip", "leftKnee"), ("leftKnee", "leftAnkle"),
        ("rightHip", "rightKnee"), ("rightKnee", "rightAnkle"),
        ("faceLeft", "faceTop"), ("faceTop", "faceRight"), ("faceRight", "faceBottom"),
        ("faceBottom", "faceLeft"), ("leftHand", "leftWrist"), ("rightHand", "rightWrist")
    ]

    func mirrored() -> PersonPose {
        let pairs = ["Shoulder", "Elbow", "Wrist", "Hip", "Knee", "Ankle", "Eye", "Ear", "Hand"]
        var swaps = Dictionary(uniqueKeysWithValues: pairs.flatMap {
            [("left" + $0, "right" + $0), ("right" + $0, "left" + $0)]
        })
        swaps["faceLeft"] = "faceRight"
        swaps["faceRight"] = "faceLeft"
        return PersonPose(joints: Dictionary(uniqueKeysWithValues: joints.map {
            (swaps[$0.key] ?? $0.key, PosePoint(x: 1 - $0.value.x, y: $0.value.y))
        }))
    }
}

enum PoseAnalysis: String, Codable {
    case body
    case closeUp
}

struct PoseSubjectBounds: Codable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(_ rect: CGRect) {
        x = rect.minX
        y = rect.minY
        width = rect.width
        height = rect.height
    }

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    static func outline(_ image: CGImage) -> PoseSubjectBounds? {
        let size = 256
        let bytesPerRow = size * 4
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        var left = size, top = size, right = 0, bottom = 0
        for row in 0..<size {
            for column in 0..<size where pixels[row * bytesPerRow + column * 4 + 3] > 20 {
                left = min(left, column)
                top = min(top, row)
                right = max(right, column + 1)
                bottom = max(bottom, row + 1)
            }
        }
        guard left < right, top < bottom else { return nil }
        let scale = 1.0 / CGFloat(size)
        let box = CGRect(x: CGFloat(left) * scale, y: CGFloat(top) * scale,
                         width: CGFloat(right - left) * scale, height: CGFloat(bottom - top) * scale)
        return PoseSubjectBounds(box.insetBy(dx: -scale, dy: -scale).intersection(PoseComposition.unitFrame))
    }
}

struct PoseTemplate: Codable, Identifiable {
    let id: String
    let title: String
    let category: String
    let direction: String
    let aspect: Double
    let people: [PersonPose]
    var image: String? = nil
    var mask: String? = nil
    var sample: Bool? = nil
    var tags: [String]? = nil
    var analysis: PoseAnalysis? = nil
    var source: String? = nil
    var referenceOnly: Bool? = nil
    var visiblePeople: Int? = nil
    var subjectBounds: PoseSubjectBounds? = nil

    var canGuide: Bool { referenceOnly != true && !people.isEmpty }
    var isRecordingReference: Bool { source?.hasPrefix("用户提供录屏") == true }
    var personCount: Int { visiblePeople ?? people.count }
    var isFullBodyCandidate: Bool {
        if (tags ?? []).contains(where: { $0.contains("全身") || $0.contains("站姿") || $0.contains("走路") }) {
            return true
        }
        return people.contains { person in
            (person.joints["leftAnkle"] != nil || person.joints["rightAnkle"] != nil)
                && person.bounds.height >= 0.56
        }
    }

    func matches(_ terms: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        let haystack = ([title, category, direction] + (tags ?? [])).joined(separator: " ")
        return terms.allSatisfy { haystack.localizedStandardContains($0) }
    }
}

enum FramingGuide: String, CaseIterable, Identifiable, Codable {
    case off = "关闭"
    case thirds = "九宫格"
    case golden = "黄金曲线"

    var id: String { rawValue }

    var upperLine: CGFloat? {
        switch self {
        case .off: nil
        case .thirds: 1.0 / 3.0
        case .golden: 0.381966
        }
    }
}

struct PoseAdjustment: Equatable, Codable {
    var scale: Double = 1.0
    var offsetX: Double = 0.0
    var offsetY: Double = 0.0

    static let identity = PoseAdjustment()

    var isIdentity: Bool {
        abs(scale - 1.0) < 0.005 && abs(offsetX) < 0.004 && abs(offsetY) < 0.004
    }

    func clamped() -> PoseAdjustment {
        PoseAdjustment(
            scale: min(1.6, max(0.6, scale)),
            offsetX: min(0.35, max(-0.35, offsetX)),
            offsetY: min(0.35, max(-0.35, offsetY))
        )
    }

    func apply(to rect: CGRect) -> CGRect {
        let clamped = self.clamped()
        let s = CGFloat(clamped.scale)
        let ox = CGFloat(clamped.offsetX)
        let oy = CGFloat(clamped.offsetY)
        let cx = (rect.midX - 0.5) * s + 0.5 + ox
        let cy = (rect.midY - 0.5) * s + 0.5 + oy
        let w = rect.width * s
        let h = rect.height * s
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    func apply(to point: PosePoint) -> PosePoint {
        let clamped = self.clamped()
        return PosePoint(
            x: (point.x - 0.5) * clamped.scale + 0.5 + clamped.offsetX,
            y: (point.y - 0.5) * clamped.scale + 0.5 + clamped.offsetY
        )
    }
}

struct PoseComposition {
    static let unitFrame = CGRect(x: 0, y: 0, width: 1, height: 1)
    let crop: CGRect
    let subject: CGRect
    let focalPoint: CGPoint

    init(template: PoseTemplate, aspect: CGFloat, guide: FramingGuide = .thirds) {
        let source = max(0.01, template.aspect)
        let ratio = max(0.01, aspect) / source
        let fitWidth = max(1, ratio)
        let joints = template.people.reduce(CGRect.null) { $0.union($1.bounds) }
        let saved = template.subjectBounds?.rect.intersection(Self.unitFrame)
        if let saved, !saved.isEmpty {
            subject = saved.union(joints).intersection(Self.unitFrame)
        } else if !joints.isEmpty {
            subject = joints.insetBy(dx: -joints.width * 0.18, dy: -joints.height * 0.13)
                .intersection(Self.unitFrame)
        } else {
            subject = Self.unitFrame
        }
        let closeUp = template.analysis == .closeUp
        let horizontalFill: CGFloat = closeUp ? 0.87 : 0.84
        let verticalFill: CGFloat = closeUp ? 0.84 : template.personCount > 1 ? 0.80 : 0.78
        let sourceRetention: CGFloat = abs(log(ratio)) < 0.08 ? 1 : 0.92
        let width = max(fitWidth * sourceRetention, subject.width / horizontalFill,
                        subject.height * ratio / verticalFill)
        let height = width / ratio

        let faces = template.people.compactMap { person in
            person.joints["faceCenter"] ?? person.joints["nose"]
        }
        let face: CGPoint? = faces.isEmpty ? nil : CGPoint(
            x: faces.reduce(0) { $0 + $1.x } / Double(faces.count),
            y: faces.reduce(0) { $0 + $1.y } / Double(faces.count)
        )

        // Retain the source composition. A guide can move the subject slightly
        // toward a grid line within the margins available around the silhouette.
        func origin(length: CGFloat, lower: CGFloat, upper: CGFloat, anchor: CGFloat?, lines: [CGFloat]) -> CGFloat {
            let centered = (1 - length) / 2
            var preferred = centered
            if let anchor, !lines.isEmpty {
                let location = (anchor - centered) / length
                if let line = lines.min(by: { abs(location - $0) < abs(location - $1) }) {
                    let adjustment = min(0.045, max(-0.045, (location - line) * 0.38))
                    preferred += length * adjustment
                }
            }
            let breathingRoom = length * 0.055
            return min(lower - breathingRoom, max(upper + breathingRoom - length, preferred))
        }
        let horizontalLines: [CGFloat] = guide.upperLine.map { [$0, 0.5, 1 - $0] } ?? []
        let verticalLines: [CGFloat] = guide.upperLine.map { [$0] } ?? []
        let x = origin(length: width, lower: subject.minX, upper: subject.maxX,
                       anchor: template.personCount == 1 ? face?.x : nil, lines: horizontalLines)
        let y = origin(length: height, lower: subject.minY, upper: subject.maxY,
                       anchor: face?.y, lines: verticalLines)
        crop = CGRect(x: x, y: y, width: width, height: height)
        focalPoint = CGPoint(x: ((face?.x ?? subject.midX) - x) / width,
                             y: ((face?.y ?? subject.minY + subject.height / 3) - y) / height)
    }

    var imageFrame: CGRect {
        CGRect(x: -crop.minX / crop.width, y: -crop.minY / crop.height,
               width: 1 / crop.width, height: 1 / crop.height)
    }

    var subjectFrame: CGRect {
        CGRect(x: (subject.minX - crop.minX) / crop.width, y: (subject.minY - crop.minY) / crop.height,
               width: subject.width / crop.width, height: subject.height / crop.height)
    }

    func adjustedImageFrame(mirrored: Bool, adjustment: PoseAdjustment = .identity) -> CGRect {
        let base = imageFrame
        let oriented = mirrored
            ? CGRect(x: 1 - base.maxX, y: base.minY, width: base.width, height: base.height)
            : base
        return adjustment.apply(to: oriented)
    }

    func project(_ pose: PersonPose, mirrored: Bool, adjustment: PoseAdjustment = .identity) -> PersonPose {
        let points = pose.joints.mapValues {
            PosePoint(x: ($0.x - crop.minX) / crop.width, y: ($0.y - crop.minY) / crop.height)
        }
        let framed = PersonPose(joints: points)
        let oriented = mirrored ? framed.mirrored() : framed
        guard !adjustment.isIdentity else { return oriented }
        return PersonPose(joints: oriented.joints.mapValues { adjustment.apply(to: $0) })
    }
}

enum PoseLibrary {
    static let builtIn: [PoseTemplate] = {
        guard let url = Bundle.main.url(forResource: "Poses", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode([PoseTemplate].self, from: data) else { return [] }
        return result
    }()

    static func observed(in requestHandler: VNImageRequestHandler, analysis: PoseAnalysis = .body) throws -> [PersonPose] {
        if analysis == .closeUp { return try closeUpPoses(in: requestHandler) }
        let request = VNDetectHumanBodyPoseRequest()
        try requestHandler.perform([request])
        let mapping: [(String, VNHumanBodyPoseObservation.JointName)] = [
            ("nose", .nose), ("neck", .neck), ("root", .root),
            ("leftShoulder", .leftShoulder), ("rightShoulder", .rightShoulder),
            ("leftElbow", .leftElbow), ("rightElbow", .rightElbow),
            ("leftWrist", .leftWrist), ("rightWrist", .rightWrist),
            ("leftHip", .leftHip), ("rightHip", .rightHip),
            ("leftKnee", .leftKnee), ("rightKnee", .rightKnee),
            ("leftAnkle", .leftAnkle), ("rightAnkle", .rightAnkle)
        ]
        return (request.results ?? []).compactMap { observation in
            var joints: [String: PosePoint] = [:]
            for (name, joint) in mapping {
                if let point = try? observation.recognizedPoint(joint), point.confidence >= 0.35 {
                    joints[name] = PosePoint(x: point.location.x, y: 1 - point.location.y)
                }
            }
            return joints.count >= 4 ? PersonPose(joints: joints) : nil
        }
    }

    private static func closeUpPoses(in handler: VNImageRequestHandler) throws -> [PersonPose] {
        let faces = VNDetectFaceLandmarksRequest()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = 8
        try handler.perform([faces, hands])
        let subjects = (faces.results ?? []).filter { $0.confidence > 0.55 }
        var people = subjects.map { face -> [String: PosePoint] in
            let box = face.boundingBox
            var joints = [
                "faceCenter": point(box.midX, box.midY),
                "faceTop": point(box.midX, box.maxY),
                "faceBottom": point(box.midX, box.minY),
                "faceLeft": point(box.minX, box.midY),
                "faceRight": point(box.maxX, box.midY)
            ]
            let markers = [("nose", face.landmarks?.nose), ("leftEye", face.landmarks?.leftEye),
                           ("rightEye", face.landmarks?.rightEye)]
            for (key, marker) in markers {
                guard let coordinates = marker?.normalizedPoints, !coordinates.isEmpty else { continue }
                let total = coordinates.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
                let count = CGFloat(coordinates.count)
                joints[key] = point(box.minX + box.width * total.x / count,
                                    box.minY + box.height * total.y / count)
            }
            return joints
        }
        for hand in hands.results ?? [] {
            guard let anchor = handAnchor(hand) else { continue }
            let candidates = subjects.indices.map { index -> (Int, Double) in
                let box = subjects[index].boundingBox
                let dx = (anchor.x - box.midX) / max(box.width, 0.035)
                let dy = (anchor.y - (box.midY - box.height * 0.6)) / max(box.height, 0.035)
                return (index, hypot(dx, dy * 0.68))
            }
            guard let (index, distance) = candidates.min(by: { $0.1 < $1.1 }), distance < 2.8 else { continue }
            let side: String
            switch hand.chirality {
            case .left: side = "left"
            case .right: side = "right"
            default: side = anchor.x > subjects[index].boundingBox.midX ? "left" : "right"
            }
            guard people[index][side + "Hand"] == nil else { continue }
            people[index][side + "Hand"] = point(anchor.x, anchor.y)
            if let wrist = try? hand.recognizedPoint(.wrist), wrist.confidence > 0.38 {
                people[index][side + "Wrist"] = point(wrist.location.x, wrist.location.y)
            }
        }
        return people.map(PersonPose.init(joints:))
    }

    private static func handAnchor(_ hand: VNHumanHandPoseObservation) -> CGPoint? {
        for joint in [VNHumanHandPoseObservation.JointName.middleMCP, .indexMCP, .indexTip, .wrist] {
            if let observed = try? hand.recognizedPoint(joint), observed.confidence > 0.48 { return observed.location }
        }
        return nil
    }

    private static func point(_ x: Double, _ y: Double) -> PosePoint {
        PosePoint(x: min(1, max(0, x)), y: min(1, max(0, 1 - y)))
    }

}

enum ShutterMode: String, CaseIterable, Identifiable {
    case precision = "精准"
    case relaxed = "宽松"
    case candid = "抓拍"

    var id: String { rawValue }
}

struct PoseMatcher {
    struct Result {
        var message: String
        var ready: Bool
        var score: Double
    }

    static func evaluate(targets: [PersonPose], actual: [PersonPose], mode: ShutterMode) -> Result {
        guard !targets.isEmpty else {
            return Result(message: "这张参考图可手动对照", ready: false, score: 0)
        }
        guard !actual.isEmpty else {
            return Result(message: "请让人物进入取景框", ready: false, score: 0)
        }
        let orderedTargets = targets.sorted { ($0.center?.x ?? 0) < ($1.center?.x ?? 0) }
        let available = actual.filter { $0.center != nil }
        let assignment = assignPeople(targets: orderedTargets, actual: available)
        var scores: [Double] = []
        var precisePoseEvidence = true
        var firstHint: String?
        for (index, template) in orderedTargets.enumerated() {
            let label = targets.count == 1 ? "" : "从左第 \(index + 1) 位，"
            guard let match = assignment[index], available.indices.contains(match) else {
                scores.append(0)
                firstHint = firstHint ?? label + "请进入取景框"
                continue
            }
            let body = available[match]
            let shared = template.joints.keys.filter { body.joints[$0] != nil }
            let anchors = ["faceCenter", "root", "neck"]
            guard let anchor = anchors.first(where: { shared.contains($0) }),
                  let bodyAnchor = body.joints[anchor], let templateAnchor = template.joints[anchor] else {
                scores.append(0)
                precisePoseEvidence = false
                firstHint = firstHint ?? label + "请露出面部或身体中心"
                continue
            }
            let bodyCenter = bodyAnchor.point
            let targetCenter = templateAnchor.point
            // Compare the same visible anatomical landmarks in both images. A newly
            // detected ankle or a missing leg cannot change the normalization span.
            let sharedBody = PersonPose(joints: body.joints.filter { shared.contains($0.key) })
            let sharedTarget = PersonPose(joints: template.joints.filter { shared.contains($0.key) })
            let bodyScale = sharedBody.matchingHeight
            let targetScale = sharedTarget.matchingHeight
            // Use a common lower bound for the pose residual in close portraits.
            // A small change in a detected face box must not magnify hand errors.
            let motionScale = max(0.10, sharedTarget.bounds.height)
            let coverage = Double(shared.count) / Double(max(template.joints.count, 1))
            let importantJoints = ["leftWrist", "rightWrist", "leftAnkle", "rightAnkle", "leftHand", "rightHand"]
                .filter { template.joints[$0] != nil }
            var motionError = 0.0
            var weightTotal = 0.0
            var largestActionError = 0.0
            for joint in shared {
                guard let reference = template.joints[joint], let captured = body.joints[joint] else { continue }
                let fittedScale = targetScale / bodyScale
                let lhs = CGPoint(x: (reference.x - targetCenter.x) / motionScale,
                                  y: (reference.y - targetCenter.y) / motionScale)
                let rhs = CGPoint(x: (captured.x - bodyCenter.x) * fittedScale / motionScale,
                                  y: (captured.y - bodyCenter.y) * fittedScale / motionScale)
                let error = distance(lhs, rhs)
                let isActionJoint = importantJoints.contains(joint)
                let weight = isActionJoint ? 2.0 : 1.0
                if isActionJoint { largestActionError = max(largestActionError, error) }
                motionError += weight * error
                weightTotal += weight
            }
            motionError /= max(1, weightTotal)
            let position = distance(bodyCenter, targetCenter)
            let scaleError = abs(bodyScale - targetScale)
            let score = max(0, 1 - motionError * 2.2 - position * 1.35 - scaleError - (1 - coverage) * 0.8)
            scores.append(score)
            let missingActionJoint = importantJoints.contains { body.joints[$0] == nil }
            if missingActionJoint || coverage < 0.85 || largestActionError > 0.24 ||
                position > 0.14 || scaleError > 0.16 {
                precisePoseEvidence = false
            }
            guard firstHint == nil else { continue }
            if coverage < 0.77 || (mode == .precision && missingActionJoint) {
                firstHint = label + "请露出被遮挡的身体部位"
            }
            else if bodyCenter.x - targetCenter.x > 0.10 { firstHint = label + "向画面左侧移动" }
            else if targetCenter.x - bodyCenter.x > 0.10 { firstHint = label + "向画面右侧移动" }
            else if bodyScale < targetScale - 0.15 { firstHint = label + "走近一点" }
            else if bodyScale > targetScale + 0.15 { firstHint = label + "后退一点" }
            else if abs(bodyCenter.y - targetCenter.y) > 0.12 {
                firstHint = label + (bodyCenter.y > targetCenter.y ? "画面位置偏低" : "画面位置偏高")
            } else if score < 0.79 || (mode == .precision && largestActionError > 0.24) {
                let wrists = ["leftWrist", "rightWrist", "leftHand", "rightHand"].compactMap { name -> (String, Double)? in
                    guard let hand = body.joints[name], let ref = template.joints[name] else { return nil }
                    return (name, (hand.y - bodyCenter.y) / bodyScale - (ref.y - targetCenter.y) / targetScale)
                }
                if let wrist = wrists.max(by: { abs($0.1) < abs($1.1) }), abs(wrist.1) > 0.13 {
                    let side = wrist.0.hasPrefix("left") ? "左" : "右"
                    firstHint = label + (wrist.1 > 0 ? "抬高" : "放低") + side + "手"
                } else {
                    firstHint = label + "对照轮廓微调动作"
                }
            }
        }
        let mean = scores.reduce(0, +) / Double(scores.count)
        let allPresent = actual.count >= targets.count && scores.allSatisfy { $0 > 0.1 }
        let ready: Bool
        switch mode {
        case .precision: ready = precisePoseEvidence && scores.allSatisfy { $0 >= 0.80 }
        case .relaxed: ready = allPresent && mean >= 0.69 && scores.filter { $0 >= 0.66 }.count > scores.count / 2
        case .candid: ready = allPresent && mean >= 0.60
        }
        return Result(message: ready ? "姿势已对齐" : firstHint ?? "保持当前构图", ready: ready, score: mean)
    }

    // Minimum-cost one-to-one assignment prevents two adjacent targets from
    // competing for the same person when people switch places or overlap.
    // The rectangular Hungarian algorithm also supports extra bystanders.
    private static func assignPeople(targets: [PersonPose], actual: [PersonPose]) -> [Int?] {
        let rows = targets.count
        let columns = max(rows, actual.count)
        guard rows > 0, columns > 0 else { return [] }
        var costs = Array(repeating: Array(repeating: 3.0, count: columns + 1), count: rows + 1)
        for row in 0..<rows {
            for column in actual.indices {
                costs[row + 1][column + 1] = assignmentCost(targets[row], actual[column])
            }
        }

        var rowPotential = Array(repeating: 0.0, count: rows + 1)
        var columnPotential = Array(repeating: 0.0, count: columns + 1)
        var assignedRow = Array(repeating: 0, count: columns + 1)
        var previousColumn = Array(repeating: 0, count: columns + 1)

        for row in 1...rows {
            assignedRow[0] = row
            var column = 0
            var minCost = Array(repeating: Double.infinity, count: columns + 1)
            var used = Array(repeating: false, count: columns + 1)
            repeat {
                used[column] = true
                let assigned = assignedRow[column]
                var delta = Double.infinity
                var next = 0
                for candidate in 1...columns where !used[candidate] {
                    let reduced = costs[assigned][candidate] - rowPotential[assigned] - columnPotential[candidate]
                    if reduced < minCost[candidate] {
                        minCost[candidate] = reduced
                        previousColumn[candidate] = column
                    }
                    if minCost[candidate] < delta {
                        delta = minCost[candidate]
                        next = candidate
                    }
                }
                for candidate in 0...columns {
                    if used[candidate] {
                        rowPotential[assignedRow[candidate]] += delta
                        columnPotential[candidate] -= delta
                    } else {
                        minCost[candidate] -= delta
                    }
                }
                column = next
            } while assignedRow[column] != 0

            repeat {
                let previous = previousColumn[column]
                assignedRow[column] = assignedRow[previous]
                column = previous
            } while column != 0
        }

        var matches = [Int?](repeating: nil, count: rows)
        for column in 1...columns {
            let row = assignedRow[column]
            if row != 0 && actual.indices.contains(column - 1) {
                matches[row - 1] = column - 1
            }
        }
        return matches
    }

    private static func assignmentCost(_ target: PersonPose, _ actual: PersonPose) -> Double {
        let common = target.joints.keys.filter { actual.joints[$0] != nil }
        guard let anchor = ["faceCenter", "root", "neck"].first(where: { common.contains($0) }),
              let targetPoint = target.joints[anchor], let actualPoint = actual.joints[anchor] else { return 4 }
        let targetSubset = PersonPose(joints: target.joints.filter { common.contains($0.key) })
        let actualSubset = PersonPose(joints: actual.joints.filter { common.contains($0.key) })
        let targetScale = targetSubset.matchingHeight
        let actualScale = actualSubset.matchingHeight
        let span = max(0.10, targetSubset.bounds.height)
        let ratio = targetScale / actualScale
        let relativeMotion = common.reduce(0.0) { sum, joint in
            guard let t = target.joints[joint], let p = actual.joints[joint] else { return sum }
            let dx = (t.x - targetPoint.x) - (p.x - actualPoint.x) * ratio
            let dy = (t.y - targetPoint.y) - (p.y - actualPoint.y) * ratio
            return sum + hypot(dx, dy) / span
        } / Double(max(1, common.count))
        let missing = 1 - Double(common.count) / Double(max(1, target.joints.count))
        return distance(targetPoint.point, actualPoint.point) * 2.0
            + abs(targetScale - actualScale) * 0.65 + relativeMotion * 0.65 + missing * 0.8
    }

    private static func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}

struct AutoShutterGate {
    private var consecutiveMatches = 0
    private var candidStart: TimeInterval?
    private var candidBest = 0.0

    mutating func reset() {
        consecutiveMatches = 0
        candidStart = nil
        candidBest = 0
    }

    mutating func observe(_ result: PoseMatcher.Result, mode: ShutterMode, at time: TimeInterval) -> Bool {
        guard result.ready else { reset(); return false }
        consecutiveMatches += 1
        switch mode {
        case .precision: return consecutiveMatches >= 4
        case .relaxed: return consecutiveMatches >= 3
        case .candid:
            let previousBest = candidBest
            candidBest = max(candidBest, result.score)
            guard let started = candidStart else { candidStart = time; return false }
            let elapsed = time - started
            let steadyPeak = elapsed >= 0.12 && previousBest >= 0.77 && result.score >= previousBest - 0.035 &&
                result.score <= previousBest + 0.015
            let goodEnough = elapsed >= 0.42 && result.score >= 0.67
            return steadyPeak || goodEnough
        }
    }
}

enum GuidanceDirection: String, Equatable {
    case none
    case closer
    case farther
    case moveLeft
    case moveRight
    case moveUp
    case moveDown
    case adjustHand
    case unblocked
    case aligned
    case enterFrame
    case manual

    var symbolName: String {
        switch self {
        case .none: "sparkles"
        case .closer: "arrow.up.left.and.arrow.down.right"
        case .farther: "arrow.down.right.and.arrow.up.left"
        case .moveLeft: "arrow.left"
        case .moveRight: "arrow.right"
        case .moveUp: "arrow.up"
        case .moveDown: "arrow.down"
        case .adjustHand: "hand.raised"
        case .unblocked: "person.crop.circle.badge.exclamationmark"
        case .aligned: "checkmark.circle.fill"
        case .enterFrame: "person.viewfinder"
        case .manual: "hand.tap"
        }
    }

    static func infer(from message: String, ready: Bool) -> GuidanceDirection {
        if ready || message.contains("已对齐") { return .aligned }
        if message.contains("走近") { return .closer }
        if message.contains("后退") { return .farther }
        if message.contains("左") { return .moveLeft }
        if message.contains("右") { return .moveRight }
        if message.contains("偏低") { return .moveUp }
        if message.contains("偏高") { return .moveDown }
        if message.contains("手") { return .adjustHand }
        if message.contains("遮挡") || message.contains("露出") { return .unblocked }
        if message.contains("进入") { return .enterFrame }
        if message.contains("手动") { return .manual }
        return .none
    }
}

enum GuidanceLevel: Equatable {
    case idle
    case searching
    case adjusting
    case almost
    case aligned
}

struct GuidanceState: Equatable {
    var message: String = ""
    var direction: GuidanceDirection = .none
    var level: GuidanceLevel = .idle
    var score: Double = 0
    var ready: Bool = false

    static let idle = GuidanceState()
}

struct GuidanceStabilizer {
    private var committedMessage = ""
    private var pendingMessage: String?
    private var pendingSince: TimeInterval?
    private var smoothedScore: Double = 0
    private let holdDuration: TimeInterval

    init(holdDuration: TimeInterval = 0.32) {
        self.holdDuration = holdDuration
    }

    mutating func reset() {
        committedMessage = ""
        pendingMessage = nil
        pendingSince = nil
        smoothedScore = 0
    }

    mutating func observe(_ result: PoseMatcher.Result, at time: TimeInterval) -> GuidanceState {
        smoothedScore = smoothedScore == 0 ? result.score : smoothedScore * 0.65 + result.score * 0.35
        let incoming = result.message
        if result.ready || committedMessage.isEmpty {
            committedMessage = incoming
            pendingMessage = nil
            pendingSince = nil
        } else if incoming == committedMessage {
            pendingMessage = nil
            pendingSince = nil
        } else if pendingMessage == incoming {
            if let since = pendingSince, time - since >= holdDuration {
                committedMessage = incoming
                pendingMessage = nil
                pendingSince = nil
            }
        } else {
            pendingMessage = incoming
            pendingSince = time
        }

        let level: GuidanceLevel
        if result.ready {
            level = .aligned
        } else if smoothedScore >= 0.68 {
            level = .almost
        } else if smoothedScore >= 0.25 {
            level = .adjusting
        } else {
            level = .searching
        }

        return GuidanceState(
            message: committedMessage,
            direction: GuidanceDirection.infer(from: committedMessage, ready: result.ready),
            level: level,
            score: min(1, max(0, smoothedScore)),
            ready: result.ready
        )
    }
}
