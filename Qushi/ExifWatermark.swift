import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PhotoFrameStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case none = "原图"
    case minimalWhite = "极简白边"
    case filmBlack = "胶片黑边"
    case polaroid = "拍立得"
    case overlayStamp = "透明浮印"

    var id: String { rawValue }
}

struct PhotoExifSummary: Equatable, Sendable {
    let model: String
    let focalLength: String
    let aperture: String
    let shutterSpeed: String
    let iso: String
    let filmName: String
    let dateText: String

    var parameterLine: String {
        [focalLength, aperture, shutterSpeed, iso].filter { !$0.isEmpty }.joined(separator: "  ")
    }

    var compactSubtitle: String {
        let base = parameterLine.isEmpty ? model : parameterLine
        return "\(base) · \(dateText)"
    }

    static func extract(from data: Data, filmName: String, captureDate: Date = .now) -> PhotoExifSummary {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy.MM.dd"
        let dateText = formatter.string(from: captureDate)

        var model = "iPhone"
        var focal = ""
        var aperture = ""
        var shutter = ""
        var iso = ""

        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            if let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
               let rawModel = tiff[kCGImagePropertyTIFFModel as String] as? String,
               !rawModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
                if let fl35 = exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? Double, fl35 > 0 {
                    focal = "\(Int(fl35.rounded()))mm"
                } else if let fl = exif[kCGImagePropertyExifFocalLength as String] as? Double, fl > 0 {
                    focal = String(format: "%.1fmm", locale: Locale(identifier: "en_US_POSIX"), fl)
                }
                if let fnum = exif[kCGImagePropertyExifFNumber as String] as? Double, fnum > 0 {
                    let formatted = fnum == floor(fnum)
                        ? String(format: "f/%.0f", locale: Locale(identifier: "en_US_POSIX"), fnum)
                        : String(format: "f/%.2g", locale: Locale(identifier: "en_US_POSIX"), fnum)
                    aperture = formatted
                }
                if let exp = exif[kCGImagePropertyExifExposureTime as String] as? Double, exp > 0 {
                    if exp >= 0.5 {
                        shutter = String(format: "%.1fs", locale: Locale(identifier: "en_US_POSIX"), exp)
                    } else {
                        let denom = max(1, Int((1.0 / exp).rounded()))
                        shutter = "1/\(denom)s"
                    }
                }
                if let isoList = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber],
                   let firstISO = isoList.first?.intValue, firstISO > 0 {
                    iso = "ISO \(firstISO)"
                } else if let isoVal = exif[kCGImagePropertyExifISOSpeedRatings as String] as? Int, isoVal > 0 {
                    iso = "ISO \(isoVal)"
                }
            }
        }

        return PhotoExifSummary(
            model: model,
            focalLength: focal,
            aperture: aperture,
            shutterSpeed: shutter,
            iso: iso,
            filmName: filmName,
            dateText: dateText
        )
    }
}

enum ExifWatermarkRenderer {
    static let appleLogoGlyph = "\u{F8FF}"

    /// Renders a high-aesthetic photography frame or translucent EXIF stamp onto the given CGImage.
    /// Caps output long side at `maxDimension` to protect memory on 48MP captures.
    static func render(
        cgImage: CGImage,
        exif: PhotoExifSummary,
        style: PhotoFrameStyle,
        maxDimension: CGFloat = 4096
    ) -> CGImage? {
        guard style != .none else { return cgImage }

        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        guard srcW > 0, srcH > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(srcW, srcH))
        let photoW = floor(srcW * scale)
        let photoH = floor(srcH * scale)
        let shortSide = min(photoW, photoH)

        if style == .overlayStamp {
            return renderOverlayStamp(cgImage: cgImage, width: Int(photoW), height: Int(photoH), exif: exif)
        }

        let sidePad: CGFloat
        let topPad: CGFloat
        let bottomBand: CGFloat
        let bgColor: CGColor
        let primaryText: CGColor
        let secondaryText: CGColor
        let accentDot: CGColor

        switch style {
        case .minimalWhite:
            sidePad = round(shortSide * 0.032)
            topPad = sidePad
            bottomBand = round(shortSide * 0.145)
            bgColor = CGColor(srgbRed: 0.992, green: 0.988, blue: 0.980, alpha: 1)
            primaryText = CGColor(srgbRed: 0.11, green: 0.11, blue: 0.11, alpha: 1)
            secondaryText = CGColor(srgbRed: 0.44, green: 0.44, blue: 0.45, alpha: 1)
            accentDot = CGColor(srgbRed: 0.86, green: 0.18, blue: 0.16, alpha: 1)
        case .filmBlack:
            sidePad = round(shortSide * 0.036)
            topPad = sidePad
            bottomBand = round(shortSide * 0.15)
            bgColor = CGColor(srgbRed: 0.075, green: 0.073, blue: 0.070, alpha: 1)
            primaryText = CGColor(srgbRed: 0.96, green: 0.94, blue: 0.90, alpha: 1)
            secondaryText = CGColor(srgbRed: 0.86, green: 0.62, blue: 0.30, alpha: 0.95)
            accentDot = CGColor(srgbRed: 0.95, green: 0.61, blue: 0.22, alpha: 1)
        case .polaroid:
            sidePad = round(shortSide * 0.056)
            topPad = round(shortSide * 0.056)
            bottomBand = round(shortSide * 0.22)
            bgColor = CGColor(srgbRed: 0.976, green: 0.966, blue: 0.942, alpha: 1)
            primaryText = CGColor(srgbRed: 0.14, green: 0.13, blue: 0.12, alpha: 1)
            secondaryText = CGColor(srgbRed: 0.45, green: 0.42, blue: 0.38, alpha: 1)
            accentDot = CGColor(srgbRed: 0.95, green: 0.71, blue: 0.20, alpha: 1)
        case .none, .overlayStamp:
            return cgImage
        }

        let canvasW = Int(photoW + sidePad * 2)
        let canvasH = Int(photoH + topPad + bottomBand)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: canvasW, height: canvasH, bitsPerComponent: 8,
                                  bytesPerRow: canvasW * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.setFillColor(bgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        // CoreGraphics origin is bottom-left: photo sits above bottomBand.
        let photoRect = CGRect(x: sidePad, y: bottomBand, width: photoW, height: photoH)
        ctx.draw(cgImage, in: photoRect)

        // Subtle hairline border around the photo on light frames.
        if style != .filmBlack {
            ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07))
            ctx.setLineWidth(max(1, shortSide * 0.0014))
            ctx.stroke(photoRect)
        }

        let bandCenterY = bottomBand * 0.5
        let titleSize = max(13, shortSide * (style == .polaroid ? 0.032 : 0.028))
        let subSize = max(10, shortSide * 0.019)
        let paramSize = max(11, shortSide * 0.022)

        if style == .polaroid {
            // Centered editorial Polaroid layout
            let headline = "\(appleLogoGlyph) \(exif.model)  ·  \(exif.filmName)"
            drawCenteredText(headline, centerX: CGFloat(canvasW) * 0.5, baselineY: bandCenterY + titleSize * 0.35,
                             fontSize: titleSize, weight: .semibold, monospaced: false, color: primaryText, in: ctx)
            let detail = exif.parameterLine.isEmpty ? exif.dateText : "\(exif.parameterLine)   |   \(exif.dateText)"
            drawCenteredText(detail, centerX: CGFloat(canvasW) * 0.5, baselineY: bandCenterY - subSize * 1.15,
                             fontSize: subSize, weight: .medium, monospaced: true, color: secondaryText, in: ctx)
        } else {
            // Left:  + iPhone Model (top) & Film / Date (bottom)
            let leftX = sidePad + shortSide * 0.008
            let rightX = CGFloat(canvasW) - sidePad - shortSide * 0.008

            let brandLine = "\(appleLogoGlyph) \(exif.model)"
            drawLeftText(brandLine, x: leftX, baselineY: bandCenterY + subSize * 0.38,
                         fontSize: titleSize, weight: .semibold, monospaced: false, color: primaryText, in: ctx)

            let subLeft = exif.filmName.isEmpty ? exif.dateText : "\(exif.filmName)  ·  \(exif.dateText)"
            drawLeftText(subLeft, x: leftX, baselineY: bandCenterY - subSize * 1.15,
                         fontSize: subSize, weight: .regular, monospaced: false, color: secondaryText, in: ctx)

            // Right: Accent dot + divider + crisp EXIF metrics
            let params = exif.parameterLine.isEmpty ? "SHOT ON IPHONE" : exif.parameterLine
            let paramWidth = measureText(params, fontSize: paramSize, weight: .semibold, monospaced: true)
            drawRightText(params, rightX: rightX, baselineY: bandCenterY + subSize * 0.38,
                          fontSize: paramSize, weight: .semibold, monospaced: true, color: primaryText, in: ctx)
            drawRightText(exif.dateText, rightX: rightX, baselineY: bandCenterY - subSize * 1.15,
                          fontSize: subSize, weight: .medium, monospaced: true, color: secondaryText, in: ctx)

            // Elegant signature dot + subtle vertical separator beside EXIF parameters
            let dotRadius = max(3.0, shortSide * 0.0075)
            let sepX = rightX - paramWidth - shortSide * 0.022
            if sepX > leftX + shortSide * 0.36 {
                ctx.setStrokeColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 0.28))
                ctx.setLineWidth(max(1, shortSide * 0.0018))
                ctx.move(to: CGPoint(x: sepX, y: bandCenterY - bottomBand * 0.24))
                ctx.addLine(to: CGPoint(x: sepX, y: bandCenterY + bottomBand * 0.24))
                ctx.strokePath()

                let dotCenter = CGPoint(x: sepX - shortSide * 0.024, y: bandCenterY)
                ctx.setFillColor(accentDot)
                ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotRadius, y: dotCenter.y - dotRadius,
                                           width: dotRadius * 2, height: dotRadius * 2))
            }
        }

        return ctx.makeImage()
    }

    private static func renderOverlayStamp(cgImage: CGImage, width: Int, height: Int, exif: PhotoExifSummary) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let shortSide = CGFloat(min(width, height))
        let marginX = max(18, shortSide * 0.042)
        let marginY = max(16, shortSide * 0.036)
        let titleSize = max(13, shortSide * 0.026)
        let subSize = max(10, shortSide * 0.019)

        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95)
        let softWhite = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.80)
        let shadow = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.58)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: max(4, shortSide * 0.008), color: shadow)
        let topLine = "\(appleLogoGlyph) \(exif.model)  |  \(exif.dateText)"
        let bottomLine = exif.parameterLine.isEmpty ? exif.filmName : "\(exif.parameterLine)  ·  \(exif.filmName)"
        drawRightText(topLine, rightX: CGFloat(width) - marginX, baselineY: marginY + subSize * 1.45,
                      fontSize: titleSize, weight: .semibold, monospaced: false, color: white, in: ctx)
        drawRightText(bottomLine, rightX: CGFloat(width) - marginX, baselineY: marginY,
                      fontSize: subSize, weight: .medium, monospaced: true, color: softWhite, in: ctx)
        ctx.restoreGState()
        return ctx.makeImage()
    }

    static func encodeJPEG(_ cgImage: CGImage, quality: CGFloat = 0.94) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    // MARK: - CoreText Helpers (Cross-platform macOS & iOS)

    enum FontWeight { case regular, medium, semibold }

    private static func makeFont(size: CGFloat, weight: FontWeight, monospaced: Bool) -> CTFont {
        let baseName: CFString = monospaced ? "Menlo-Regular" as CFString : "HelveticaNeue" as CFString
        if !monospaced {
            let uiType: CTFontUIFontType = weight == .semibold ? .emphasizedSystem : .system
            return CTFontCreateUIFontForLanguage(uiType, size, nil) ?? CTFontCreateWithName(baseName, size, nil)
        }
        let uiFont = CTFontCreateUIFontForLanguage(weight == .semibold ? .emphasizedSystem : .system, size, nil)
        if let uiFont {
            let desc = CTFontCopyFontDescriptor(uiFont)
            let monoTraits: [CFString: Any] = [
                kCTFontSymbolicTrait: CTFontSymbolicTraits.monoSpaceTrait.rawValue
            ]
            let monoDesc = CTFontDescriptorCreateCopyWithAttributes(desc, [kCTFontTraitsAttribute: monoTraits] as CFDictionary)
            return CTFontCreateWithFontDescriptor(monoDesc, size, nil)
        }
        return CTFontCreateWithName(baseName, size, nil)
    }

    private static func makeLine(_ text: String, fontSize: CGFloat, weight: FontWeight, monospaced: Bool, color: CGColor) -> CTLine {
        let font = makeFont(size: fontSize, weight: weight, monospaced: monospaced)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        return CTLineCreateWithAttributedString(attrStr)
    }

    private static func measureText(_ text: String, fontSize: CGFloat, weight: FontWeight, monospaced: Bool) -> CGFloat {
        let line = makeLine(text, fontSize: fontSize, weight: weight, monospaced: monospaced,
                            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private static func drawLeftText(_ text: String, x: CGFloat, baselineY: CGFloat, fontSize: CGFloat,
                                     weight: FontWeight, monospaced: Bool, color: CGColor, in ctx: CGContext) {
        let line = makeLine(text, fontSize: fontSize, weight: weight, monospaced: monospaced, color: color)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: x, y: baselineY)
        CTLineDraw(line, ctx)
    }

    private static func drawRightText(_ text: String, rightX: CGFloat, baselineY: CGFloat, fontSize: CGFloat,
                                      weight: FontWeight, monospaced: Bool, color: CGColor, in ctx: CGContext) {
        let line = makeLine(text, fontSize: fontSize, weight: weight, monospaced: monospaced, color: color)
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: rightX - w, y: baselineY)
        CTLineDraw(line, ctx)
    }

    private static func drawCenteredText(_ text: String, centerX: CGFloat, baselineY: CGFloat, fontSize: CGFloat,
                                         weight: FontWeight, monospaced: Bool, color: CGColor, in ctx: CGContext) {
        let line = makeLine(text, fontSize: fontSize, weight: weight, monospaced: monospaced, color: color)
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: centerX - w * 0.5, y: baselineY)
        CTLineDraw(line, ctx)
    }
}
