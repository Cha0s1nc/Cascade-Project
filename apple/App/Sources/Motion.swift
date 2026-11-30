import SwiftUI

/// Flutter's motion, so the apps move alike: the durations of widgets.dart's Motion and the
/// curves of controls.dart (settingsCurve, editorCurve) and the shell (Cubic(.4, 0, .2, 1)).
enum Motion {
    static let fast = 0.12
    static let base = 0.2
    static let slow = 0.32
    static let long = 0.45

    /// Cubic(.4, 0, .2, 1): Now Playing sliding in and out, the sidebar, things changing place.
    static func standard(_ seconds: Double) -> Animation { .timingCurve(0.4, 0, 0.2, 1, duration: seconds) }
    /// settingsCurve, Cubic(.2, .8, .2, 1): quick to arrive, long to settle. Pills, pages, the cover stepping aside.
    static func settle(_ seconds: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: seconds) }
    /// editorCurve, Cubic(.2, .7, .3, 1): the Style menu coming in over Now Playing.
    static func editor(_ seconds: Double) -> Animation { .timingCurve(0.2, 0.7, 0.3, 1, duration: seconds) }
    /// Curves.easeOutCubic: the Lyrics and Queue panels trading places.
    static func outCubic(_ seconds: Double) -> Animation { .timingCurve(0.215, 0.61, 0.355, 1, duration: seconds) }

    /// The desktop's slide, 0.38 s both ways.
    static let nowPlaying = standard(0.38)

    /// A page changing (a sidebar section, search): a fade through, as Flutter's shell does it.
    /// The old page is gone in `fast` before the new one fades and rises in, so the two are
    /// never half-transparent together. ponytail: always rises; Flutter picks up or down by
    /// which way the section moved, add that if it is missed.
    static func page(reduceMotion: Bool) -> AnyTransition {
        let rise: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 20))
        return .asymmetric(
            insertion: rise.animation(settle(slow - fast).delay(fast)),
            removal: .opacity.animation(.linear(duration: fast)))
    }
}
