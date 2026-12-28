import PhotosUI
import SwiftUI

struct PoseGalleryView: View {
    @ObservedObject var camera: CameraModel
    let appearance: CameraAppearance
    @Environment(\.dismiss) private var dismiss
    @State private var scene: PoseScene = .all
    @State private var people = "不限"
    @State private var query = ""
    @State private var matchFrame = false
    @State private var item: PhotosPickerItem?
    @State private var importing = false
    @State private var deletionCandidate: PoseTemplate?
    @State private var cachedSceneCounts: [PoseScene: Int] = [:]
    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 11) {
                let visible = filtered
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(appearance.secondaryText)
                    TextField("搜索场景或动作（如 情侣、咖啡、夜景、海边）", text: $query)
                        .autocorrectionDisabled()
                        .foregroundStyle(appearance.primaryText)
                        .accessibilityIdentifier("pose-search")
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(appearance.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(appearance.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.8))
                .padding(.horizontal, 15)

                if let detected = camera.sceneRecommendation?.detection, scene != detected.scene {
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            scene = detected.scene
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(appearance.accent)
                            Text("AI 识别当前为「\(detected.scene.rawValue)」")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(appearance.primaryText)
                            Spacer(minLength: 4)
                            Text("点此直达")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(appearance.accentText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(appearance.accent, in: Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(appearance.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.accent.opacity(0.45), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 15)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                ScrollView(.horizontal) {
                    let split = splitScenes
                    VStack(alignment: .leading, spacing: 6) {
                        sceneRow(split.top)
                        sceneRow(split.bottom)
                    }
                    .padding(.horizontal, 15)
                }
                .scrollIndicators(.hidden)
                .buttonStyle(.plain)

                Picker("人数", selection: $people) {
                    ForEach(["不限", "单人", "双人", "多人", "手动"], id: \.self) { Text($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 15)

                HStack {
                    Text("\(visible.count) 组参考")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(appearance.secondaryText)
                    Spacer()
                    Button {
                        matchFrame.toggle()
                    } label: {
                        Label("适合当前画幅", systemImage: matchFrame ? "checkmark.circle.fill" : "viewfinder")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(matchFrame ? appearance.accentText : appearance.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(matchFrame ? appearance.accent : appearance.panelSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(matchFrame ? .isSelected : [])
                }
                .padding(.horizontal, 15)

                if importing {
                    ProgressView("正在提取人物轮廓")
                        .tint(appearance.accent)
                }

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(visible) { template in
                            let isChosen = camera.poseEnabled && camera.selected?.id == template.id
                            Button {
                                camera.select(template)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    preview(template)
                                        .background(appearance.panelSurface)
                                        .clipShape(.rect(cornerRadius: 13))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 13)
                                                .strokeBorder(isChosen ? appearance.accent : appearance.border,
                                                              lineWidth: isChosen ? 2.2 : 0.7)
                                        )
                                        .overlay(alignment: .topTrailing) {
                                            if isChosen {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 18))
                                                    .foregroundStyle(appearance.accent)
                                                    .background(Circle().fill(.white).padding(2))
                                                    .padding(6)
                                            } else if !template.isRecordingReference && template.category != "自选" {
                                                Text("高清")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(appearance.accentText)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(appearance.accent.opacity(0.92), in: Capsule())
                                                    .padding(6)
                                            }
                                        }
                                    HStack(spacing: 4) {
                                        Text(template.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(appearance.primaryText)
                                            .lineLimit(1)
                                        if template.referenceOnly == true {
                                            Image(systemName: "hand.tap")
                                                .font(.system(size: 11))
                                                .foregroundStyle(appearance.accent)
                                                .accessibilityLabel("手动参考")
                                        }
                                    }
                                    HStack(spacing: 5) {
                                        Text(template.category)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(appearance.secondaryText)
                                        if template.isRecordingReference {
                                            Text("· 录屏参考")
                                                .font(.system(size: 10))
                                                .foregroundStyle(appearance.secondaryText.opacity(0.75))
                                        }
                                    }
                                    Text(template.direction)
                                        .font(.system(size: 11))
                                        .lineLimit(2)
                                        .foregroundStyle(appearance.secondaryText)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .topLeading) {
                                let fav = camera.favorites.contains(template.id)
                                Button { camera.toggleFavorite(template) } label: {
                                    Image(systemName: fav ? "heart.fill" : "heart")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(fav ? appearance.accent : .white)
                                        .frame(width: 32, height: 32)
                                        .background(.black.opacity(0.56), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .padding(6)
                                .accessibilityLabel(fav ? "取消收藏 " + template.title : "收藏 " + template.title)
                            }
                            .contextMenu {
                                if template.category == "自选" {
                                    Button(role: .destructive) {
                                        deletionCandidate = template
                                    } label: { Label("移除自选参考", systemImage: "trash") }
                                }
                            }
                        }
                    }
                    .padding(15)
                }

                if visible.isEmpty {
                    ContentUnavailableView("没有符合条件的示范", systemImage: "person.crop.rectangle")
                }

                HStack(spacing: 10) {
                    Button(camera.poseEnabled ? "暂时关闭姿势参考" : "恢复姿势参考") {
                        camera.poseEnabled.toggle()
                        dismiss()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(appearance.accentText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(appearance.accent, in: Capsule())

                    Button("清除当前参考") {
                        camera.select(nil)
                        dismiss()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(appearance.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(appearance.panelSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(appearance.border, lineWidth: 0.8))
                }
                .padding(.bottom, 10)
            }
            .background(appearance.canvasBackground)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("姿势库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(appearance.primaryText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label("导入", systemImage: "plus")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(appearance.primaryText)
                    }
                    .disabled(importing)
                }
            }
        }
        .confirmationDialog("移除这组自选参考？", isPresented: Binding(
            get: { deletionCandidate != nil },
            set: { if !$0 { deletionCandidate = nil } }
        ), titleVisibility: .visible, presenting: deletionCandidate) { template in
            Button("移除", role: .destructive) { camera.removeImported(template); deletionCandidate = nil }
            Button("取消", role: .cancel) { deletionCandidate = nil }
        } message: { _ in
            Text("相册中的原始照片仍会保留。")
        }
        .onAppear { refreshSceneCounts() }
        .onChange(of: camera.templates.count) { _, _ in refreshSceneCounts() }
        .onChange(of: camera.favorites) { _, _ in refreshSceneCounts() }
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            Task {
                importing = true
                let oldID = camera.selected?.id
                await camera.importPose(newItem)
                importing = false
                item = nil
                if oldID != camera.selected?.id { dismiss() }
            }
        }
    }

    private var scenes: [PoseScene] {
        PoseScene.visibleScenes(for: camera.templates, favorites: camera.favorites)
    }

    private var splitScenes: (top: [PoseScene], bottom: [PoseScene]) {
        let visible = scenes
        let topOrder: [PoseScene] = [.all, .favorite, .park, .couple, .cafe, .street, .beach, .night]
        let bottomOrder: [PoseScene] = [.home, .group, .travel, .selfie, .snow, .chinese, .pet, .custom]
        let top = topOrder.filter { visible.contains($0) }
        let bottom = bottomOrder.filter { visible.contains($0) }
        return (top, bottom)
    }

    private func sceneRow(_ items: [PoseScene]) -> some View {
        HStack(spacing: 7) {
            ForEach(items) { choice in
                let selected = scene == choice
                let count = countFor(choice)
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        scene = choice
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: choice.symbolName)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(choice.rawValue)
                            .font(.system(size: 12, weight: selected ? .bold : .medium))
                        if choice != .all {
                            Text("\(count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .opacity(selected ? 0.85 : 0.65)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(selected ? appearance.accent : appearance.panelSurface, in: Capsule())
                    .foregroundStyle(selected ? appearance.accentText : appearance.primaryText)
                }
                .accessibilityLabel(choice.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func countFor(_ target: PoseScene) -> Int {
        if let cached = cachedSceneCounts[target] { return cached }
        return camera.templates.reduce(0) { $0 + (target.matches($1, favorites: camera.favorites) ? 1 : 0) }
    }

    private func refreshSceneCounts() {
        var counts: [PoseScene: Int] = [:]
        let templates = camera.templates
        let favs = camera.favorites
        for item in PoseScene.allCases {
            counts[item] = templates.reduce(0) { $0 + (item.matches($1, favorites: favs) ? 1 : 0) }
        }
        cachedSceneCounts = counts
    }

    private func preview(_ template: PoseTemplate) -> some View {
        GeometryReader { geo in
            let aspect = max(0.2, camera.viewAspect ?? template.aspect)
            let width = min(geo.size.width, geo.size.height * aspect)
            PoseArtwork(template: template, outline: true, mirrored: false, photoOpacity: 0.88,
                        fitToFrame: true, framingGuide: camera.framingGuide,
                        outlineColor: appearance.accent)
                .frame(width: width, height: width / aspect)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 140)
    }

    private var filtered: [PoseTemplate] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let matched = camera.templates.filter { template in
            guard scene.matches(template, favorites: camera.favorites), template.matches(terms) else { return false }
            if matchFrame, let aspect = camera.viewAspect,
               PoseComposition(template: template, aspect: aspect, guide: camera.framingGuide).subjectFrame.height < 0.66 { return false }
            switch people {
            case "单人": return template.personCount == 1
            case "双人": return template.personCount == 2
            case "多人": return template.personCount >= 3
            case "手动": return template.referenceOnly == true
            default: return true
            }
        }
        // Inside scene buckets, prioritize HD original photography poses at the top.
        guard scene != .all else { return matched }
        let originals = matched.filter { !$0.isRecordingReference }
        let recordings = matched.filter { $0.isRecordingReference }
        return originals + recordings
    }
}
