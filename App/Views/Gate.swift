// The app's signature: a gate of bars that parts when the tunnel opens, and
// shows the traffic passing through the gap.
import SwiftUI

extension Color {
    static let unbarBlue = adaptive(light: 0x1769E0, dark: 0x4A8FF0)
    static let unbarOrange = adaptive(light: 0xEA6A0C, dark: 0xE8701A)

    private static func adaptive(light: Int, dark: Int) -> Color {
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let (l, d) = (color(light), color(dark))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l })
    }
}

struct Gate<Content: View>: View {
    let phase: Phase
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let side = 5
    private var isOpen: Bool { phase == .connected }

    var body: some View {
        HStack(spacing: 0) {
            bars(.unbarBlue, offset: 0)
            ZStack { if isOpen { content.transition(.opacity) } }
                .frame(width: isOpen ? 210 : 12)
            bars(.unbarOrange, offset: side)
        }
        .frame(height: 132)
        .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.18), value: isOpen)
    }

    private func bars(_ tint: Color, offset: Int) -> some View {
        HStack(spacing: isOpen ? 8 : 12) {
            ForEach(0..<side, id: \.self) { i in
                Bar(color: isOpen ? tint : .secondary.opacity(0.35), tint: tint,
                    waiting: phase == .connecting && !reduceMotion, delay: Double(i + offset) * 0.09)
            }
        }
    }

    /// While connecting, a wave of colour runs along the bars. It is a
    /// CoreAnimation repeat, so it costs no per-frame work in the app.
    private struct Bar: View {
        let color, tint: Color
        let waiting: Bool
        let delay: Double
        @State private var lit = false

        var body: some View {
            Capsule().fill(color)
                .overlay { Capsule().fill(tint).opacity(waiting && lit ? 1 : 0) }
                .frame(width: 12)
                .onChange(of: waiting, initial: true) {
                    lit = false
                    guard waiting else { return }
                    withAnimation(.easeInOut(duration: 0.7).repeatForever().delay(delay)) { lit = true }
                }
        }
    }
}

/// The same gate as a menu bar template image.
enum GateIcon {
    private static let closed = draw([2, 6, 10, 14]), opened = draw([1, 4, 12, 15])
    static func image(open: Bool) -> NSImage { open ? opened : closed }

    private static func draw(_ xs: [CGFloat]) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for x in xs { NSBezierPath(roundedRect: NSRect(x: x, y: 2, width: 2, height: 12), xRadius: 1, yRadius: 1).fill() }
            return true
        }
        image.isTemplate = true
        return image
    }
}
