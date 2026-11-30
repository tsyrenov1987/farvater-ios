import SwiftUI
import WidgetKit

@main
struct FarvaterWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
        if #available(iOS 18.0, *) { VpnControl() }
    }
}

/// Farvater Pro's Home Screen widget: the tunnel's state by the app's rule (see `WidgetShared`).
struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.kind, provider: StatusProvider()) { entry in
            StatusView(shown: entry.shown).containerBackground(Palette.surfaceContainerLow, for: .widget)
        }
        .configurationDisplayName("widget_name")
        .description("widget_about")
        .supportedFamilies([.systemSmall])
    }
}

struct StatusEntry: TimelineEntry {
    let date: Date
    let shown: WidgetShared.Shown
}

struct StatusProvider: TimelineProvider {
    /// The widget gallery shows it connected.
    private var sample: StatusEntry {
        let ms = Int64(Date().timeIntervalSince1970 * 1000)
        return StatusEntry(date: .now, shown: .on(sinceMs: ms - 3_600_000, checkedMs: ms))
    }

    func placeholder(in context: Context) -> StatusEntry { sample }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(context.isPreview ? sample : entries().entries[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let (entries, reload) = entries()
        completion(Timeline(entries: entries, policy: reload.map { .after($0) } ?? .never))
    }

    private func entries() -> (entries: [StatusEntry], reload: Date?) {
        let t = WidgetShared.timeline(access: WidgetShared.access, tunnel: WidgetShared.tunnel, now: .now)
        return (t.entries.map { StatusEntry(date: $0.at, shown: $0.shown) }, t.reload)
    }
}
