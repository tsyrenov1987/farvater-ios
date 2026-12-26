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
        Text((railNames[rail] ?? rail).uppercased()).fv(.railTag).lineLimit(1)
            .foregroundStyle(Palette.onSurfaceVariant)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(Palette.outline, lineWidth: 1))
            // Next to a long name the name is cut, not the tag.
            .layoutPriority(1)
    }
}

/// Side by side; from the text size where the parts no longer fit next to each other, one under another.
struct StackingRow<Content: View>: View {
    var spacing: CGFloat = 8
    var from = DynamicTypeSize.accessibility1
    var centered = false
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= from ? AnyLayout(VStackLayout(alignment: centered ? .center : .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }.frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}

/// One line at the usual text sizes, as many as it takes at the accessibility ones.
private struct OneLine: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    func body(content: Content) -> some View { content.lineLimit(typeSize.isAccessibilitySize ? nil : 1) }
}

extension View {
    func oneLine() -> some View { modifier(OneLine()) }

    /// The bars and the button in the rose keep to the usual sizes, as the system's own bars do: the space around them
    /// does not grow with the text.
    func barTextSize() -> some View { dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
}

/// Delivered is a dot, a failure a hollow square: the shape tells them apart, not only the colour.
struct Marker: View {
    let ok: Bool
    var scale: CGFloat = 1

    var body: some View {
        if ok {
            Circle().fill(Palette.success).frame(width: 8 * scale, height: 8 * scale)
        } else {
            RoundedRectangle(cornerRadius: 1.5 * scale).strokeBorder(Palette.error, lineWidth: 2 * scale).frame(width: 9 * scale, height: 9 * scale)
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
                    Image(systemName: "timer").symbolFont(10, .semibold)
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
        // A ledger's section: the name set small in capitals, a rule running on to the edge.
        HStack(spacing: 10) {
            WholeWords(title.uppercased(), .stateLabel).foregroundStyle(Palette.primary).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                // The rule takes what the name leaves.
                .layoutPriority(1)
            Rectangle().fill(Palette.outlineVariant).frame(height: 1).frame(minWidth: 16)
            trailing
        }
        .frame(minHeight: 32)
        .padding(.top, 8)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                WholeWords(title, .display).foregroundStyle(Palette.onSurface).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing
            }
            Rectangle().fill(Palette.onSurface).frame(height: 2)
            if let caption, !caption.isEmpty {
                Text(caption).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant)
            }
        }
        .padding(.top, 16)
    }
}

extension ScreenHead where Trailing == EmptyView {
    init(_ title: String, caption: String?) { self.init(title: title, caption: caption) { EmptyView() } }
}

struct EmptyNote: View {
    let text: String

    var body: some View {
        WholeWords(text, .body).foregroundStyle(Palette.onSurfaceVariant).padding(.top, 8)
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
                StackingRow(spacing: 12) {
                    StackingRow(spacing: 6, from: .xLarge) {
                        Text(receipt.dst).fv(.bodySmall).foregroundStyle(Palette.onSurface).truncationMode(.middle).oneLine()
                        if !rail.isEmpty { RailTag(rail: rail) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let time { Text(time).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant) }
                }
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
        .padding(.horizontal, 14)
        .panel()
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
            StackingRow(spacing: 8) {
                StackingRow(spacing: 8, from: .xLarge) {
                    Text(path.label ?? L("path_n", index)).fv(.bodySmall).foregroundStyle(Palette.onSurface).oneLine()
                    RailTag(rail: path.rail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StateChip(mood: mood, leftMs: path.trippedLeftMs)
            }
            Meter(
                fraction: share ?? 0,
                color: mood == .leading ? Palette.success : mood == .scouting ? Palette.tertiary : mood == .benched ? Palette.error : Palette.primary)
            Text(line(share)).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant)
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 14)
        .panel()
        // The leading path is marked in the margin, like a ticked line in a ledger.
        .overlay(alignment: .leading) {
            if mood == .leading { Rectangle().fill(Palette.success).frame(width: 3).padding(.vertical, 10) }
        }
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

/// A receipt as a ticket: the proof the connection came up with.
struct Ticket: View {
    let head: String
    let bytes: Int64
    let ms: Int64
    let firstByteMs: Int64
    let rail: String
    let host: String
    /// The stub's height: the ticket tears under its head, however tall the text makes it.
    @State private var stub: CGFloat = 18

    @ViewBuilder private var amount: some View {
        Text(Fmt.bytes(bytes)).fv(.metricLarge).foregroundStyle(Palette.onSurface)
        Text(L("in_time", Fmt.millis(ms))).fv(.metricMedium).foregroundStyle(Palette.onSurfaceVariant)
    }

    var body: some View {
        let tear = 16 + stub + 3
        VStack(alignment: .leading, spacing: 4) {
            StackingRow(from: .xLarge) {
                HStack(spacing: 8) {
                    Marker(ok: true)
                    WholeWords(head.uppercased(), .stateLabel).foregroundStyle(Palette.success).oneLine()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RailTag(rail: rail)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stub = $0 }
            .padding(.bottom, 2)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { amount }
                VStack(alignment: .leading, spacing: 2) { amount }
            }
            Text(L("first_byte_metric", host, Fmt.millis(firstByteMs))).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceContainerLow, in: TicketShape(tear: tear))
        .overlay(TicketShape(tear: tear).stroke(Palette.outline, lineWidth: 1))
        // The tear line between the stub and the body.
        .overlay {
            GeometryReader { g in
                Path { p in
                    p.move(to: CGPoint(x: 12, y: tear))
                    p.addLine(to: CGPoint(x: g.size.width - 12, y: tear))
                }
                .stroke(Palette.outlineVariant, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A link of plain text, with a finger's height to tap.
struct TextLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title).frame(minHeight: 44).contentShape(Rectangle()) }
    }
}

/// Text whose words stay whole: at the accessibility sizes it takes the largest one, down from the person's own, at which
/// its longest word fits the line. A long word ("подключено") would otherwise break in the middle on a small iPhone.
struct WholeWords: View {
    let text: String
    let style: FvStyle
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ text: String, _ style: FvStyle) { (self.text, self.style) = (text, style) }

    var body: some View {
        if typeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                ForEach(Self.sizes(typeSize), id: \.self) { size in
                    LongestWordWidth {
                        Text(text).fv(style)
                        ForEach(Array(text.split(whereSeparator: \.isWhitespace).enumerated()), id: \.offset) { _, word in
                            Text(word).fv(style).lineLimit(1).hidden().accessibilityHidden(true)
                        }
                    }
                    .dynamicTypeSize(size)
                }
            }
        } else {
            Text(text).fv(style)
        }
    }

    /// The person's size first, then each smaller one down to the design's own.
    static func sizes(_ from: DynamicTypeSize) -> [DynamicTypeSize] {
        DynamicTypeSize.allCases.filter { $0 <= from && $0 >= .large }.reversed()
    }
}

/// Lays out the first view alone; the rest are its words, whose widest one is the least width it asks for.
private struct LongestWordWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        if proposal.width != nil { return text.sizeThatFits(proposal) }
        // Rounded up: a word given a hair less than its width breaks.
        let word = subviews.dropFirst().map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return text.sizeThatFits(.init(width: word.rounded(.up) + 1, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
        for word in subviews.dropFirst() { word.place(at: bounds.origin, proposal: .unspecified) }
    }
}
