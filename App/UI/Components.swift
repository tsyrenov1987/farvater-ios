import SwiftUI

/// The connect button's looks; the tunnel's states map onto them.
enum Conn { case off, working, on, failed }

extension TunnelState {
    var conn: Conn {
        switch self {
        case .off: return .off
        case .loading, .proving: return .working
        case .on: return .on
        case .failed, .silent: return .failed
        }
    }
}

struct RailTag: View {
    let rail: String

    var body: some View {
        Text(railNames[rail] ?? rail).fv(.railTag).lineLimit(1)
            .foregroundStyle(Palette.onSecondaryContainer)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Palette.secondaryContainer, in: RoundedRectangle(cornerRadius: Radius.xs))
    }
}

/// Delivered is a dot, a failure a hollow square: the shape tells them apart, not only the colour.
struct Marker: View {
    let ok: Bool

    var body: some View {
        if ok {
            Circle().fill(Palette.success).frame(width: 8, height: 8)
        } else {
            RoundedRectangle(cornerRadius: 1.5).strokeBorder(Palette.error, lineWidth: 2).frame(width: 9, height: 9)
        }
    }
}

/// Neither: closed before any answer, with no sign of interference.
struct QuietMarker: View {
    var body: some View { Circle().strokeBorder(Palette.outline, lineWidth: 1.5).frame(width: 8, height: 8) }
}

/// Seconds until a bypassed path is tried again; ticks on its own between status updates.
struct Countdown: View {
    let leftMs: Int64
    let color: Color
    @State private var from = Date()

    var body: some View {
        TimelineView(.periodic(from: from, by: 1)) { t in
            let left = leftMs - Int64(t.date.timeIntervalSince(from) * 1000)
            if left > 0 {
                HStack(spacing: 2) {
                    Text("·")
                    Image(systemName: "timer").font(.system(size: 10, weight: .semibold))
                    Text(L("unit_sec", Int((Double(left) / 1000).rounded(.up))))
                }
                .fv(.metricSmall).foregroundStyle(color)
            }
        }
        .onChange(of: leftMs) { from = .now }
    }
}

struct StateChip: View {
    let mood: Mood
    var leftMs: Int64 = 0

    var body: some View {
        let (bg, fg, label): (Color, Color, String) =
            switch mood {
            case .leading: (Palette.successContainer, Palette.onSuccessContainer, L("mood_leading"))
            case .reserve: (Palette.surfaceContainerHighest, Palette.onSurfaceVariant, L("mood_reserve"))
            case .scouting: (Palette.tertiaryContainer, Palette.onTertiaryContainer, L("mood_scouting"))
            case .benched: (Palette.errorContainer, Palette.onErrorContainer, L("mood_benched"))
            }
        HStack(spacing: 6) {
            if mood == .benched {
                RoundedRectangle(cornerRadius: 1).fill(fg).frame(width: 6, height: 6)
            } else {
                Circle().fill(fg).frame(width: 6, height: 6)
            }
            Text(label).fv(.chipLabel).lineLimit(1)
            if mood == .benched && leftMs > 0 { Countdown(leftMs: leftMs, color: fg) }
        }
        .foregroundStyle(fg)
        .padding(.leading, 8).padding(.trailing, 10).frame(minHeight: 24)
        .background(bg, in: RoundedRectangle(cornerRadius: Radius.sm))
    }
}

/// The main action. Its shape says what is happening: a can at rest and when on, a pill while it works.
struct ConnectButton: View {
    let conn: Conn
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if conn == .working {
                    ProgressView().controlSize(.large).tint(fg)
                } else {
                    Image(systemName: "power").font(.system(size: 24, weight: conn == .on ? .bold : .semibold))
                }
                Text(label).fv(.connectLabel)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
        }
        .buttonStyle(CanStyle(conn: conn, bg: bg, fg: fg))
        .accessibilityLabel(label)
    }

    private var bg: Color {
        switch conn {
        case .off: return Palette.primary
        case .failed: return Palette.errorContainer
        default: return Palette.primaryContainer
        }
    }

    private var fg: Color {
        switch conn {
        case .off: return Palette.onPrimary
        case .failed: return Palette.onErrorContainer
        default: return Palette.onPrimaryContainer
        }
    }
}

private struct CanStyle: ButtonStyle {
    let conn: Conn
    let bg: Color
    let fg: Color

    func makeBody(configuration: Configuration) -> some View {
        let corner: CGFloat = configuration.isPressed ? 12 : conn == .working ? 36 : 22
        configuration.label
            .foregroundStyle(fg)
            .background(bg, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.35, bounce: 0.35), value: configuration.isPressed)
            .animation(.spring(duration: 0.5, bounce: 0.2), value: conn)
    }
}

/// The hero panel: the state line, what was delivered, and the chart.
struct Hero<Content: View>: View {
    let sea: Sea
    let label: String
    var rail: String?
    /// Once the switchboard runs, the live chart takes the sketch's place; a tap opens it full screen.
    var fairway: Fairway?
    var onOpen: () -> Void = {}
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var pulse = false

    var body: some View {
        let tone: Color =
            switch sea {
            case .on: Palette.success
            case .proving, .loading: Palette.tertiary
            case .failed: Palette.error
            case .off: Palette.onSurfaceVariant
            }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Group {
                        if sea == .failed {
                            RoundedRectangle(cornerRadius: 2).fill(tone)
                        } else {
                            Circle().fill(sea == .off ? Palette.outline : tone)
                        }
                    }
                    .frame(width: 8, height: 8)
                    .opacity(pulse ? 0.35 : 1)
                    Text(label.uppercased()).fv(.stateLabel).foregroundStyle(tone).lineLimit(1)
                    Spacer(minLength: 0)
                    if let rail { RailTag(rail: rail) }
                }
                .frame(minHeight: 20)
                VStack(alignment: .leading, spacing: 6) { content }
                    .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            }
            .padding(.horizontal, 20).padding(.top, 20)
            if let fairway {
                LiveChart(fairway: fairway, sea: sea, onOpen: onOpen).aspectRatio(1.7, contentMode: .fit).padding(.top, 4)
            } else {
                Chart(sea: sea).padding(.top, 12)
            }
        }
        .animation(reduced ? nil : .smooth, value: fairway == nil)
        .background(Palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .onAppear(perform: startPulse)
        .onChange(of: sea) { startPulse() }
        .accessibilityElement(children: .combine)
    }

    private func startPulse() {
        let working = (sea == .proving || sea == .loading) && !reduced
        if working {
            withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulse = true }
        } else {
            withAnimation(.default) { pulse = false }
        }
    }
}

/// The share of delivered receipts, coloured by the path's standing.
struct Meter: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.surfaceContainerHighest)
                Rectangle().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
        .animation(.spring(duration: 0.5), value: fraction)
        .accessibilityValue(Text("\(Int((fraction * 100).rounded())) %"))
    }
}

struct SectionHead<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).fv(.title).foregroundStyle(Palette.onSurface).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 32)
    }
}

extension SectionHead where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// A screen's own head (Log, Paths): the name and one line of context.
struct ScreenHead<Trailing: View>: View {
    let title: String
    let caption: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fv(.headline).foregroundStyle(Palette.onSurface).accessibilityAddTraits(.isHeader)
                if let caption, !caption.isEmpty {
                    Text(caption).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.top, 12)
    }
}

extension ScreenHead where Trailing == EmptyView {
    init(_ title: String, caption: String?) { self.init(title: title, caption: caption) { EmptyView() } }
}

struct EmptyNote: View {
    let text: String

    var body: some View {
        Text(text).fv(.body).foregroundStyle(Palette.onSurfaceVariant).padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One flow's receipt: where it went, which rail, and what arrived (or how it ended).
struct ReceiptRow: View {
    let receipt: Receipt
    let rail: String
    let time: String?

    var body: some View {
        let ending = receipt.ending
        let failed = ending != .delivered && ending != .closed
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                Group {
                    if ending == .closed { QuietMarker() } else { Marker(ok: !failed) }
                }
                .frame(width: 12)
                HStack(spacing: 6) {
                    Text(receipt.dst).fv(.bodySmall).foregroundStyle(Palette.onSurface).lineLimit(1).truncationMode(.middle)
                    if !rail.isEmpty { RailTag(rail: rail) }
                }
                Spacer(minLength: 0)
                if let time { Text(time).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant) }
            }
            Text(sub(ending)).fv(.metric).foregroundStyle(failed ? Palette.error : Palette.onSurfaceVariant)
                .padding(.leading, 24)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func sub(_ ending: Ending) -> String {
        let r = receipt
        switch ending {
        case .delivered: return L("first_byte_metric", Fmt.bytes(r.down), Fmt.millis(r.firstByteMs))
        case .closed: return L("end_closed")
        default:
            let name: String =
                switch ending {
                case .reset: L("end_reset")
                case .handshake: L("end_handshake")
                case .silence: L("end_silence")
                case .stall: L("end_stall")
                default: L("end_timeout")
                }
            return r.down > 0 ? L("end_after", name, Fmt.bytes(r.down)) : name
        }
    }
}

/// Receipts on one card, newest first, divided by hairlines.
struct ReceiptList: View {
    let receipts: [Receipt]
    let status: CoreStatus
    var withTime = true

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(receipts.enumerated()), id: \.offset) { i, r in
                if i > 0 { Rectangle().fill(Palette.outlineVariant).frame(height: 1) }
                ReceiptRow(receipt: r, rail: status.railOf(r.path), time: withTime ? Fmt.clock(r.atMs) : nil)
            }
        }
        .padding(.horizontal, 16)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }
}

/// A path's card: its name, rail, standing, and how well it delivers.
struct PathCard: View {
    let status: CoreStatus
    let path: PathState
    let nowMs: Int64

    var body: some View {
        let mood = status.mood(path, nowMs: nowMs)
        let index = (status.paths.firstIndex { $0.id == path.id } ?? 0) + 1
        let share = path.servedShare
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(path.label ?? L("path_n", index)).fv(.bodySmall).foregroundStyle(Palette.onSurface).lineLimit(1)
                RailTag(rail: path.rail)
                Spacer(minLength: 0)
                StateChip(mood: mood, leftMs: path.trippedLeftMs)
            }
            Meter(
                fraction: share ?? 0,
                color: mood == .leading ? Palette.success : mood == .scouting ? Palette.tertiary : mood == .benched ? Palette.error : Palette.primary)
            Text(line(share)).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(
            mood == .leading ? Palette.surfaceContainerHigh : Palette.surfaceContainer,
            in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    private func line(_ share: Double?) -> String {
        if path.receipts == 0 { return L("path_no_receipts") }
        var parts: [String] = []
        if let share { parts.append(L("path_share", Int((share * 100).rounded()))) }
        if path.served >= FairwayModel.measured && path.p90FirstByteMs > 0 { parts.append(L("path_p90", Fmt.millis(path.p90FirstByteMs))) }
        parts.append(L("path_receipts", path.receipts))
        return parts.joined(separator: " · ")
    }
}

/// A receipt as a ticket. The welcome screen shows a sample, and says so in its head.
struct Ticket: View {
    let head: String
    let bytes: Int64
    let ms: Int64
    let firstByteMs: Int64
    let rail: String
    let host: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Marker(ok: true)
                Text(head.uppercased()).fv(.stateLabel).foregroundStyle(Palette.success).lineLimit(1)
                Spacer(minLength: 0)
                RailTag(rail: rail)
            }
            .padding(.bottom, 2)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.bytes(bytes)).fv(.metricLarge).foregroundStyle(Palette.onSurface)
                Text(L("in_time", Fmt.millis(ms))).fv(.metricMedium).foregroundStyle(Palette.onSurfaceVariant)
            }
            Text(L("first_byte_metric", host, Fmt.millis(firstByteMs))).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(Palette.outlineVariant, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .accessibilityElement(children: .combine)
    }
}

/// How many paths the catalogue has; opens the catalogue sheet.
struct CatalogueChip: View {
    let paths: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "link").font(.system(size: 14, weight: .semibold))
                Text(paths > 0 ? L("paths_count", paths) : L("catalogue")).fv(.label).lineLimit(1)
            }
            .foregroundStyle(Palette.onSurface)
            .padding(.leading, 10).padding(.trailing, 14).frame(minHeight: 36)
            .overlay(Capsule().strokeBorder(Palette.outline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
