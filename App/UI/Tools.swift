import SwiftUI

/// Asks each site the person added for a small page while the tunnel carries the phone's traffic and says what came back.
/// `on`: the tunnel is up; without it there is nothing to ask through.
struct ReachSection: View {
    let on: Bool
    @State private var results: [String: Reach.Result] = [:]
    @State private var typed: [Reach.Service] = Reach.saved.map(Reach.service)
    @State private var round = 0
    @State private var input = ""
    @State private var bad = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L(on ? "reach_intro" : "reach_off")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            if on {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(typed) { ReachRow(name: $0.name, result: results[$0.id]) }
                }
                HStack(spacing: 8) {
                    TextField(L("reach_hint"), text: $input)
                        .fv(.body).foregroundStyle(Palette.onSurface)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL).submitLabel(.go)
                        .focused($focused)
                        .onSubmit(add)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Palette.surfaceContainerLowest, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .strokeBorder(focused ? Palette.primary : Palette.outline, lineWidth: focused ? 2 : 1)
                        )
                        .onChange(of: input) { bad = false }
                    Button(L("reach_check"), action: add).fv(.label).tint(Palette.primary)
                }
                if bad { Text(L("reach_bad")).fv(.caption).foregroundStyle(Palette.error) }
                if !typed.isEmpty { Button(L("reach_again")) { round += 1 }.fv(.label).tint(Palette.primary) }
            }
        }
        // All at once: each is its own request, and one slow site must not hold the others.
        .task(id: "\(on)-\(round)") {
            guard on else { return }
            results = [:]
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            await withTaskGroup(of: (String, Reach.Result).self) { group in
                for s in typed { group.addTask { (s.id, await Reach.ask(s, session: session)) } }
                for await (id, r) in group { results[id] = r }
            }
        }
    }

    private func add() {
        guard let url = Reach.address(input) else {
            bad = true
            return
        }
        if !typed.contains(where: { $0.url == url }) {
            typed.append(Reach.service(url))
            Reach.saved = typed.map(\.url)
        }
        input = ""
        round += 1
    }
}

/// A dot for an answer, a square for a refusal or silence, a ring while the answer is awaited.
private struct ReachRow: View {
    let name: String
    let result: Reach.Result?

    var body: some View {
        HStack(spacing: 10) {
            if let result { Marker(ok: result.verdict == .answers) } else { QuietMarker() }
            StackingRow {
                Text(name).fv(.body).foregroundStyle(Palette.onSurface).oneLine().frame(maxWidth: .infinity, alignment: .leading)
                Text(line).fv(.bodySmall)
                    .foregroundStyle(result == nil || result?.verdict == .answers ? Palette.onSurfaceVariant : Palette.error)
            }
        }
    }

    private var line: String {
        guard let r = result else { return L("reach_checking") }
        switch r.verdict {
        case .answers: return L("reach_answers", Fmt.millis(r.ms))
        case .refused: return L("reach_refused")
        case .code: return L("reach_code", String(r.code))
        case .silent: return L("reach_silent")
        }
    }
}

/// What the tunnel carried by day, for the last week or month. `refresh` has the tunnel count up to this minute.
struct TrafficSheet: View {
    let refresh: () async -> Void
    @State private var log = TrafficLog(json: WidgetShared.traffic)
    @State private var span = 7

    var body: some View {
        let days = log.last(span, today: TrafficLog.today())
        let down = days.reduce(0) { $0 + $1.down }
        let up = days.reduce(0) { $0 + $1.up }
        SheetPage(title: L("traffic_title")) {
            Picker("", selection: $span) {
                Text(L("traffic_7")).tag(7)
                Text(L("traffic_30")).tag(30)
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading) {
                Text(L("traffic_down", Fmt.bytes(down))).fv(.body).foregroundStyle(Palette.primary)
                Text(L("traffic_up", Fmt.bytes(up))).fv(.body).foregroundStyle(Palette.tertiary)
            }
            if down + up == 0 {
                Text(L("traffic_empty")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            } else {
                // One bar a day, received below and sent on top, to the scale of the busiest day.
                let top = Double(days.map { $0.down + $0.up }.max() ?? 1)
                GeometryReader { g in
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(days, id: \.day) { d in
                            VStack(spacing: 0) {
                                if d.down + d.up == 0 {
                                    Rectangle().fill(Palette.outlineVariant).frame(height: 1)
                                } else {
                                    Rectangle().fill(Palette.tertiary).frame(height: g.size.height * Double(d.up) / top)
                                    Rectangle().fill(Palette.primary).frame(height: g.size.height * Double(d.down) / top)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                            .padding(.horizontal, g.size.width / Double(days.count) * 0.15)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
                .frame(height: 120)
                HStack {
                    Text(Self.date(days[0].day))
                    Spacer()
                    Text(L("traffic_today", Fmt.bytes(days[days.count - 1].down + days[days.count - 1].up)))
                }
                .fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
            }
            Text(L("traffic_note")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
        }
        .presentationDetents([.large])
        .task {
            await refresh()
            log = TrafficLog(json: WidgetShared.traffic)
        }
    }

    /// "22 Nov": the day is a count of days in the phone's zone, so it is written as a date in UTC.
    private static func date(_ day: Int64) -> String {
        let f = DateFormatter()
        f.locale = Fmt.uiLocale
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("d MMM")
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(day) * 86400))
    }
}
