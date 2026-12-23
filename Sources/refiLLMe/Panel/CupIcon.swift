import AppKit
import RefillPanel
import SwiftUI

/// The glass, in a square from 0 to 1 with the origin at the top left.
enum Cup {
    static let topLeft = CGPoint(x: 0.14, y: 0.08), topRight = CGPoint(x: 0.86, y: 0.08)
    static let bottomRight = CGPoint(x: 0.76, y: 0.92), bottomLeft = CGPoint(x: 0.24, y: 0.92)

    /// What is in it, up to a level between 0 and 1, `inset` away from the glass.
    static func drink(level: CGFloat, inset: CGFloat) -> [CGPoint] {
        let bottom = bottomLeft.y - inset
        let top = bottom - (bottom - topLeft.y - inset) * level
        func side(_ y: CGFloat) -> CGFloat {
            topLeft.x + (bottomLeft.x - topLeft.x) * (y - topLeft.y) / (bottomLeft.y - topLeft.y) + inset
        }
        return [CGPoint(x: side(top), y: top), CGPoint(x: 1 - side(top), y: top), CGPoint(x: 1 - side(bottom), y: bottom), CGPoint(x: side(bottom), y: bottom)]
    }

    static var glass: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }
}

/// The cup in the menu bar: full when nothing waits, empty while something does, with a mark when the user is needed.
enum MenuBarIcon {
    static func image(_ icon: PanelContent.Icon, size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            func path(_ points: [CGPoint]) -> NSBezierPath {
                let path = NSBezierPath()
                path.move(to: NSPoint(x: points[0].x * size, y: points[0].y * size))
                points.dropFirst().forEach { path.line(to: NSPoint(x: $0.x * size, y: $0.y * size)) }
                path.close()
                path.lineJoinStyle = .round
                return path
            }
            NSColor.black.set()
            let glass = path(Cup.glass)
            glass.lineWidth = size * 0.085
            glass.stroke()
            switch icon {
            case .idle:
                path(Cup.drink(level: 0.86, inset: 0.115)).fill()
            case .waiting:
                break
            case .attention:
                let width = size * 0.11
                NSBezierPath(roundedRect: NSRect(x: (size - width) / 2, y: size * 0.24, width: width, height: size * 0.33), xRadius: width / 2, yRadius: width / 2).fill()
                NSBezierPath(ovalIn: NSRect(x: (size - width * 1.15) / 2, y: size * 0.66, width: width * 1.15, height: width * 1.15)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The cup in colour, for the head of the panel.
struct CupLogo: View {
    var body: some View {
        Canvas { context, size in
            func path(_ points: [CGPoint]) -> Path {
                Path { path in
                    path.addLines(points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                    path.closeSubpath()
                }
            }
            context.fill(path(Cup.drink(level: 0.5, inset: 0.03)), with: .color(.refill))
            context.stroke(path(Cup.glass), with: .color(.primary), style: StrokeStyle(lineWidth: size.width * 0.1, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

extension Color {
    /// The colour of the drink. Also marks conversations with full access.
    static let refill = Color(red: 0.96, green: 0.69, blue: 0.13)
}
