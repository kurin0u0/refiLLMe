import AppKit
import RefillCore
import RefillPanel
import SwiftUI

/// The colours of the tea house, by day and by night. Every text keeps a contrast of at least 4.5.
enum Palette {
    static let panel = color(0xF2F7F4, 0x17231F)
    static let ink = color(0x1F3530, 0xEAF3EE)
    static let faint = color(0x4D645B, 0xAFC3B9)
    static let line = color(0xCFDFD6, 0x34483F)
    /// Around a slip.
    static let edge = color(0xACC0B6, 0x4A6258)
    static let slip = color(0xFFFFFF, 0x22322D)
    /// Around a slip that needs the user.
    static let markedEdge = color(0xD85B70, 0xB5566A)
    static let notice = color(0xFFEFCF, 0x3D3220)
    static let time = color(0x9A4700, 0xFFC66B)
    static let button = color(0xF5FAF7, 0x2C3F38)
    static let buttonEdge = color(0xB9CFC3, 0x4B6358)
    static let main = color(0x1F6350, 0x3FA07F)
    static let onMain = color(0xFFFFFF, 0x08201A)
    /// The top of the wall behind the characters, for the arrow of the panel.
    static let wall = color(0x86B9B6, 0x1B2A3A)
    static let plank = color(0x8F5638, 0x5B382A)
    static let plankEdge = color(0x6E3E29, 0x3F261B)
    static let cream = color(0xFFF8EE, 0xFFF3E2)
    static let alarm = color(0xD93A4A, 0xD93A4A)

    /// A glass, and the stub of the slip it stands on.
    struct Flavour {
        var drink = Color.clear
        /// The side that is away from the lantern.
        var shade = Color.clear
        var glass: Color
        var stub: Color
        var seam: Color
    }

    /// Lime for Codex, berries for Antigravity.
    static func flavour(_ agent: Agent, _ glass: TeaHouse.Glass) -> Flavour {
        switch (glass, agent) {
        case (.marked, _): marked
        case (.empty, _): empty
        case (.filling, .codex): lime
        case (.filling, .antigravity): berries
        }
    }

    private static let lime = Flavour(
        drink: color(0x7ECB7A, 0x7ECB7A), shade: color(0x4E9F55, 0x4E9F55), glass: color(0x21402F, 0x21402F),
        stub: color(0xDFF3DD, 0x28463A), seam: color(0xA9D3AC, 0x4C7A62)
    )
    private static let berries = Flavour(
        drink: color(0xFF6C86, 0xFF6C86), shade: color(0xD83E62, 0xD83E62), glass: color(0x17183E, 0x17183E),
        stub: color(0xFFE2E7, 0x4A2A36), seam: color(0xF2B5C1, 0x7F4658)
    )
    private static let empty = Flavour(glass: color(0x7E8C86, 0x7E8C86), stub: color(0xE6ECE9, 0x2A3834), seam: color(0xC6D1CC, 0x4A5C55))
    private static let marked = Flavour(glass: color(0x7A2A35, 0x7A2A35), stub: color(0xFFE3E6, 0x4B2A30), seam: color(0xF0A3AE, 0x8A4A55))

    private static func color(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let code = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            func part(_ shift: Int) -> CGFloat { CGFloat(code >> shift & 0xFF) / 255 }
            return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
        })
    }
}
