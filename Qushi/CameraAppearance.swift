import SwiftUI

struct CameraAppearance: Equatable {
    let isRetroBody: Bool

    static func forFilm(_ film: Film) -> CameraAppearance {
        CameraAppearance(isRetroBody: film.isRetroBody)
    }

    var colorScheme: ColorScheme { isRetroBody ? .dark : .light }

    var canvasBackground: Color {
        isRetroBody
            ? Color(red: 0.14, green: 0.13, blue: 0.11)
            : Color(red: 0.969, green: 0.957, blue: 0.925)
    }

    var chromeBarBackground: Color {
        isRetroBody
            ? Color(red: 0.19, green: 0.175, blue: 0.155).opacity(0.90)
            : Color(red: 0.975, green: 0.964, blue: 0.935).opacity(0.92)
    }

    var chromeTopTint: Color {
        isRetroBody
            ? Color(red: 0.56, green: 0.525, blue: 0.475).opacity(0.88)
            : Color(red: 0.975, green: 0.964, blue: 0.935).opacity(0.92)
    }

    var panelSurface: Color {
        isRetroBody
            ? Color(red: 0.25, green: 0.23, blue: 0.205)
            : Color(red: 0.925, green: 0.904, blue: 0.858)
    }

    var elevatedSurface: Color {
        isRetroBody
            ? Color(red: 0.32, green: 0.295, blue: 0.265)
            : Color(red: 1.0, green: 0.992, blue: 0.975)
    }

    var primaryText: Color {
        isRetroBody
            ? Color(red: 0.965, green: 0.945, blue: 0.905)
            : Color(red: 0.118, green: 0.106, blue: 0.094)
    }

    var secondaryText: Color {
        isRetroBody
            ? Color(red: 0.76, green: 0.725, blue: 0.675)
            : Color(red: 0.44, green: 0.405, blue: 0.355)
    }

    var accent: Color {
        isRetroBody
            ? Color(red: 0.953, green: 0.608, blue: 0.220)
            : Color(red: 0.969, green: 0.718, blue: 0.192)
    }

    var accentText: Color {
        Color(red: 0.118, green: 0.106, blue: 0.094)
    }

    var border: Color {
        isRetroBody
            ? Color(red: 0.84, green: 0.80, blue: 0.74).opacity(0.24)
            : Color(red: 0.76, green: 0.72, blue: 0.65).opacity(0.45)
    }

    var shutterOuter: Color {
        isRetroBody
            ? Color(red: 0.93, green: 0.90, blue: 0.84)
            : Color(red: 0.16, green: 0.145, blue: 0.13)
    }

    var shutterInner: Color {
        accent
    }

    var alignedGreen: Color {
        Color(red: 0.204, green: 0.827, blue: 0.600)
    }

    var almostGold: Color {
        Color(red: 1.0, green: 0.816, blue: 0.298)
    }

    var adjustingAmber: Color {
        Color(red: 0.976, green: 0.698, blue: 0.220)
    }

    func outlineColor(for level: GuidanceLevel, guidanceActive: Bool) -> Color {
        guard guidanceActive else {
            return isRetroBody ? Color(red: 0.98, green: 0.88, blue: 0.68) : Color(red: 0.98, green: 0.96, blue: 0.90)
        }
        switch level {
        case .aligned:
            return alignedGreen
        case .almost:
            return almostGold
        case .adjusting:
            return adjustingAmber
        case .idle, .searching:
            return Color(red: 0.99, green: 0.97, blue: 0.92)
        }
    }
}

/// Minimalist camera emblem (no text label, keeping viewfinder clean).
struct CameraEmblemBadge: View {
    let appearance: CameraAppearance

    var body: some View {
        ZStack {
            Circle()
                .fill(appearance.isRetroBody ? appearance.elevatedSurface : appearance.elevatedSurface)
                .overlay(Circle().strokeBorder(appearance.border, lineWidth: 1))
            ZStack {
                Circle()
                    .stroke(appearance.accent, lineWidth: 3.2)
                    .frame(width: 15, height: 15)
                Circle()
                    .fill(appearance.primaryText)
                    .frame(width: 3.2, height: 3.2)
                    .offset(x: 4.5, y: -4.5)
            }
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }
}
