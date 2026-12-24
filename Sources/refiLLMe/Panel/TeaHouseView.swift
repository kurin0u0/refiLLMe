import AppKit
import RefillCore
import RefillPanel
import SwiftUI

/// The scene on top of the panel. Its layers are pictures of the same size, so other characters need no change in here.
struct TeaHouseView: View {
    let house: TeaHouse
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let time = colorScheme == .dark ? "night" : "day"
        ZStack(alignment: .topLeading) {
            layer("back-\(time)")
            ForEach(house.guests) { layer($0.picture, in: "Characters") }
            layer(house.host.picture, in: "Characters")
            layer("counter-\(time)")
            // Otherwise she has it in her hands.
            if house.host != .proud { layer("teapot") }
            ForEach(house.guests) { guest in
                if let glass = guest.glass {
                    GlassView(glass: glass, flavour: Palette.flavour(guest.id, glass), size: 30)
                        .background(alignment: .bottom) {
                            Ellipse().fill(.black.opacity(0.18)).frame(width: 22, height: 4)
                        }
                        .offset(x: seat(guest.id), y: 114)
                }
            }
            if house.guests.contains(where: { $0.glass == .marked }) { layer("mark") }
        }
        .frame(width: 340, height: 147, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    /// Where the glass of an agent stands on the counter.
    private func seat(_ agent: Agent) -> CGFloat {
        switch agent {
        case .codex: 97
        case .antigravity: 215
        }
    }

    @ViewBuilder
    private func layer(_ name: String, in folder: String = "TeaHouse") -> some View {
        if let picture = Pictures.named(name, in: folder) {
            Image(nsImage: picture).resizable().interpolation(.high)
        }
    }
}

/// Pictures from the resources of the app. They stay in memory as long as macOS has enough of it.
@MainActor
private enum Pictures {
    private static let known = NSCache<NSString, NSImage>()

    static func named(_ name: String, in folder: String) -> NSImage? {
        let key = "\(folder)/\(name)" as NSString
        if let picture = known.object(forKey: key) { return picture }
        guard let file = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: folder),
              let picture = NSImage(contentsOf: file)
        else { return nil }
        known.setObject(picture, forKey: key)
        return picture
    }
}
