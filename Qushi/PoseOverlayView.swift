import SwiftUI

struct PoseArtwork: View {
    let template: PoseTemplate
    let outline: Bool
    let mirrored: Bool
    let photoOpacity: Double
    var fitToFrame = false
    var framingGuide = FramingGuide.thirds
    var adjustment = PoseAdjustment.identity
    var outlineColor = Color(red: 0.99, green: 0.97, blue: 0.92)
    var alignedPulse = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            let aspect = geo.size.width / max(1, geo.size.height)
            let placement = artworkPlacement(aspect: aspect)
            let width = geo.size.width * placement.width
            let height = geo.size.height * placement.height
            let pixels = Int(max(width, height) * displayScale)
            ZStack {
                if let image = CameraModel.image(at: template.image, pixels: pixels) {
                    Image(uiImage: image).resizable().scaledToFit().opacity(photoOpacity)
                }
                if outline, let mask = CameraModel.image(at: template.mask, pixels: pixels) {
                    outlineColor
                        .mask(Image(uiImage: mask).resizable().scaledToFit())
                        .shadow(color: alignedPulse ? outlineColor.opacity(0.75) : .black.opacity(0.35),
                                radius: alignedPulse ? 8 : 2)
                } else if outline {
                    Canvas { context, size in
                        for person in template.people {
                            func point(_ p: PosePoint) -> CGPoint {
                                CGPoint(x: p.x * size.width, y: p.y * size.height)
                            }
                            var guide = Path()
                            for (a, b) in PersonPose.connections {
                                guard let start = person.joints[a], let end = person.joints[b] else { continue }
                                guide.move(to: point(start))
                                guide.addLine(to: point(end))
                            }
                            context.stroke(guide, with: .color(outlineColor),
                                           style: StrokeStyle(lineWidth: max(1.5, size.width * 0.0095), lineCap: .round))
                            if let nose = person.joints["nose"] {
                                let center = point(nose)
                                let radius = max(2.3, person.bounds.height * size.height * 0.085)
                                let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                                   width: radius * 2, height: radius * 2))
                                context.stroke(circle, with: .color(outlineColor), lineWidth: max(1.2, size.width * 0.0095))
                            }
                        }
                    }
                    .shadow(color: alignedPulse ? outlineColor.opacity(0.7) : .black.opacity(0.35),
                            radius: alignedPulse ? 7 : 2)
                }
            }
            .frame(width: width, height: height)
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            .position(x: geo.size.width * placement.midX,
                      y: geo.size.height * placement.midY)
        }
        .clipped()
    }

    private func artworkPlacement(aspect: CGFloat) -> CGRect {
        if fitToFrame {
            return PoseComposition(template: template, aspect: aspect, guide: framingGuide)
                .adjustedImageFrame(mirrored: mirrored, adjustment: adjustment)
        }
        let fit = CameraModel.framing(source: template.aspect, output: aspect, fill: false)
        return CGRect(x: (1 - fit.width) / 2, y: (1 - fit.height) / 2,
                      width: fit.width, height: fit.height)
    }
}

/// Interactive gesture surface used when pose micro-adjustment mode is enabled.
struct PoseAdjustmentGestureLayer: View {
    let frameSize: CGSize
    @Binding var adjustment: PoseAdjustment
    let accentColor: Color
    var onReset: () -> Void

    @State private var dragStart: PoseAdjustment?
    @State private var pinchStartScale: Double?

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    SimultaneousGesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                let base = dragStart ?? adjustment
                                if dragStart == nil { dragStart = base }
                                let dx = Double(value.translation.width / max(frameSize.width, 1))
                                let dy = Double(value.translation.height / max(frameSize.height, 1))
                                adjustment = PoseAdjustment(
                                    scale: base.scale,
                                    offsetX: base.offsetX + dx,
                                    offsetY: base.offsetY + dy
                                ).clamped()
                            }
                            .onEnded { _ in dragStart = nil },
                        MagnificationGesture()
                            .onChanged { factor in
                                let baseScale = pinchStartScale ?? adjustment.scale
                                if pinchStartScale == nil { pinchStartScale = baseScale }
                                adjustment = PoseAdjustment(
                                    scale: baseScale * Double(factor),
                                    offsetX: adjustment.offsetX,
                                    offsetY: adjustment.offsetY
                                ).clamped()
                            }
                            .onEnded { _ in pinchStartScale = nil }
                    )
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        onReset()
                    }
                }

            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(accentColor.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .padding(8)
                .allowsHitTesting(false)
        }
    }
}

/// Corner Picture-in-Picture reference card so the photographer can inspect expressions and hand details.
struct PosePiPCard: View {
    let template: PoseTemplate
    let mirrored: Bool
    let appearance: CameraAppearance
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                PoseArtwork(template: template, outline: false, mirrored: mirrored, photoOpacity: 1.0)
                    .frame(width: 84, height: 112)
                    .background(Color.black.opacity(0.3))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(appearance.accent.opacity(0.85), lineWidth: 1.5)
                    )
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(.black.opacity(0.68), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel("关闭小窗示范")
            }
            Text(template.title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: 84)
        }
        .padding(5)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pose-pip-card")
    }
}
