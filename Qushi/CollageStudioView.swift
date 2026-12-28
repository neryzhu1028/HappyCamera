import PhotosUI
import SwiftUI
import UIKit

enum CollageLayout: String, CaseIterable, Identifiable {
    case polaroid = "拍立得"
    case duo = "双图杂志"
    case filmstrip = "三联胶片"
    case grid4 = "四宫格"

    var id: String { rawValue }

    var slotCount: Int {
        switch self {
        case .polaroid: 1
        case .duo: 2
        case .filmstrip: 3
        case .grid4: 4
        }
    }

    var canvasAspect: CGFloat {
        switch self {
        case .polaroid: 0.80
        case .duo: 0.72
        case .filmstrip: 0.56
        case .grid4: 0.75
        }
    }
}

enum CollagePalette: String, CaseIterable, Identifiable {
    case cream = "奶油白"
    case filmBlack = "胶片黑"
    case kraft = "复古纸"
    case mistBlue = "冷蓝调"

    var id: String { rawValue }

    var backgroundUI: UIColor {
        switch self {
        case .cream: UIColor(red: 0.976, green: 0.961, blue: 0.925, alpha: 1)
        case .filmBlack: UIColor(red: 0.095, green: 0.090, blue: 0.085, alpha: 1)
        case .kraft: UIColor(red: 0.906, green: 0.855, blue: 0.773, alpha: 1)
        case .mistBlue: UIColor(red: 0.863, green: 0.898, blue: 0.925, alpha: 1)
        }
    }

    var textUI: UIColor {
        switch self {
        case .cream: UIColor(red: 0.14, green: 0.13, blue: 0.11, alpha: 1)
        case .filmBlack: UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1)
        case .kraft: UIColor(red: 0.25, green: 0.19, blue: 0.14, alpha: 1)
        case .mistBlue: UIColor(red: 0.14, green: 0.20, blue: 0.26, alpha: 1)
        }
    }

    var swatch: Color { Color(uiColor: backgroundUI) }
}

struct CollageStudioView: View {
    let initialPhotos: [UIImage]
    var latestExif: PhotoExifSummary? = nil
    let appearance: CameraAppearance
    @Environment(\.dismiss) private var dismiss

    @State private var photos: [UIImage] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var layout: CollageLayout = .polaroid
    @State private var palette: CollagePalette = .cream
    @State private var headline = "BEAUTIFUL MOMENTS"
    @State private var subtitle = "今日出片记录"
    @State private var includeDate = true
    @State private var renderedImage: UIImage?
    @State private var saving = false
    @State private var statusMessage = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Live collage preview
                    Group {
                        if let renderedImage {
                            Image(uiImage: renderedImage)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                        } else {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(appearance.panelSurface)
                                .frame(height: 300)
                                .overlay {
                                    VStack(spacing: 10) {
                                        Image(systemName: "photo.on.rectangle.angled")
                                            .font(.system(size: 32, weight: .light))
                                            .foregroundStyle(appearance.accent)
                                        Text("选择 1–4 张照片生成杂志相纸")
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(appearance.secondaryText)
                                    }
                                }
                        }
                    }
                    .frame(maxHeight: 370)
                    .padding(.horizontal, 16)

                    // Photo picker strip
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("已选照片 (\(photos.count)/4)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(appearance.primaryText)
                            Spacer()
                            PhotosPicker(selection: $pickerItems, maxSelectionCount: 4, matching: .images) {
                                Label("从相册选图", systemImage: "plus.circle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(appearance.accentText)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(appearance.accent, in: Capsule())
                            }
                        }
                        if !photos.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(photos.enumerated()), id: \.offset) { index, img in
                                        ZStack(alignment: .topTrailing) {
                                            Image(uiImage: img)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 64, height: 64)
                                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                            Button {
                                                photos.remove(at: index)
                                                rebuildPreview()
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.system(size: 16))
                                                    .foregroundStyle(.white, .black.opacity(0.75))
                                            }
                                            .offset(x: 4, y: -4)
                                            .accessibilityLabel("移除第 \(index + 1) 张照片")
                                        }
                                    }
                                }
                                .padding(.top, 4)
                            }
                        }
                    }
                    .padding(.horizontal, 16)

                    // Layout selector
                    VStack(alignment: .leading, spacing: 8) {
                        Text("相纸版式")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(appearance.primaryText)
                        HStack(spacing: 8) {
                            ForEach(CollageLayout.allCases) { option in
                                let selected = layout == option
                                Button {
                                    layout = option
                                    rebuildPreview()
                                } label: {
                                    Text(option.rawValue)
                                        .font(.system(size: 12, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(selected ? appearance.accent : appearance.panelSurface,
                                                    in: RoundedRectangle(cornerRadius: 10))
                                        .foregroundStyle(selected ? appearance.accentText : appearance.primaryText)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 16)

                    // Palette & Text controls
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Text("底色")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(appearance.primaryText)
                            ForEach(CollagePalette.allCases) { colorOption in
                                Button {
                                    palette = colorOption
                                    rebuildPreview()
                                } label: {
                                    Circle()
                                        .fill(colorOption.swatch)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle().strokeBorder(
                                                palette == colorOption ? appearance.accent : appearance.border,
                                                lineWidth: palette == colorOption ? 2.5 : 1
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(colorOption.rawValue)
                            }
                            Spacer()
                            Toggle("日期", isOn: $includeDate)
                                .labelsHidden()
                                .tint(appearance.accent)
                            Text("日期印章")
                                .font(.system(size: 12))
                                .foregroundStyle(appearance.secondaryText)
                        }

                        VStack(spacing: 8) {
                            TextField("主标题", text: $headline)
                                .font(.system(size: 14, weight: .medium))
                                .padding(10)
                                .background(appearance.elevatedSurface, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(appearance.border, lineWidth: 0.7))
                            HStack(spacing: 8) {
                                TextField("副标题 / 心情记录", text: $subtitle)
                                    .font(.system(size: 13))
                                    .padding(10)
                                    .background(appearance.elevatedSurface, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(appearance.border, lineWidth: 0.7))
                                if let exif = latestExif {
                                    Button("填入 EXIF") {
                                        UISelectionFeedbackGenerator().selectionChanged()
                                        subtitle = "\u{F8FF} \(exif.model) · \(exif.compactSubtitle)"
                                        rebuildPreview()
                                    }
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(appearance.accentText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 10)
                                    .background(appearance.accent, in: RoundedRectangle(cornerRadius: 10))
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)

                    if !statusMessage.isEmpty {
                        Text(statusMessage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(appearance.accentText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(appearance.accent, in: Capsule())
                    }

                    // Export & Share buttons
                    HStack(spacing: 12) {
                        Button {
                            Task { await saveToAlbum() }
                        } label: {
                            HStack(spacing: 6) {
                                if saving {
                                    ProgressView().tint(appearance.accentText)
                                } else {
                                    Image(systemName: "square.and.arrow.down")
                                }
                                Text("保存到相册")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(appearance.accent, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(appearance.accentText)
                        }
                        .disabled(renderedImage == nil || saving)
                        .buttonStyle(.plain)

                        if let renderedImage {
                            let shareImage = Image(uiImage: renderedImage)
                            ShareLink(item: shareImage, preview: SharePreview(headline, image: shareImage)) {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.and.arrow.up")
                                    Text("分享")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .frame(width: 104)
                                .padding(.vertical, 13)
                                .background(appearance.panelSurface, in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(appearance.primaryText)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
                .padding(.top, 10)
            }
            .background(appearance.canvasBackground)
            .navigationTitle("美丽时刻 · 拼图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(appearance.primaryText)
                }
            }
        }
        .onAppear {
            if photos.isEmpty && !initialPhotos.isEmpty {
                photos = Array(initialPhotos.prefix(4))
                layout = photos.count >= 4 ? .grid4 : photos.count == 3 ? .filmstrip : photos.count == 2 ? .duo : .polaroid
            }
            rebuildPreview()
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var loaded: [UIImage] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        loaded.append(image)
                    }
                }
                if !loaded.isEmpty {
                    photos = loaded
                    layout = loaded.count >= 4 ? .grid4 : loaded.count == 3 ? .filmstrip : loaded.count == 2 ? .duo : .polaroid
                    rebuildPreview()
                }
                pickerItems = []
            }
        }
        .onChange(of: headline) { _, _ in rebuildPreview() }
        .onChange(of: subtitle) { _, _ in rebuildPreview() }
        .onChange(of: includeDate) { _, _ in rebuildPreview() }
    }

    private func rebuildPreview() {
        guard !photos.isEmpty else { renderedImage = nil; return }
        renderedImage = Self.renderCollage(photos: photos, layout: layout, palette: palette,
                                           headline: headline, subtitle: subtitle, includeDate: includeDate,
                                           width: 1200)
    }

    private func saveToAlbum() async {
        guard !photos.isEmpty else { return }
        saving = true
        statusMessage = ""
        defer { saving = false }
        let highRes = Self.renderCollage(photos: photos, layout: layout, palette: palette,
                                         headline: headline, subtitle: subtitle, includeDate: includeDate,
                                         width: 1800)
        guard let data = highRes.jpegData(compressionQuality: 0.94) else {
            statusMessage = "导出失败，请重试"
            return
        }
        do {
            _ = try await MediaLibrary.saveStillImageData(data)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            statusMessage = "拼图已存入系统相册"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    static func renderCollage(photos: [UIImage], layout: CollageLayout, palette: CollagePalette,
                              headline: String, subtitle: String, includeDate: Bool, width: CGFloat) -> UIImage {
        let height = round(width / layout.canvasAspect)
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { context in
            let ctx = context.cgContext
            palette.backgroundUI.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            let margin = width * 0.065
            let headerHeight = width * 0.115
            let footerHeight = width * 0.155
            let gap = width * 0.026

            // Editorial header
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: width * 0.036, weight: .bold),
                .foregroundColor: palette.textUI,
                .kern: width * 0.004
            ]
            let headerText = headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "BEAUTIFUL MOMENTS" : headline
            let titleSize = (headerText as NSString).size(withAttributes: titleAttrs)
            (headerText as NSString).draw(
                at: CGPoint(x: (width - titleSize.width) / 2, y: margin * 0.72),
                withAttributes: titleAttrs
            )

            // Subtle rule line
            palette.textUI.withAlphaComponent(0.18).setFill()
            ctx.fill(CGRect(x: margin, y: margin * 0.72 + titleSize.height + width * 0.018,
                            width: width - margin * 2, height: max(1, width * 0.0018)))

            let contentRect = CGRect(
                x: margin,
                y: margin * 0.72 + headerHeight,
                width: width - margin * 2,
                height: height - (margin * 0.72 + headerHeight) - footerHeight
            )

            let slotRects = slotFrames(for: layout, in: contentRect, gap: gap)
            for (index, rect) in slotRects.enumerated() {
                let image = photos[index % photos.count]
                drawAspectFill(image, in: rect, cornerRadius: layout == .filmstrip ? width * 0.012 : width * 0.018, ctx: ctx)
            }

            // Filmstrip sprocket decorations
            if layout == .filmstrip {
                let holeColor = palette.textUI.withAlphaComponent(0.22)
                holeColor.setFill()
                let holeW = width * 0.018
                let holeH = width * 0.028
                var y = contentRect.minY + width * 0.02
                while y < contentRect.maxY - holeH {
                    let leftHole = UIBezierPath(roundedRect: CGRect(x: margin * 0.32, y: y, width: holeW, height: holeH), cornerRadius: 3)
                    let rightHole = UIBezierPath(roundedRect: CGRect(x: width - margin * 0.32 - holeW, y: y, width: holeW, height: holeH), cornerRadius: 3)
                    leftHole.fill()
                    rightHole.fill()
                    y += holeH * 2.1
                }
            }

            // Footer subtitle + retro date stamp
            let footerY = contentRect.maxY + width * 0.042
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: width * 0.026, weight: .medium),
                .foregroundColor: palette.textUI.withAlphaComponent(0.78)
            ]
            (subtitle as NSString).draw(at: CGPoint(x: margin, y: footerY), withAttributes: subAttrs)

            if includeDate {
                let stamp = RetroDateStamp.label(for: .now)
                let stampAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: width * 0.028, weight: .bold),
                    .foregroundColor: UIColor(red: 0.96, green: 0.42, blue: 0.14, alpha: 0.92)
                ]
                let stampSize = (stamp as NSString).size(withAttributes: stampAttrs)
                (stamp as NSString).draw(
                    at: CGPoint(x: width - margin - stampSize.width, y: footerY),
                    withAttributes: stampAttrs
                )
            }
        }
    }

    private static func slotFrames(for layout: CollageLayout, in area: CGRect, gap: CGFloat) -> [CGRect] {
        switch layout {
        case .polaroid:
            return [area]
        case .duo:
            let cellH = (area.height - gap) / 2
            return [
                CGRect(x: area.minX, y: area.minY, width: area.width, height: cellH),
                CGRect(x: area.minX, y: area.minY + cellH + gap, width: area.width, height: cellH)
            ]
        case .filmstrip:
            let cellH = (area.height - gap * 2) / 3
            return (0..<3).map { idx in
                CGRect(x: area.minX, y: area.minY + CGFloat(idx) * (cellH + gap), width: area.width, height: cellH)
            }
        case .grid4:
            let cellW = (area.width - gap) / 2
            let cellH = (area.height - gap) / 2
            return [
                CGRect(x: area.minX, y: area.minY, width: cellW, height: cellH),
                CGRect(x: area.minX + cellW + gap, y: area.minY, width: cellW, height: cellH),
                CGRect(x: area.minX, y: area.minY + cellH + gap, width: cellW, height: cellH),
                CGRect(x: area.minX + cellW + gap, y: area.minY + cellH + gap, width: cellW, height: cellH)
            ]
        }
    }

    private static func drawAspectFill(_ image: UIImage, in rect: CGRect, cornerRadius: CGFloat, ctx: CGContext) {
        ctx.saveGState()
        let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
        path.addClip()
        let imgSize = image.size
        let scale = max(rect.width / max(imgSize.width, 1), rect.height / max(imgSize.height, 1))
        let drawSize = CGSize(width: imgSize.width * scale, height: imgSize.height * scale)
        let drawOrigin = CGPoint(x: rect.midX - drawSize.width / 2, y: rect.midY - drawSize.height / 2)
        image.draw(in: CGRect(origin: drawOrigin, size: drawSize))
        ctx.restoreGState()
    }
}
