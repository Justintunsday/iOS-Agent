#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit

/// Minimal semantic palette tuned to the clean light iMessage aesthetic with automatic Dark Mode adaptation.
enum AgentPalette {
    static let canvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .systemBackground
            : UIColor(red: 0.980, green: 0.980, blue: 0.980, alpha: 1.0) // #FAFAFA
    })

    static let agentBubble = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .secondarySystemBackground
            : UIColor(red: 0.949, green: 0.949, blue: 0.957, alpha: 1.0) // #F2F2F4
    })

    static let userBubble = Color(red: 0.0, green: 0.60, blue: 1.0) // #0099FF

    static let elevatedSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .tertiarySystemBackground
            : .white
    })

    static let iconBacking = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .tertiarySystemFill
            : UIColor(red: 0.937, green: 0.937, blue: 0.949, alpha: 1.0) // #EFEFF2
    })

    static let tabSelectionPill = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .secondarySystemFill
            : UIColor(red: 0.918, green: 0.918, blue: 0.933, alpha: 1.0) // #EAEAEF
    })

    static let hairlineBorder = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.black.withAlphaComponent(0.05)
    })

    static let softShadow = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.black.withAlphaComponent(0.32)
            : UIColor.black.withAlphaComponent(0.06)
    })

    static let popoverShadow = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.black.withAlphaComponent(0.45)
            : UIColor.black.withAlphaComponent(0.09)
    })
}

/// Unified iOS 26 Liquid Glass container with zero-overhead pass-through on iOS 16.1–18.
struct GlassContainerCompat<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    @ViewBuilder
    var body: some View {
#if PERSONAL_AGENT_IOS26
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
#else
        content()
#endif
    }
}

/// Unified floating surface modifier: Liquid Glass on iOS 26+, translucent material or clean white + soft shadow on iOS 16.1–18.
struct FloatingSurfaceModifier<S: InsettableShape>: ViewModifier {
    enum Style {
        case whiteElevated
        case frostedPopover
    }

    let shape: S
    let style: Style
    let interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
#if PERSONAL_AGENT_IOS26
        if #available(iOS 26.0, *) {
            if interactive {
                content
                    .glassEffect(.regular.interactive(), in: shape)
            } else {
                content
                    .glassEffect(.regular, in: shape)
            }
        } else {
            legacyBody(content)
        }
#else
        legacyBody(content)
#endif
    }

    @ViewBuilder
    private func legacyBody(_ content: Content) -> some View {
        switch style {
        case .whiteElevated:
            content
                #if DOT_ONLY
                .background(.regularMaterial, in: shape)
                .background(AgentPalette.elevatedSurface.opacity(0.34), in: shape)
                #else
                .background(AgentPalette.elevatedSurface.opacity(0.96), in: shape)
                #endif
                .overlay(shape.strokeBorder(AgentPalette.hairlineBorder, lineWidth: 0.75))
                .shadow(color: AgentPalette.softShadow, radius: 12, x: 0, y: 4)
        case .frostedPopover:
            content
                .background(.ultraThinMaterial, in: shape)
                .background(AgentPalette.elevatedSurface.opacity(0.72), in: shape)
                .overlay(shape.strokeBorder(AgentPalette.hairlineBorder, lineWidth: 0.75))
                .shadow(color: AgentPalette.popoverShadow, radius: 22, x: 0, y: 8)
        }
    }
}

extension View {
    func floatingGlassCircle(interactive: Bool = true) -> some View {
        modifier(FloatingSurfaceModifier(shape: Circle(), style: .whiteElevated, interactive: interactive))
    }

    func floatingGlassCapsule(interactive: Bool = true) -> some View {
        modifier(FloatingSurfaceModifier(shape: Capsule(), style: .whiteElevated, interactive: interactive))
    }

    func floatingComposerSurface(cornerRadius: CGFloat = 26) -> some View {
        modifier(
            FloatingSurfaceModifier(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                style: .whiteElevated,
                interactive: true
            )
        )
    }

    func floatingGlassPopover(cornerRadius: CGFloat = 28) -> some View {
        modifier(
            FloatingSurfaceModifier(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                style: .frostedPopover,
                interactive: false
            )
        )
    }
}

/// Keeps clean icon-or-label toolbar ergonomics across iOS 16–26 for secondary sheets.
struct ToolbarActionLabel: View {
    let title: String
    let symbol: String

    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    @ViewBuilder
    var body: some View {
#if PERSONAL_AGENT_IOS26
        if #available(iOS 26.0, *) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .accessibilityLabel(title)
        } else {
            Text(title)
        }
#else
        Text(title)
#endif
    }
}
#endif
