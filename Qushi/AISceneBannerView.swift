import SwiftUI

struct AISceneBannerView: View {
    let recommendation: AISceneRecommendation
    let selectedPoseId: String?
    let recipeApplied: Bool
    let appearance: CameraAppearance
    @Binding var expanded: Bool
    var onSelect: (PoseTemplate) -> Void
    var onToggleRecipe: () -> Void
    var onShuffle: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if expanded {
                recommendationDrawer
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .bottom)))
            }

            pillBar
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: expanded)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-scene-banner")
    }

    private var pillBar: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(appearance.accent)

                    Text("AI 识景 · \(recommendation.detection.badgeText)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(appearance.primaryText)
                        .lineLimit(1)

                    Image(systemName: expanded ? "chevron.down" : "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(appearance.secondaryText)
                }
                .padding(.leading, 11)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开或收起 AI 场景推荐")
            .accessibilityValue(recommendation.detection.badgeText)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    onDismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(appearance.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(appearance.panelSurface.opacity(0.9), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 5)
            .accessibilityLabel("关闭本次 AI 场景推荐")
        }
        .background(
            Capsule()
                .fill(appearance.chromeBarBackground)
                .overlay(Capsule().strokeBorder(appearance.border, lineWidth: 0.85))
                .shadow(color: .black.opacity(appearance.isRetroBody ? 0.34 : 0.14), radius: 10, y: 3)
        )
    }

    private var recommendationDrawer: some View {
        let cards = recommendation.visibleCards
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Label(recommendation.detection.subtitle, systemImage: recommendation.detection.scene.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(appearance.secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if recommendation.pool.count > 3 {
                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                            onShuffle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 10, weight: .bold))
                            Text("换一组")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(appearance.accentText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(appearance.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("换一组 AI 推荐姿势")
                }
            }

            HStack(spacing: 8) {
                ForEach(cards) { template in
                    poseCard(for: template)
                }
            }

            // One-tap AI recommended Film + Focal Zoom Recipe
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(appearance.accent)

                VStack(alignment: .leading, spacing: 1) {
                    Text("推荐配方 · \(recommendation.recipe.summaryBadge)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appearance.primaryText)
                        .lineLimit(1)
                    Text(recommendation.recipe.reason)
                        .font(.system(size: 9.5))
                        .foregroundStyle(appearance.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        onToggleRecipe()
                    }
                } label: {
                    HStack(spacing: 3) {
                        if recipeApplied {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        Text(recipeApplied ? "已套用" : "套用配方")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(recipeApplied ? appearance.primaryText : appearance.accentText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(recipeApplied ? appearance.panelSurface : appearance.accent, in: Capsule())
                    .overlay(Capsule().strokeBorder(recipeApplied ? appearance.border : .clear, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(recipeApplied ? "还原 AI 推荐配方" : "套用 AI 推荐配方")
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(appearance.elevatedSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appearance.border, lineWidth: 0.6))
        }
        .padding(10)
        .frame(maxWidth: 306)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(appearance.chromeBarBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(appearance.border, lineWidth: 0.9)
                )
                .shadow(color: .black.opacity(appearance.isRetroBody ? 0.38 : 0.16), radius: 14, y: 5)
        )
    }

    private func poseCard(for template: PoseTemplate) -> some View {
        let isSelected = template.id == selectedPoseId
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                onSelect(template)
            }
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    PoseArtwork(
                        template: template,
                        outline: false,
                        mirrored: false,
                        photoOpacity: 1,
                        outlineColor: appearance.accent
                    )
                    .frame(height: 90)
                    .frame(maxWidth: .infinity)
                    .background(appearance.panelSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isSelected ? appearance.accent : appearance.border,
                                          lineWidth: isSelected ? 2 : 0.7)
                    )

                    if !template.isRecordingReference {
                        Text("高清")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(appearance.accentText)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(appearance.accent.opacity(0.92), in: Capsule())
                            .padding(4)
                    }
                }

                Text(template.title)
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? appearance.accent : appearance.primaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("套用推荐姿势 \(template.title)")
    }
}
