import SwiftUI

/// A thin bar you drag or click, and step with the keyboard once it has focus: the arrows by
/// `step`, Page Up and Page Down by `bigStep`, Home and End to either end (the desktop's
/// wireBar). SwiftUI's own Slider takes the arrows for itself with a step it does not let
/// you set and has no Page keys, so the volume and the overlay's scrubber are this instead.
struct MacSlider: View {
    /// 0 to 1.
    let value: Double
    var step = 0.05
    var bigStep = 0.2
    var height: CGFloat = 4
    /// The fill. The unfilled part is this at low opacity.
    var fill: Color = MacTheme.shared.accent
    /// The unfilled part, when it should not be the fill at low opacity.
    var track: Color?
    /// Spoken name and value for VoiceOver.
    var label: String
    var valueText: (Double) -> String = { "\(Int(($0 * 100).rounded())) percent" }
    /// Called on every drag movement and key step.
    let onChange: (Double) -> Void
    /// Called when a drag ends, and a moment after the last key step (a held key repeats
    /// many times a second, and committing each would do to a seek what per-pixel dragging
    /// would). Nil: onChange is all there is.
    var onCommit: ((Double) -> Void)?

    @State private var dragging = false
    @State private var commitTask: Task<Void, Never>?
    @FocusState private var focused: Bool
    /// Focus came from the keyboard. Only then the ring, as Apple Music: SwiftUI also hands
    /// focus to the first focusable view when a window opens or a sheet closes, and the ring
    /// showed on the player bar's sliders with no Tab pressed.
    @State private var keyboard = false

    var body: some View {
        GeometryReader { bar in
            let knob = height * 3 + (dragging ? 2 : 0)
            let x = max(0, min(1, value)) * bar.size.width
            ZStack(alignment: .leading) {
                Group {
                    Capsule().fill(track ?? fill.opacity(0.25))
                    Capsule().fill(fill)
                        .frame(width: x)
                }
                .frame(height: dragging ? height + 3 : height)
                // The handle: where the value is, and something to grab.
                Circle().fill(fill)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .offset(x: min(max(0, x - knob / 2), bar.size.width - knob))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        keyboard = false
                        onChange(min(1, max(0, drag.location.x / max(bar.size.width, 1))))
                    }
                    .onEnded { drag in
                        dragging = false
                        onCommit?(min(1, max(0, drag.location.x / max(bar.size.width, 1))))
                    }
            )
            .animation(.easeOut(duration: 0.12), value: dragging)
        }
        .frame(height: max(18, height * 3 + 6))
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onChange(of: focused) { _, now in keyboard = now && NSApp.currentEvent?.type == .keyDown }
        .overlay {
            if focused && keyboard {
                RoundedRectangle(cornerRadius: 4).stroke(Cx.accent.opacity(0.7), lineWidth: 2).padding(-3)
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .pageUp, .pageDown, .home, .end]) { press in
            let next: Double
            switch press.key {
            case .leftArrow, .downArrow: next = max(0, value - step)
            case .rightArrow, .upArrow: next = min(1, value + step)
            case .pageDown: next = max(0, value - bigStep)
            case .pageUp: next = min(1, value + bigStep)
            case .home: next = 0
            default: next = 1
            }
            keyboard = true
            // Handled here, so the video overlay's own arrow keys never also act on the press.
            onChange(next)
            if let onCommit {
                commitTask?.cancel()
                commitTask = Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    onCommit(next)
                }
            }
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText(value))
        .accessibilityAdjustableAction { direction in
            let next = direction == .increment ? min(1, value + step) : max(0, value - step)
            onChange(next)
            onCommit?(next)
        }
    }
}

/// A plain icon button that lights up softly under the pointer, as the
/// desktop's controls do. The highlight bleeds past the label rather than
/// padding it, so swapping it in for .plain moves nothing. The big play and
/// pause buttons keep .plain: their own fill already says "button".
struct HoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Lit(configuration: configuration) }

    private struct Lit: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let lit = hovering && isEnabled
            configuration.label
                .contentShape(Rectangle())
                .padding(5)
                .background(RoundedRectangle(cornerRadius: 7)
                    .fill(.foreground.opacity(lit ? (configuration.isPressed ? 0.18 : 0.1) : 0)))
                .padding(-5)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: lit)
        }
    }
}

extension ButtonStyle where Self == HoverButtonStyle {
    static var hover: HoverButtonStyle { HoverButtonStyle() }
}

/// A track row as the desktop draws one (styles/library.css .track-row): a faint gray wash
/// under the pointer, quick in (0.12 s) and slow out (0.35 s), the playing song on a faint
/// accent band with its title in the accent, and a selected row on a stronger accent fill.
/// One fill at a time, selection first. In a selectable List (`selected` not nil) the row
/// draws the selection itself and turns off the system's, which is blue or gray, never ours.
private struct DesktopTrackRow: ViewModifier {
    let itemId: String
    var selected: Bool?
    @Environment(AppState.self) private var state
    @State private var hovering = false

    func body(content: Content) -> some View {
        let playing = state.player?.item?.id == itemId
        content
            // The title takes the first level; the artist and the rest keep their own grays
            // (`.secondary` and `.tertiary` of the accent read as a muddy red).
            .foregroundStyle(playing ? AnyShapeStyle(Cx.accent) : AnyShapeStyle(.foreground),
                             playing ? AnyShapeStyle(Cx.text2) : AnyShapeStyle(.secondary),
                             playing ? AnyShapeStyle(Cx.text3) : AnyShapeStyle(.tertiary))
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected == true ? Cx.accent.opacity(hovering ? 0.28 : 0.22)
                          : playing ? Cx.accent.opacity(hovering ? 0.12 : 0.07)
                          : hovering ? Cx.line.opacity(0.7) : .clear)
                    .padding(.horizontal, -6)
            }
            .background { if selected != nil { SystemSelectionOff() } }
            .onHover { on in
                withAnimation(.easeOut(duration: on ? 0.12 : 0.35)) { hovering = on }
            }
    }
}

extension View {
    func desktopTrackRow(_ itemId: String, selected: Bool? = nil) -> some View {
        modifier(DesktopTrackRow(itemId: itemId, selected: selected))
    }
}

/// Finds the List's table above a row and stops it drawing its own selection.
// ponytail: reaches into SwiftUI's NSTableView; if a macOS release stops backing List with
// one, the system highlight just comes back under the row's own fill.
private struct SystemSelectionOff: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            var view = superview
            while let v = view, !(v is NSTableView) { view = v.superview }
            if let table = view as? NSTableView, table.selectionHighlightStyle != .none {
                table.selectionHighlightStyle = .none
            }
        }
    }
}
