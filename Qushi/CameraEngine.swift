import AVFoundation
import CoreImage
import UIKit
import Vision

// Capture state is owned by control; analysis state is owned by video.
final class CameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let control = DispatchQueue(label: "studio.aceskills.qushi.camera", qos: .userInitiated)
    private let video = DispatchQueue(label: "studio.aceskills.qushi.frames", qos: .userInitiated)
    private let previewContext = CIContext()
    private let photo = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let movie = AVCaptureMovieFileOutput()
    private var camera: AVCaptureDeviceInput?
    private var microphone: AVCaptureDeviceInput?
    private var stillDelegate: PhotoDelegate?
    private var movieDelegate: MovieDelegate?
    private var rotation: CGFloat = 90
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var currentFilm = Film.original
    private var currentFilmIntensity: Double = 1.0
    private var currentDateStamp = false
    private var currentDateStampStyle: DateStampStyle = .appleMinimal
    private var detection = false
    private var faceExpression = false
    private var sceneRecognition = false
    private var poseAnalysis = PoseAnalysis.body
    private var nightEnabled = false
    private var exposureBias: Float = 0
    private var torchEnabled = false
    private var requestedZoom: Double = 1
    private lazy var backTriple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
    private var lastDetection: CFTimeInterval = 0
    private var lastFaceCheck: CFTimeInterval = 0
    private var lastSceneCheck: CFTimeInterval = 0
    private var lastDetectedPeopleCount = 0
    private var lastPreview: CFTimeInterval = 0
    var onPreview: ((UIImage) -> Void)?
    var onPositions: (([PersonPose], CGFloat) -> Void)?
    var onFaceExpression: ((FaceExpressionState) -> Void)?
    var onSceneSignal: ((SceneSignal) -> Void)?
    var onCamera: (([String], Bool, Bool, Bool, Bool) -> Void)?
    var onPhotoCapabilities: ((PhotoCapabilities) -> Void)?
    var isFront: Bool { camera?.device.position == .front }

    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraProblem.denied }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            control.async {
                do {
                    if self.camera == nil { try self.configure() }
                    if !self.session.isRunning { self.session.startRunning() }
                    self.reportCamera()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configure() throws {
        guard let device = getDevice(position: .back) ?? getDevice(position: .front) else {
            throw CameraProblem.unavailable
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(photo) else {
            session.commitConfiguration()
            throw CameraProblem.unavailable
        }
        session.addInput(input)
        camera = input
        session.addOutput(photo)
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(self, queue: video)
        if session.canAddOutput(frames) { session.addOutput(frames) }
        updatePhotoCapabilities()
        session.commitConfiguration()
        updateConnections()
        applyZoom()
    }

    private func getDevice(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
        guard position == .back, let backTriple else { return wide }
        // Individual rear cameras expose their high-resolution capture formats.
        // The virtual triple camera supplies the system's optical zoom cutovers.
        let tele = opticalBasis(.builtInTelephotoCamera)
        let kind: AVCaptureDevice.DeviceType = requestedZoom < 0.95 ? .builtInUltraWideCamera
            : tele > 1 && requestedZoom >= tele - 0.06 ? .builtInTelephotoCamera : .builtInWideAngleCamera
        guard let physical = backTriple.constituentDevices.first(where: { $0.deviceType == kind }),
              physical.formats.contains(where: { $0.supportedMaxPhotoDimensions.contains { max($0.width, $0.height) >= 7500 } })
        else { return backTriple }
        return physical
    }

    private func opticalBasis(_ type: AVCaptureDevice.DeviceType) -> Double {
        let factors = backTriple?.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue) ?? []
        let main = factors.first ?? 1
        switch type {
        case .builtInUltraWideCamera, .builtInTripleCamera: return 1 / main
        case .builtInTelephotoCamera: return (factors.last ?? main) / main
        default: return 1
        }
    }

    private func opticalBasis(_ device: AVCaptureDevice) -> Double {
        device.position == .back ? opticalBasis(device.deviceType) : 1
    }

    func stop() {
        control.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func reportCamera() {
        guard let device = camera?.device else { return }
        let lensGroup = device.position == .back ? backTriple ?? device : device
        let reference = lensGroup.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 1
        let minimum = Double(lensGroup.minAvailableVideoZoomFactor)
        let maximum = Double(lensGroup.maxAvailableVideoZoomFactor)
        let opticalFactors = lensGroup.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue)
        var proposed: [Double] = ([minimum] + opticalFactors).map { $0 / reference } + [1, 2]
        var effectiveMax = maximum
        if device.position == .back {
            let tele = opticalBasis(.builtInTelephotoCamera)
            let teleDevice = backTriple?.constituentDevices.first { $0.deviceType == .builtInTelephotoCamera }
            let teleSupports48MP = teleDevice?.formats.contains {
                $0.supportedMaxPhotoDimensions.contains { max($0.width, $0.height) >= 7500 }
            } == true
            if tele >= 3.5 && teleSupports48MP {
                proposed.append(tele * 2)
                if let teleDevice {
                    effectiveMax = max(effectiveMax, Double(teleDevice.maxAvailableVideoZoomFactor) * tele * reference)
                }
            }
        }
        var supported = Set<Double>()
        for level in proposed where level * reference <= effectiveMax && level * reference >= minimum - 0.08 {
            supported.insert((level * 10).rounded() / 10)
        }
        let labels: [String] = supported.sorted().map { value in
            if value.rounded() == value { return String(Int(value)) }
            return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        onCamera?(labels, photo.isLivePhotoCaptureSupported, device.hasFlash, device.hasTorch, isFront)
        let dimensions = captureDimensions(for: device)
        onPhotoCapabilities?(PhotoCapabilities(
            standardMP: dimensions.first.map(megapixels) ?? 0,
            maximumMP: dimensions.last.map(megapixels) ?? 0,
            supportsHEIF: photo.availablePhotoCodecTypes.contains(.hevc),
            minimumExposure: max(-3, device.minExposureTargetBias),
            maximumExposure: min(3, device.maxExposureTargetBias)
        ))
    }

    func switchCamera() {
        control.async {
            let position: AVCaptureDevice.Position = self.isFront ? .back : .front
            self.requestedZoom = 1
            if let device = self.getDevice(position: position) { self.replaceCamera(with: device) }
        }
    }

    private func replaceCamera(with device: AVCaptureDevice) {
        guard let old = camera, old.device.uniqueID != device.uniqueID,
              stillDelegate == nil, movieDelegate == nil,
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        if torchEnabled { applyTorch(false) }
        session.beginConfiguration()
        session.removeInput(old)
        if session.canAddInput(input) {
            session.addInput(input)
            camera = input
        } else {
            session.addInput(old)
        }
        updatePhotoCapabilities()
        session.commitConfiguration()
        updateConnections()
        applyZoom()
        applyNightCapabilities()
        applyExposureBias()
        applyTorch(torchEnabled)
        reportCamera()
    }

    private func updatePhotoCapabilities() {
        if session.outputs.contains(photo) {
            photo.maxPhotoQualityPrioritization = .quality
            photo.isLivePhotoCaptureEnabled = photo.isLivePhotoCaptureSupported
            if let largest = camera?.device.activeFormat.supportedMaxPhotoDimensions.max(by: {
                Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
            }) { photo.maxPhotoDimensions = largest }
        }
    }

    private func megapixels(_ dimensions: CMVideoDimensions) -> Int {
        Int((Double(dimensions.width) * Double(dimensions.height) / 1_000_000).rounded())
    }

    private func captureDimensions(for device: AVCaptureDevice) -> [CMVideoDimensions] {
        let advertised = device.activeFormat.supportedMaxPhotoDimensions.sorted {
            Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
        }
        // 24 MP is delivered via a deferred photo proxy on compatible devices.
        // This immediate capture pipeline requests the largest other supported size.
        let immediate = advertised.filter { $0.width != 5712 || $0.height != 4284 }
        return immediate.isEmpty ? advertised : immediate
    }

    func setExposureBias(_ value: Float) {
        control.async {
            self.exposureBias = value
            self.applyExposureBias()
        }
    }

    private func applyExposureBias() {
        guard let device = camera?.device else { return }
        do {
            try device.lockForConfiguration()
            let bias = min(device.maxExposureTargetBias, max(device.minExposureTargetBias, exposureBias))
            device.setExposureTargetBias(bias, completionHandler: nil)
            device.unlockForConfiguration()
        } catch { return }
    }

    #if DEBUG
    struct CaptureFormatEvidence: Codable {
        let device: String
        let active: [String]
        let available: [String]
        let models: [String]
    }

    func inspectCaptureFormats() async -> [CaptureFormatEvidence] {
        await withCheckedContinuation { continuation in
            control.async {
                let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [
                    .builtInTripleCamera, .builtInUltraWideCamera, .builtInWideAngleCamera,
                    .builtInTelephotoCamera, .builtInTrueDepthCamera
                ], mediaType: .video, position: .unspecified).devices
                func describe(_ dimensions: CMVideoDimensions) -> String { "\(dimensions.width)×\(dimensions.height)" }
                continuation.resume(returning: devices.map { device in
                    CaptureFormatEvidence(device: device.deviceType.rawValue + " / " + device.localizedName,
                        active: device.activeFormat.supportedMaxPhotoDimensions.map(describe),
                        available: Set(device.formats.flatMap(\.supportedMaxPhotoDimensions).map(describe)).sorted(),
                        models: device.formats.filter { $0.supportedMaxPhotoDimensions.contains { $0.width >= 7500 } }.map {
                            describe(CMVideoFormatDescriptionGetDimensions($0.formatDescription))
                        })
                })
            }
        }
    }

    struct DeviceControls {
        let actualZoom: CGFloat
        let torchAvailable: Bool
        let torchOn: Bool
        let supportsFocusPoint: Bool
        let focusPoint: CGPoint
        let angle: CGFloat?
        let availableDimensions: [String]
        let preparedDimensions: String
        let exposureBias: Float
    }

    func inspectControls() async -> DeviceControls? {
        await withCheckedContinuation { continuation in
            control.async {
                guard let device = self.camera?.device else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: DeviceControls(
                    actualZoom: device.videoZoomFactor * self.opticalBasis(device),
                    torchAvailable: device.hasTorch && device.isTorchAvailable,
                    torchOn: device.torchMode == .on,
                    supportsFocusPoint: device.isFocusPointOfInterestSupported,
                    focusPoint: device.focusPointOfInterest,
                    angle: self.photo.connection(with: .video)?.videoRotationAngle,
                    availableDimensions: device.activeFormat.supportedMaxPhotoDimensions.map { "\($0.width)×\($0.height)" },
                    preparedDimensions: "\(self.photo.maxPhotoDimensions.width)×\(self.photo.maxPhotoDimensions.height)",
                    exposureBias: device.exposureTargetBias
                ))
            }
        }
    }
    #endif

    func setRotation(_ angle: CGFloat) {
        control.async {
            self.rotation = angle
            self.updateConnections()
        }
    }

    private func updateConnections() {
        guard let device = camera?.device else { return }
        if rotationCoordinator?.device !== device {
            rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        }
        let orientation: AVCaptureVideoOrientation
        switch rotation {
        case 0: orientation = .landscapeRight
        case 180: orientation = .landscapeLeft
        case 270: orientation = .portraitUpsideDown
        default: orientation = .portrait
        }
        for output in [photo as AVCaptureOutput, frames, movie] {
            guard let link = output.connection(with: .video) else { continue }
            if #available(iOS 27.0, *), let rotationCoordinator {
                let angle = rotationCoordinator.videoRotationAngleRelative(toDeviceOrientation: orientation)
                if link.isVideoRotationAngleSupported(angle) { link.videoRotationAngle = angle }
            } else if link.isVideoOrientationSupported {
                // Older iOS releases use the camera connection to account for sensor mounting.
                link.videoOrientation = orientation
            } else if link.isVideoRotationAngleSupported(rotation) {
                link.videoRotationAngle = rotation
            }
            if link.isVideoMirroringSupported {
                link.automaticallyAdjustsVideoMirroring = false
                link.isVideoMirrored = isFront
            }
        }
    }

    func setZoom(_ label: String) {
        control.async {
            guard let number = Double(label), self.stillDelegate == nil, self.movieDelegate == nil else { return }
            self.requestedZoom = number
            if !self.isFront, let device = self.getDevice(position: .back) {
                self.replaceCamera(with: device)
            }
            self.applyZoom()
        }
    }

    private func applyZoom() {
        guard let device = camera?.device else { return }
        let value = min(device.maxAvailableVideoZoomFactor,
                        max(device.minAvailableVideoZoomFactor, requestedZoom / opticalBasis(device)))
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = value
            device.unlockForConfiguration()
        } catch { return }
    }

    func focus(at imagePoint: CGPoint) {
        control.async {
            guard let device = self.camera?.device else { return }
            let source: CGPoint
            let angle = self.frames.connection(with: .video)?.videoRotationAngle ?? self.rotation
            switch angle {
            case 0: source = CGPoint(x: self.isFront ? 1 - imagePoint.x : imagePoint.x, y: imagePoint.y)
            case 180: source = CGPoint(x: self.isFront ? imagePoint.x : 1 - imagePoint.x, y: 1 - imagePoint.y)
            case 270: source = CGPoint(x: 1 - imagePoint.y, y: self.isFront ? 1 - imagePoint.x : imagePoint.x)
            default: source = CGPoint(x: imagePoint.y, y: self.isFront ? imagePoint.x : 1 - imagePoint.x)
            }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = source
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = source
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch { return }
        }
    }

    func setTorch(_ enabled: Bool) {
        control.async {
            self.torchEnabled = enabled
            self.applyTorch(enabled)
        }
    }

    private func applyTorch(_ enabled: Bool) {
        guard let device = camera?.device, device.hasTorch, device.isTorchAvailable else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = enabled ? .on : .off
            device.unlockForConfiguration()
        } catch { return }
    }

    private func applyNightCapabilities() {
        guard let device = camera?.device, device.isLowLightBoostSupported else { return }
        do {
            try device.lockForConfiguration()
            device.automaticallyEnablesLowLightBoostWhenAvailable = nightEnabled
            device.unlockForConfiguration()
        } catch { return }
    }

    func setNightMode(_ enabled: Bool) {
        control.async {
            guard self.nightEnabled != enabled else { return }
            self.nightEnabled = enabled
            self.applyNightCapabilities()
        }
    }

    func setAnalysis(film: Film, intensity: Double = 1.0, dateStamp: Bool = false,
                     dateStampStyle: DateStampStyle = .appleMinimal,
                     enabled: Bool, analysis: PoseAnalysis,
                     sceneRecognition: Bool = false, faceExpression: Bool = false) {
        video.async {
            self.currentFilm = film
            self.currentFilmIntensity = intensity
            self.currentDateStamp = dateStamp
            self.currentDateStampStyle = dateStampStyle
            self.detection = enabled
            self.poseAnalysis = analysis
            self.sceneRecognition = sceneRecognition
            self.faceExpression = faceExpression
            if !sceneRecognition { self.lastSceneCheck = 0 }
            if !faceExpression { self.lastFaceCheck = 0 }
        }
    }

    func enableAudio() async -> Bool {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return false }
        return await withCheckedContinuation { continuation in
            control.async {
                defer { continuation.resume(returning: self.microphone != nil) }
                guard self.microphone == nil, let device = AVCaptureDevice.default(for: .audio),
                      let input = try? AVCaptureDeviceInput(device: device) else { return }
                self.session.beginConfiguration()
                if self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.microphone = input
                }
                self.session.commitConfiguration()
            }
        }
    }

    func take(film: Film, live: Bool, flash: Bool, aspect: CGFloat?,
              resolution: PhotoResolution = .maximum, format: PhotoFormat = .heif,
              intensity: Double = 1.0, dateStamp: Bool = false,
              dateStampStyle: DateStampStyle = .appleMinimal,
              frameStyle: PhotoFrameStyle = .none) async throws -> PhotoCapture {
        try await withCheckedThrowingContinuation { continuation in
            control.async {
                guard self.session.isRunning, self.session.outputs.contains(self.photo),
                      self.stillDelegate == nil else {
                    continuation.resume(throwing: CameraProblem.unavailable)
                    return
                }
                let codec = format == .heif && self.photo.availablePhotoCodecTypes.contains(.hevc)
                    ? AVVideoCodecType.hevc : AVVideoCodecType.jpeg
                let settings = self.photo.availablePhotoCodecTypes.contains(codec)
                    ? AVCapturePhotoSettings(format: [AVVideoCodecKey: codec]) : AVCapturePhotoSettings()
                if let device = self.camera?.device {
                    let dimensions = self.captureDimensions(for: device)
                    let requested = live || resolution == .standard ? dimensions.first : dimensions.last
                    if let requested { settings.maxPhotoDimensions = requested }
                }
                if flash, self.photo.supportedFlashModes.contains(.on) {
                    settings.flashMode = .on
                } else if film == .night, self.photo.supportedFlashModes.contains(.auto) {
                    settings.flashMode = .auto
                }
                if !live {
                    settings.photoQualityPrioritization = self.photo.maxPhotoQualityPrioritization
                }
                if live {
                    guard self.photo.isLivePhotoCaptureEnabled else {
                        continuation.resume(throwing: CameraProblem.unsupportedLive)
                        return
                    }
                    settings.livePhotoMovieFileURL = MediaLibrary.temporaryMovie()
                }
                let delegate = PhotoDelegate(film: film, aspect: live ? nil : aspect,
                                             intensity: intensity, dateStamp: dateStamp,
                                             dateStampStyle: dateStampStyle,
                                             frameStyle: live ? .none : frameStyle,
                                             expectedMovie: settings.livePhotoMovieFileURL) { result in
                    self.control.async {
                        self.stillDelegate = nil
                        continuation.resume(with: result)
                    }
                }
                self.stillDelegate = delegate
                self.photo.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }

    func setVideoMode(_ enabled: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            control.async {
                guard self.camera != nil, self.stillDelegate == nil, self.movieDelegate == nil else {
                    continuation.resume(returning: false)
                    return
                }
                self.session.beginConfiguration()
                if enabled {
                    if self.session.outputs.contains(self.photo) { self.session.removeOutput(self.photo) }
                    if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
                    if self.session.canAddOutput(self.movie) { self.session.addOutput(self.movie) }
                } else {
                    if self.session.outputs.contains(self.movie) { self.session.removeOutput(self.movie) }
                    self.session.sessionPreset = .photo
                    if self.session.canAddOutput(self.photo) { self.session.addOutput(self.photo) }
                    self.updatePhotoCapabilities()
                }
                let didAddOutput = self.session.outputs.contains(enabled ? self.movie as AVCaptureOutput : self.photo)
                if !didAddOutput && enabled {
                    self.session.sessionPreset = .photo
                    if self.session.canAddOutput(self.photo) { self.session.addOutput(self.photo) }
                    self.updatePhotoCapabilities()
                } else if !didAddOutput {
                    if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
                    if self.session.canAddOutput(self.movie) { self.session.addOutput(self.movie) }
                }
                self.session.commitConfiguration()
                self.updateConnections()
                self.applyZoom()
                self.applyExposureBias()
                self.reportCamera()
                continuation.resume(returning: didAddOutput)
            }
        }
    }

    func record(_ completion: @escaping (Result<URL, Error>) -> Void) {
        control.async {
            guard self.session.isRunning, self.session.outputs.contains(self.movie),
                  self.movieDelegate == nil else {
                completion(.failure(CameraProblem.unavailable))
                return
            }
            let delegate = MovieDelegate { result in
                self.control.async {
                    self.movieDelegate = nil
                    completion(result)
                }
            }
            self.movieDelegate = delegate
            self.movie.startRecording(to: MediaLibrary.temporaryMovie(), recordingDelegate: delegate)
        }
    }

    func stopRecording() {
        control.async {
            if self.movie.isRecording { self.movie.stopRecording() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = sampleBuffer.imageBuffer else { return }
        let now = CACurrentMediaTime()
        let raw = CIImage(cvPixelBuffer: buffer)
        if now - lastPreview >= 1.0 / 24 {
            lastPreview = now
            let scale = min(1, 900 / max(raw.extent.width, raw.extent.height))
            let reduced = raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let previewOptions = FilmRenderOptions(intensity: currentFilmIntensity, dateStamp: currentDateStamp,
                                                   dateStampStyle: currentDateStampStyle,
                                                   date: .now, lightWeight: true)
            if let frame = previewContext.createCGImage(currentFilm.render(reduced, options: previewOptions), from: reduced.extent) {
                onPreview?(UIImage(cgImage: frame))
            }
        }
        var ranVision = false
        if detection, now - lastDetection >= 0.14 {
            lastDetection = now
            ranVision = true
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
            let poses = (try? PoseLibrary.observed(in: handler, analysis: poseAnalysis)) ?? []
            lastDetectedPeopleCount = poses.count
            onPositions?(poses, raw.extent.width / raw.extent.height)
        }
        if faceExpression, !ranVision, now - lastFaceCheck >= 0.22 {
            lastFaceCheck = now
            ranVision = true
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
            let state = FaceExpressionAnalyzer.analyze(handler: handler)
            onFaceExpression?(state)
        }
        if sceneRecognition, !ranVision, now - lastSceneCheck >= 0.90 {
            lastSceneCheck = now
            let lumaScale = min(1, 240 / max(raw.extent.width, raw.extent.height))
            let lumaImage = raw.transformed(by: CGAffineTransform(scaleX: lumaScale, y: lumaScale))
            let luma = AISceneClassifier.meanLuminance(of: lumaImage, context: previewContext)
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
            let labels = AISceneClassifier.extractLabels(from: handler)
            let device = camera?.device
            let iso = device?.iso ?? 100
            let front = device?.position == .front
            let peopleCount = detection ? lastDetectedPeopleCount : 0
            onSceneSignal?(SceneSignal(
                labels: labels,
                borderLuma: luma,
                iso: iso,
                frontFacing: front,
                detectedPeople: peopleCount
            ))
        }
    }
}

private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let film: Film
    let aspect: CGFloat?
    let intensity: Double
    let dateStamp: Bool
    let dateStampStyle: DateStampStyle
    let frameStyle: PhotoFrameStyle
    let expectedMovie: URL?
    let completion: (Result<PhotoCapture, Error>) -> Void
    var image: Data?
    var movie: URL?
    var issue: Error?

    init(film: Film, aspect: CGFloat?, intensity: Double = 1.0, dateStamp: Bool = false,
         dateStampStyle: DateStampStyle = .appleMinimal, frameStyle: PhotoFrameStyle = .none,
         expectedMovie: URL?, completion: @escaping (Result<PhotoCapture, Error>) -> Void) {
        self.film = film
        self.aspect = aspect
        self.intensity = intensity
        self.dateStamp = dateStamp
        self.dateStampStyle = dateStampStyle
        self.frameStyle = frameStyle
        self.expectedMovie = expectedMovie
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        image = photo.fileDataRepresentation()
        if let error { issue = error }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
                     duration: CMTime, photoDisplayTime: CMTime, resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let error { issue = error }
        else { movie = outputFileURL }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let image, expectedMovie == nil || movie != nil, error == nil, issue == nil {
            completion(.success(PhotoCapture(data: image, movie: movie, film: film, aspect: aspect,
                                             intensity: intensity, dateStamp: dateStamp,
                                             dateStampStyle: dateStampStyle, frameStyle: frameStyle,
                                             captureDate: .now)))
        } else {
            if let expectedMovie { try? FileManager.default.removeItem(at: expectedMovie) }
            completion(.failure(error ?? issue ?? CameraProblem.processing))
        }
    }
}

private final class MovieDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    let completion: (Result<URL, Error>) -> Void

    init(completion: @escaping (Result<URL, Error>) -> Void) {
        self.completion = completion
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        if let error, (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
            try? FileManager.default.removeItem(at: outputFileURL)
            completion(.failure(error))
        } else {
            completion(.success(outputFileURL))
        }
    }
}
