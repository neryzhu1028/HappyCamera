import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Foundation

@main struct MediaChecks {
    static func main() async throws {
        let url = URL(fileURLWithPath: "Qushi/Resources/sample-01.jpg")
        guard let source = CIImage(contentsOf: url) else { throw CameraProblem.processing }
        let cropped = MediaLibrary.centeredCrop(source, aspect: 1)
        precondition(cropped.extent.width == cropped.extent.height)
        precondition(abs(cropped.extent.midX - source.extent.midX) <= 1 &&
                     abs(cropped.extent.midY - source.extent.midY) <= 1)
        func jpeg(_ film: Film) throws -> Data {
            let image = film.render(source).cropped(to: source.extent)
            guard let bytes = MediaLibrary.context.jpegRepresentation(
                of: image, colorSpace: MediaLibrary.colorSpace, options: [:]
            ) else { throw CameraProblem.processing }
            return bytes
        }
        let exports = try Set(Film.allCases.map(jpeg))
        precondition(exports.count == Film.allCases.count)
        let capture = PhotoCapture(data: try Data(contentsOf: url), movie: nil, film: .ccd, aspect: 1)
        let processed = try MediaLibrary.renderedPhoto(capture)
        let resultSource = CGImageSourceCreateWithData(processed as CFData, nil)!
        precondition(CGImageSourceGetType(resultSource) as String? == UTType.jpeg.identifier)
        let originalBytes = try Data(contentsOf: url)
        let nativeCapture = PhotoCapture(data: originalBytes, movie: nil, film: .original, aspect: nil)
        let untouched = try MediaLibrary.renderedPhoto(nativeCapture)
        precondition(untouched == originalBytes)
        if let heif = MediaLibrary.context.heifRepresentation(of: source, format: .RGBA8,
                                                              colorSpace: MediaLibrary.colorSpace, options: [:]) {
            let filtered = try MediaLibrary.renderedPhoto(PhotoCapture(data: heif, movie: nil, film: .mist, aspect: 1))
            let heifSource = CGImageSourceCreateWithData(filtered as CFData, nil)!
            let format = CGImageSourceGetType(heifSource) as String?
            precondition(format == UTType.heic.identifier || format == UTType.heif.identifier)
            print("HEIF 滤镜编码检查通过。")
        }
        let recent = MediaLibrary.reviewPhoto(capture)
        precondition(recent != nil && recent?.width == recent?.height)

        // Verify intensity blending and retro date stamp rendering.
        let halfBlend = Film.fujiCool.render(source, options: FilmRenderOptions(intensity: 0.5, dateStamp: false))
        let fullBlend = Film.fujiCool.render(source, options: FilmRenderOptions(intensity: 1.0, dateStamp: false))
        let stamped = Film.fujiCool.render(source, options: FilmRenderOptions(intensity: 1.0, dateStamp: true))
        let halfData = MediaLibrary.context.jpegRepresentation(of: halfBlend, colorSpace: MediaLibrary.colorSpace, options: [:])
        let fullData = MediaLibrary.context.jpegRepresentation(of: fullBlend, colorSpace: MediaLibrary.colorSpace, options: [:])
        let stampedData = MediaLibrary.context.jpegRepresentation(of: stamped, colorSpace: MediaLibrary.colorSpace, options: [:])
        precondition(halfData != nil && fullData != nil && stampedData != nil)
        precondition(halfData != fullData && fullData != stampedData)
        precondition(RetroDateStamp.label(for: Date(timeIntervalSince1970: 1797755467), style: .appleMinimal).hasPrefix("\u{F8FF}"))
        precondition(RetroDateStamp.label(for: Date(timeIntervalSince1970: 1797755467), style: .retroLED).hasPrefix("'"))
        precondition(!Film.original.isRetroBody && !Film.night.isRetroBody && Film.fujiCool.isRetroBody && Film.ccdRetro.isRetroBody)
        if let inputPath = CommandLine.arguments.dropFirst().first {
            let sourceURL = URL(fileURLWithPath: inputPath)
            let outputURL = MediaLibrary.temporaryMovie()
            defer { try? FileManager.default.removeItem(at: outputURL) }
            try await MediaLibrary.writeFilteredVideo(from: sourceURL, to: outputURL, film: .amber)
            let input = AVURLAsset(url: sourceURL)
            let output = AVURLAsset(url: outputURL)
            let before = try await input.load(.duration)
            let after = try await output.load(.duration)
            let video = try await output.loadTracks(withMediaType: .video)
            let audio = try await output.loadTracks(withMediaType: .audio)
            precondition(!video.isEmpty && !audio.isEmpty)
            precondition(abs(before.seconds - after.seconds) < 0.12)
            let point = CMTime(seconds: 0.5, preferredTimescale: 600)
            let original = try await AVAssetImageGenerator(asset: input).image(at: point).image
            let filtered = try await AVAssetImageGenerator(asset: output).image(at: point).image
            precondition(original.width == filtered.width && original.height == filtered.height)
            precondition(original.dataProvider?.data != filtered.dataProvider?.data)
            let review = await MediaLibrary.reviewVideo(sourceURL, film: .amber)
            precondition(review != nil && review?.width == filtered.width && review?.height == filtered.height)
            print("录像滤镜检查通过。画面调色后保留分辨率、时长与音轨。")
        }
        print("成片处理检查通过。居中裁切和\(Film.allCases.count) 种色彩模式均可导出。")
    }
}
