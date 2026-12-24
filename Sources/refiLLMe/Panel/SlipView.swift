import RefillCore
import RefillPanel
import SwiftUI

/// A conversation, on a slip of paper. The glass on its stub fills up until the reset.
struct SlipView: View {
    let row: PanelContent.Row
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    private var flavour: Palette.Flavour { Palette.flavour(row.id.agent, row.glass) }

    var body: some View {
        HStack(spacing: 0) {
            GlassView(glass: row.glass, flavour: flavour, size: 33).frame(width: stubWidth)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    head
                    if let explanation = row.explanation {
                        Text(explanation).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !row.buttons.isEmpty || row.canDismiss { buttons }
            }
            .padding(EdgeInsets(top: 8, leading: 11, bottom: 10, trailing: 11))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.faint)
        .background { paper }
        .accessibilityElement(children: .contain)
    }

    private var paper: some View {
        ZStack {
            SlipShape().fill(.black.opacity(0.08)).offset(y: 1.5)
            SlipShape().fill(Palette.slip)
            SlipShape(isStub: true).fill(flavour.stub)
            SeamShape().stroke(flavour.seam, style: StrokeStyle(lineWidth: 1.5, dash: [3.5, 2.5]))
            SlipShape().stroke(row.glass == .marked ? Palette.markedEdge : Palette.edge)
        }
    }

    /// On two lines, unless the title or the language needs more room.
    private var head: some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 2) {
                line(title, status)
                line(detail, note)
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                if !row.status.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        line(status, note)
                        VStack(alignment: .leading, spacing: 2) {
                            status
                            note
                        }
                    }
                }
                detail
            }
        }
    }

    private func line(_ left: some View, _ right: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            left
            Spacer(minLength: 0)
            right
        }
    }

    private var title: some View {
        TitleButton(row: row, texts: texts, act: act).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Palette.ink)
    }

    private var status: some View {
        Text(row.status)
            .font(.system(size: 12, weight: row.isStatusProminent ? .bold : .medium))
            .foregroundStyle(row.isStatusProminent ? Palette.time : Palette.ink)
            .monospacedDigit()
    }

    private var detail: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.detail)
            if row.isFullAccess {
                Text(texts(.fullAccessTag))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.time)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.time) }
            }
        }
    }

    @ViewBuilder
    private var note: some View {
        if let note = row.note { Text(note).monospacedDigit() }
    }

    /// In one line, if they fit. The list is narrower where the scroll bar always shows, as it does with a mouse.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                actions
                dismissal
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) { actions }
                dismissal
            }
            VStack(alignment: .leading, spacing: 4) {
                actions
                dismissal
            }
        }
    }

    private var actions: some View {
        ForEach(row.buttons, id: \.self) { button in
            // Whoever has to do something gets one button that stands out.
            let isMain = row.glass == .marked && button == row.buttons.first
            Button(button.title(texts)) { act(.press(button, row)) }
                .buttonStyle(PanelButton(isMain ? .main : .onPaper))
                .help(button.hint(texts) ?? "")
        }
    }

    @ViewBuilder
    private var dismissal: some View {
        if row.canDismiss {
            Button(texts(.dismiss)) { act(.dismiss(row)) }.buttonStyle(PanelButton(.onPanel)).padding(.horizontal, 4)
        }
    }
}

/// What is over, as on a menu.
struct RecentRow: View {
    let row: PanelContent.Row
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            TitleButton(row: row, texts: texts, act: act).layoutPriority(1)
            LeaderShape()
                .stroke(Palette.buttonEdge, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [0.1, 3.5]))
                .frame(minWidth: 12, maxWidth: .infinity)
                .frame(height: 1.2)
            Text(row.status).foregroundStyle(Palette.faint).monospacedDigit().fixedSize()
        }
        .font(.system(size: 11.5))
    }
}

/// The name of a conversation. Opens it.
private struct TitleButton: View {
    let row: PanelContent.Row
    let texts: Texts
    let act: (PanelBody.Action) -> Void
    @SwiftUI.State private var isUnderPointer = false

    var body: some View {
        Button { act(.press(.open, row)) } label: {
            Text(row.title).lineLimit(1).truncationMode(.tail).underline(isUnderPointer)
        }
        .buttonStyle(.plain)
        .onHover { isUnderPointer = $0 }
        .help("\(row.title)\n\(texts(.openHint))")
    }
}

/// The buttons of macOS are grey and flat, which looks out of place on paper and wood.
struct PanelButton: ButtonStyle {
    enum Place {
        case onPaper
        /// On paper as well, for what the user should do.
        case main
        case onWood
        /// Just the words.
        case onPanel
    }

    let place: Place

    init(_ place: Place) { self.place = place }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        configuration.label
            .font(.system(size: 11.5, weight: place == .onPanel ? .medium : .semibold))
            .lineLimit(1)
            .foregroundStyle(text)
            .padding(.horizontal, place == .onPanel ? 0 : 9)
            .padding(.vertical, place == .onPanel ? 2 : 4)
            .background(surface, in: shape)
            .overlay { shape.strokeBorder(edge) }
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(shape)
    }

    private var text: Color {
        switch place {
        case .onPaper: Palette.ink
        case .main: Palette.onMain
        case .onWood: Palette.cream
        case .onPanel: Palette.faint
        }
    }

    private var surface: Color {
        switch place {
        case .onPaper: Palette.button
        case .main: Palette.main
        case .onWood: .black.opacity(0.1)
        case .onPanel: .clear
        }
    }

    private var edge: Color {
        switch place {
        case .onPaper: Palette.buttonEdge
        case .main: Palette.main
        case .onWood: Palette.cream.opacity(0.6)
        case .onPanel: .clear
        }
    }
}

private let stubWidth: CGFloat = 52

/// A slip with a stub to tear off, between two notches. Going around it point by point also gives the stub alone,
/// which `Path.intersection` gets wrong, because the two have edges in common.
private struct SlipShape: Shape {
    var isStub = false

    func path(in rect: CGRect) -> Path {
        let corner: CGFloat = 9, notch: CGFloat = 5
        let bottom = CGPoint(x: rect.minX + stubWidth, y: rect.maxY), top = CGPoint(x: bottom.x, y: rect.minY)
        return Path {
            $0.addRelativeArc(center: bottom, radius: notch, startAngle: .degrees(isStub ? 270 : 360), delta: .degrees(isStub ? -90 : -180))
            $0.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: corner)
            $0.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: top, radius: corner)
            $0.addRelativeArc(center: top, radius: notch, startAngle: .degrees(180), delta: .degrees(isStub ? -90 : -180))
            if !isStub {
                $0.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: corner)
                $0.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: bottom, radius: corner)
            }
            $0.closeSubpath()
        }
    }
}

/// Where to tear it.
private struct SeamShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: CGPoint(x: rect.minX + stubWidth, y: rect.minY + 7))
            $0.addLine(to: CGPoint(x: rect.minX + stubWidth, y: rect.maxY - 7))
        }
    }
}

private struct LeaderShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: CGPoint(x: rect.minX, y: rect.midY))
            $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
