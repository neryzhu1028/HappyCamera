import AppKit
import CoreImage
import Foundation
import ImageIO
import Vision

enum PreparationError: LocalizedError {
    case arguments, unreadable, count(Int), missingMask
    var errorDescription: String? {
        switch self {
        case .arguments: "用法 Scripts/prepare-pose <图像> <编号> <名称> <分类> <动作说明> <预期人数> [--tags=标签1、标签2] [--source=来源] [--analysis=closeUp]"
        case .unreadable: "无法读取或编码图像"
        case .count(let found): "识别到 \(found) 人，和预期人数不符"
        case .missingMask: "人物轮廓提取失败"
        }
    }
}

@main struct PreparePose {
    static func main() {
        do {
            try prepare(CommandLine.arguments)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func prepare(_ args: [String]) throws {
        guard args.count >= 7, let expected = Int(args[6]), expected > 0,
              args[2].range(of: "^[a-zA-Z0-9][a-zA-Z0-9_-]+$", options: .regularExpression) != nil else {
            throw PreparationError.arguments
        }
        let options = args.dropFirst(7)
        guard options.allSatisfy({ $0.hasPrefix("--tags=") || $0.hasPrefix("--source=") || $0 == "--analysis=closeUp" }) else {
            throw PreparationError.arguments
        }
        let tags = options.first(where: { $0.hasPrefix("--tags=") })?
            .dropFirst(7).split(separator: "、").map(String.init) ?? []
        let attribution = options.first(where: { $0.hasPrefix("--source=") }).map { String($0.dropFirst(9)) }
        let analysis: PoseAnalysis = options.contains("--analysis=closeUp") ? .closeUp : .body
        let source = URL(fileURLWithPath: args[1])
        let id = args[2]
        let output = URL(fileURLWithPath: "Qushi/Resources", isDirectory: true)
        guard let sourceImage = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(sourceImage, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1340
              ] as CFDictionary) else { throw PreparationError.unreadable }
        let vision = VNImageRequestHandler(cgImage: image, orientation: .up)
        let segmentation = VNGeneratePersonInstanceMaskRequest()
        let people = try PoseLibrary.observed(in: vision, analysis: analysis).filter {
            $0.joints.count >= 6 && $0.center != nil
        }
        guard people.count == expected else { throw PreparationError.count(people.count) }
        try vision.perform([segmentation])
        guard let mask = segmentation.results?.first, !mask.allInstances.isEmpty else { throw PreparationError.missingMask }
        let buffer = try mask.generateScaledMaskForImage(forInstances: mask.allInstances, from: vision)
        let rawMask = CIImage(cvPixelBuffer: buffer)
        let grow = rawMask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 3])
        let shrink = rawMask.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 3])
        let border = shrink.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: grow])
            .applyingFilter("CIMaskToAlpha").cropped(to: rawMask.extent)
        let render = CIContext()
        guard let borderCG = render.createCGImage(border, from: rawMask.extent),
              let png = NSBitmapImageRep(cgImage: borderCG).representation(using: .png, properties: [:]),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
        else { throw PreparationError.unreadable }

        let imageName = id + ".jpg"
        let maskName = id + "-outline.png"
        try jpeg.write(to: output.appendingPathComponent(imageName), options: .atomic)
        try png.write(to: output.appendingPathComponent(maskName), options: .atomic)
        let catalog = output.appendingPathComponent("Poses.json")
        var entries = (try? Data(contentsOf: catalog))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        var template: [String: Any] = [
            "id": id, "title": args[3], "category": args[4], "direction": args[5],
            "aspect": Double(image.width) / Double(image.height), "people": people.map { ["joints": $0.joints.mapValues { ["x": $0.x, "y": $0.y] }] },
            "image": imageName, "mask": maskName, "sample": id.hasPrefix("sample-"),
            "tags": tags, "analysis": analysis.rawValue
        ]
        if let attribution { template["source"] = attribution }
        if let bounds = PoseSubjectBounds.outline(borderCG) {
            template["subjectBounds"] = ["x": bounds.x, "y": bounds.y, "width": bounds.width, "height": bounds.height]
        }
        if let index = entries.firstIndex(where: { $0["id"] as? String == id }) {
            entries[index] = template
        } else {
            entries.append(template)
        }
        try JSONSerialization.data(withJSONObject: entries, options: [.prettyPrinted, .sortedKeys])
            .write(to: catalog, options: .atomic)
        print("\(id) · \(people.count) 人 · 关键点 \(people.map { $0.joints.count }) · \(image.width)×\(image.height)")
    }
}
