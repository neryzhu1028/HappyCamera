import CoreGraphics
import Foundation
import Vision

struct FaceExpressionState: Equatable, Sendable {
    let faceCount: Int
    let allEyesOpen: Bool
    let smilingCount: Int
    let averageSmileScore: Double

    var hasClosedEye: Bool {
        faceCount > 0 && !allEyesOpen
    }

    var allSmiling: Bool {
        faceCount > 0 && smilingCount == faceCount
    }

    static let empty = FaceExpressionState(faceCount: 0, allEyesOpen: true, smilingCount: 0, averageSmileScore: 0)
}

enum FaceExpressionAnalyzer {
    /// Analyzes live camera or captured image faces for eye-openness (blink guard) and natural smile score.
    static func analyze(handler: VNImageRequestHandler) -> FaceExpressionState {
        let request = VNDetectFaceLandmarksRequest()
        do {
            try handler.perform([request])
        } catch {
            return .empty
        }
        let faces = request.results ?? []
        guard !faces.isEmpty else { return .empty }

        var allOpen = true
        var smiling = 0
        var totalSmile = 0.0
        var scoredFaces = 0

        for face in faces {
            guard let landmarks = face.landmarks else { continue }
            scoredFaces += 1

            let leftEAR = eyeAspectRatio(landmarks.leftEye)
            let rightEAR = eyeAspectRatio(landmarks.rightEye)
            let eyeOpen: Bool
            switch (leftEAR, rightEAR) {
            case let (l?, r?):
                // Average both eyes; tolerate slight side-profile asymmetry while catching real blinks.
                eyeOpen = max(l, r) >= 0.16 && ((l + r) * 0.5) >= 0.145
            case let (l?, nil):
                eyeOpen = l >= 0.155
            case let (nil, r?):
                eyeOpen = r >= 0.155
            case (nil, nil):
                eyeOpen = true
            }
            if !eyeOpen { allOpen = false }

            let smile = smileScore(outerLips: landmarks.outerLips, innerLips: landmarks.innerLips)
            totalSmile += smile
            if smile >= 0.50 { smiling += 1 }
        }

        guard scoredFaces > 0 else { return .empty }
        return FaceExpressionState(
            faceCount: scoredFaces,
            allEyesOpen: allOpen,
            smilingCount: smiling,
            averageSmileScore: totalSmile / Double(scoredFaces)
        )
    }

    static func inspectCapturedImage(_ cgImage: CGImage) -> FaceExpressionState {
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
        return analyze(handler: handler)
    }

    /// Eye Aspect Ratio (EAR): vertical opening divided by horizontal span of the eye contour.
    static func eyeAspectRatio(_ region: VNFaceLandmarkRegion2D?) -> Double? {
        guard let points = region?.normalizedPoints, points.count >= 4 else { return nil }
        var minX = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for pt in points {
            let x = Double(pt.x)
            let y = Double(pt.y)
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
        let width = maxX - minX
        let height = maxY - minY
        guard width > 0.0001 else { return nil }
        return height / width
    }

    /// Smile heuristic combining mouth width relative to face box, corner lift, and inner lip opening.
    static func smileScore(outerLips: VNFaceLandmarkRegion2D?, innerLips: VNFaceLandmarkRegion2D?) -> Double {
        guard let pts = outerLips?.normalizedPoints, pts.count >= 6 else { return 0 }
        let sortedByX = pts.sorted { $0.x < $1.x }
        guard let leftCorner = sortedByX.first, let rightCorner = sortedByX.last else { return 0 }
        let width = Double(rightCorner.x - leftCorner.x)
        guard width > 0.05 else { return 0 }

        let ys = pts.map { Double($0.y) }
        let minY = ys.min() ?? 0
        let maxY = ys.max() ?? 0
        let height = max(0.001, maxY - minY)

        // In Vision face-bounding-box normalized coordinates, +Y is upward.
        // Smiling lifts mouth corners toward the upper half of the lip contour and widens mouth width.
        let cornerMidY = Double(leftCorner.y + rightCorner.y) * 0.5
        let midX = Double(leftCorner.x + rightCorner.x) * 0.5
        let centerPts = pts.filter { abs(Double($0.x) - midX) <= width * 0.24 }
        let centerAvgY = centerPts.isEmpty ? (minY + maxY) * 0.5
            : centerPts.reduce(0.0) { $0 + Double($1.y) } / Double(centerPts.count)

        let cornerLift = (cornerMidY - centerAvgY) / height
        let widthFactor = max(0, min(1, (width - 0.30) / 0.16))
        let liftFactor = max(0, min(1, (cornerLift + 0.02) / 0.24))

        var teethBoost = 0.0
        if let inner = innerLips?.normalizedPoints, inner.count >= 4 {
            let innerYs = inner.map { Double($0.y) }
            let innerHeight = (innerYs.max() ?? 0) - (innerYs.min() ?? 0)
            let openness = innerHeight / width
            if openness >= 0.06 && openness <= 0.34 {
                teethBoost = 0.16
            }
        }

        return max(0, min(1, widthFactor * 0.45 + liftFactor * 0.45 + teethBoost))
    }
}

struct SmileShutterGate {
    private var consecutiveSmiles = 0
    private let requiredFrames: Int

    init(requiredFrames: Int = 2) {
        self.requiredFrames = requiredFrames
    }

    mutating func reset() {
        consecutiveSmiles = 0
    }

    mutating func observe(_ state: FaceExpressionState) -> Bool {
        guard state.faceCount > 0, state.allEyesOpen, state.allSmiling else {
            consecutiveSmiles = 0
            return false
        }
        consecutiveSmiles += 1
        if consecutiveSmiles >= requiredFrames {
            consecutiveSmiles = 0
            return true
        }
        return false
    }
}
