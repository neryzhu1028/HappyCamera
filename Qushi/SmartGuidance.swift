import AVFoundation
import SwiftUI
import UIKit

@MainActor
final class GuidanceSpeaker {
    private let synthesizer = AVSpeechSynthesizer()
    private var lastSpokenMessage = ""
    private var lastSpokenTime: TimeInterval = 0
    private var wasAligned = false
    private let impactGenerator = UIImpactFeedbackGenerator(style: .medium)
    private let lightGenerator = UIImpactFeedbackGenerator(style: .soft)

    func reset() {
        wasAligned = false
        lastSpokenMessage = ""
        lastSpokenTime = 0
        stop()
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    func handle(_ state: GuidanceState, voiceEnabled: Bool, at time: TimeInterval) {
        if state.ready && !wasAligned {
            wasAligned = true
            impactGenerator.prepare()
            impactGenerator.impactOccurred(intensity: 0.85)
        } else if !state.ready {
            if wasAligned {
                lightGenerator.impactOccurred(intensity: 0.45)
            }
            wasAligned = false
        }

        guard voiceEnabled, !state.message.isEmpty, state.direction != .manual else { return }
        let phrase = spokenPhrase(for: state)
        guard !phrase.isEmpty else { return }

        let cooldown: TimeInterval = state.ready ? 1.6 : 2.3
        let messageChanged = phrase != lastSpokenMessage
        let interval = time - lastSpokenTime
        guard (messageChanged && interval >= 1.2) || (!messageChanged && interval >= cooldown * 2.2) else {
            return
        }
        guard interval >= cooldown || (state.ready && messageChanged) else { return }

        lastSpokenMessage = phrase
        lastSpokenTime = time
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.53
        utterance.volume = 0.92
        synthesizer.speak(utterance)
    }

    private func spokenPhrase(for state: GuidanceState) -> String {
        switch state.direction {
        case .aligned: return "姿势完美"
        case .closer: return "走近一点"
        case .farther: return "后退一点"
        case .moveLeft: return "往左一点"
        case .moveRight: return "往右一点"
        case .moveUp: return "镜头抬高一点"
        case .moveDown: return "镜头放低一点"
        case .enterFrame: return "请进入画面"
        case .manual, .none: return ""
        case .adjustHand, .unblocked: return state.message
        }
    }
}

struct SmartGuidanceBanner: View {
    let state: GuidanceState
    let appearance: CameraAppearance
    let voiceEnabled: Bool
    let isAutoShutter: Bool

    var body: some View {
        let tint = badgeAccent
        HStack(spacing: 8) {
            Image(systemName: state.direction.symbolName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(state.ready ? Color.black : tint)
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(state.ready ? appearance.alignedGreen : tint.opacity(0.18))
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(state.message)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if state.direction != .manual && state.score > 0.05 {
                        Text("\(Int((state.score * 100).rounded()))%")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(tint)
                    }
                    if voiceEnabled {
                        Image(systemName: "waveform")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(appearance.accent)
                    }
                }
                if state.direction != .manual {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.18))
                            Capsule()
                                .fill(tint)
                                .frame(width: max(6, bar.size.width * CGFloat(state.score)))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .frame(minWidth: 96, maxWidth: 190)

            if isAutoShutter {
                Text("自动")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(appearance.accent, in: Capsule())
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 11)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.74))
                .overlay(
                    Capsule().strokeBorder(
                        state.ready ? appearance.alignedGreen.opacity(0.85) : tint.opacity(0.35),
                        lineWidth: state.ready ? 1.4 : 0.9
                    )
                )
        )
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        .animation(.easeOut(duration: 0.18), value: state.message)
        .animation(.easeOut(duration: 0.18), value: state.level)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("smart-guidance-banner")
    }

    private var badgeAccent: Color {
        switch state.level {
        case .aligned: appearance.alignedGreen
        case .almost: appearance.almostGold
        case .adjusting: appearance.adjustingAmber
        case .idle, .searching: Color.white.opacity(0.85)
        }
    }
}
