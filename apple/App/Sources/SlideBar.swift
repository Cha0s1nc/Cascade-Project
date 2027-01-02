#if os(iOS)
import SwiftUI
import AVFoundation
import MediaPlayer
import CascadeKit

/// Now Playing's bars, the song's position and the volume: thin, thicker under the
/// finger, with a handle that grows in while it is dragged. Drag anywhere on one.
struct SlideBar: View {
    /// 0 to 1.
    let value: Double
    let dragging: Bool
    var fill: Color = .white
    /// Every move of the finger, 0 to 1.
    let changed: (Double) -> Void
    let ended: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let handle: CGFloat = 20

    var body: some View {
        GeometryReader { bar in
            let along = min(1, max(0, value)) * bar.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(fill.opacity(dragging ? 1 : 0.9)).frame(width: along)
            }
            .frame(height: dragging ? 10 : 7)
            .overlay(alignment: .leading) {
                Circle().fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                    .frame(width: Self.handle, height: Self.handle)
                    .scaleEffect(dragging ? 1 : 0.2)
                    .opacity(dragging ? 1 : 0)
                    .offset(x: along - Self.handle / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { changed(min(1, max(0, $0.location.x / max(bar.size.width, 1)))) }
                .onEnded { _ in ended() })
        }
        .frame(height: 22)
        .animation(reduceMotion ? nil : .spring(duration: 0.25), value: dragging)
    }
}

/// The system volume, as Apple Music shows it, rather than the player's own gain.
/// It follows the finger: MPVolumeView's slider, the only public way to set the
/// volume, sets it when its own drag ends, so the bar here is ours and moves that
/// slider at every step instead. Nothing is there to move in the Simulator.
struct SystemVolumeBar: View {
    @State private var system = SystemVolume()
    /// What the finger asks for, until the system has it.
    @State private var wanted: Double?
    @State private var dragging = false

    var body: some View {
        SlideBar(value: wanted ?? system.level, dragging: dragging) { value in
            dragging = true
            wanted = value
            system.set(value)
        } ended: {
            dragging = false
        }
        // The volume buttons, Control Center, or what the last drag came to.
        .onChange(of: system.level) { if !dragging { wanted = nil } }
        .sensoryFeedback(.selection, trigger: dragging)
        .background { HiddenVolumeView(system: system).frame(width: 100, height: 20) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(((wanted ?? system.level) * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            system.set(min(1, max(0, system.level + (direction == .increment ? 0.1 : -0.1))))
        }
    }
}

@MainActor @Observable
private final class SystemVolume {
    private(set) var level = Double(AVAudioSession.sharedInstance().outputVolume)
    @ObservationIgnored weak var view: MPVolumeView?
    @ObservationIgnored private var watch: NSKeyValueObservation?

    init() {
        watch = Self.watchLevel { [weak self] in self?.level = $0 }
    }

    func set(_ value: Double) {
        guard let slider = Self.slider(in: view) else { return }
        slider.setValue(Float(value), animated: false)
        slider.sendActions(for: .valueChanged)
    }

    /// However deep this iOS keeps it.
    private static func slider(in view: UIView?) -> UISlider? {
        view.flatMap { $0 as? UISlider ?? $0.subviews.lazy.compactMap { slider(in: $0) }.first }
    }

    /// Outside the main actor: AVFoundation calls back on a queue of its own.
    private nonisolated static func watchLevel(_ changed: @escaping @MainActor @Sendable (Double) -> Void) -> NSKeyValueObservation {
        AVAudioSession.sharedInstance().observe(\.outputVolume, options: .new) { session, _ in
            let level = Double(session.outputVolume)
            Task { @MainActor in changed(level) }
        }
    }
}

/// In the window, so that its slider works and the system's own volume display
/// stays away, but not to be seen or touched.
private struct HiddenVolumeView: UIViewRepresentable {
    let system: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        view.alpha = 0.02
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        system.view = view
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
#endif
