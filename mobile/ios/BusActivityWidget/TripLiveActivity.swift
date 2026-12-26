import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private typealias TripState = TripActivityAttributes.ContentState
private typealias TripKind = TripActivityAttributes.Kind

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        )
    }
}

private enum TripPalette {
    static let muted = Color(hex: 0xA3A9B4)
    static let act = Color(hex: 0xF5B942)
    static let done = Color(hex: 0x4A505C)
    static let walk = Color(hex: 0xC9CED8)
    static let tile = Color(hex: 0x2A2E36)
    static let dot = Color(hex: 0x7C9BFF)

    static func tone(_ t: TripActivityAttributes.Tone) -> Color {
        switch t {
        case .live: return Palette.live
        case .scheduled: return .white
        case .act: return act
        }
    }

    /// `metroColor` in the app's theme, but the yellow of its trains: the theme's is a dark one for text.
    static func badge(_ kind: TripKind, _ tag: String) -> (fill: Color, ink: Color) {
        guard kind == .metro else { return (Palette.route(tag), .white) }
        switch tag.lowercased() {
        case "green": return (Color(hex: 0x23843D), .white)
        case "yellow": return (Color(hex: 0xE8C52B), Color(hex: 0x1B1700))
        case "pink": return (Color(hex: 0xC2477F), .white)
        default: return (Color(hex: 0x9B5DE5), .white)
        }
    }

    /// The app's pixel vehicle colours, bright enough for a thin line on black.
    static func line(_ kind: TripKind, _ tag: String) -> Color {
        switch (kind, tag.lowercased()) {
        case (.walk, _): return walk
        case (.hail, _): return Color(hex: 0xF0C93A)
        case (.metro, "green"): return Color(hex: 0x35B055)
        case (.metro, "yellow"): return Color(hex: 0xE8C52B)
        case (.metro, "pink"): return Color(hex: 0xEC6AA8)
        case (.metro, _): return Color(hex: 0xA56BF0)
        case (.bus, "ac"): return Color(hex: 0x159A8A)
        case (.bus, "feeder"): return Color(hex: 0xD98324)
        case (.bus, let t) where t.contains("airport"): return Color(hex: 0xE0503F)
        case (.bus, _): return Color(hex: 0x5B7FF5)
        }
    }
}

/// The state as it may be shown now: once iOS has had no update for a while, no old number is left standing.
private struct Shown {
    let s: TripState
    /// Nothing on the card is live any more.
    let old: Bool
    let big: Text?
    let caption: Text?
    let compact: Text
    let color: Color

    init(_ s: TripState, stale: Bool) {
        self.s = s
        let settled = s.phase == .arrived || s.phase == .offRoute || s.asks
        old = stale && !settled
        if old, s.phase.byClock, let due = s.due {
            // The timetable still holds, only the countdown stopped.
            big = Text(bengaluruTime(due))
            caption = Text("scheduled")
            compact = Text(bengaluruTime(due))
            color = .white
        } else if old {
            big = Text("Not live")
            caption = s.due.map { Text("was due \(bengaluruTime($0))") } ?? Text("since \(bengaluruTime(s.updatedAt))")
            compact = Text("Old")
            color = TripPalette.act
        } else {
            big = s.big.isEmpty ? nil : Text(s.big)
            caption = s.bigCaption.isEmpty ? nil : Text(s.bigCaption)
            compact = Text(s.compact)
            color = TripPalette.tone(s.tone)
        }
    }

    /// Words are smaller than numbers, so they leave room for the title.
    var bigScale: CGFloat { old || s.big.count > 6 ? 0.75 : 1 }
}

struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            TripCard(state: context.state, stale: context.isStale)
                .activityBackgroundTint(Palette.bg)
                .activitySystemActionForegroundColor(Palette.text)
        } dynamicIsland: { context in
            let s = context.state
            let shown = Shown(s, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TripBadge(state: s, size: 16).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TripNumber(shown: shown, size: 24).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    TripIslandBottom(state: s, stale: context.isStale).padding(.horizontal, 4)
                }
            } compactLeading: {
                TripGlyph(state: s, size: 12)
            } compactTrailing: {
                shown.compact
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(shown.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel(Text("\(s.title), \(shown.compact)"))
            } minimal: {
                TripGlyph(state: s, size: 10).minimumScaleFactor(0.6)
            }
            .keylineTint(TripPalette.badge(s.badgeKind, s.badgeTag).fill)
        }
    }
}

struct TripCard: View {
    let state: TripActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        let shown = Shown(state, stale: stale)
        let street = !state.asks && state.phase != .offRoute && !state.parts.isEmpty
        VStack(spacing: 0) {
            if street { TripStreet(state: state, old: shown.old, sky: true, height: streetHeight) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    TripBadge(state: state, size: 17)
                    TripWords(state: state, lines: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TripNumber(shown: shown, size: 28)
                }
                TripLower(shown: shown, island: false)
            }
            .padding(.horizontal, 16)
            .padding(.top, street ? 8 : 12)
            .padding(.bottom, street ? 10 : 12)
        }
    }

    /// iOS cuts off anything past 160 points, so long words get a lower street.
    private var streetHeight: CGFloat {
        state.title.count > 22 || state.subtitle.count > 28 ? 36 : 52
    }
}

struct TripIslandBottom: View {
    let state: TripActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TripWords(state: state, lines: 1)
            TripLower(shown: Shown(state, stale: stale), island: true)
        }
    }
}

private struct TripWords: View {
    let state: TripState
    let lines: Int
    /// A long stop name takes a third line from the subtitle: where to get off must be readable in full.
    private var long: Bool { lines > 1 && state.title.count > 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.title)
                .font(.system(size: long ? 15 : 16.5, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(long ? 3 : lines)
                .minimumScaleFactor(0.8)
            if !state.subtitle.isEmpty {
                Text(state.subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(TripPalette.muted)
                    .lineLimit(long ? 1 : lines)
                    .minimumScaleFactor(0.85)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct TripNumber: View {
    let shown: Shown
    let size: CGFloat

    var body: some View {
        if let big = shown.big {
            VStack(alignment: .trailing, spacing: 0) {
                big
                    .font(.system(size: size * shown.bigScale, weight: .bold).monospacedDigit())
                    .foregroundStyle(shown.color)
                shown.caption?
                    .font(.system(size: 12))
                    .foregroundStyle(TripPalette.muted)
            }
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .combine)
        }
    }
}

/// The line across the trip with its bottom row, or the buttons in their place.
private struct TripLower: View {
    let shown: Shown
    /// The Dynamic Island has less height: no bottom row, lower buttons.
    let island: Bool
    private var s: TripState { shown.s }
    private var height: CGFloat { island ? 38 : 44 }

    var body: some View {
        if s.asks {
            HStack(spacing: 8) {
                TripButton(title: "Yes, I’m on", action: "onBusYes", main: true, height: height)
                TripButton(title: "No", action: "onBusNo", main: false, height: height)
            }
            .padding(.top, 3)
        } else if s.phase == .offRoute {
            HStack(spacing: 8) {
                // Not a button: a tap anywhere else on the card opens the app.
                Pill(title: "Open app", main: true, height: height)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                TripButton(title: "End trip", action: "end", main: false, height: height)
            }
            .padding(.top, 3)
        } else {
            if island, !s.parts.isEmpty { TripStreet(state: s, old: shown.old, sky: false, height: 36) }
            if !island { bottomRow }
        }
    }

    private var bottomRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                if let dot {
                    Circle().fill(dot).frame(width: 6, height: 6).accessibilityHidden(true)
                }
                foot.foregroundStyle(TripPalette.muted)
            }
            Spacer(minLength: 0)
            Text(s.arrival)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.text)
                // Keeps the time at the end of a long place name.
                .truncationMode(.middle)
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    /// "1 stop away, live" and the other buses' minutes are wrong once old; what comes after a metro ride is not.
    private var outdated: Bool { shown.old && !s.phase.byClock }

    private var foot: Text {
        if outdated { return Text("Updated \(bengaluruTime(s.updatedAt))") }
        return Text(s.also.isEmpty ? s.foot : s.also)
    }

    private var dot: Color? {
        if outdated { return TripPalette.act }
        return s.footTone.map(TripPalette.tone)
    }
}

private struct TripButton: View {
    let title: String
    let action: String
    let main: Bool
    let height: CGFloat

    var body: some View {
        Button(intent: TripCardIntent(action)) { Pill(title: title, main: main, height: height) }
            .buttonStyle(.plain)
    }
}

private struct Pill: View {
    let title: String
    let main: Bool
    let height: CGFloat

    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(main ? Palette.bg : Palette.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(main ? Palette.live : TripPalette.tile, in: Capsule())
    }
}

/// Route number, metro line, or a tile with the walking man or the flag.
private struct TripBadge: View {
    let state: TripState
    let size: CGFloat

    var body: some View {
        if state.badge.isEmpty {
            TripGlyph(state: state, size: size)
                .frame(width: 36, height: 36)
                .background(
                    state.phase == .arrived ? Color(hex: 0x17452A) : TripPalette.tile,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
        } else {
            TripGlyph(state: state, size: size)
        }
    }
}

private struct TripGlyph: View {
    let state: TripState
    let size: CGFloat

    var body: some View {
        if state.badge.isEmpty {
            let arrived = state.phase == .arrived
            let bike = !arrived && state.vehicle == .hail
            TripIcon(flag: arrived, bike: bike)
                .foregroundStyle(arrived ? Palette.live : Palette.text)
                .frame(width: 22, height: 22)
                .accessibilityElement()
                .accessibilityLabel(arrived ? "Arrived" : bike ? "Ride" : "Walk")
        } else {
            let c = TripPalette.badge(state.badgeKind, state.badgeTag)
            let size = state.badge.count > 7 ? size * 0.8 : size
            Text(state.badge)
                .font(.system(size: size, weight: .heavy))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .padding(.horizontal, size * 0.42)
                .padding(.vertical, size * 0.18)
                .background(c.fill, in: RoundedRectangle(cornerRadius: size * 0.35, style: .continuous))
                .accessibilityLabel(state.badgeKind == .metro ? "\(state.badge) Line" : "Bus \(state.badge)")
        }
    }
}

/// The app's own walking man and flag (`art.dart`), on a 24 point grid.
private struct TripIcon: View {
    let flag: Bool
    var bike = false

    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 24, y: size.height / 24)
            if bike {
                for x: CGFloat in [3, 15.5] {
                    var wheel = path([
                        (x + 1.5, 14), (x + 4, 14), (x + 5.5, 15.5), (x + 5.5, 18), (x + 4, 19.5), (x + 1.5, 19.5), (x, 18), (x, 15.5),
                    ])
                    wheel.closeSubpath()
                    ctx.stroke(wheel, with: .foreground, lineWidth: 2)
                }
                for line: [(CGFloat, CGFloat)] in [[(5.7, 16.7), (8.5, 11), (15, 11), (18.3, 16.7)], [(12.5, 7), (15, 7), (18, 14)]] {
                    ctx.stroke(path(line), with: .foreground, lineWidth: 2)
                }
                ctx.fill(Path(CGRect(x: 5.5, y: 9.5, width: 6, height: 1.5)), with: .foreground)
                return
            }
            let lines: [[(CGFloat, CGFloat)]] = flag
                ? [[(6, 2.5), (6, 21.5)]]
                : [
                    [(11, 14.5), (12.5, 8), (8.5, 10), (8.5, 13.5)], [(12.5, 8), (15.5, 11.5), (18, 11.5)],
                    [(8, 21.5), (11, 14.5), (14.5, 17), (15, 21.5)],
                ]
            for line in lines {
                ctx.stroke(path(line), with: .foreground, lineWidth: 2)
            }
            let solid = flag
                ? path([(6, 4), (19, 4), (16, 8.5), (19, 13), (6, 13)])
                : Path(CGRect(x: 11.5, y: 2.5, width: 3, height: 3))
            ctx.fill(solid, with: .foreground)
        }
    }

    private func path(_ points: [(CGFloat, CGFloat)]) -> Path {
        Path { p in p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }) }
    }
}

/// The app's pixel metro, one square per character.
private let trainRows = [
    ".SSSSSSSSSSSSSSS...SSSSSSSSSSSSSSS.", "BBBBBBBBBBBBBBBBB.BBBBBBBBBBBBBBBBB",
    "BWWBWWWBWWWBWWWBB.BWWBWWWBWWWBWWWBW", "BWWBWWWBWWWBWWWBB.BWWBWWWBWWWBWWWBW",
    "BWWBWWWBWWWBWWWBB.BWWBWWWBWWWBWWWBW", "BBBBBBBBBBBBBBBBB.BBBBBBBBBBBBBBBBB",
    "bbbbbbbbbbbbbbbbbObbbbbbbbbbbbbbbbb", "BBBBBBBBBBBBBBBBBOBBBBBBBBBBBBBBBBL",
    "bbbbbbbbbbbbbbbbb.bbbbbbbbbbbbbbbbb", "..KKK.......KKK.....KKK.......KKK..",
]

/// You on the back of a bike taxi.
private let bikeRows = [
    "..hh.yyy....", "..ff.yyy....", "..ff.ff.....", ".ccc.bbb.k..", ".cccbbbbkk..", ".pppbb..kk..", "..pppprrrr..", ".kkkkkrrkkk.",
    "k.kk..rk.kk.", "k..k...k..k.", ".kk.....kk..",
]

/// You, on foot.
private let walkerRows = [
    "..hhhh..", "..ffff..", "..ffff..", "..ffff..", ".cccccc.", ".cccccc.", ".cccccc.", ".cccccc.", "..pppp..",
    "..p..p..", ".pp..pp.",
]

/// The whole trip as one pixel street, the same as `trip_street.dart` in the app: pavement to walk, road for the bus, a
/// raised track for the metro, a pole at every stop and a house with a flag at the end.
private struct TripStreet: View {
    let state: TripState
    let old: Bool
    /// The Dynamic Island is black, so the street there has no sky.
    let sky: Bool
    let height: CGFloat

    /// Four whole pixels of the screen, so every square is sharp.
    private static let px: CGFloat = 4 / 3
    /// In squares: the ground's depth, how high the metro runs above it, and the house at the end.
    private static let road: CGFloat = 7, deck: CGFloat = 8, home: CGFloat = 20
    private static let done = Color(hex: 0x5A6078)

    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: Self.px, y: Self.px)
            draw(ctx, w: size.width / Self.px, h: size.height / Self.px)
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }

    private func r(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
        guard w > 0, h > 0 else { return }
        c.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(color), style: FillStyle(antialiased: false))
    }

    private func draw(_ c: GraphicsContext, w: CGFloat, h: CGFloat) {
        let g = (h - Self.road).rounded(.down), parts = state.parts
        if sky { skyline(c, w, h, g) }
        r(c, 0, g, w, h - g, Color(hex: 0x17181C))

        let width = w - Self.home
        let least = parts.isEmpty ? 0 : min(14, width / CGFloat(parts.count) / 2)
        let rest = width - least * CGFloat(parts.count), total = parts.reduce(0) { $0 + max(0, $1.weight) }
        var spans: [(x: CGFloat, w: CGFloat)] = [], end: CGFloat = 0
        for p in parts {
            let x = end.rounded()
            end += least + rest * (total > 0 ? max(0, p.weight) / total : 1 / Double(parts.count))
            spans.append((x, end.rounded() - x))
        }
        let i = min(max(0, Int(max(0, min(state.position, 99)))), max(0, parts.count - 1))
        let at = parts.isEmpty || state.phase == .arrived
            ? width : (spans[i].x + spans[i].w * min(1, max(0, state.position - Double(i)))).rounded()

        for (p, s) in zip(parts, spans) {
            switch p.kind {
            case .walk: pavement(c, s.x, s.w, g, h, at)
            case .hail:
                for d in stride(from: s.x + 3, through: s.x + s.w - 4, by: 8) {
                    r(c, d, g + 4, 4, 1, d < at ? Self.done : TripPalette.walk)
                }
                edge(c, s.x, s.w, g, TripPalette.line(.hail, p.tag), at)
            case .bus:
                for d in stride(from: s.x + 3, through: s.x + s.w - 7, by: 14) {
                    r(c, d, g + 4, 7, 1, d < at ? Self.done : Color(hex: 0xF0C93A))
                }
                edge(c, s.x, s.w, g, TripPalette.line(.bus, p.tag), at)
            case .metro:
                for d in stride(from: s.x + 4, to: s.x + s.w - 2, by: 16) {
                    r(c, d, g - Self.deck + 4, 3, Self.deck - 4, Color(hex: 0x56639F))
                }
                r(c, s.x, g - Self.deck + 2, s.w, 2, Color(hex: 0x56639F))
                edge(c, s.x, s.w, g - Self.deck, TripPalette.line(.metro, p.tag), at)
            }
        }
        for (p, s) in zip(parts, spans) where p.kind != .walk && p.kind != .hail { stop(c, s.x, g, p) }
        pavement(c, width, Self.home, g, h, 0)
        house(c, width + 3, g)
        if state.phase != .arrived { vehicle(c, at, g, width) }
    }

    /// The night over Vidhana Soudha, as on the app's Tracking page.
    private func skyline(_ c: GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ g: CGFloat) {
        r(c, 0, 0, w, h, Color(hex: 0x1B2550))
        r(c, 0, max(0, g - 27), w, min(g, 27), Color(hex: 0x243063))
        let cloud = Color(hex: 0x3A4A8A)
        for (x, y, cw) in [(20, 5, 16), (24, 3, 8), (190, 7, 20), (195, 5, 9)] as [(CGFloat, CGFloat, CGFloat)] {
            r(c, x, y, cw, 2, cloud)
        }
        let lit = Color(hex: 0xFFE9A3), wall = Color(hex: 0x1A2450)
        let blocks = [
            (0, 9, 15), (10, 7, 22), (18, 11, 12), (30, 8, 18), (39, 12, 10), (52, 9, 20), (62, 12, 13), (75, 9, 17),
            (162, 9, 20), (172, 8, 14), (181, 14, 23), (196, 9, 15), (206, 11, 19), (218, 12, 13), (231, 8, 21),
            (240, 13, 12), (254, 9, 18), (264, 14, 14),
        ]
        for (x, bw, q) in blocks {
            r(c, CGFloat(x), g - CGFloat(q), CGFloat(bw), CGFloat(q), wall)
            for i in stride(from: 2, to: bw - 2, by: 3) {
                for j in stride(from: 3, to: q - 3, by: 4) where (x + i * 7 + j * 3) % 5 < 2 {
                    r(c, CGFloat(x + i), g - CGFloat(q - j), 1, 2, lit)
                }
            }
        }
        let hall: [(CGFloat, CGFloat, CGFloat, CGFloat, UInt32)] = [
            (100, 13, 46, 13, 0x4A568F), (103, 17, 40, 4, 0x56639F), (117, 22, 12, 5, 0x56639F),
            (119, 25, 8, 3, 0x6673B0), (122, 28, 2, 3, 0xF0C93A),
        ]
        for (x, y, hw, hh, col) in hall { r(c, x, g - y, hw, hh, Color(hex: col)) }
        for x in stride(from: CGFloat(102), to: 145, by: 5) { r(c, x, g - 12, 2, 12, Color(hex: 0x8290C9)) }
    }

    private func pavement(_ c: GraphicsContext, _ x: CGFloat, _ w: CGFloat, _ g: CGFloat, _ h: CGFloat, _ at: CGFloat) {
        r(c, x, g, w, h - g, Color(hex: 0x2E313B))
        for d in stride(from: x + 5, to: x + w, by: 6) { r(c, d, g + 2, 1, h - g - 2, Color(hex: 0x23252D)) }
        edge(c, x, w, g, TripPalette.walk, at)
    }

    /// The two squares you travel on: coloured ahead, grey behind.
    private func edge(_ c: GraphicsContext, _ x: CGFloat, _ w: CGFloat, _ y: CGFloat, _ color: Color, _ at: CGFloat) {
        let past = min(max(0, at - x), w)
        r(c, x, y, past, 2, Self.done)
        r(c, x + past, y, w - past, 2, color)
    }

    private func stop(_ c: GraphicsContext, _ x: CGFloat, _ g: CGFloat, _ p: TripActivityAttributes.Part) {
        let metro = p.kind == .metro, y = metro ? g - Self.deck : g, ink = Palette.bg
        // Low enough that the sign on the raised track fits the shortest street.
        let top = y - (metro ? min(14, y) : 14)
        r(c, x + 3, top + 7, 1, y - top - 7, TripPalette.walk)
        r(c, x, top, 7, 7, metro ? TripPalette.line(.metro, p.tag) : Palette.live)
        if metro {
            for (dx, dy, mh) in [(1, 1, 5), (5, 1, 5), (2, 2, 1), (4, 2, 1), (3, 3, 1)] as [(CGFloat, CGFloat, CGFloat)] {
                r(c, x + dx, top + dy, 1, mh, .white)
            }
        } else {
            r(c, x + 1, top + 2, 5, 2, ink)
            r(c, x + 1, top + 5, 1, 1, ink)
            r(c, x + 5, top + 5, 1, 1, ink)
        }
    }

    private func house(_ c: GraphicsContext, _ x: CGFloat, _ g: CGFloat) {
        let roof = Color(hex: 0x9C4A35)
        r(c, x, g - 9, 13, 9, Color(hex: 0x8A5F45))
        r(c, x - 1, g - 11, 15, 2, roof)
        r(c, x + 1, g - 13, 11, 2, roof)
        r(c, x + 2, g - 7, 3, 3, Color(hex: 0xFFE9A3))
        r(c, x + 8, g - 6, 3, 6, Color(hex: 0xFFC75A))
        r(c, x + 6, g - 20, 1, 7, TripPalette.walk)
        r(c, x + 7, g - 20, 6, 4, Palette.live)
    }

    /// You are drawn until the bus or train is there.
    private var onFoot: Bool {
        switch state.phase {
        case .leaveSoon, .leaveNow, .walkToStop, .waitBus, .change, .waitTrain, .lastWalk, .missedBus, .missTrain, .noLiveBus:
            return true
        default: return false
        }
    }

    private func vehicle(_ ctx: GraphicsContext, _ at: CGFloat, _ g: CGFloat, _ width: CGFloat) {
        let bike = state.vehicle == .hail && [.walkToStop, .lastWalk, .offline].contains(state.phase)
        let foot = bike || onFoot || state.vehicle == .walk || state.vehicle == .hail, live = state.vehicleLive && !old, metro = state.vehicle == .metro
        let rows = bike ? bikeRows : foot ? walkerRows : metro ? trainRows : busRows
        let w = CGFloat(rows[0].count), h = CGFloat(rows.count)
        // On the platform or in the train.
        let under = state.parts.dropFirst(Int(min(max(0, state.position), 99))).first?.kind
        let raised = foot ? under == .metro : metro
        var c = ctx
        c.translateBy(
            // At a stop, next to its pole and not in front of it.
            x: min(max(0, at - w / 2), width - w + 4).rounded() + (foot && under != nil && under != .walk && under != .hail ? 13 : 0),
            y: (raised ? g - Self.deck : foot ? g : g + 2) - h
        )
        guard foot else {
            return drawPixels(rows, tint: live || metro ? tint : Palette.faint, scale: 1, in: c)
        }
        let look: [Character: Color] = [
            "h": Color(hex: 0x1F1F1F), "f": Color(hex: 0xB07A52), "c": live ? TripPalette.dot : Palette.faint,
            "p": live ? Color(hex: 0x34508A) : Palette.track,
            "y": Color(hex: 0xF0C93A), "b": Color(hex: 0x3A7D4F), "r": Color(hex: 0xE0563B), "k": TripPalette.walk,
        ]
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                if let color = look[ch] { r(c, CGFloat(x), CGFloat(y), 1, 1, color) }
            }
        }
    }

    /// The colour of the ride the vehicle is on, or of the next one while it is still coming.
    private var tint: Color {
        let next = state.parts.dropFirst(Int(min(max(0, state.position), 99))).first { $0.kind == state.vehicle }
        return TripPalette.line(state.vehicle, next?.tag ?? state.badgeTag)
    }
}

private let bengaluruClock: DateFormatter = {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_GB")
  f.timeZone = TimeZone(identifier: "Asia/Kolkata")
  f.dateFormat = "HH:mm"
  return f
}()

/// Like the times the app writes itself, whatever clock the phone is set to.
func bengaluruTime(_ d: Date) -> String { bengaluruClock.string(from: d) }
