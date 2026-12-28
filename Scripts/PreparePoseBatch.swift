import AppKit
import CoreImage
import Foundation
import ImageIO
import Vision

enum BatchPrepError: LocalizedError {
    case arguments, unreadable, count(Int), missingMask
    var errorDescription: String? {
        switch self {
        case .arguments:
            "用法 PreparePoseBatch <图像> <编号> <名称> <分类> <动作说明> <预期人数> [--tags=标签1、标签2] [--source=来源] [--analysis=closeUp] [--max-px=960] [--allow-manual]"
        case .unreadable: "无法读取或编码图像"
        case .count(let found): "识别到 \(found) 人，和预期人数不符"
        case .missingMask: "人物或前景轮廓提取失败"
        }
    }
}

@main struct PreparePoseBatch {
    static func main() {
        do {
            try prepare(CommandLine.arguments)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func prepare(_ args: [String]) throws {
        guard args.count >= 7, let expected = Int(args[6]), expected >= 0,
              args[2].range(of: "^[a-zA-Z0-9][a-zA-Z0-9_-]+$", options: .regularExpression) != nil else {
            throw BatchPrepError.arguments
        }
        let options = Array(args.dropFirst(7))
        let tags = options.first(where: { $0.hasPrefix("--tags=") })?
            .dropFirst(7).split(separator: "、").map(String.init) ?? []
        let attribution = options.first(where: { $0.hasPrefix("--source=") }).map { String($0.dropFirst(9)) }
        let requestedCloseUp = options.contains("--analysis=closeUp")
        let allowManual = options.contains("--allow-manual")
        let maxPixels = options.first(where: { $0.hasPrefix("--max-px=") })
            .flatMap { Int($0.dropFirst(9)) } ?? 960

        let source = URL(fileURLWithPath: args[1])
        let id = args[2]
        let output = URL(fileURLWithPath: "Qushi/Resources", isDirectory: true)
        guard let sourceImage = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(sourceImage, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
              ] as CFDictionary) else { throw BatchPrepError.unreadable }

        let vision = VNImageRequestHandler(cgImage: image, orientation: .up)
        let bodyPeople = ((try? PoseLibrary.observed(in: vision, analysis: .body)) ?? []).filter {
            $0.joints.count >= 6 && $0.center != nil
        }
        let closeUpPeople = ((try? PoseLibrary.observed(in: vision, analysis: .closeUp)) ?? []).filter {
            $0.joints.count >= 6 && $0.center != nil
        }

        var chosenPeople: [PersonPose] = []
        var chosenAnalysis: PoseAnalysis = requestedCloseUp ? .closeUp : .body
        var referenceOnly = false

        if expected > 0 {
            if requestedCloseUp && closeUpPeople.count == expected {
                chosenPeople = closeUpPeople
                chosenAnalysis = .closeUp
            } else if bodyPeople.count == expected {
                chosenPeople = bodyPeople
                chosenAnalysis = .body
            } else if closeUpPeople.count == expected {
                chosenPeople = closeUpPeople
                chosenAnalysis = .closeUp
            } else if allowManual {
                referenceOnly = true
                chosenPeople = []
            } else {
                throw BatchPrepError.count(requestedCloseUp ? closeUpPeople.count : bodyPeople.count)
            }
        } else {
            // Expected == 0 (manual / animal collage): promote to smart if clean person detected unless non-human
            if !bodyPeople.isEmpty && !allowManual {
                chosenPeople = bodyPeople
                chosenAnalysis = .body
            } else if allowManual && !bodyPeople.isEmpty && args[4] != "动物拼图" && args[4] != "萌宠萌拍" && !tags.contains("动物拼图") {
                chosenPeople = bodyPeople
                chosenAnalysis = .body
            } else {
                referenceOnly = true
                chosenPeople = []
            }
        }

        // Extract crisp outline via PersonInstanceMask first, then PersonSegmentation, then ForegroundInstanceMask
        var maskBuffer: CVPixelBuffer?
        let personSeg = VNGeneratePersonInstanceMaskRequest()
        try? vision.perform([personSeg])
        if let result = personSeg.results?.first, !result.allInstances.isEmpty {
            maskBuffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: vision)
        }
        if maskBuffer == nil {
            let fgSeg = VNGenerateForegroundInstanceMaskRequest()
            try? vision.perform([fgSeg])
            if let result = fgSeg.results?.first, !result.allInstances.isEmpty {
                maskBuffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: vision)
            }
        }
        guard let buffer = maskBuffer else { throw BatchPrepError.missingMask }

        let rawMask = CIImage(cvPixelBuffer: buffer)
        let scaledMask = rawMask.transformed(by: CGAffineTransform(
            scaleX: CGFloat(image.width) / max(1, rawMask.extent.width),
            y: CGFloat(image.height) / max(1, rawMask.extent.height)
        ))
        let grow = scaledMask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 2.5])
        let shrink = scaledMask.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 2.5])
        let border = shrink.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: grow])
            .applyingFilter("CIMaskToAlpha").cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        let render = CIContext()
        guard let borderCG = render.createCGImage(border, from: CGRect(x: 0, y: 0, width: image.width, height: image.height)),
              let png = NSBitmapImageRep(cgImage: borderCG).representation(using: .png, properties: [:]),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.78])
        else { throw BatchPrepError.unreadable }

        let imageName = id + ".jpg"
        let maskName = id + "-outline.png"
        try jpeg.write(to: output.appendingPathComponent(imageName), options: .atomic)
        try png.write(to: output.appendingPathComponent(maskName), options: .atomic)

        let catalog = output.appendingPathComponent("Poses.json")
        var entries = (try? Data(contentsOf: catalog))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []

        var template: [String: Any] = [
            "id": id,
            "title": args[3],
            "category": args[4],
            "direction": args[5],
            "aspect": Double(image.width) / Double(image.height),
            "people": chosenPeople.map { ["joints": $0.joints.mapValues { ["x": $0.x, "y": $0.y] }] },
            "image": imageName,
            "mask": maskName,
            "sample": id.hasPrefix("sample-"),
            "tags": tags,
            "analysis": chosenAnalysis.rawValue
        ]
        if referenceOnly {
            template["referenceOnly"] = true
            template["visiblePeople"] = max(expected, 0)
        } else {
            template["visiblePeople"] = chosenPeople.count
        }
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
        let modeTag = referenceOnly ? "manual" : chosenAnalysis.rawValue
        print("\(id) · \(modeTag) · \(chosenPeople.count) 人 · 关键点 \(chosenPeople.map { $0.joints.count }) · \(image.width)×\(image.height)")
    }
}
