import ActivityKit
import SwiftUI
import WidgetKit

private enum Palette {
    static let bg = Color(red: 0.055, green: 0.055, blue: 0.055)
    static let text = Color(red: 0.933, green: 0.941, blue: 0.953)
    static let muted = Color(red: 0.573, green: 0.596, blue: 0.643)
    static let faint = Color(red: 0.388, green: 0.420, blue: 0.471)
    static let track = Color(red: 0.200, green: 0.227, blue: 0.271)
    static let live = Color(red: 0.290, green: 0.871, blue: 0.502)
    static let warn = Color(red: 0.961, green: 0.620, blue: 0.043)
    static let ordinary = Color(red: 0.239, green: 0.388, blue: 0.878)
    static let feeder = Color(red: 0.761, green: 0.455, blue: 0.102)
    static let ac = Color(red: 0.059, green: 0.522, blue: 0.467)
    static let airport = Color(red: 0.788, green: 0.235, blue: 0.188)

    static func route(_ tag: String) -> Color {
        switch tag.lowercased() {
        case let t where t.contains("airport"): return airport
        case "ac": return ac
        case "feeder": return feeder
        default: return ordinary
        }
    }
}

private let trackSpan = 8

struct BusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BusActivityAttributes.self) { context in
            LockScreenView(attrs: context.attributes, state: context.state, stale: context.isStale)
                .activityBackgroundTint(Palette.bg)
                .activitySystemActionForegroundColor(Palette.text)
        } dynamicIsland: { context in
            let a = context.attributes
            let s = context.state
            let old = isOld(s, context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 4) {
                        RouteBadge(routeNo: a.routeNo, tag: a.serviceTag, size: 15)
                        Text(towards(a.headsign))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    EtaView(state: s, old: old, size: 26)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressTrack(state: s, old: old, tint: Palette.route(a.serviceTag))
                        HStack {
                            Text("at \(a.boardStopName)")
                                .foregroundStyle(Palette.muted)
                            Spacer()
                            Text(stopsLabel(s, old: old))
                                .foregroundStyle(Palette.muted)
                        }
                        .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                RouteBadge(routeNo: a.routeNo, tag: a.serviceTag, size: 12)
            } compactTrailing: {
                CompactEta(state: s, old: old)
            } minimal: {
                Text(a.routeNo)
                    .font(.system(size: 10, weight: .heavy))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(Palette.route(a.serviceTag))
            }
            .keylineTint(Palette.route(a.serviceTag))
        }
    }
}

private func towards(_ headsign: String) -> String {
    let h = headsign.trimmingCharacters(in: .whitespaces)
    return h.hasPrefix("→") ? h : "→ \(h)"
}

private func minutesText(_ s: BusActivityAttributes.ContentState, short: Bool = false) -> String {
    guard let eta = s.etaDate else { return "—" }
    let mins = max(1, Int((eta.timeIntervalSince(s.updatedAt) / 60).rounded()))
    return short ? "\(mins)m" : "\(mins) min"
}

/// A bus on its way that iOS has had no update for: its minutes can no longer be trusted. "No bus" and "Departed" say
/// enough by themselves.
private func isOld(_ s: BusActivityAttributes.ContentState, _ stale: Bool) -> Bool {
    stale && (s.status == .approaching || s.status == .arriving)
}

private func stopsLabel(_ s: BusActivityAttributes.ContentState, old: Bool) -> String {
    switch s.status {
    case .arriving where old: return "Was at your stop"
    case .arriving: return "At your stop"
    case .departed: return "Left your stop"
    case .noBus: return "No live bus"
    case .approaching:
        guard let n = s.stopsAway else { return "On the way" }
        if n == 0 { return old ? "Your stop was next" : "Next stop is yours" }
        return (old ? "Was " : "") + (n == 1 ? "1 stop away" : "\(n) stops away")
    }
}

struct LockScreenView: View {
    let attrs: BusActivityAttributes
    let state: BusActivityAttributes.ContentState
    let stale: Bool
    private var old: Bool { isOld(state, stale) }

    var body: some View {
        // Tight enough that a destination on two lines stays under the 160 points iOS allows.
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                RouteBadge(routeNo: attrs.routeNo, tag: attrs.serviceTag, size: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text(towards(attrs.headsign))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    Text("at \(attrs.boardStopName)")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                EtaView(state: state, old: old, size: 30)
            }
            ProgressTrack(state: state, old: old, tint: Palette.route(attrs.serviceTag))
            HStack(spacing: 6) {
                if let reg = state.vehicleReg, !reg.isEmpty {
                    Text(reg)
                        .font(.system(size: 12, weight: .medium).monospaced())
                        .foregroundStyle(Palette.muted)
                    Text("·").foregroundStyle(Palette.faint)
                }
                Text(stopsLabel(state, old: old))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 4)
                if state.status != .departed { LiveStamp(state: state, stale: stale) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

struct RouteBadge: View {
    let routeNo: String
    let tag: String
    let size: CGFloat

    var body: some View {
        Text(routeNo)
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, size * 0.45)
            .padding(.vertical, size * 0.18)
            .background(Palette.route(tag), in: RoundedRectangle(cornerRadius: size * 0.35, style: .continuous))
    }
}

struct EtaView: View {
    let state: BusActivityAttributes.ContentState
    let old: Bool
    let size: CGFloat

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            switch state.status {
            case .approaching where old, .arriving where old:
                Text("Not live")
                    .font(.system(size: size * 0.8, weight: .bold))
                    .foregroundStyle(Palette.warn)
                    .lineLimit(1)
                if let eta = state.etaDate {
                    Text("was due \(eta, style: .time)")
                        .font(.system(size: size * 0.4, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
            case .approaching:
                Text(minutesText(state))
                    .font(.system(size: size, weight: .bold).monospacedDigit())
                    .foregroundStyle(Palette.live)
                    .lineLimit(1)
                if let eta = state.etaDate {
                    Text("at \(eta, style: .time)")
                        .font(.system(size: size * 0.4, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
            case .arriving:
                Text("Arriving")
                    .font(.system(size: size * 0.8, weight: .bold))
                    .foregroundStyle(Palette.live)
                Text("now")
                    .font(.system(size: size * 0.4, weight: .medium))
                    .foregroundStyle(Palette.muted)
            case .departed:
                Text("Departed")
                    .font(.system(size: size * 0.8, weight: .bold))
                    .foregroundStyle(Palette.muted)
                Text("\(state.updatedAt, style: .time)")
                    .font(.system(size: size * 0.4, weight: .medium))
                    .foregroundStyle(Palette.faint)
            case .noBus:
                Text("No bus")
                    .font(.system(size: size * 0.8, weight: .bold))
                    .foregroundStyle(Palette.warn)
                Text("waiting for live data")
                    .font(.system(size: size * 0.4, weight: .medium))
                    .foregroundStyle(Palette.muted)
            }
        }
    }
}

struct CompactEta: View {
    let state: BusActivityAttributes.ContentState
    let old: Bool

    var body: some View {
        switch state.status {
        case .approaching where old, .arriving where old:
            Text("Old").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.warn)
        case .approaching:
            Text(minutesText(state, short: true))
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(Palette.live)
        case .arriving:
            Text("Now").font(.system(size: 14, weight: .bold)).foregroundStyle(Palette.live)
        case .departed:
            Text("Left").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.muted)
        case .noBus:
            Text("—").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.warn)
        }
    }
}

struct LiveStamp: View {
    let state: BusActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(stale || state.status == .noBus ? Palette.warn : Palette.live)
                .frame(width: 6, height: 6)
            Group {
                if stale {
                    Text("Updated \(state.updatedAt, style: .time)")
                } else if state.status == .noBus {
                    Text("Checked \(state.updatedAt, style: .relative) ago")
                } else {
                    Text("Live · \(state.updatedAt, style: .relative) ago")
                }
            }
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(Palette.faint)
        }
    }
}

/// The app's pixel bus, one square per character.
private let busRows = [
    ".BBBBBBBBBBBBBBBBBBBBBBBB.", "BBBBBBBBBBBBBBBBBBBBYYYYBB", "BWWWBWWWBWWWBWWWBWWWBWWWBB",
    "BWWWBWWWBWWWBWWWBWWWBWWWWB", "BWWWBWWWBWWWBWWWBWWWBWWWWB", "BBBBBBBBBBBBBBBBBBBBBBBBBB",
    "SSSSSSSSSSSSSSSSSSSSSSSSSS", "BBBBBBBBBBBBBBBBBBBBBBBBBB", "RBBBBBbBBBBBBBBBBBBbBBBBBL",
    "bbOOObbbbbbbbbbbbbbOOObbbb", "..KMMK.............KMMK...", "...KK...............KK....",
]

struct PixelBus: View {
    let tint: Color
    var scale: CGFloat = 1.3

    var body: some View {
        Canvas { ctx, _ in
            for (y, row) in busRows.enumerated() {
                for (x, c) in row.enumerated() {
                    let color: Color
                    switch c {
                    case "B": color = tint
                    case "b": color = tint.opacity(0.7)
                    case "W", "L": color = Color(red: 1, green: 0.914, blue: 0.639)
                    case "Y": color = Color(red: 0.941, green: 0.788, blue: 0.227)
                    case "S": color = Color(red: 0.788, green: 0.839, blue: 1)
                    case "R": color = Color(red: 1, green: 0.353, blue: 0.353)
                    case "M": color = Color(white: 0.6)
                    case "O", "K": color = Color(white: 0.2)
                    default: continue
                    }
                    // A hair wider than a pixel, so no seams show between squares.
                    let r = CGRect(x: CGFloat(x) * scale, y: CGFloat(y) * scale, width: scale + 0.3, height: scale + 0.3)
                    ctx.fill(Path(r), with: .color(color))
                }
            }
        }
        .frame(width: 26 * scale, height: 12 * scale)
    }
}

struct ProgressTrack: View {
    let state: BusActivityAttributes.ContentState
    let old: Bool
    let tint: Color

    private var fraction: CGFloat {
        switch state.status {
        case .arriving, .departed: return 1
        case .noBus: return 0
        case .approaching:
            let away = min(max(state.stopsAway ?? trackSpan, 0), trackSpan)
            return CGFloat(trackSpan - away) / CGFloat(trackSpan + 1)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, busW: CGFloat = 34
            ZStack(alignment: .bottomLeading) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 19))
                    p.addLine(to: CGPoint(x: w - 16, y: 19))
                }
                .stroke(Palette.faint, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                Circle()
                    .strokeBorder(old || state.status == .departed ? Palette.faint : Palette.live, lineWidth: 4.5)
                    .background(Circle().fill(.white))
                    .frame(width: 16, height: 16)
                    .offset(x: w - 16, y: 3)
                if state.status != .noBus {
                    PixelBus(tint: old || state.status == .departed ? Palette.faint : tint)
                        .offset(x: (w - 18 - busW) * fraction, y: -3)
                }
            }
            .frame(height: 22)
        }
        .frame(height: 22)
    }
}
