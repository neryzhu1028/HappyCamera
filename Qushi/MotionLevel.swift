import Foundation
import CoreGraphics

enum LevelOrientation: Equatable, Sendable {
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight
}

enum PitchHint: Equatable, Sendable {
    case neutral
    case tiltUpForLongLegs
    case idealLowAngle

    var message: String {
        switch self {
        case .neutral: ""
        case .tiltUpForLongLegs: "略微仰拍更显腿长"
        case .idealLowAngle: "仰拍黄金角"
        }
    }
}

struct LevelReading: Equatable, Sendable {
    var rollDegrees: Double = 0
    var pitchDegrees: Double = 0
    var isActive: Bool = false
    var isLevel: Bool = true
    var pitchHint: PitchHint = .neutral

    static let idle = LevelReading()
}

enum LevelGeometry {
    /// Computes horizon roll and low-angle pitch from a CoreMotion gravity vector (gx, gy, gz).
    /// Positive `pitchDegrees` means camera is tilted slightly upward (low-angle "long legs" shot).
    static func evaluate(
        gx: Double,
        gy: Double,
        gz: Double,
        orientation: LevelOrientation,
        wasLevel: Bool,
        fullBodyPoseActive: Bool
    ) -> LevelReading {
        let clampedZ = max(-1.0, min(1.0, gz))
        // Hide horizon bar when phone is held nearly flat (e.g., flat-lay overhead or straight up).
        guard abs(clampedZ) < 0.82 else {
            return LevelReading(rollDegrees: 0, pitchDegrees: asin(clampedZ) * 180.0 / .pi,
                                isActive: false, isLevel: true, pitchHint: .neutral)
        }

        let rollRadians: Double
        switch orientation {
        case .portrait:
            rollRadians = atan2(gx, -gy)
        case .portraitUpsideDown:
            rollRadians = atan2(-gx, gy)
        case .landscapeRight:
            rollRadians = atan2(gy, gx)
        case .landscapeLeft:
            rollRadians = atan2(-gy, -gx)
        }
        let rollDegrees = rollRadians * 180.0 / .pi
        let pitchDegrees = asin(clampedZ) * 180.0 / .pi

        // Hysteresis prevents jitter near the 1.2° boundary.
        let isLevel = wasLevel ? abs(rollDegrees) <= 2.6 : abs(rollDegrees) <= 1.2

        let pitchHint: PitchHint
        if fullBodyPoseActive {
            if pitchDegrees < -5.5 {
                pitchHint = .tiltUpForLongLegs
            } else if pitchDegrees >= 5.5 && pitchDegrees <= 18.0 {
                pitchHint = .idealLowAngle
            } else {
                pitchHint = .neutral
            }
        } else {
            pitchHint = .neutral
        }

        return LevelReading(
            rollDegrees: rollDegrees,
            pitchDegrees: pitchDegrees,
            isActive: true,
            isLevel: isLevel,
            pitchHint: pitchHint
        )
    }
}

#if canImport(UIKit) && canImport(CoreMotion)
import CoreMotion
import SwiftUI
import UIKit

@MainActor
final class MotionLevelMonitor: ObservableObject {
    @Published private(set) var reading: LevelReading = .idle
    @Published private(set) var settledLevel = false

    private let manager = CMMotionManager()
    private var running = false
    private var orientation: LevelOrientation = .portrait
    private var fullBodyPoseActive = false
    private var smoothedGX = 0.0
    private var smoothedGY = -1.0
    private var smoothedGZ = 0.0
    private var hasSample = false
    private var levelSince: TimeInterval?
    private var hapticArmed = true
    private let haptic = UIImpactFeedbackGenerator(style: .soft)

    func configure(enabled: Bool, orientation: UIInterfaceOrientation, fullBodyPose: Bool) {
        self.fullBodyPoseActive = fullBodyPose
        switch orientation {
        case .landscapeLeft: self.orientation = .landscapeLeft
        case .landscapeRight: self.orientation = .landscapeRight
        case .portraitUpsideDown: self.orientation = .portraitUpsideDown
        default: self.orientation = .portrait
        }
        if enabled {
            startIfNeeded()
        } else {
            stop()
        }
    }

    func stop() {
        if running {
            manager.stopDeviceMotionUpdates()
            running = false
        }
        hasSample = false
        levelSince = nil
        settledLevel = false
        reading = .idle
    }

    private func startIfNeeded() {
        guard !running, manager.isDeviceMotionAvailable else { return }
        running = true
        manager.deviceMotionUpdateInterval = 1.0 / 20.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let gravity = motion?.gravity else { return }
            self.ingest(gx: gravity.x, gy: gravity.y, gz: gravity.z)
        }
    }

    private func ingest(gx: Double, gy: Double, gz: Double) {
        if !hasSample {
            smoothedGX = gx
            smoothedGY = gy
            smoothedGZ = gz
            hasSample = true
        } else {
            let alpha = 0.28
            smoothedGX += (gx - smoothedGX) * alpha
            smoothedGY += (gy - smoothedGY) * alpha
            smoothedGZ += (gz - smoothedGZ) * alpha
        }

        let next = LevelGeometry.evaluate(
            gx: smoothedGX,
            gy: smoothedGY,
            gz: smoothedGZ,
            orientation: orientation,
            wasLevel: reading.isLevel,
            fullBodyPoseActive: fullBodyPoseActive
        )

        let now = ProcessInfo.processInfo.systemUptime
        if next.isActive && next.isLevel {
            if !reading.isLevel && hapticArmed {
                hapticArmed = false
                haptic.impactOccurred(intensity: 0.55)
            }
            if levelSince == nil { levelSince = now }
            settledLevel = (now - (levelSince ?? now)) >= 1.2
        } else {
            if abs(next.rollDegrees) >= 3.8 { hapticArmed = true }
            levelSince = nil
            settledLevel = false
        }

        reading = next
    }
}

struct HorizonLevelOverlayView: View {
    let reading: LevelReading
    let settled: Bool
    let appearance: CameraAppearance

    var body: some View {
        let shouldShowBar = reading.isActive && abs(reading.rollDegrees) <= 22
        let shouldShowPitch = reading.isActive && reading.pitchHint != .neutral
        let barOpacity: Double = !shouldShowBar ? 0 : (reading.isLevel ? (settled ? 0.26 : 0.92) : 0.88)
        let tint: Color = reading.isLevel ? appearance.accent : .white.opacity(0.92)

        VStack(spacing: 10) {
            if shouldShowBar {
                HStack(spacing: 10) {
                    Capsule()
                        .fill(tint.opacity(0.55))
                        .frame(width: 18, height: 1.5)

                    Capsule()
                        .fill(tint)
                        .frame(width: 68, height: reading.isLevel ? 2.2 : 1.6)
                        .shadow(color: .black.opacity(0.45), radius: 2)
                        .rotationEffect(.degrees(reading.isLevel ? 0 : -reading.rollDegrees))

                    Capsule()
                        .fill(tint.opacity(0.55))
                        .frame(width: 18, height: 1.5)
                }
                .opacity(barOpacity)
                .animation(.easeOut(duration: 0.16), value: reading.isLevel)
                .animation(.easeInOut(duration: 0.35), value: settled)
            }

            if shouldShowPitch {
                let ideal = reading.pitchHint == .idealLowAngle
                HStack(spacing: 4) {
                    Image(systemName: ideal ? "checkmark.circle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(reading.pitchHint.message)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(ideal ? appearance.accentText : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(ideal ? appearance.accent.opacity(0.92) : Color.black.opacity(0.62))
                )
                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: reading.pitchHint)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
