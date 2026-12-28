#if DEBUG
import AVFoundation
import CoreImage
import Darwin.Mach
import ImageIO
import UniformTypeIdentifiers
import Photos
import UIKit
import Vision

/// Runs only when Xcode passes an explicit development argument. All media stays on the device.
@MainActor
enum DeviceMediaCheck {
    private static var started = false
    private static let report = URL.cachesDirectory.appendingPathComponent("QushiMediaCheck.json")

    static func runPoseCheckIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("--qushi-pose-check"), !started else { return }
        started = true
        let templates = PoseLibrary.builtIn
        let (results, observationsByTemplate) = await Task.detached(priority: .userInitiated) { () -> ([String: String], [String: [PersonPose]]) in
            var output: [String: String] = [:]
            var observationsByTemplate: [String: [PersonPose]] = [:]
            for (index, sample) in templates.enumerated() {
                if index.isMultiple(of: 25) {
                    let state = ["completed": index, "total": templates.count]
                    try? JSONEncoder().encode(state).write(to: URL.cachesDirectory.appendingPathComponent("QushiPoseProgress.json"), options: .atomic)
                }
                guard let name = sample.image, let path = Bundle.main.url(forResource: name, withExtension: nil) else {
                    output[sample.id] = "failed · 缺少示范图"
                    continue
                }
                do {
                    if !sample.canGuide {
                        let photo = UIImage(contentsOfFile: path.path) != nil
                        let outline = sample.mask.flatMap { Bundle.main.url(forResource: $0, withExtension: nil) }
                            .flatMap { UIImage(contentsOfFile: $0.path) } != nil
                        output[sample.id] = photo && outline && sample.referenceOnly == true
                            ? "manual · 参考照片与轮廓可加载" : "failed · 手动参考文件不可加载"
                        continue
                    }
                    let handler = VNImageRequestHandler(url: path, orientation: .up)
                    let observations = try PoseLibrary.observed(in: handler, analysis: sample.analysis ?? .body)
                    observationsByTemplate[sample.id] = observations
                    let aligned = PoseMatcher.evaluate(targets: sample.people, actual: observations, mode: .precision)
                    var remaining = observations
                    if let subject = sample.people.last?.center,
                       let nearest = remaining.indices.min(by: { lhs, rhs in
                           func distance(to person: PersonPose) -> CGFloat {
                               guard let center = person.center else { return .greatestFiniteMagnitude }
                               return hypot(center.x - subject.x, center.y - subject.y)
                           }
                           return distance(to: remaining[lhs]) < distance(to: remaining[rhs])
                       }) {
                        remaining.remove(at: nearest)
                    }
                    // A bystander must not prevent alignment, and removal of an intended
                    // person must still prevent the precise shutter.
                    let missing = PoseMatcher.evaluate(targets: sample.people, actual: remaining, mode: .precision)
                    let matches = observations.count >= sample.people.count && aligned.ready && !missing.ready
                    output[sample.id] = "\(matches ? "passed" : "failed") · \(observations.count) 人 · 匹配 \(Int(aligned.score * 100))%"
                } catch {
                    output[sample.id] = "failed · \(error.localizedDescription)"
                }
            }
            return (output, observationsByTemplate)
        }.value
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(observationsByTemplate) {
            try? data.write(to: URL.cachesDirectory.appendingPathComponent("QushiPoseObservations.json"), options: .atomic)
        }
        if let data = try? encoder.encode(results) {
            try? data.write(to: URL.cachesDirectory.appendingPathComponent("QushiPoseCheck.json"), options: .atomic)
        }
    }

    static func runImportCheckIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("--qushi-import-check") else { return }
        let result = await Task.detached(priority: .userInitiated) { () -> [String: String] in
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("PoseImportCheck-" + UUID().uuidString,
                                                                                      isDirectory: true)
            defer { try? FileManager.default.removeItem(at: work) }
            var output: [String: String] = [:]
            for item in [("sample-01", 1), ("sample-02", 2), ("sample-06", 4), ("pose-019", 5), ("pose-020", 6)] {
                do {
                    guard let url = Bundle.main.url(forResource: item.0 + ".jpg", withExtension: nil) else {
                        throw CheckError.reason("缺少测试参考")
                    }
                    let template = try CameraModel.makeImportedTemplate(Data(contentsOf: url), directory: work)
                    let hasMask = template.mask.map { work.appendingPathComponent(String($0.dropFirst(7))).path }
                        .map { FileManager.default.fileExists(atPath: $0) } ?? false
                    let manifest = work.appendingPathComponent(template.id + ".json")
                    let persisted = try JSONDecoder().decode(PoseTemplate.self, from: Data(contentsOf: manifest))
                    let correct = persisted.id == template.id && hasMask && template.canGuide && template.personCount == item.1
                    output[item.0] = "\(correct ? "passed" : "failed") · \(template.personCount) 人 · 轮廓与本地索引"
                } catch { output[item.0] = "failed · \(error.localizedDescription)" }
            }
            do {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let image = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 480), format: format).image { context in
                    UIColor.systemGray5.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 360, height: 480))
                }
                guard let bytes = image.jpegData(compressionQuality: 0.9) else { throw CameraProblem.processing }
                let template = try CameraModel.makeImportedTemplate(bytes, directory: work)
                output["noSubject"] = template.referenceOnly == true && !template.canGuide
                    ? "passed · 无人物时保留手动参考" : "failed · 无人物仍启用智能快门"
            } catch { output["noSubject"] = "failed · \(error.localizedDescription)" }
            return output
        }.value
        try? JSONEncoder().encode(result).write(to: URL.cachesDirectory.appendingPathComponent("QushiImportCheck.json"), options: .atomic)
    }

    static func runCameraControlsIfRequested(_ camera: CameraModel) async {
        guard ProcessInfo.processInfo.arguments.contains("--qushi-controls-check") else { return }
        let formats = await camera.engine.inspectCaptureFormats()
        try? JSONEncoder().encode(formats).write(to: URL.cachesDirectory.appendingPathComponent("QushiFormatsCheck.json"), options: .atomic)
        var results: [String: String] = [:]
        defer {
            camera.engine.setRotation(90)
            camera.engine.setTorch(false)
            camera.setZoom("1")
            camera.film = .original
            camera.live = false
            camera.busy = false
            try? JSONEncoder().encode(results).write(to: URL.cachesDirectory.appendingPathComponent("QushiControlsCheck.json"), options: .atomic)
        }
        guard camera.ready else { results["camera"] = "failed · 相机未就绪"; return }
        camera.busy = true
        // Capture test images into memory only. They are never added to the photo library.
        for (name, angle) in [("portrait", CGFloat(90)), ("landscape", CGFloat(0)), ("landscapeOpposite", CGFloat(180))] {
            camera.engine.setRotation(angle)
            try? await Task.sleep(for: .milliseconds(350))
            do {
                let shot = try await camera.engine.take(film: .original, live: false, flash: false, aspect: nil)
                defer { shot.removeTemporaryFiles() }
                guard let still = CIImage(data: shot.data, options: [.applyOrientationProperty: true]) else {
                    throw CameraProblem.processing
                }
                let vertical = still.extent.height > still.extent.width
                let valid = (angle == 90) == vertical
                results[name] = "\(valid ? "passed" : "failed") · \(Int(still.extent.width))×\(Int(still.extent.height))"
            } catch { results[name] = details(error) }
        }
        if let controls = await camera.engine.inspectControls() {
            results["advertisedPhotoDimensions"] = controls.availableDimensions.joined(separator: ", ")
        }
        // Confirm the native high-quality HEIF and standard JPEG paths and the
        // actual crop/codec produced for full-screen and native sensor photos.
        for (name, angle, resolution, format, aspect) in [
            ("maximumHEIFPortrait", CGFloat(90), PhotoResolution.maximum, PhotoFormat.heif, CGFloat(1320.0 / 2868.0)),
            ("maximumHEIFLandscape", CGFloat(0), .maximum, .heif, CGFloat(2868.0 / 1320.0)),
            ("standardJPEG", CGFloat(90), .standard, .jpeg, CGFloat(0.75))
        ] {
            camera.engine.setRotation(angle)
            try? await Task.sleep(for: .milliseconds(350))
            do {
                let shot = try await camera.engine.take(film: .original, live: false, flash: false, aspect: nil,
                                                        resolution: resolution, format: format)
                guard let original = CIImage(data: shot.data, options: [.applyOrientationProperty: true]),
                      let source = CGImageSourceCreateWithData(shot.data as CFData, nil) else { throw CameraProblem.processing }
                let type = CGImageSourceGetType(source) as String? ?? "unknown"
                let styled = PhotoCapture(data: shot.data, movie: nil, film: .ccd, aspect: aspect)
                let encoded = try MediaLibrary.renderedPhoto(styled)
                guard let output = CIImage(data: encoded, options: [.applyOrientationProperty: true]),
                      let outputSource = CGImageSourceCreateWithData(encoded as CFData, nil) else { throw CameraProblem.processing }
                let resultType = CGImageSourceGetType(outputSource) as String? ?? "unknown"
                let expectedType = format == .heif ? UTType.heic.identifier : UTType.jpeg.identifier
                let correct = (angle == 90) == (original.extent.height > original.extent.width) &&
                    abs(output.extent.width / output.extent.height - aspect) < 0.005 &&
                    (format == .heif ? (type == expectedType || type == UTType.heif.identifier) : type == expectedType) &&
                    resultType == type
                results[name] = "\(correct ? "passed" : "failed") · 原始 \(Int(original.extent.width))×\(Int(original.extent.height)) \(type) · 滤镜裁切 \(Int(output.extent.width))×\(Int(output.extent.height)) \(resultType)"
            } catch { results[name] = details(error) }
        }
        camera.engine.setExposureBias(1)
        try? await Task.sleep(for: .milliseconds(250))
        let bias = await camera.engine.inspectControls()?.exposureBias
        results["exposureBias"] = bias.map { abs($0 - 1) < 0.12 ? "passed · +1 EV" : "failed · \($0) EV" } ?? "failed"
        camera.engine.setExposureBias(0)
        camera.engine.setRotation(90)
        for label in camera.labels {
            camera.setZoom(label)
            try? await Task.sleep(for: .milliseconds(180))
            let controls = await camera.engine.inspectControls()
            let actual = controls?.actualZoom ?? 0
            let expected = Double(label) ?? 0
            results["zoom-" + label] = abs(actual - expected) <= max(expected * 0.04, 0.07)
                ? "passed · \(String(format: "%.2f", actual))×" : "failed · \(String(format: "%.2f", actual))×"
            if label != "1", label != "2" {
                do {
                    let capture = try await camera.engine.take(film: .original, live: false, flash: false, aspect: nil)
                    guard let photo = CIImage(data: capture.data, options: [.applyOrientationProperty: true]) else {
                        throw CameraProblem.processing
                    }
                    results["optical-" + label] = "passed · \(Int(photo.extent.width))×\(Int(photo.extent.height))"
                } catch { results["optical-" + label] = details(error) }
            }
        }
        camera.setZoom("1")
        if let controls = await camera.engine.inspectControls(), controls.supportsFocusPoint {
            camera.engine.focus(at: CGPoint(x: 0.40, y: 0.60))
            try? await Task.sleep(for: .milliseconds(150))
            let point = await camera.engine.inspectControls()?.focusPoint
            // In portrait orientation the normalized device-space point is (0.60, 0.60).
            let good = point.map { abs($0.x - 0.60) < 0.05 && abs($0.y - 0.60) < 0.05 } ?? false
            results["focusPoint"] = good ? "passed" : "failed"
        } else { results["focusPoint"] = "unsupported" }
        if let controls = await camera.engine.inspectControls(), controls.torchAvailable {
            camera.engine.setTorch(true)
            try? await Task.sleep(for: .milliseconds(250))
            let on = await camera.engine.inspectControls()?.torchOn == true
            camera.engine.setTorch(false)
            let off = await camera.engine.inspectControls()?.torchOn == false
            results["torch"] = on && off ? "passed" : "failed"
        } else { results["torch"] = "unsupported" }
    }

    static func runFrontCameraIfRequested(_ camera: CameraModel) async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--qushi-front-check") else { return }
        let report = URL.cachesDirectory.appendingPathComponent("QushiFrontCheck.json")
        var results = ["result": "running"]
        func write() {
            try? JSONEncoder().encode(results).write(to: report, options: .atomic)
        }
        func wait(_ predicate: () -> Bool, seconds: Double = 12) async -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            while !predicate() && ProcessInfo.processInfo.systemUptime < deadline {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
            }
            return predicate()
        }
        write()
        guard camera.ready else { results["result"] = "failed · 相机未就绪"; write(); return }
        let frames = camera.debugPreviewFrames
        camera.switchLens()
        guard await wait({ camera.frontFacing && camera.debugPreviewFrames > frames + 2 }) else {
            results["result"] = "failed · 前摄未收到预览"; write(); return
        }
        results["preview"] = "passed"
        if let controls = await camera.engine.inspectControls() {
            results["frontSupportedDimensions"] = controls.availableDimensions.joined(separator: ", ")
            results["frontPreparedDimensions"] = controls.preparedDimensions
        }
        write()
        for (name, angle, resolution, format) in [
            ("frontHEIF", CGFloat(90), PhotoResolution.maximum, PhotoFormat.heif),
            ("frontJPEG", CGFloat(90), .standard, .jpeg),
            ("frontLandscape", CGFloat(0), .maximum, .heif)
        ] {
            results["stage"] = name
            write()
            camera.engine.setRotation(angle)
            do {
                let aspect: CGFloat = angle == 90 ? 0.46 : 16.0 / 9.0
                let shot = try await camera.engine.take(film: .original, live: false, flash: false,
                                                        aspect: aspect, resolution: resolution, format: format)
                guard let original = CIImage(data: shot.data, options: [.applyOrientationProperty: true]),
                      let rendered = CIImage(data: try MediaLibrary.renderedPhoto(shot),
                                             options: [.applyOrientationProperty: true]),
                      abs(rendered.extent.width / rendered.extent.height - aspect) < 0.004 else {
                    throw CameraProblem.processing
                }
                let landscape = angle != 90
                let originalIsLandscape = original.extent.width > original.extent.height
                let previewIsLandscape = await wait({
                    guard let image = camera.preview else { return false }
                    return (image.size.width > image.size.height) == landscape
                }, seconds: 4)
                let passed = originalIsLandscape == landscape && previewIsLandscape
                results[name] = "\(passed ? "passed" : "failed") · \(Int(original.extent.width))×\(Int(original.extent.height))"
            } catch { results[name] = details(error) }
            write()
        }
        camera.engine.setRotation(90)
        if args.contains("--qushi-front-motion") {
            let audioReady = await camera.engine.enableAudio()
            if camera.supportsLive && audioReady {
                do {
                    let capture = try await camera.engine.take(film: .original, live: true, flash: false, aspect: nil)
                    defer { capture.removeTemporaryFiles() }
                    guard let movie = capture.movie else { throw CheckError.reason("前摄实况缺少动态画面") }
                    results["frontLive"] = try await verifyMotion(movie, landscape: false)
                } catch { results["frontLive"] = details(error) }
            } else {
                results["frontLive"] = audioReady ? "unsupported" : "failed · 麦克风未就绪"
            }
            await camera.changeMode(toVideo: true)
            if camera.videoMode && audioReady {
                camera.engine.setRotation(0)
                do {
                    let movie = try await recordShortClip(engine: camera.engine)
                    defer { try? FileManager.default.removeItem(at: movie) }
                    results["frontVideo"] = try await verifyMotion(movie, landscape: true)
                } catch { results["frontVideo"] = details(error) }
            } else {
                results["frontVideo"] = "failed · 录像或麦克风未就绪"
            }
            await camera.changeMode(toVideo: false)
            camera.engine.setRotation(90)
        }
        if args.contains("--qushi-front-save") {
            camera.manualShutter()
            let settled = await wait({ !camera.busy }, seconds: 45)
            results["frontAlbum"] = settled && camera.lastAssetIdentifier != nil && camera.thumbnail != nil
                ? "passed" : "failed · \(camera.notice)"
        }
        camera.switchLens()
        results["returnToRear"] = await wait({ !camera.frontFacing }) ? "passed" : "failed"
        results["stage"] = nil
        results["result"] = results.values.contains(where: { $0.hasPrefix("failed") }) ? "failed" : "passed"
        write()
    }

    private static func verifyMotion(_ url: URL, landscape: Bool) async throws -> String {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              !(try await asset.loadTracks(withMediaType: .audio).isEmpty) else {
            throw CheckError.reason("动态画面缺少视频或音轨")
        }
        let size = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let frame = CGRect(origin: .zero, size: size).applying(transform).standardized
        let duration = try await asset.load(.duration).seconds
        guard frame.width > 0, frame.height > 0, duration > 0.5,
              (frame.width > frame.height) == landscape else { throw CheckError.reason("动态画面方向或时长错误") }
        return "passed · \(Int(frame.width))×\(Int(frame.height)) · \(String(format: "%.2f", duration)) 秒 · 有声"
    }

    private struct EnduranceInterval: Codable {
        let elapsedSeconds: Int
        let previewFrames: Int
        let analysisFrames: Int
        let thermal: String
        let videoMode: Bool
        let film: String
        let ready: Bool
    }

    private struct EnduranceReport: Codable {
        var started: String
        var requiredSeconds: Int
        var actualSeconds: Int = 0
        var intervals: [EnduranceInterval] = []
        var status = "running"
    }

    static func runEnduranceIfRequested(_ camera: CameraModel) async {
        guard ProcessInfo.processInfo.arguments.contains("--qushi-endurance-check"), camera.ready else { return }
        let seconds = 20 * 60
        let start = ProcessInfo.processInfo.systemUptime
        let destination = URL.cachesDirectory.appendingPathComponent("QushiEnduranceCheck.json")
        var report = EnduranceReport(started: ISO8601DateFormatter().string(from: .now), requiredSeconds: seconds)
        let originalTemplate = camera.selected
        let selectedIDs = ["sample-01", "sample-02", "sample-06", "pose-019", "pose-020", "pose-016"]
        defer {
            camera.auto = false
            camera.film = .original
            camera.select(originalTemplate)
            camera.live = false
            camera.setZoom("1")
            try? JSONEncoder().encode(report).write(to: destination, options: .atomic)
        }

        var interval = 0
        while ProcessInfo.processInfo.systemUptime - start < Double(seconds) {
            camera.auto = false
            camera.film = Film.allCases[interval % Film.allCases.count]
            if let next = camera.templates.first(where: { $0.id == selectedIDs[interval % selectedIDs.count] }) {
                camera.select(next)
            }
            if interval % 5 == 2 {
                await camera.changeMode(toVideo: true)
            } else {
                await camera.changeMode(toVideo: false)
            }
            if !camera.videoMode && interval > 0 && interval.isMultiple(of: 4) {
                camera.switchLens()
            }
            let framesBefore = camera.debugPreviewFrames
            let analysisBefore = camera.debugAnalysisFrames
            let remaining = Double(seconds) - (ProcessInfo.processInfo.systemUptime - start)
            do { try await Task.sleep(for: .seconds(min(60, max(0.1, remaining)))) }
            catch { report.status = "interrupted"; break }
            let thermal = String(describing: ProcessInfo.processInfo.thermalState)
            let entry = EnduranceInterval(elapsedSeconds: Int(ProcessInfo.processInfo.systemUptime - start),
                                          previewFrames: camera.debugPreviewFrames - framesBefore,
                                          analysisFrames: camera.debugAnalysisFrames - analysisBefore,
                                          thermal: thermal, videoMode: camera.videoMode,
                                          film: camera.film.rawValue, ready: camera.ready)
            report.intervals.append(entry)
            report.actualSeconds = entry.elapsedSeconds
            if !entry.ready || entry.previewFrames == 0 {
                report.status = "failed · 取景中断"
                break
            }
            try? JSONEncoder().encode(report).write(to: destination, options: .atomic)
            interval += 1
        }
        if camera.videoMode { await camera.changeMode(toVideo: false) }
        if camera.frontFacing { camera.switchLens() }
        if report.status == "running" {
            report.status = report.actualSeconds >= seconds ? "passed" : "interrupted"
        }
    }

    static func runIfRequested(_ camera: CameraModel) async {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--qushi-media-check"), !started else { return }
        started = true
        var results = ["time": ISO8601DateFormatter().string(from: .now), "system": UIDevice.current.systemVersion,
                       "result": "checking"]
        write(results)
        defer {
            camera.film = .original
            camera.live = false
            camera.busy = false
            camera.recording = false
            write(results)
        }

        guard camera.ready, !camera.frontFacing, await camera.engine.enableAudio() else {
            results["result"] = "failed"
            results["details"] = "相机或麦克风未就绪"
            return
        }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard permission == .authorized || permission == .limited else {
            results["result"] = "failed"
            results["details"] = "相册读写权限未授予"
            return
        }

        let modes: [(String, Film)] = [
            ("originalLive", .original), ("ccdLive", .ccd), ("filmLive", .amber),
            ("nightLive", .night), ("fujiCoolLive", .fujiCool), ("fujiNegLive", .fujiNeg),
            ("ccdRetroLive", .ccdRetro), ("warmCCDLive", .ccdWarm), ("vividCCDLive", .ccdVivid),
            ("softFilmLive", .mist), ("cinemaFilmLive", .cinema), ("monoFilmLive", .mono)
        ]
        let selected = arguments.first { $0.hasPrefix("--qushi-only=") }.map { String($0.dropFirst(13)) }
        camera.live = true
        var success = true
        let extended = arguments.contains("--qushi-all-filters")
        let defaultModes = Set(["originalLive", "ccdLive", "filmLive", "nightLive"])
        for (key, film) in modes where selected == key || (selected == nil && (extended || defaultModes.contains(key))) {
            camera.film = film
            camera.busy = true
            do {
                let capture = try await camera.engine.take(film: film, live: true, flash: false, aspect: nil)
                defer { capture.removeTemporaryFiles() }
                let id = try await MediaLibrary.save(capture)
                results[key] = try await verifyMedia(id: id, live: true, edited: film != .original)
            } catch {
                results[key] = details(error)
                success = false
            }
            camera.busy = false
            write(results)
        }

        camera.live = false
        if selected == nil || selected == "video" {
            do {
                await camera.changeMode(toVideo: true)
                guard camera.videoMode else { throw CameraProblem.unavailable }
                camera.film = .amber
                camera.recording = true
                let recorded = try await recordShortClip(engine: camera.engine)
                camera.recording = false
                defer { try? FileManager.default.removeItem(at: recorded) }
                camera.busy = true
                let id = try await MediaLibrary.saveVideo(recorded, film: camera.film)
                results["video"] = try await verifyMedia(id: id, live: false, edited: false)
            } catch {
                results["video"] = details(error)
                success = false
            }
            camera.recording = false
            camera.busy = false
            await camera.changeMode(toVideo: false)
        }
        results["result"] = success ? "passed" : "failed"
    }

    private struct StressInterval: Codable {
        let elapsedSeconds: Int
        let previewFrames: Int
        let analysisFrames: Int
        let memoryMB: Double
        let thermal: String
        let film: String
        let poseEnabled: Bool
        let ready: Bool
    }

    private struct StressReport: Codable {
        var started: String
        var system: String
        var totalTemplates: Int
        var phaseA_poseChurn: String = "pending"
        var phaseB_burstCapture: String = "pending"
        var phaseC_modeChurn: String = "pending"
        var phaseD_collageRender: String = "pending"
        var phaseE_endurance: String = "pending"
        var peakMemoryMB: Double = 0
        var startMemoryMB: Double = 0
        var endMemoryMB: Double = 0
        var p50CaptureMs: Int = 0
        var p95CaptureMs: Int = 0
        var enduranceIntervals: [StressInterval] = []
        var result: String = "running"
    }

    private static func currentMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return (Double(info.phys_footprint) / 1_048_576.0 * 10).rounded() / 10
    }

    static func runStressCheckIfRequested(_ camera: CameraModel) async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--qushi-stress-check"), camera.ready else { return }
        let minutes = args.first(where: { $0.hasPrefix("--qushi-stress-minutes=") })
            .flatMap { Int($0.dropFirst(23)) } ?? 5
        let destination = URL.cachesDirectory.appendingPathComponent("QushiStressCheck.json")
        var report = StressReport(
            started: ISO8601DateFormatter().string(from: .now),
            system: UIDevice.current.systemVersion,
            totalTemplates: camera.templates.count
        )
        let startMem = currentMemoryMB()
        report.startMemoryMB = startMem
        report.peakMemoryMB = startMem
        func persist() {
            let m = currentMemoryMB()
            report.peakMemoryMB = max(report.peakMemoryMB, m)
            report.endMemoryMB = m
            if let data = try? JSONEncoder().encode(report) {
                try? data.write(to: destination, options: .atomic)
            }
        }
        persist()

        let originalTemplate = camera.selected
        let originalPoseEnabled = camera.poseEnabled
        defer {
            camera.poseEnabled = originalPoseEnabled
            camera.select(originalTemplate)
            camera.film = .original
            camera.filmIntensity = 1.0
            camera.dateStampEnabled = false
            camera.live = false
            camera.auto = false
            camera.setZoom("1")
            camera.engine.setRotation(90)
            persist()
        }

        // Phase A: 300 rapid pose + film + pose-switch transitions & memory audit
        let pool = camera.templates
        let films = Film.allCases
        for i in 0..<300 {
            if !pool.isEmpty {
                let target = pool[(i * 7) % pool.count]
                camera.select(target)
                _ = CameraModel.image(at: target.image, pixels: 480)
                _ = CameraModel.image(at: target.mask, pixels: 480)
            }
            camera.film = films[i % films.count]
            camera.filmIntensity = i.isMultiple(of: 3) ? 0.65 : 1.0
            camera.dateStampEnabled = i.isMultiple(of: 2)
            camera.poseAdjustment = i.isMultiple(of: 5)
                ? PoseAdjustment(scale: 1.15, offsetX: 0.04, offsetY: -0.03)
                : .identity
            if i.isMultiple(of: 50) {
                report.peakMemoryMB = max(report.peakMemoryMB, currentMemoryMB())
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        // Verify turning poseEnabled off stops Vision analysis frames completely
        camera.poseEnabled = false
        try? await Task.sleep(for: .milliseconds(350))
        let analysisWhileOffStart = camera.debugAnalysisFrames
        try? await Task.sleep(for: .milliseconds(700))
        let analysisDeltaOff = camera.debugAnalysisFrames - analysisWhileOffStart
        camera.poseEnabled = true
        let memAfterA = currentMemoryMB()
        let phaseAPassed = analysisDeltaOff == 0 && camera.ready
        report.phaseA_poseChurn = "\(phaseAPassed ? "passed" : "failed") · 300 次切姿势/滤镜 · 关姿势分析增量 \(analysisDeltaOff) · 内存 \(memAfterA) MB"
        persist()

        // Phase B: 20 rapid multi-mode still captures & filter/dateStamp render checks (in-memory only)
        var latenciesMs: [Int] = []
        var samplePhotos: [UIImage] = []
        var burstFailures = 0
        let burstConfigs: [(Film, Double, Bool, PhotoResolution, PhotoFormat, CGFloat?)] = [
            (.fujiCool, 1.0, true, .maximum, .heif, 0.75),
            (.ccdRetro, 0.7, true, .standard, .jpeg, 1.0),
            (.fujiNeg, 1.0, false, .maximum, .heif, 9.0 / 16.0),
            (.ccd, 0.85, true, .standard, .heif, nil),
            (.original, 1.0, false, .maximum, .heif, nil)
        ]
        let tempBefore = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).count) ?? 0
        for i in 0..<20 {
            let cfg = burstConfigs[i % burstConfigs.count]
            let t0 = ProcessInfo.processInfo.systemUptime
            do {
                let shot = try await camera.engine.take(
                    film: cfg.0, live: false, flash: false, aspect: cfg.5,
                    resolution: cfg.3, format: cfg.4, intensity: cfg.1, dateStamp: cfg.2
                )
                defer { shot.removeTemporaryFiles() }
                let bytes = try MediaLibrary.renderedPhoto(shot)
                guard !bytes.isEmpty else { throw CameraProblem.processing }
                if samplePhotos.count < 4, let img = UIImage(data: bytes) {
                    samplePhotos.append(img)
                }
                latenciesMs.append(Int(((ProcessInfo.processInfo.systemUptime - t0) * 1000).rounded()))
            } catch {
                burstFailures += 1
            }
            report.peakMemoryMB = max(report.peakMemoryMB, currentMemoryMB())
        }
        let tempAfter = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).count) ?? 0
        let sortedLat = latenciesMs.sorted()
        if !sortedLat.isEmpty {
            report.p50CaptureMs = sortedLat[sortedLat.count / 2]
            report.p95CaptureMs = sortedLat[min(sortedLat.count - 1, Int(Double(sortedLat.count) * 0.95))]
        }
        let tempLeak = max(0, tempAfter - tempBefore)
        report.phaseB_burstCapture = "\(burstFailures == 0 ? "passed" : "failed") · \(20 - burstFailures)/20 成功 · P50 \(report.p50CaptureMs)ms · P95 \(report.p95CaptureMs)ms · 临时残留 \(tempLeak)"
        persist()

        // Phase C: 12 rounds of rapid Photo <-> Video <-> Front/Rear <-> Optical Zoom churn
        var modeFailures = 0
        for i in 0..<12 {
            let toVideo = i.isMultiple(of: 2)
            let ok = await camera.engine.setVideoMode(toVideo)
            if ok { camera.videoMode = toVideo } else { modeFailures += 1 }
            if !toVideo && !camera.labels.isEmpty {
                camera.setZoom(camera.labels[i % camera.labels.count])
            }
            if i == 5 || i == 11 {
                camera.switchLens()
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        if camera.videoMode { _ = await camera.engine.setVideoMode(false); camera.videoMode = false }
        if camera.frontFacing { camera.switchLens(); try? await Task.sleep(for: .milliseconds(450)) }
        camera.setZoom("1")
        let framesCheckBefore = camera.debugPreviewFrames
        try? await Task.sleep(for: .milliseconds(700))
        let framesAlive = camera.debugPreviewFrames > framesCheckBefore
        report.phaseC_modeChurn = "\(modeFailures == 0 && framesAlive ? "passed" : "failed") · 12 轮模式/镜头/变焦切换 · 预览恢复 \(framesAlive ? "正常" : "中断")"
        persist()

        // Phase D: Collage Studio 4 layouts x 4 palettes = 16 high-res 1800px renders
        var collageOK = 0
        let inputs = samplePhotos.isEmpty ? [camera.preview].compactMap { $0 } : samplePhotos
        if !inputs.isEmpty {
            for layout in CollageLayout.allCases {
                for palette in CollagePalette.allCases {
                    autoreleasepool {
                        let out = CollageStudioView.renderCollage(
                            photos: inputs, layout: layout, palette: palette,
                            headline: "STRESS TEST", subtitle: layout.rawValue, includeDate: true, width: 1800
                        )
                        if let jpg = out.jpegData(compressionQuality: 0.9), jpg.count > 20_000, Int(out.size.width) == 1800 {
                            collageOK += 1
                        }
                    }
                }
            }
        }
        report.phaseD_collageRender = "\(collageOK == 16 ? "passed" : "failed") · \(collageOK)/16 版式×底色 1800px 渲染通过 · 内存 \(currentMemoryMB()) MB"
        persist()

        // Phase E: Sustained thermal & FPS endurance monitoring
        let totalSeconds = max(60, minutes * 60)
        let enduranceStart = ProcessInfo.processInfo.systemUptime
        var step = 0
        var endurancePassed = true
        while ProcessInfo.processInfo.systemUptime - enduranceStart < Double(totalSeconds) {
            camera.film = films[step % films.count]
            camera.dateStampEnabled = step.isMultiple(of: 2)
            camera.poseEnabled = !(step % 5 == 4)
            if camera.poseEnabled, !pool.isEmpty {
                camera.select(pool[(step * 19) % pool.count])
            }
            let f0 = camera.debugPreviewFrames
            let a0 = camera.debugAnalysisFrames
            let remaining = Double(totalSeconds) - (ProcessInfo.processInfo.systemUptime - enduranceStart)
            do { try await Task.sleep(for: .seconds(min(30, max(1, remaining)))) }
            catch { endurancePassed = false; break }
            let thermal = String(describing: ProcessInfo.processInfo.thermalState)
            let interval = StressInterval(
                elapsedSeconds: Int(ProcessInfo.processInfo.systemUptime - enduranceStart),
                previewFrames: camera.debugPreviewFrames - f0,
                analysisFrames: camera.debugAnalysisFrames - a0,
                memoryMB: currentMemoryMB(),
                thermal: thermal,
                film: camera.film.rawValue,
                poseEnabled: camera.poseEnabled,
                ready: camera.ready
            )
            report.enduranceIntervals.append(interval)
            if !interval.ready || interval.previewFrames == 0 {
                endurancePassed = false
                break
            }
            persist()
            step += 1
        }
        let maxThermal = report.enduranceIntervals.map(\.thermal).last ?? "nominal"
        report.phaseE_endurance = "\(endurancePassed ? "passed" : "failed") · \(report.enduranceIntervals.count) 时段(\(totalSeconds)s) · 末期热态 \(maxThermal) · 峰值内存 \(report.peakMemoryMB) MB"
        let allPassed = report.phaseA_poseChurn.hasPrefix("passed")
            && report.phaseB_burstCapture.hasPrefix("passed")
            && report.phaseC_modeChurn.hasPrefix("passed")
            && report.phaseD_collageRender.hasPrefix("passed")
            && report.phaseE_endurance.hasPrefix("passed")
        report.result = allPassed ? "passed" : "failed"
        persist()
    }

    static func runAISceneCheckIfRequested(_ camera: CameraModel) async {
        guard ProcessInfo.processInfo.arguments.contains("--qushi-ai-scene-check") else { return }
        let report = URL.cachesDirectory.appendingPathComponent("QushiAISceneCheck.json")
        var results: [String: String] = [
            "system": UIDevice.current.systemVersion,
            "result": "running"
        ]
        func persist() {
            if let data = try? JSONEncoder().encode(results) {
                try? data.write(to: report, options: .atomic)
            }
        }
        func wait(_ predicate: () -> Bool, seconds: Double = 8) async -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            while !predicate() && ProcessInfo.processInfo.systemUptime < deadline {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
            }
            return predicate()
        }
        let originalPoseEnabled = camera.poseEnabled
        let originalAIEnabled = camera.aiSceneEnabled
        let originalAutoApply = camera.aiAutoApplyPose
        let originalTemplate = camera.selected
        defer {
            camera.poseEnabled = originalPoseEnabled
            camera.aiSceneEnabled = originalAIEnabled
            camera.aiAutoApplyPose = originalAutoApply
            camera.select(originalTemplate)
            if camera.frontFacing { camera.switchLens() }
            persist()
        }
        persist()

        guard await wait({ camera.ready && camera.preview != nil && !camera.frontFacing }, seconds: 10) else {
            results["result"] = "failed"
            results["details"] = "相机未就绪"
            return
        }
        camera.poseEnabled = true
        camera.aiSceneEnabled = true
        camera.aiAutoApplyPose = false

        let rearStart = camera.debugSceneSignals
        let gotRearSignals = await wait({ camera.debugSceneSignals >= rearStart + 2 }, seconds: 8)
        let rearDelta = camera.debugSceneSignals - rearStart
        let rearBadge = camera.sceneRecommendation?.detection.badgeText ?? "中性场景(待识别)"
        let rearPool = camera.sceneRecommendation?.pool.count ?? 0
        results["rearScenePipeline"] = "\(gotRearSignals ? "passed" : "failed") · 信号 +\(rearDelta) · 当前 \(rearBadge) · 候选 \(rearPool)"
        persist()

        camera.switchLens()
        let frontDetected = await wait({
            camera.frontFacing && camera.sceneRecommendation?.detection.scene == .selfie
        }, seconds: 8)
        let frontPool = camera.sceneRecommendation?.pool.count ?? 0
        let frontHD = camera.sceneRecommendation?.visibleCards.filter { !$0.isRecordingReference }.count ?? 0
        results["frontSelfieDetection"] = "\(frontDetected && frontPool >= 3 ? "passed" : "failed") · 候选 \(frontPool) · 首批高清 \(frontHD)/3"
        persist()

        var applyPassed = false
        if let firstCard = camera.sceneRecommendation?.visibleCards.first {
            camera.applyRecommendedPose(firstCard)
            applyPassed = camera.selected?.id == firstCard.id && !camera.aiSceneExpanded
            results["applyRecommendedPose"] = "\(applyPassed ? "passed" : "failed") · 套用 \(firstCard.title)"
        } else {
            results["applyRecommendedPose"] = "failed · 无推荐卡片可套用"
        }
        persist()

        camera.switchLens()
        _ = await wait({ !camera.frontFacing }, seconds: 6)

        camera.poseEnabled = false
        try? await Task.sleep(for: .milliseconds(350))
        let offStart = camera.debugSceneSignals
        try? await Task.sleep(for: .milliseconds(1300))
        let offDelta = camera.debugSceneSignals - offStart
        let clearedWhenOff = camera.sceneRecommendation == nil && offDelta == 0
        results["poseOffStopsAI"] = "\(clearedWhenOff ? "passed" : "failed") · 关闭姿势后信号增量 \(offDelta)"
        persist()

        let allOK = gotRearSignals && frontDetected && frontPool >= 3 && applyPassed && clearedWhenOff
        results["result"] = allOK ? "passed" : "failed"
        persist()
    }

    static func runV060CheckIfRequested(_ camera: CameraModel) async {
        guard ProcessInfo.processInfo.arguments.contains("--qushi-v060-check") else { return }
        let report = URL.cachesDirectory.appendingPathComponent("QushiV060Check.json")
        var results: [String: String] = [
            "system": UIDevice.current.systemVersion,
            "result": "running"
        ]
        func persist() {
            if let data = try? JSONEncoder().encode(results) {
                try? data.write(to: report, options: .atomic)
            }
        }
        func wait(_ predicate: () -> Bool, seconds: Double = 8) async -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            while !predicate() && ProcessInfo.processInfo.systemUptime < deadline {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
            }
            return predicate()
        }
        let originalFilm = camera.film
        let originalZoom = camera.zoom
        let originalSmile = camera.smileShutterEnabled
        defer {
            camera.film = originalFilm
            camera.setZoom(originalZoom)
            camera.smileShutterEnabled = originalSmile
            persist()
        }
        persist()

        guard await wait({ camera.ready && camera.preview != nil && !camera.frontFacing }, seconds: 10) else {
            results["result"] = "failed"
            results["details"] = "相机未就绪"
            return
        }

        // 1. Capture live still in memory & verify real iPhone EXIF extraction + all 4 EXIF frames + 3 date stamps
        do {
            let shot = try await camera.engine.take(film: .fujiCool, live: false, flash: false, aspect: nil,
                                                    resolution: .standard, format: .jpeg,
                                                    intensity: 1.0, dateStamp: true,
                                                    dateStampStyle: .appleMinimal, frameStyle: .minimalWhite)
            defer { shot.removeTemporaryFiles() }
            let exif = PhotoExifSummary.extract(from: shot.data, filmName: Film.fujiCool.rawValue, captureDate: shot.captureDate)
            let framedData = try MediaLibrary.renderedPhoto(shot)
            guard let baseCG = MediaLibrary.reviewPhoto(shot) else { throw CameraProblem.processing }
            var frameCount = 0
            for style in PhotoFrameStyle.allCases where style != .none {
                if let out = ExifWatermarkRenderer.render(cgImage: baseCG, exif: exif, style: style, maxDimension: 1200),
                   let jpg = ExifWatermarkRenderer.encodeJPEG(out), jpg.count > 10_000 {
                    frameCount += 1
                }
            }
            let exifOK = !exif.model.isEmpty && !exif.parameterLine.isEmpty && !framedData.isEmpty && frameCount == 4
            results["exifAndFrames"] = "\(exifOK ? "passed" : "failed") · \(exif.model) · \(exif.parameterLine) · \(frameCount)/4 边框"
        } catch {
            results["exifAndFrames"] = details(error)
        }
        persist()

        // 2. Verify AI scene recipe apply + undo restores film & zoom
        let dummyDet = AISceneDetection(scene: .cafe, confidence: 0.9, detectedPeople: 1, subtitle: "探店")
        let dummyRec = AISceneRecommendation(detection: dummyDet, pool: Array(camera.templates.prefix(3)))
        let beforeFilm = camera.film
        let beforeZoom = camera.zoom
        camera.toggleSceneRecipe(dummyRec)
        let appliedOK = camera.isRecipeApplied(for: dummyRec) && camera.film == .ccdRetro
        camera.toggleSceneRecipe(dummyRec)
        let revertedOK = camera.film == beforeFilm && camera.zoom == beforeZoom
        results["aiRecipeToggle"] = "\(appliedOK && revertedOK ? "passed" : "failed") · 套用与还原一致"
        persist()

        // 3. Verify live face-expression pipeline starts when smile shutter is enabled and stops cleanly
        let faceStart = camera.debugFaceChecks
        camera.smileShutterEnabled = true
        let gotFaceFrames = await wait({ camera.debugFaceChecks >= faceStart + 2 }, seconds: 6)
        camera.smileShutterEnabled = false
        try? await Task.sleep(for: .milliseconds(350))
        let offStart = camera.debugFaceChecks
        try? await Task.sleep(for: .milliseconds(700))
        let offDelta = camera.debugFaceChecks - offStart
        results["faceExpressionPipeline"] = "\(gotFaceFrames && offDelta == 0 ? "passed" : "failed") · 启用 +\(camera.debugFaceChecks - faceStart) · 关闭增量 \(offDelta)"
        persist()

        let passed = results["exifAndFrames"]?.hasPrefix("passed") == true
            && results["aiRecipeToggle"]?.hasPrefix("passed") == true
            && results["faceExpressionPipeline"]?.hasPrefix("passed") == true
        results["result"] = passed ? "passed" : "failed"
        persist()
    }

    private static func recordShortClip(engine: CameraEngine) async throws -> URL {
        let stopTask = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            engine.stopRecording()
        }
        defer { stopTask.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            engine.record { continuation.resume(with: $0) }
        }
    }

    private static func verifyMedia(id: String, live: Bool, edited: Bool) async throws -> String {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw CheckError.reason("相册未返回刚保存的素材")
        }
        if live && !asset.mediaSubtypes.contains(.photoLive) { throw CheckError.reason("相册未识别为实况照片") }
        let resources = PHAssetResource.assetResources(for: asset)
        if edited {
            guard let still = resources.first(where: { $0.type == .fullSizePhoto }) else {
                throw CheckError.reason("相册未返回滤镜处理后的静态照片")
            }
            let stillURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            defer { try? FileManager.default.removeItem(at: stillURL) }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: still, toFile: stillURL, options: nil) { error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
            guard let image = UIImage(contentsOfFile: stillURL.path), image.size.width > 0 else {
                throw CheckError.reason("滤镜实况的静态资源无法解码")
            }
        }
        let kind: PHAssetResourceType = live ? (edited ? .fullSizePairedVideo : .pairedVideo) : .video
        guard let resource = resources.first(where: { $0.type == kind }) else {
            let types = resources.map { String($0.type.rawValue) }.joined(separator: ",")
            throw CheckError.reason("相册未返回预期的动态画面，资源类型 \(types)")
        }
        let target = MediaLibrary.temporaryMovie()
        defer { try? FileManager.default.removeItem(at: target) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: target, options: nil) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        let media = AVURLAsset(url: target)
        let duration = try await media.load(.duration)
        let audio = try await media.loadTracks(withMediaType: .audio)
        let video = try await media.loadTracks(withMediaType: .video)
        guard duration.seconds > 0.5, !audio.isEmpty, !video.isEmpty else {
            throw CheckError.reason("成片缺少可读的画面或音轨")
        }
        return "passed · \(String(format: "%.2f", duration.seconds)) s · video + audio"
    }

    private static func details(_ error: Error) -> String {
        if case CameraProblem.originalSaved(let cause) = error {
            return "failed · 原件已保存 · \(details(cause))"
        }
        let underlying = error as NSError
        return "failed · \(underlying.domain) \(underlying.code) · \(error.localizedDescription)"
    }

    private static func write(_ results: [String: String]) {
        if let data = try? JSONEncoder().encode(results) { try? data.write(to: report, options: .atomic) }
    }

    enum CheckError: LocalizedError {
        case reason(String)
        var errorDescription: String? {
            switch self { case .reason(let message): message }
        }
    }
}
#endif
