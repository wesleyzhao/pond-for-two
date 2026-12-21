import SwiftUI

/// The big heart that pops over a photo on double tap. Bump `trigger` to play it.
struct HeartBurst: View {
    let trigger: Int

    private struct Values {
        var scale: CGFloat = 0.2
        var opacity: Double = 0
    }

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 96))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
            .keyframeAnimator(initialValue: Values(), trigger: trigger) { content, value in
                content.scaleEffect(value.scale).opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    SpringKeyframe(1.15, duration: 0.28, spring: .bouncy)
                    SpringKeyframe(1.0, duration: 0.18)
                    LinearKeyframe(1.0, duration: 0.32)
                    CubicKeyframe(0.75, duration: 0.18)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.08)
                    LinearKeyframe(1, duration: 0.70)
                    LinearKeyframe(0, duration: 0.18)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
