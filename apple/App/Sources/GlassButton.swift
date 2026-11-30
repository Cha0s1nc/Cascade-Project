import SwiftUI

// ponytail: Mac only for now; iOS keeps its pills (no hover to open a label).
#if os(macOS)

/// The desktop's Buttons choice (displayPrefs.buttonStyle, Flutter's settings.buttonStyle).
enum GlassButtonStyle: String, CaseIterable, Identifiable {
    /// The label floats over the neighbors on hover; only the circle takes room in the row.
    case overlay
    /// The button widens on hover and the row moves over for it.
    case push
    /// Always open.
    case labeled
    var id: Self { self }
    static let key = "cascade.buttonStyle"

    var title: String {
        switch self {
        case .overlay: "Overlay"
        case .push: "Push"
        case .labeled: "Labeled"
        }
    }
}

/// The desktop's glass buttons (components.css .gbtn, docs/glass-buttons-spec.md): a glass circle
/// whose label springs open beside the icon under the pointer, by the Buttons style. Play
/// (`primary`) is always open, in the accent, and never moves. `trailing` is .gbtn-row-end: a
/// row aligned to the right opens leftward so the icon stays under the pointer.
struct GlassButton: View {
    let title: String
    let symbol: String
    var primary = false
    var small = false
    var trailing = false
    var tint: Color?
    /// Shows only the icon even when primary (a row with no room for the label).
    var iconOnly = false
    let action: () -> Void

    @AppStorage(GlassButtonStyle.key) private var style = GlassButtonStyle.overlay
    @State private var hovering = false
    @State private var labelWidth: CGFloat = 0
    @Environment(\.uiScale) private var zoom
    @Environment(\.isEnabled) private var isEnabled

    // The desktop's tuned values (docs/glass-buttons-prototype.html).
    private static let edge = Color(dark: 0xFFFFFF, light: 0x000000, darkOpacity: 0.12, lightOpacity: 0.08)
    private static let rim = Color(dark: 0xFFFFFF, light: 0xFFFFFF, darkOpacity: 0.22, lightOpacity: 0.88)
    private static let floor = Color(dark: 0x000000, light: 0x000000, darkOpacity: 0.25, lightOpacity: 0.08)
    private static let lift = Color(dark: 0x000000, light: 0x000000, darkOpacity: 0.28, lightOpacity: 0.12)
    private static let sheen = Color(dark: 0xFFFFFF, light: 0x000000, darkOpacity: 0.07, lightOpacity: 0.04)
    /// --gbtn-spring, cubic-bezier(0.34, 1.35, 0.64, 1): a little past, then back.
    private static func spring(_ seconds: Double) -> Animation { .timingCurve(0.34, 1.35, 0.64, 1, duration: seconds) }

    private var h: CGFloat { (small ? 28 : 34) * zoom }
    private var open: Bool {
        guard !iconOnly else { return false }
        return primary || style == .labeled || (hovering && isEnabled)
    }
    /// Overlay floats the face over the row; push and labeled put it in the row.
    private var floats: Bool { style == .overlay && !primary && !iconOnly }

    var body: some View {
        Button(action: action) {
            if floats {
                Color.clear
                    .frame(width: h, height: h)
                    .overlay(alignment: trailing ? .trailing : .leading) {
                        face.fixedSize().allowsHitTesting(false)
                    }
                    .contentShape(Circle())
            } else {
                face.contentShape(Capsule())
            }
        }
        .buttonStyle(Press(primary: primary))
        .zIndex(hovering ? 3 : 0)
        .onHover { hovering = $0 }
        .help(open ? "" : title)
        .accessibilityLabel(title)
    }

    private var face: some View {
        HStack(spacing: 0) {
            if trailing && floats { label; icon } else { icon; label }
        }
        .frame(height: h)
        .frame(minWidth: h)
        .foregroundStyle(tint ?? (primary ? Cx.ink : Cx.text))
        .background { glass }
        .opacity(isEnabled ? 1 : 0.4)
    }

    private var icon: some View {
        Image(systemName: symbol)
            .font(.system(size: (small ? 13 : 15) * zoom, weight: .semibold))
            .frame(width: h - 2, height: h - 2)
    }

    /// The label at its own width, revealed by a frame that springs from 0 to that width.
    private var label: some View {
        let pad = (primary ? 16 : 14) * zoom
        return Text(title)
            .font(.cxBody((small ? 11.5 : 12) * zoom, .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(trailing && floats ? .leading : .trailing, pad)
            .padding(trailing && floats ? .trailing : .leading, -4 * zoom)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelWidth = $0 }
            .frame(width: open ? labelWidth : 0, alignment: trailing && floats ? .trailing : .leading)
            .clipped()
            // Opening waits 60 ms, closing goes at once (--gbtn-open-delay, --gbtn-close-delay).
            .animation(primary ? nil : open ? Self.spring(0.3).delay(0.06) : Self.spring(0.3), value: open)
            .opacity(open ? 1 : 0)
            .animation(primary ? nil : open ? .easeOut(duration: 0.18).delay(0.12) : .easeOut(duration: 0.11), value: open)
    }

    private var glass: some View {
        ZStack {
            if primary {
                Capsule().fill(Cx.accent.opacity(0.72))
            } else {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Cx.surface2.opacity(0.55))
                if hovering && isEnabled { Capsule().fill(Self.sheen) }
            }
            // The inset rim on top and floor underneath, then the 1 px edge.
            Capsule().strokeBorder(LinearGradient(colors: [hovering ? Self.rim.opacity(1.4) : Self.rim, .clear, Self.floor],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            Capsule().strokeBorder(primary ? Color.white.opacity(0.18) : Self.edge, lineWidth: 1)
        }
        .shadow(color: Self.lift, radius: hovering && isEnabled ? 11 : 7, y: hovering && isEnabled ? 8 : 4)
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    /// Pressed, the face dips to 96% (not Play, which never moves).
    private struct Press: ButtonStyle {
        let primary: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !primary ? 0.96 : 1)
                .brightness(configuration.isPressed && primary ? -0.06 : 0)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}
#endif
