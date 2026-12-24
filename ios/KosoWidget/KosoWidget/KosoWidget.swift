// Probe widget: proves the extension installs and shows up with Duc's signing.
// No data yet; the real widget reads Cong viec / Lenh MCP from the PC.
import SwiftUI
import WidgetKit

struct ProbeEntry: TimelineEntry {
    let date: Date
}

struct ProbeProvider: TimelineProvider {
    func placeholder(in context: Context) -> ProbeEntry { ProbeEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (ProbeEntry) -> Void) {
        completion(ProbeEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ProbeEntry>) -> Void) {
        let now = Date()
        completion(Timeline(entries: [ProbeEntry(date: now)], policy: .after(now.addingTimeInterval(900))))
    }
}

struct ProbeBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(Color.white, for: .widget)
        } else {
            content.padding().background(Color.white)
        }
    }
}

struct ProbeView: View {
    let entry: ProbeEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("KOSO AGENT").font(.headline).foregroundColor(.black)
            Text("Widget th\u{1EED} nghi\u{1EC7}m").font(.caption).foregroundColor(.gray)
            Text(entry.date, style: .time).font(.caption2).foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ProbeBackground())
    }
}

struct KosoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KosoWidget", provider: ProbeProvider()) { entry in
            ProbeView(entry: entry)
        }
        .configurationDisplayName("KOSO AGENT")
        .description("C\u{00F4}ng vi\u{1EC7}c v\u{00E0} l\u{1EC7}nh MCP")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct KosoWidgetBundle: WidgetBundle {
    var body: some Widget {
        KosoWidget()
    }
}
