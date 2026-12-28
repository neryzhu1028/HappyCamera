import AVKit
import Photos
import PhotosUI
import SwiftUI

enum CaptureReviewKind {
    case photo, livePhoto, video

    var label: String {
        switch self {
        case .photo: "照片"
        case .livePhoto: "实况照片"
        case .video: "视频"
        }
    }
}

struct CaptureReviewView: View {
    let thumbnail: UIImage?
    let identifier: String?
    let kind: CaptureReviewKind
    let exif: PhotoExifSummary?
    let blinkWarning: Bool
    let appearance: CameraAppearance
    var onMakeCollage: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Namespace private var frameNamespace
    @State private var player: AVPlayer?
    @State private var livePhoto: PHLivePhoto?
    @State private var loading = false
    @State private var selectedFrame: PhotoFrameStyle = .none
    @State private var framedPreview: UIImage?
    @State private var savingFramed = false
    @State private var saveToast = ""

    private var displayedImage: UIImage? {
        selectedFrame == .none ? thumbnail : (framedPreview ?? thumbnail)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if blinkWarning {
                    HStack(spacing: 7) {
                        Image(systemName: "eye.slash.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("检测到画面中可能有人眨眼，建议补拍一张")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(appearance.accentText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(appearance.accent.opacity(0.92), in: Capsule())
                }

                Group {
                    if let player {
                        VideoPlayer(player: player)
                    } else if let livePhoto {
                        LiveReview(livePhoto: livePhoto)
                    } else if let img = displayedImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                            .animation(.spring(response: 0.30, dampingFraction: 0.86), value: selectedFrame)
                    } else {
                        ContentUnavailableView("暂无成片预览", systemImage: "photo")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if loading {
                    ProgressView("正在读取动态画面")
                        .tint(appearance.accent)
                }

                if let exif, kind == .photo {
                    Text("\u{F8FF} \(exif.model)  ·  \(exif.compactSubtitle)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(appearance.secondaryText)
                        .lineLimit(1)
                }

                // Live EXIF Photography Frame selector (non-destructive, original always preserved in Photos)
                if kind == .photo, thumbnail != nil {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(PhotoFrameStyle.allCases) { style in
                                let active = selectedFrame == style
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                        selectedFrame = style
                                    }
                                    renderFramePreview(for: style)
                                } label: {
                                    Text(style.rawValue)
                                        .font(.system(size: 12, weight: active ? .bold : .medium))
                                        .foregroundStyle(active ? appearance.accentText : appearance.primaryText)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background {
                                            if active {
                                                Capsule()
                                                    .fill(appearance.accent)
                                                    .matchedGeometryEffect(id: "review-frame-pill", in: frameNamespace)
                                            } else {
                                                Capsule()
                                                    .fill(appearance.panelSurface)
                                                    .overlay(Capsule().strokeBorder(appearance.border, lineWidth: 0.6))
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }

                if !saveToast.isEmpty {
                    Text(saveToast)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(appearance.accentText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(appearance.accent, in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                } else {
                    Label("原图已存入系统相册", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(appearance.secondaryText)
                }

                if kind != .photo && !loading && player == nil && livePhoto == nil {
                    Text("在系统相册中可播放完整成片。")
                        .font(.system(size: 12))
                        .foregroundStyle(appearance.secondaryText)
                }

                HStack(spacing: 10) {
                    if kind == .photo, selectedFrame != .none, let framed = framedPreview {
                        Button {
                            Task { await saveFramedPhoto(framed) }
                        } label: {
                            HStack(spacing: 5) {
                                if savingFramed {
                                    ProgressView().tint(appearance.accentText)
                                } else {
                                    Image(systemName: "square.and.arrow.down")
                                }
                                Text("保存边框版")
                            }
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(appearance.accentText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(appearance.accent, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(savingFramed)
                        .buttonStyle(.plain)

                        let shareImg = Image(uiImage: framed)
                        ShareLink(item: shareImg, preview: SharePreview("乐拍成片", image: shareImg)) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(appearance.primaryText)
                                .frame(width: 46, height: 44)
                                .background(appearance.panelSurface, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(appearance.border, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                    } else if kind != .video, thumbnail != nil, let onMakeCollage {
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onMakeCollage()
                            }
                        } label: {
                            Label("制作杂志拼图相纸", systemImage: "rectangle.grid.2x2")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(appearance.accentText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(appearance.accent, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
            .background(appearance.canvasBackground)
            .navigationTitle(kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(appearance.primaryText)
                }
            }
        }
        .task(id: identifier) { await loadMotion() }
        .onDisappear { player?.pause() }
    }

    private func renderFramePreview(for style: PhotoFrameStyle) {
        guard style != .none, let cg = thumbnail?.cgImage else {
            framedPreview = nil
            return
        }
        let summary = exif ?? PhotoExifSummary(model: "iPhone", focalLength: "", aperture: "",
                                               shutterSpeed: "", iso: "", filmName: "乐拍", dateText: "")
        Task.detached(priority: .userInitiated) {
            let rendered = ExifWatermarkRenderer.render(cgImage: cg, exif: summary, style: style, maxDimension: 2400)
            await MainActor.run {
                if selectedFrame == style, let rendered {
                    framedPreview = UIImage(cgImage: rendered)
                }
            }
        }
    }

    private func saveFramedPhoto(_ image: UIImage) async {
        guard let cg = image.cgImage, let data = ExifWatermarkRenderer.encodeJPEG(cg, quality: 0.94) else { return }
        savingFramed = true
        defer { savingFramed = false }
        do {
            _ = try await MediaLibrary.saveStillImageData(data)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                saveToast = "边框版已存入系统相册"
            }
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation { saveToast = "" }
        } catch {
            saveToast = error.localizedDescription
        }
    }

    private func loadMotion() async {
        guard kind != .photo, let identifier else { return }
        let permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard permission == .authorized || permission == .limited,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return }
        loading = true
        defer { loading = false }

        switch kind {
        case .livePhoto:
            let options = PHLivePhotoRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = false
            livePhoto = await withCheckedContinuation { continuation in
                PHImageManager.default().requestLivePhoto(for: asset, targetSize: CGSize(width: 1600, height: 1600),
                                                         contentMode: .aspectFit, options: options) { livePhoto, info in
                    if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                    continuation.resume(returning: livePhoto)
                }
            }
        case .video:
            let options = PHVideoRequestOptions()
            options.version = .current
            options.isNetworkAccessAllowed = false
            let item: AVPlayerItem? = await withCheckedContinuation { continuation in
                PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                    continuation.resume(returning: item)
                }
            }
            if let item { player = AVPlayer(playerItem: item) }
        case .photo:
            break
        }
    }
}

private struct LiveReview: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.livePhoto = livePhoto
        return view
    }
    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        if uiView.livePhoto !== livePhoto {
            uiView.livePhoto = livePhoto
        }
    }
}
