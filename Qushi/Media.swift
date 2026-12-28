import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Photos
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

enum PhotoResolution: String, CaseIterable, Identifiable {
    case standard = "标准"
    case maximum = "最高可用"
    var id: String { rawValue }
}

enum PhotoFormat: String, CaseIterable, Identifiable {
    case heif = "HEIF"
    case jpeg = "JPEG"
    var id: String { rawValue }
}

struct PhotoCapabilities {
    var standardMP = 0
    var maximumMP = 0
    var supportsHEIF = false
    var minimumExposure: Float = -2
    var maximumExposure: Float = 2
}

enum DateStampStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case appleMinimal = " 苹果极简"
    case appleFilm = " 苹果暖金"
    case retroLED = "复古数码管"

    var id: String { rawValue }
}

struct FilmRenderOptions: Equatable, Sendable {
    var intensity: Double = 1.0
    var dateStamp: Bool = false
    var dateStampStyle: DateStampStyle = .appleMinimal
    var date: Date = .now
    var lightWeight: Bool = false

    static let `default` = FilmRenderOptions()
}

enum Film: String, CaseIterable, Codable, Identifiable {
    case original = "原图"
    case night = "夜拍"
    case fujiCool = "富士冷蓝"
    case fujiNeg = "富士负片"
    case ccd = "冷调 CCD"
    case ccdWarm = "暖调 CCD"
    case ccdVivid = "明艳 CCD"
    case ccdRetro = "复古暖咖"
    case amber = "暖棕胶片"
    case mist = "柔光胶片"
    case cinema = "电影胶片"
    case mono = "黑白胶片"

    var id: String { rawValue }

    /// Automatic dual-body switch: daily modes use Cream White, CCD/Film modes use Retro CCD body.
    var isRetroBody: Bool {
        self != .original && self != .night
    }

    var shortCode: String {
        switch self {
        case .original: "STD"
        case .night: "NITE"
        case .fujiCool: "FJ-C"
        case .fujiNeg: "NC-4"
        case .ccd: "CCD-C"
        case .ccdWarm: "CCD-W"
        case .ccdVivid: "CCD-V"
        case .ccdRetro: "IXUS"
        case .amber: "GOLD"
        case .mist: "MIST"
        case .cinema: "CINE"
        case .mono: "MONO"
        }
    }

    func render(_ input: CIImage) -> CIImage {
        render(input, options: .default)
    }

    func render(_ input: CIImage, options: FilmRenderOptions) -> CIImage {
        let extent = input.extent
        let clampedIntensity = min(1.0, max(0.0, options.intensity))
        var result: CIImage

        if self == .original || clampedIntensity <= 0.001 {
            result = input
        } else {
            let styled = styledImage(input, lightWeight: options.lightWeight).cropped(to: extent)
            if clampedIntensity < 0.995 {
                result = input.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: styled,
                    kCIInputTimeKey: clampedIntensity
                ]).cropped(to: extent)
            } else {
                result = styled
            }
        }

        if options.dateStamp {
            result = RetroDateStamp.composite(onto: result, date: options.date, style: options.dateStampStyle)
        }
        return result.cropped(to: extent)
    }

    private func styledImage(_ input: CIImage, lightWeight: Bool) -> CIImage {
        let extent = input.extent
        switch self {
        case .original:
            return input
        case .night:
            return input.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": 0.62, "inputHighlightAmount": 0.93
            ]).applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": 0.018, "inputSharpness": 0.32
            ]).applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.92, kCIInputContrastKey: 1.01
            ])
        case .fujiCool:
            // Signature Fuji cool-blue daylight film look: clean cyan-blue shadows, crisp airy highlights.
            var img = input.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 7800, y: -14)
            ]).applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.91, kCIInputContrastKey: 1.08, kCIInputBrightnessKey: 0.025
            ]).applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": 0.22, "inputHighlightAmount": 0.92
            ])
            if !lightWeight {
                img = addSubtleBloom(img, radius: 6, intensity: 0.16)
                img = addFilmGrain(img, extent: extent, strength: 0.045)
            }
            return addVignette(img, intensity: 0.28, radius: 1.8)
        case .fujiNeg:
            // Classic Negative inspired: punchy contrast, warm skin highlights, rich green-teal shadows.
            var img = input.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5900, y: -12)
            ]).applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.96, kCIInputContrastKey: 1.18, kCIInputBrightnessKey: -0.01
            ]).applyingFilter("CIVibrance", parameters: [
                "inputAmount": 0.24
            ])
            if !lightWeight {
                img = addFilmGrain(img, extent: extent, strength: 0.055)
            }
            return addVignette(img, intensity: 0.42, radius: 1.7)
        case .ccd:
            var img = input.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.84, kCIInputContrastKey: 1.16, kCIInputBrightnessKey: 0.015
            ]).applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 8100, y: -9)
            ])
            if !lightWeight {
                img = addSubtleBloom(img, radius: 5.5, intensity: 0.18)
                img = addFilmGrain(img, extent: extent, strength: 0.05)
            }
            return addVignette(img, intensity: 0.34, radius: 1.75)
        case .ccdWarm:
            var img = input.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5300, y: 8)
            ]).applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.93, kCIInputContrastKey: 1.10, kCIInputBrightnessKey: 0.02
            ])
            if !lightWeight {
                img = addSubtleBloom(img, radius: 6, intensity: 0.20)
                img = addFilmGrain(img, extent: extent, strength: 0.048)
            }
            return addVignette(img, intensity: 0.32, radius: 1.8)
        case .ccdVivid:
            var img = input.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.43])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.09, kCIInputContrastKey: 1.13])
            if !lightWeight {
                img = addFilmGrain(img, extent: extent, strength: 0.04)
            }
            return addVignette(img, intensity: 0.24, radius: 1.9)
        case .ccdRetro:
            // Warm vintage coffee-toned compact CCD look with nostalgic softness.
            var img = input.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 4950, y: 12)
            ]).applyingFilter("CISepiaTone", parameters: [
                kCIInputIntensityKey: 0.14
            ]).applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.86, kCIInputContrastKey: 1.12, kCIInputBrightnessKey: 0.01
            ])
            if !lightWeight {
                img = addSubtleBloom(img, radius: 7, intensity: 0.22)
                img = addFilmGrain(img, extent: extent, strength: 0.065)
            }
            return addVignette(img, intensity: 0.48, radius: 1.65)
        case .amber:
            var img = input.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.21])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.90, kCIInputContrastKey: 1.07])
            if !lightWeight {
                img = addFilmGrain(img, extent: extent, strength: 0.05)
            }
            return addVignette(img, intensity: 0.35, radius: 1.8)
        case .mist:
            var img = input.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.75, kCIInputContrastKey: 0.86, kCIInputBrightnessKey: 0.04
            ])
            if !lightWeight {
                img = addSubtleBloom(img, radius: 10, intensity: 0.28)
                img = addFilmGrain(img, extent: extent, strength: 0.035)
            }
            return img
        case .cinema:
            var img = input.applyingFilter("CIPhotoEffectProcess")
                .applyingFilter("CIColorControls", parameters: [
                    kCIInputSaturationKey: 0.81, kCIInputContrastKey: 1.08
                ])
            if !lightWeight {
                img = addFilmGrain(img, extent: extent, strength: 0.055)
            }
            return addVignette(img, intensity: 0.45, radius: 1.7)
        case .mono:
            var img = input.applyingFilter("CIPhotoEffectNoir")
            if !lightWeight {
                img = addFilmGrain(img, extent: extent, strength: 0.065)
            }
            return addVignette(img, intensity: 0.40, radius: 1.75)
        }
    }

    private func addVignette(_ input: CIImage, intensity: Double, radius: Double) -> CIImage {
        input.applyingFilter("CIVignette", parameters: [
            kCIInputIntensityKey: intensity,
            kCIInputRadiusKey: radius
        ])
    }

    private func addSubtleBloom(_ input: CIImage, radius: Double, intensity: Double) -> CIImage {
        let extent = input.extent
        let scaledRadius = radius * max(1.0, Double(min(extent.width, extent.height)) / 1000.0)
        return input.clampedToExtent()
            .applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: min(28, scaledRadius),
                kCIInputIntensityKey: intensity
            ])
            .cropped(to: extent)
    }

    private func addFilmGrain(_ input: CIImage, extent: CGRect, strength: Double) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return input }
        let monochrome = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputGVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputBVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: strength)
        ]).cropped(to: extent)
        return monochrome.applyingFilter("CISoftLightBlendMode", parameters: [
            kCIInputBackgroundImageKey: input
        ]).cropped(to: extent)
    }
}

/// Pure CoreGraphics / CoreText date watermark renderer (cross-platform iOS & macOS).
/// Supports crisp Apple logo + date stamps and classic 7-segment retro CCD LED digits.
enum RetroDateStamp {
    static func label(for date: Date, style: DateStampStyle = .appleMinimal) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let fullYear = components.year ?? 2026
        let year = fullYear % 100
        let month = components.month ?? 1
        let day = components.day ?? 1
        switch style {
        case .appleMinimal:
            return String(format: "\u{F8FF}  |  %04d.%02d.%02d", fullYear, month, day)
        case .appleFilm:
            return String(format: "\u{F8FF}  %04d · %02d · %02d", fullYear, month, day)
        case .retroLED:
            return String(format: "'%02d %02d %02d", year, month, day)
        }
    }

    static func composite(onto image: CIImage, date: Date, style: DateStampStyle = .appleMinimal) -> CIImage {
        let extent = image.extent
        let shortSide = min(extent.width, extent.height)
        guard shortSide >= 120 else { return image }

        if style != .retroLED {
            return compositeAppleDate(onto: image, date: date, style: style)
        }

        let text = label(for: date, style: .retroLED)
        let digitHeight = max(14, round(shortSide * 0.036))
        let digitWidth = digitHeight * 0.56
        let thickness = max(1.6, digitHeight * 0.13)
        let spacing = digitHeight * 0.22
        let pad = digitHeight * 0.45

        var totalWidth: CGFloat = pad * 2
        for ch in text {
            if ch == " " { totalWidth += digitWidth * 0.55 }
            else if ch == "'" { totalWidth += digitWidth * 0.36 }
            else { totalWidth += digitWidth }
            totalWidth += spacing
        }
        let stampWidth = Int(ceil(totalWidth))
        let stampHeight = Int(ceil(digitHeight + pad * 2))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: stampWidth, height: stampHeight, bitsPerComponent: 8,
                                  bytesPerRow: stampWidth * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return image
        }

        // Flip into top-down coordinates for clean 7-segment geometry.
        ctx.translateBy(x: 0, y: CGFloat(stampHeight))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Draw warm amber glow pass, then crisp orange-red LED core pass.
        let passes: [(CGFloat, CGColor, CGFloat)] = [
            (thickness * 2.1, CGColor(srgbRed: 1.0, green: 0.45, blue: 0.08, alpha: 0.42), thickness * 0.9),
            (thickness, CGColor(srgbRed: 1.0, green: 0.39, blue: 0.14, alpha: 0.94), 0)
        ]

        for (width, color, blur) in passes {
            ctx.saveGState()
            if blur > 0 {
                ctx.setShadow(offset: .zero, blur: blur, color: color)
            }
            ctx.setStrokeColor(color)
            ctx.setFillColor(color)
            ctx.setLineWidth(width)

            var cursorX = pad
            let topY = pad
            for ch in text {
                if ch == " " {
                    cursorX += digitWidth * 0.55 + spacing
                    continue
                }
                if ch == "'" {
                    let x = cursorX + digitWidth * 0.18
                    ctx.move(to: CGPoint(x: x, y: topY))
                    ctx.addLine(to: CGPoint(x: x - digitWidth * 0.06, y: topY + digitHeight * 0.28))
                    ctx.strokePath()
                    cursorX += digitWidth * 0.36 + spacing
                    continue
                }
                if let digit = Int(String(ch)) {
                    drawSevenSegment(digit, in: CGRect(x: cursorX, y: topY, width: digitWidth, height: digitHeight), ctx: ctx)
                }
                cursorX += digitWidth + spacing
            }
            ctx.restoreGState()
        }

        guard let cgStamp = ctx.makeImage() else { return image }
        let marginX = max(14, shortSide * 0.045)
        let marginY = max(12, shortSide * 0.038)
        let stampCI = CIImage(cgImage: cgStamp).transformed(by: CGAffineTransform(
            translationX: extent.maxX - CGFloat(stampWidth) - marginX,
            y: extent.minY + marginY
        ))
        return stampCI.composited(over: image).cropped(to: extent)
    }

    private static func compositeAppleDate(onto image: CIImage, date: Date, style: DateStampStyle) -> CIImage {
        let extent = image.extent
        let shortSide = min(extent.width, extent.height)
        let text = label(for: date, style: style)
        let fontSize = max(14, round(shortSide * 0.032))
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)

        let textColor: CGColor = style == .appleMinimal
            ? CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.94)
            : CGColor(srgbRed: 1.0, green: 0.80, blue: 0.42, alpha: 0.95)
        let shadowColor: CGColor = style == .appleMinimal
            ? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.56)
            : CGColor(srgbRed: 0.65, green: 0.30, blue: 0.04, alpha: 0.62)

        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): textColor,
            NSAttributedString.Key(rawValue: kCTKernAttributeName as String): fontSize * 0.04
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textW = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let padX = fontSize * 0.6
        let padY = fontSize * 0.55
        let stampW = max(1, Int(ceil(textW + padX * 2)))
        let stampH = max(1, Int(ceil(ascent + descent + padY * 2)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: stampW, height: stampH, bitsPerComponent: 8,
                                  bytesPerRow: stampW * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return image
        }
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: max(3, fontSize * 0.24), color: shadowColor)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: padX, y: padY + descent)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        guard let cgStamp = ctx.makeImage() else { return image }
        let marginX = max(14, shortSide * 0.040)
        let marginY = max(12, shortSide * 0.034)
        let stampCI = CIImage(cgImage: cgStamp).transformed(by: CGAffineTransform(
            translationX: extent.maxX - CGFloat(stampW) - marginX,
            y: extent.minY + marginY
        ))
        return stampCI.composited(over: image).cropped(to: extent)
    }

    private static func drawSevenSegment(_ digit: Int, in rect: CGRect, ctx: CGContext) {
        // Segments: a(top), b(topRight), c(bottomRight), d(bottom), e(bottomLeft), f(topLeft), g(middle)
        let map: [Int: Set<Character>] = [
            0: ["a", "b", "c", "d", "e", "f"],
            1: ["b", "c"],
            2: ["a", "b", "g", "e", "d"],
            3: ["a", "b", "g", "c", "d"],
            4: ["f", "g", "b", "c"],
            5: ["a", "f", "g", "c", "d"],
            6: ["a", "f", "g", "e", "c", "d"],
            7: ["a", "b", "c"],
            8: ["a", "b", "c", "d", "e", "f", "g"],
            9: ["a", "b", "c", "d", "f", "g"]
        ]
        guard let segments = map[digit] else { return }
        let inset = rect.width * 0.08
        let l = rect.minX + inset
        let r = rect.maxX - inset
        let t = rect.minY + inset
        let m = rect.midY
        let b = rect.maxY - inset
        let gap = rect.width * 0.09

        func stroke(_ p1: CGPoint, _ p2: CGPoint) {
            ctx.move(to: p1)
            ctx.addLine(to: p2)
            ctx.strokePath()
        }

        if segments.contains("a") { stroke(CGPoint(x: l + gap, y: t), CGPoint(x: r - gap, y: t)) }
        if segments.contains("b") { stroke(CGPoint(x: r, y: t + gap), CGPoint(x: r, y: m - gap)) }
        if segments.contains("c") { stroke(CGPoint(x: r, y: m + gap), CGPoint(x: r, y: b - gap)) }
        if segments.contains("d") { stroke(CGPoint(x: l + gap, y: b), CGPoint(x: r - gap, y: b)) }
        if segments.contains("e") { stroke(CGPoint(x: l, y: m + gap), CGPoint(x: l, y: b - gap)) }
        if segments.contains("f") { stroke(CGPoint(x: l, y: t + gap), CGPoint(x: l, y: m - gap)) }
        if segments.contains("g") { stroke(CGPoint(x: l + gap, y: m), CGPoint(x: r - gap, y: m)) }
    }
}

struct PhotoCapture {
    var data: Data
    var movie: URL?
    let film: Film
    let aspect: CGFloat?
    var intensity: Double = 1.0
    var dateStamp: Bool = false
    var dateStampStyle: DateStampStyle = .appleMinimal
    var frameStyle: PhotoFrameStyle = .none
    var captureDate: Date = .now

    var renderOptions: FilmRenderOptions {
        FilmRenderOptions(intensity: intensity, dateStamp: dateStamp, dateStampStyle: dateStampStyle,
                          date: captureDate, lightWeight: false)
    }

    func removeTemporaryFiles() {
        if let movie { try? FileManager.default.removeItem(at: movie) }
    }
}

enum CameraProblem: LocalizedError {
    case unavailable
    case denied
    case saveDenied
    case unsupportedLive
    case processing
    case originalSaved(Error)

    var errorDescription: String? {
        switch self {
        case .unavailable: "当前设备没有可用的相机。"
        case .denied: "请在系统设置中允许乐拍访问相机。"
        case .saveDenied: "请在系统设置中允许乐拍保存到相册。"
        case .unsupportedLive: "当前镜头或拍摄配置不支持实况照片。"
        case .processing: "媒体处理未完成，请重试。"
        case .originalSaved: "滤镜处理未完成，原始文件已保存在相册。"
        }
    }
}

enum MediaLibrary {
    static let context = CIContext()
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // The crop is defined relative to the oriented image and matches the viewfinder's centered aspect fill.
    static func centeredCrop(_ image: CIImage, aspect: CGFloat?) -> CIImage {
        guard let aspect, aspect > 0 else { return image }
        let e = image.extent
        let width = floor(min(e.width, e.height * aspect))
        let height = floor(min(e.height, e.width / aspect))
        guard width >= 1, height >= 1 else { return image }
        return image.cropped(to: CGRect(x: floor(e.midX - width / 2), y: floor(e.midY - height / 2),
                                        width: width, height: height).intersection(e))
    }

    @discardableResult
    static func save(_ capture: PhotoCapture) async throws -> String {
        let needsLiveEdit = capture.movie != nil && (capture.film != .original || capture.dateStamp)
        let access: PHAccessLevel = needsLiveEdit ? .readWrite : .addOnly
        let status = await PHPhotoLibrary.requestAuthorization(for: access)
        guard status == .authorized || status == .limited else { throw CameraProblem.saveDenied }
        let bytes = try renderedPhoto(capture)
        let identifier = try await insertPhoto(bytes, movie: capture.movie)
        if needsLiveEdit {
            do {
                let liveOptions = FilmRenderOptions(intensity: capture.intensity, dateStamp: capture.dateStamp,
                                                    dateStampStyle: capture.dateStampStyle,
                                                    date: capture.captureDate, lightWeight: true)
                try await editLive(identifier: identifier, film: capture.film, options: liveOptions)
            } catch {
                throw CameraProblem.originalSaved(error)
            }
        }
        return identifier
    }

    @discardableResult
    static func saveStillImageData(_ data: Data) async throws -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw CameraProblem.saveDenied }
        return try await insertPhoto(data, movie: nil)
    }

    // Preserve the native capture byte-for-byte whenever no processing is needed.
    static func renderedPhoto(_ capture: PhotoCapture) throws -> Data {
        let needsFrame = capture.movie == nil && capture.frameStyle != .none
        guard capture.movie == nil && (capture.film != .original || capture.aspect != nil || capture.dateStamp || needsFrame) else {
            return capture.data
        }
        guard let source = CGImageSourceCreateWithData(capture.data as CFData, nil),
              let input = CIImage(data: capture.data, options: [.applyOrientationProperty: true]) else {
            throw CameraProblem.processing
        }
        let cropped = centeredCrop(input, aspect: capture.aspect)
        if capture.film == .original && !capture.dateStamp && !needsFrame && cropped.extent == input.extent {
            return capture.data
        }
        let upright = cropped.transformed(by: CGAffineTransform(translationX: -cropped.extent.minX,
                                                                 y: -cropped.extent.minY))
        var image = capture.film.render(upright, options: capture.renderOptions).cropped(to: upright.extent)
        if needsFrame, let baseCG = context.createCGImage(image, from: image.extent) {
            let exif = PhotoExifSummary.extract(from: capture.data, filmName: capture.film.rawValue,
                                                captureDate: capture.captureDate)
            if let framedCG = ExifWatermarkRenderer.render(cgImage: baseCG, exif: exif, style: capture.frameStyle) {
                image = CIImage(cgImage: framedCG)
            }
        }
        var metadata = input.properties
        metadata[kCGImagePropertyOrientation as String] = 1
        metadata[kCGImagePropertyPixelWidth as String] = Int(image.extent.width)
        metadata[kCGImagePropertyPixelHeight as String] = Int(image.extent.height)
        if var exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = Int(image.extent.width)
            exif[kCGImagePropertyExifPixelYDimension as String] = Int(image.extent.height)
            metadata[kCGImagePropertyExifDictionary as String] = exif
        }
        if var tiff = metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            metadata[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        let output = image.settingProperties(metadata)
        let space = input.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? colorSpace
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.96
        ]
        let sourceType = CGImageSourceGetType(source) as String?
        let isHEIF = sourceType == UTType.heic.identifier || sourceType == UTType.heif.identifier
        let bytes = isHEIF
            ? context.heifRepresentation(of: output, format: .RGBA8, colorSpace: space, options: options)
            : context.jpegRepresentation(of: output, colorSpace: space, options: options)
        guard let bytes else { throw CameraProblem.processing }
        return bytes
    }

    static func reviewPhoto(_ capture: PhotoCapture) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(capture.data as CFData, nil),
              let still = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1400
              ] as CFDictionary) else { return nil }
        let cropped = centeredCrop(CIImage(cgImage: still), aspect: capture.aspect)
        return context.createCGImage(capture.film.render(cropped, options: capture.renderOptions), from: cropped.extent)
    }

    static func reviewVideo(_ url: URL, film: Film, options: FilmRenderOptions = .default) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1200, height: 1200)
        guard let snapshot = try? await generator.image(at: .zero) else { return nil }
        let actual = CIImage(cgImage: snapshot.image)
        return context.createCGImage(film.render(actual, options: options), from: actual.extent)
    }

    private static func insertPhoto(_ data: Data, movie: URL?) async throws -> String {
        // The change closure runs on PhotoKit's serial queue before the completion handler.
        final class Identifier { var value = "" }
        let identifier = Identifier()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
            if let movie { request.addResource(with: .pairedVideo, fileURL: movie, options: nil) }
            identifier.value = request.placeholderForCreatedAsset?.localIdentifier ?? ""
        }
        return identifier.value
    }

    private static func editLive(identifier: String, film: Film, options: FilmRenderOptions = .default) async throws {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            throw CameraProblem.processing
        }
        let input: PHContentEditingInput = try await withCheckedThrowingContinuation { continuation in
            asset.requestContentEditingInput(with: nil) { input, _ in
                if let input { continuation.resume(returning: input) }
                else { continuation.resume(throwing: CameraProblem.processing) }
            }
        }
        guard let editor = PHLivePhotoEditingContext(livePhotoEditingInput: input) else {
            throw CameraProblem.processing
        }
        let output = PHContentEditingOutput(contentEditingInput: input)
        if let data = film.rawValue.data(using: .utf8) {
            output.adjustmentData = PHAdjustmentData(formatIdentifier: "studio.aceskills.qushi.film",
                                                     formatVersion: "1", data: data)
        }
        editor.frameProcessor = { frame, _ in
            film.render(frame.image, options: options).cropped(to: frame.image.extent)
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            editor.saveLivePhoto(to: output, options: nil) { success, error in
                if success { continuation.resume() }
                else { continuation.resume(throwing: error ?? CameraProblem.processing) }
            }
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: asset).contentEditingOutput = output
        }
    }

    @discardableResult
    static func saveVideo(_ recorded: URL, film: Film, options: FilmRenderOptions = .default) async throws -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw CameraProblem.saveDenied }
        if film == .original && !options.dateStamp {
            return try await insertVideo(recorded)
        }
        let filtered = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: filtered) }
        do {
            var videoOptions = options
            videoOptions.lightWeight = true
            try await writeFilteredVideo(from: recorded, to: filtered, film: film, options: videoOptions)
        } catch {
            _ = try await insertVideo(recorded)
            throw CameraProblem.originalSaved(error)
        }
        return try await insertVideo(filtered)
    }

    static func writeFilteredVideo(from recorded: URL, to output: URL, film: Film,
                                   options: FilmRenderOptions = .default) async throws {
        let asset = AVURLAsset(url: recorded)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw CameraProblem.processing
        }
        exporter.videoComposition = try await AVMutableVideoComposition.videoComposition(
            with: asset, applyingCIFiltersWithHandler: { request in
                let extent = request.sourceImage.extent
                let image = film.render(request.sourceImage.clampedToExtent(), options: options).cropped(to: extent)
                request.finish(with: image, context: context)
            }
        )
        if #available(iOS 18, macOS 15, *) {
            try await exporter.export(to: output, as: .mov)
        } else {
            exporter.outputURL = output
            exporter.outputFileType = .mov
            await exporter.export()
            guard exporter.status == .completed else {
                throw exporter.error ?? CameraProblem.processing
            }
        }
    }

    private static func insertVideo(_ url: URL) async throws -> String {
        final class Identifier { var value = "" }
        let identifier = Identifier()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .video, fileURL: url, options: nil)
            identifier.value = request.placeholderForCreatedAsset?.localIdentifier ?? ""
        }
        return identifier.value
    }

    static func temporaryMovie() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    }
}
