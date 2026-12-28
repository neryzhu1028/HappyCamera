import AppKit
import CoreImage
import Foundation
import Vision

private struct RecordingCandidate: Decodable {
    let id: String
    let section: String
    let category: String
    let label: String
    let time: Double
    let x: Int
    let y: Int
    let file: String
}

@main struct ImportRecordingReferences {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            print("用法 ImportRecordingReferences 清理后的录屏参考清单.json")
            exit(1)
        }
        let list = try JSONDecoder().decode([RecordingCandidate].self,
                                             from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let resources = URL(fileURLWithPath: "Qushi/Resources", isDirectory: true)
        let catalog = resources.appendingPathComponent("Poses.json")
        let existing = try JSONDecoder().decode([PoseTemplate].self, from: Data(contentsOf: catalog))
        let render = CIContext()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        var templates = existing.filter { !$0.isRecordingReference }
        var imported = 0
        var manual = 0
        var rejected: [String] = []
        for (index, candidate) in list.enumerated() {
            do {
                let template = try autoreleasepool {
                    try establish(candidate, resources: resources, context: render)
                }
                templates.append(template)
                imported += 1
                if !template.canGuide { manual += 1 }
            } catch {
                rejected.append("\(candidate.id) \(error.localizedDescription)")
            }
            if index % 25 == 0 {
                print("已检查 \(index + 1)/\(list.count) · 入库 \(imported) · 手动 \(manual)")
                fflush(stdout)
            }
        }
        try encoder.encode(templates).write(to: catalog, options: .atomic)
        print("入库 \(imported) 组录屏参考，手动 \(manual) 组，共 \(templates.count) 组")
        for error in rejected { print(error) }
        if imported != list.count { exit(2) }
    }

    private static func establish(_ row: RecordingCandidate, resources: URL, context: CIContext) throws -> PoseTemplate {
        let original = URL(fileURLWithPath: row.file)
        guard let source = CGImageSourceCreateWithURL(original as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let jpeg = NSBitmapImageRep(cgImage: picture).representation(using: .jpeg, properties: [.compressionFactor: 0.94]) else {
            throw ImportFailure.unreadable
        }

        let id = "recording-" + String(row.id.dropFirst(5))
        let imageName = id + ".jpg"
        let imageURL = resources.appendingPathComponent(imageName)
        try jpeg.write(to: imageURL, options: .atomic)

        // Analyze the exact JPEG shipped in the app to avoid changing landmark confidence after conversion.
        let handler = VNImageRequestHandler(url: imageURL, orientation: .up)
        let body = ((try? PoseLibrary.observed(in: handler, analysis: .body)) ?? [])
            .filter { $0.center != nil && $0.joints.count >= 8 }
        let close = ((try? PoseLibrary.observed(in: handler, analysis: .closeUp)) ?? [])
            .filter { $0.center != nil && $0.joints.count >= 6 }
        let human = VNGeneratePersonInstanceMaskRequest()
        try? handler.perform([human])
        let instanceCount = human.results?.first?.allInstances.count ?? 0

        let mathcesBody = !body.isEmpty && body.count == instanceCount && body.count >= close.count
        let matchesClose = !close.isEmpty && close.count == instanceCount
        let isAnimal = row.section == "动物拼图"
        let handWords = ["手", "耶", "爱心", "比心", "托腮", "托脸", "捂嘴", "遮脸", "举杯", "摸脸", "撑脸"]
        let refersToHands = handWords.contains(where: row.label.contains)
        let detectedHand = close.contains { person in
            person.joints.keys.contains { name in name.hasSuffix("Hand") }
        }
        var analysis: PoseAnalysis = .body
        var people: [PersonPose] = []
        if !isAnimal {
            if mathcesBody && body.allSatisfy({ person in
                !refersToHands || person.joints["rightWrist"] != nil || person.joints["leftWrist"] != nil
            }) {
                people = body
            } else if matchesClose && (!refersToHands || detectedHand) {
                analysis = .closeUp
                people = close
            }
        }

        let manual = people.isEmpty
        let foreground = VNGenerateForegroundInstanceMaskRequest()
        var pixels: CVPixelBuffer?
        if !isAnimal, let result = human.results?.first, !result.allInstances.isEmpty {
            pixels = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
        }
        if pixels == nil {
            try? handler.perform([foreground])
            if let result = foreground.results?.first, !result.allInstances.isEmpty {
                pixels = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
            }
        }
        var maskName: String?
        var subjectBounds: PoseSubjectBounds?
        if let pixels {
            let binary = CIImage(cvPixelBuffer: pixels)
            let grow = binary.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 1.3])
            let shrink = binary.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 1.3])
            let outline = shrink.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: grow])
                .applyingFilter("CIMaskToAlpha").cropped(to: binary.extent)
            if let edge = context.createCGImage(outline, from: binary.extent),
               let png = NSBitmapImageRep(cgImage: edge).representation(using: .png, properties: [:]) {
                let filename = id + "-outline.png"
                try png.write(to: resources.appendingPathComponent(filename), options: .atomic)
                maskName = filename
                subjectBounds = PoseSubjectBounds.outline(edge)
            }
        }
        let peopleCount = isAnimal ? 0 : max(people.count, instanceCount, body.count, close.count)
        let timestamp = String(format: "%06.2f", row.time)
        let attribution = "用户提供录屏《ScreenRecording_12-20-2026 09-51-18_1.MP4》\(timestamp) 秒，画面坐标 \(row.x),\(row.y)"
        let direction = manual ? "对照参考照片摆姿，手动按下快门。" : "按示范调整站位、姿势和画面比例。"
        var tags = [row.section, row.label, "录屏参考", row.category]
        if row.section == "雪地" { tags.append("snow") }
        if peopleCount == 1 { tags.append("单人") }
        else if peopleCount == 2 { tags.append("双人") }
        else if peopleCount > 2 { tags.append("多人") }
        if manual { tags.append("手动参考") }
        return PoseTemplate(id: id, title: row.label, category: row.section, direction: direction,
                            aspect: Double(picture.width) / Double(picture.height), people: people,
                            image: imageName, mask: maskName, sample: false, tags: tags,
                            analysis: analysis, source: attribution, referenceOnly: manual, visiblePeople: peopleCount,
                            subjectBounds: subjectBounds)
    }

    private enum ImportFailure: LocalizedError {
        case unreadable
        var errorDescription: String? { "无法读取录屏参考照片" }
    }
}
