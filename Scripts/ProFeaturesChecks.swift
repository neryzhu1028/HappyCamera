import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision

@main
struct ProFeaturesChecks {
    static func main() throws {
        // 1. LevelGeometry checks (portrait, landscape, tilt, low-angle long legs, flat-lay hide)
        let upright = LevelGeometry.evaluate(gx: 0.0, gy: -1.0, gz: 0.0, orientation: .portrait, wasLevel: false, fullBodyPoseActive: true)
        precondition(upright.isActive && upright.isLevel && abs(upright.rollDegrees) < 0.1 && upright.pitchHint == .neutral,
                     "Upright portrait should be level and active")

        let tilted = LevelGeometry.evaluate(gx: 0.1736, gy: -0.9848, gz: 0.0, orientation: .portrait, wasLevel: false, fullBodyPoseActive: false)
        precondition(tilted.isActive && !tilted.isLevel && abs(tilted.rollDegrees - 10.0) < 0.5,
                     "10-degree roll should report tilted")

        let landscapeLevel = LevelGeometry.evaluate(gx: 1.0, gy: 0.0, gz: 0.0, orientation: .landscapeRight, wasLevel: false, fullBodyPoseActive: false)
        precondition(landscapeLevel.isActive && landscapeLevel.isLevel && abs(landscapeLevel.rollDegrees) < 0.2,
                     "LandscapeRight level should be 0 degrees")

        let flatLay = LevelGeometry.evaluate(gx: 0.0, gy: -0.1, gz: -0.99, orientation: .portrait, wasLevel: true, fullBodyPoseActive: true)
        precondition(!flatLay.isActive, "Overhead flat-lay should automatically hide horizon level")

        let tiltDownBad = LevelGeometry.evaluate(gx: 0.0, gy: -0.96, gz: -0.22, orientation: .portrait, wasLevel: true, fullBodyPoseActive: true)
        precondition(tiltDownBad.pitchHint == .tiltUpForLongLegs, "Downward full-body shot should advise tilting up")

        let lowAngleGood = LevelGeometry.evaluate(gx: 0.0, gy: -0.98, gz: 0.18, orientation: .portrait, wasLevel: true, fullBodyPoseActive: true)
        precondition(lowAngleGood.pitchHint == .idealLowAngle, "Low-angle full-body shot (+10 deg) should show ideal hint")

        // 2. FaceExpressionAnalyzer & SmileShutterGate checks
        let portraitURL = URL(fileURLWithPath: "Qushi/Resources/sample-01.jpg")
        guard let src = CGImageSourceCreateWithURL(portraitURL as CFURL, nil),
              let portraitCG = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            fatalError("Missing sample-01.jpg")
        }
        let faceState = FaceExpressionAnalyzer.inspectCapturedImage(portraitCG)
        precondition(faceState.faceCount >= 1 && faceState.allEyesOpen,
                     "Expected open-eye face detection on sample-01.jpg, got \(faceState)")

        var smileGate = SmileShutterGate(requiredFrames: 2)
        let smilingOpen = FaceExpressionState(faceCount: 1, allEyesOpen: true, smilingCount: 1, averageSmileScore: 0.72)
        let smilingClosed = FaceExpressionState(faceCount: 1, allEyesOpen: false, smilingCount: 1, averageSmileScore: 0.72)
        precondition(!smileGate.observe(smilingOpen), "First smile frame should wait for confirmation")
        precondition(!smileGate.observe(smilingClosed), "Closed eye must reset smile gate")
        precondition(!smileGate.observe(smilingOpen), "Reset gate should need 2 fresh frames")
        precondition(smileGate.observe(smilingOpen), "Second consecutive open-eye smile should fire")

        // 3. All 13 AI scene recipes map to valid Film raw values
        let validFilms = Set(Film.allCases.map(\.rawValue))
        for scene in PoseScene.aiScenes {
            let recipe = AISceneRecipe.forScene(scene)
            precondition(validFilms.contains(recipe.filmRawValue),
                         "Invalid film '\(recipe.filmRawValue)' in recipe for \(scene.rawValue)")
            precondition(["0.5", "1", "2", "4", "8"].contains(recipe.preferredZoom),
                         "Invalid zoom '\(recipe.preferredZoom)' in recipe for \(scene.rawValue)")
        }

        // 4. All 3 DateStampStyle (including  Apple logo) & all 4 EXIF PhotoFrameStyle renders
        let baseCI = CIImage(cgImage: portraitCG)
        let ctx = CIContext()
        for stampStyle in DateStampStyle.allCases {
            let label = RetroDateStamp.label(for: .now, style: stampStyle)
            if stampStyle != .retroLED {
                precondition(label.contains("\u{F8FF}"), "Apple date stamp style must include Apple glyph")
            }
            let out = Film.fujiCool.render(baseCI, options: FilmRenderOptions(
                intensity: 1.0, dateStamp: true, dateStampStyle: stampStyle, date: .now, lightWeight: false
            ))
            guard let cg = ctx.createCGImage(out, from: out.extent) else {
                fatalError("Failed to render date stamp style \(stampStyle.rawValue)")
            }
            precondition(cg.width == portraitCG.width && cg.height == portraitCG.height)
        }

        let sampleExif = PhotoExifSummary(
            model: "iPhone 17 Pro Max",
            focalLength: "48mm",
            aperture: "f/1.78",
            shutterSpeed: "1/125s",
            iso: "ISO 64",
            filmName: "富士冷蓝",
            dateText: "2026.12.20"
        )
        for frameStyle in PhotoFrameStyle.allCases where frameStyle != .none {
            guard let framed = ExifWatermarkRenderer.render(cgImage: portraitCG, exif: sampleExif, style: frameStyle, maxDimension: 4096),
                  let jpg = ExifWatermarkRenderer.encodeJPEG(framed), jpg.count > 10_000 else {
                fatalError("Failed to render EXIF frame style \(frameStyle.rawValue)")
            }
            if frameStyle == .overlayStamp {
                precondition(framed.width == portraitCG.width && framed.height == portraitCG.height)
            } else {
                precondition(framed.width > portraitCG.width && framed.height > portraitCG.height,
                             "Bordered EXIF frame \(frameStyle.rawValue) should expand canvas")
            }
        }

        print("v0.6.0 进阶功能检查通过。陀螺仪水平/仰拍、闭眼与微笑闸门、13 类 AI 配方、 苹果日期水印及 4 款 EXIF 摄影边框均验证通过。")
    }
}
