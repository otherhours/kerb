import AppKit
import KerbCore
import SwiftUI

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (142, 142, 147)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

enum AppTheme {
    /// Forest Emerald — Keep, clean verification, scrubbed outputs, offline trust pill.
    static let emerald = Color(hex: "#2D8A68")
    /// Terracotta Coin — PII flags, destructive/trash actions, throwaway counts, wordmark dot.
    static let terracotta = Color(hex: "#C85A32")
    /// Slate Ledger — Statements, documents, neutral active filters.
    static let slate = Color(hex: "#3D5A80")

    static let cardCornerRadius: CGFloat = 16
}

// MARK: - Editorial Typography Scale (12pt legibility floor matching Pica)

enum EditorialType {
    static let heroTitle: CGFloat = 30
    static let sectionTitle = Font.system(size: 16.5, weight: .semibold)
    static let rowTitle = Font.system(size: 14.5, weight: .medium)
    static let body = Font.system(size: 13.5, weight: .regular)
    static let control = Font.system(size: 12.5, weight: .semibold)
    static let controlRegular = Font.system(size: 12.5, weight: .medium)
    static let meta = Font.system(size: 12, weight: .regular)
    static let metaStrong = Font.system(size: 12, weight: .semibold)
    static let mono = Font.system(size: 12, design: .monospaced)
    static let badge = Font.system(size: 12, weight: .medium)
}

// MARK: - Motion Helper (honors Reduce Motion)

func editorialMotion(_ animation: Animation, reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : animation
}

// MARK: - Editorial Palette (adaptive dark ink / warm archival paper matching Pica)

enum EditorialPalette {
    static let canvasBase = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.067, green: 0.075, blue: 0.071, alpha: 1.0) // #111312
            : NSColor(srgbRed: 0.965, green: 0.961, blue: 0.945, alpha: 1.0) // #F6F5F1
    })

    static let sidebarBase = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.055, green: 0.061, blue: 0.058, alpha: 1.0) // #0E0F0F
            : NSColor(srgbRed: 0.935, green: 0.930, blue: 0.912, alpha: 1.0) // #EEECE8
    })

    static let mediaWell = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.088, green: 0.096, blue: 0.093, alpha: 1.0)
            : NSColor(srgbRed: 0.922, green: 0.918, blue: 0.898, alpha: 1.0)
    })

    static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.09)
            : NSColor(white: 0.0, alpha: 0.09)
    })

    static let subtleFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.052)
            : NSColor(white: 0.0, alpha: 0.044)
    })

    static let hoverFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.042)
            : NSColor(white: 0.0, alpha: 0.036)
    })

    static let elevatedSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.115, green: 0.125, blue: 0.120, alpha: 1.0) // #1D201F
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.94)
    })

    static let mutedText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.74, alpha: 1.0)
            : NSColor(white: 0.34, alpha: 1.0)
    })

    static let terracottaBright = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.91, green: 0.49, blue: 0.33, alpha: 1.0) // #E87D54
            : NSColor(srgbRed: 0.78, green: 0.35, blue: 0.19, alpha: 1.0) // #C85A32
    })

    static let terracottaText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.93, green: 0.56, blue: 0.40, alpha: 1.0)
            : NSColor(srgbRed: 0.67, green: 0.26, blue: 0.13, alpha: 1.0)
    })

    static let emeraldBright = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.30, green: 0.76, blue: 0.58, alpha: 1.0) // #4DC294
            : NSColor(srgbRed: 0.18, green: 0.54, blue: 0.41, alpha: 1.0) // #2D8A68
    })

    static let emeraldText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.38, green: 0.79, blue: 0.62, alpha: 1.0)
            : NSColor(srgbRed: 0.13, green: 0.46, blue: 0.33, alpha: 1.0)
    })

    static let slateBright = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.54, green: 0.68, blue: 0.86, alpha: 1.0)
            : NSColor(srgbRed: 0.24, green: 0.35, blue: 0.50, alpha: 1.0)
    })

    static func bucketAccent(_ bucket: ImageBucket) -> (bg: Color, text: Color) {
        switch bucket {
        case .receipt: return (AppTheme.emerald, emeraldText)
        case .statement: return (AppTheme.slate, slateBright)
        case .uiChat: return (mutedText, mutedText)
        case .document: return (AppTheme.slate, slateBright)
        case .image: return (mutedText, mutedText)
        }
    }
}

// MARK: - Ambient Canvas Backdrop

struct EditorialCanvas: View {
    var primaryGlow: Color = AppTheme.emerald
    var secondaryGlow: Color = AppTheme.terracotta
    var glowX: CGFloat = 0.24
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            EditorialPalette.canvasBase

            RadialGradient(
                colors: [
                    primaryGlow.opacity(colorScheme == .dark ? 0.13 : 0.075),
                    .clear,
                ],
                center: UnitPoint(x: glowX, y: 0.05),
                startRadius: 20,
                endRadius: 560
            )

            RadialGradient(
                colors: [
                    secondaryGlow.opacity(colorScheme == .dark ? 0.10 : 0.05),
                    .clear,
                ],
                center: UnitPoint(x: 0.84, y: 0.18),
                startRadius: 30,
                endRadius: 500
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - Shared Hairline & Card Surface

struct EditorialRule: View {
    var opacity: Double = 1.0

    var body: some View {
        Rectangle()
            .fill(EditorialPalette.hairline.opacity(opacity))
            .frame(height: 0.75)
    }
}

struct EditorialCardModifier: ViewModifier {
    var cornerRadius: CGFloat = AppTheme.cardCornerRadius

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(EditorialPalette.elevatedSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(EditorialPalette.hairline, lineWidth: 0.75)
            )
    }
}

extension View {
    func editorialCard(cornerRadius: CGFloat = AppTheme.cardCornerRadius) -> some View {
        modifier(EditorialCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Bespoke Editorial Controls (matching Pica)

struct EditorialSlidingTabs<T: Identifiable & Hashable>: View {
    let options: [T]
    @Binding var selection: T
    let label: (T) -> String
    let namespace: Namespace.ID
    let idPrefix: String
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 5.5
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let active = selection == option
                Button {
                    withAnimation(editorialMotion(.spring(duration: 0.26, bounce: 0.16), reduceMotion: reduceMotion)) {
                        selection = option
                    }
                } label: {
                    Text(label(option))
                        .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .primary : EditorialPalette.mutedText)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, verticalPadding)
                        .background {
                            if active {
                                Capsule()
                                    .fill(EditorialPalette.elevatedSurface)
                                    .overlay(Capsule().strokeBorder(EditorialPalette.hairline, lineWidth: 0.75))
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.08), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "\(idPrefix)_pill", in: namespace)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(EditorialPalette.subtleFill))
    }
}

struct EditorialMenuPill<Content: View>: View {
    let label: String
    var icon: String? = nil
    var isActive: Bool = false
    var activeTint: Color = AppTheme.emerald
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 5.5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isActive ? activeTint : EditorialPalette.mutedText)
                }
                Text(label)
                    .font(EditorialType.control)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(EditorialPalette.mutedText)
            }
            .foregroundStyle(.primary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(isActive ? activeTint.opacity(0.16) : EditorialPalette.subtleFill))
        .overlay(
            Capsule().strokeBorder(
                isActive ? activeTint.opacity(0.35) : EditorialPalette.hairline,
                lineWidth: 0.75
            )
        )
        .accessibilityHint("Opens menu options")
    }
}

struct EditorialActionPill: View {
    let title: String
    var icon: String? = nil
    var tint: Color? = nil
    var foreground: Color? = nil
    var compact: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(title)
                    .font(EditorialType.control)
                    .lineLimit(1)
            }
            .foregroundStyle(
                disabled
                    ? EditorialPalette.mutedText.opacity(0.75)
                    : (foreground ?? (tint != nil ? Color.white : .primary.opacity(0.94)))
            )
            .padding(.horizontal, compact ? 11 : 13)
            .padding(.vertical, compact ? 5.5 : 6.5)
            .background(
                Capsule().fill(
                    disabled
                        ? EditorialPalette.subtleFill
                        : (tint.map { isHovered ? $0.opacity(0.90) : $0 }
                            ?? (isHovered ? EditorialPalette.hoverFill.opacity(2.0) : EditorialPalette.subtleFill))
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    (tint == nil || disabled) ? EditorialPalette.hairline : .clear,
                    lineWidth: 0.75
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
    }
}

struct EditorialCircleIconButton: View {
    let symbol: String
    var active: Bool = false
    var activeTint: Color = AppTheme.terracotta
    var activeForeground: Color = EditorialPalette.terracottaText
    var disabled: Bool = false
    var helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(
                    disabled
                        ? EditorialPalette.mutedText.opacity(0.45)
                        : (active ? activeForeground : EditorialPalette.mutedText)
                )
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(
                        active
                            ? activeTint.opacity(0.14)
                            : (isHovered && !disabled ? EditorialPalette.hoverFill.opacity(2.0) : EditorialPalette.subtleFill)
                    )
                )
                .overlay(
                    Circle().strokeBorder(
                        active ? activeTint.opacity(0.32) : EditorialPalette.hairline,
                        lineWidth: 0.75
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

struct EditorialTogglePill: View {
    let title: String
    var icon: String? = nil
    @Binding var isOn: Bool
    var tint: Color = AppTheme.emerald
    var textTint: Color = EditorialPalette.emeraldText

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 5.5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                } else {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12))
                }
                Text(title)
                    .font(EditorialType.controlRegular)
                    .lineLimit(1)
            }
            .foregroundStyle(isOn ? textTint : EditorialPalette.mutedText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(isOn ? tint.opacity(0.14) : EditorialPalette.subtleFill))
            .overlay(
                Capsule().strokeBorder(
                    isOn ? tint.opacity(0.32) : EditorialPalette.hairline,
                    lineWidth: 0.75
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

struct EditorialSearchField: View {
    let placeholder: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var accent: Color = EditorialPalette.terracottaBright

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(EditorialPalette.mutedText)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(EditorialType.body)
                .focused(focus)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(EditorialPalette.mutedText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5.5)
        .background(Capsule().fill(EditorialPalette.subtleFill))
        .overlay(
            Capsule().strokeBorder(
                focus.wrappedValue ? accent.opacity(0.65) : EditorialPalette.hairline,
                lineWidth: focus.wrappedValue ? 1.2 : 0.75
            )
        )
    }
}

struct EditorialIconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.39, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                    .fill(tint.opacity(0.12))
            )
            .accessibilityHidden(true)
    }
}

struct EditorialBadgePill: View {
    let text: String
    var tint: Color = EditorialPalette.mutedText
    var textColor: Color? = nil

    var body: some View {
        Text(text)
            .font(EditorialType.badge)
            .foregroundStyle(textColor ?? tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.14)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 0.6))
            .lineLimit(1)
    }
}

struct EditorialDot: View {
    var body: some View {
        Text("·")
            .foregroundStyle(EditorialPalette.mutedText.opacity(0.65))
            .accessibilityHidden(true)
    }
}

struct EditorialOfflineBadge: View {
    var label: String = "Offline · Local Only"

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(EditorialPalette.emeraldBright)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(label)
                .font(EditorialType.badge)
                .foregroundStyle(EditorialPalette.mutedText)
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 11))
                .foregroundStyle(EditorialPalette.mutedText)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(EditorialPalette.subtleFill))
        .overlay(Capsule().strokeBorder(EditorialPalette.hairline, lineWidth: 0.75))
        .help("100% offline via Apple Vision & NaturalLanguage. Nothing leaves this Mac.")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Offline, local only. No network access.")
    }
}

struct EditorialToast: View {
    let message: String

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(EditorialPalette.emeraldBright)
                .frame(width: 6.5, height: 6.5)
                .accessibilityHidden(true)
            Text(message)
                .font(EditorialType.body.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Capsule().fill(EditorialPalette.elevatedSurface))
        .overlay(Capsule().strokeBorder(EditorialPalette.hairline, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }
}

struct EditorialDropOverlay: View {
    let icon: String
    let title: String
    let subtitle: String
    var accent: Color = AppTheme.emerald
    var accentText: Color = EditorialPalette.emeraldText

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                EditorialIconTile(symbol: icon, tint: accentText, size: 60)
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(subtitle)
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 34)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(EditorialPalette.elevatedSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(accent.opacity(0.35), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 28, y: 12)
        }
        .allowsHitTesting(false)
    }
}
