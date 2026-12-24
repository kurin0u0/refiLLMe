import RefillPanel
import SwiftUI

/// The cup from the menu bar in colour, with a drink that goes up until the reset.
struct GlassView: View {
    let glass: TeaHouse.Glass
    let flavour: Palette.Flavour
    let size: CGFloat

    var body: some View {
        ZStack {
            UnitShape { $0.addLines(Cup.glass) }.fill(.white.opacity(0.92))
            if case .filling(let level) = glass { drink(Cup.drink(level: level, inset: 0.03)) }
            UnitShape {
                $0.move(to: CGPoint(x: 0.24, y: 0.2))
                $0.addLine(to: CGPoint(x: 0.29, y: 0.7))
            }
            .stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: size * 0.05, lineCap: .round))
            if glass == .marked {
                UnitShape {
                    $0.addRoundedRect(in: CGRect(x: 0.45, y: 0.24, width: 0.1, height: 0.34), cornerSize: CGSize(width: 0.05, height: 0.05))
                    $0.addEllipse(in: CGRect(x: 0.44, y: 0.66, width: 0.12, height: 0.12))
                }
                .fill(Palette.alarm)
            }
            UnitShape {
                $0.addLines(Cup.glass)
                $0.closeSubpath()
            }
            .stroke(flavour.glass, style: StrokeStyle(lineWidth: size * 0.06, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// - Parameter corners: From the top left, clockwise.
    @ViewBuilder
    private func drink(_ corners: [CGPoint]) -> some View {
        let top = corners[0].y
        UnitShape { $0.addLines(corners) }.fill(flavour.drink)
        UnitShape { $0.addLines([CGPoint(x: 0.62, y: top), corners[1], corners[2], CGPoint(x: 0.57, y: corners[2].y)]) }
            .fill(flavour.shade.opacity(0.35))
        UnitShape {
            let bubbles: [(x: CGFloat, depth: CGFloat, width: CGFloat)] = [(0.46, 0.10, 0.04), (0.40, 0.20, 0.06), (0.52, 0.33, 0.05)]
            for bubble in bubbles where top + bubble.depth < 0.84 {
                let corner = CGPoint(x: bubble.x - bubble.width / 2, y: top + bubble.depth - bubble.width / 2)
                $0.addEllipse(in: CGRect(origin: corner, size: CGSize(width: bubble.width, height: bubble.width)))
            }
        }
        .fill(.white.opacity(0.7))
    }
}

/// A shape in a square from 0 to 1 with the origin at the top left, like `Cup`.
private struct UnitShape: Shape {
    let draw: @Sendable (inout Path) -> Void

    func path(in rect: CGRect) -> Path {
        Path(draw).applying(CGAffineTransform(scaleX: rect.width, y: rect.height))
    }
}
