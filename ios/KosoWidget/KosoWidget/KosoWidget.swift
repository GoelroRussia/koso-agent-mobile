// KOSO AGENT home-screen widget: what the agents are doing on the PC ("Công việc") and the MCP commands they ran
// ("Lệnh MCP"). It reads the PC's own feed (koso_remote_pc/dashboard/widget_server.py) over Tailscale; the address and
// key are written into this extension's Info.plist when the IPA is assembled (never committed: the repo is public).
import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Data

struct FeedTask: Codable, Hashable {
    let title: String
    let state: String
    let done: Int
    let total: Int
    let step: String
    let since: Double?
    let chat: String?
    let profile: String?

    /// Opens this chat in the app (the app's pane decides when the chat is on another profile).
    var link: URL? { Links.make(["koso", "tasks"], session: chat, profile: profile, call: nil) }
}

struct FeedCall: Codable, Hashable {
    let at: Double
    let app: String
    let year: String
    let label: String
    let state: String
    let id: Int?
    let chat: String?
    let profile: String?

    /// Opens this command in the app's "Lệnh MCP" tab.
    var link: URL? { Links.make(["koso", "mcp"], session: chat, profile: profile, call: id) }
}

/// `hermes://open/koso/tasks|mcp?session=&chat_profile=&call=`, read by the app's deep-link router.
enum Links {
    static func make(_ path: [String], session: String?, profile: String?, call: Int?) -> URL? {
        var parts = URLComponents()
        parts.scheme = "hermes"
        parts.host = "open"
        parts.path = "/" + path.joined(separator: "/")
        var query: [URLQueryItem] = []
        if let session, !session.isEmpty { query.append(URLQueryItem(name: "session", value: session)) }
        if let profile, !profile.isEmpty { query.append(URLQueryItem(name: "chat_profile", value: profile)) }
        if let call { query.append(URLQueryItem(name: "call", value: String(call))) }
        if query.isEmpty && call == nil && (session ?? "").isEmpty { return nil }
        parts.queryItems = query
        return parts.url
    }
}

/// A row that opens its link when the widget is big enough to have links.
struct Tappable<Content: View>: View {
    let url: URL?
    @ViewBuilder let content: Content

    var body: some View {
        if let url {
            Link(destination: url) { content }
        } else {
            content
        }
    }
}

struct FeedMcp: Codable, Hashable {
    let count: Int
    let errors: Int
    let items: [FeedCall]
}

struct Feed: Codable, Hashable {
    let at: Double
    let tasks: [FeedTask]
    let mcp: FeedMcp
}

enum FeedSource {
    static let cacheKey = "koso.widget.feed"

    static var address: URL? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let base = info["KosoWidgetURL"] as? String, let key = info["KosoWidgetKey"] as? String,
              !base.isEmpty, !key.isEmpty,
              var parts = URLComponents(string: base + "/widget") else { return nil }
        parts.queryItems = [URLQueryItem(name: "k", value: key)]
        return parts.url
    }

    /// The PC's answer, or the last good one marked stale when the PC cannot be reached.
    static func load() async -> (Feed?, String?) {
        guard let url = address else { return (cached, "Chưa có địa chỉ PC") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "GET"
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { return (cached, "PC trả lỗi \(code)") }
            let feed = try JSONDecoder().decode(Feed.self, from: data)
            UserDefaults.standard.set(data, forKey: cacheKey)
            return (feed, nil)
        } catch {
            return (cached, "Không nối được PC")
        }
    }

    static var cached: Feed? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(Feed.self, from: data)
    }
}

struct FeedEntry: TimelineEntry {
    let date: Date
    let feed: Feed?
    let problem: String?
}

struct FeedProvider: TimelineProvider {
    func placeholder(in context: Context) -> FeedEntry { FeedEntry(date: Date(), feed: Sample.feed, problem: nil) }

    func getSnapshot(in context: Context, completion: @escaping (FeedEntry) -> Void) {
        if context.isPreview {
            completion(FeedEntry(date: Date(), feed: FeedSource.cached ?? Sample.feed, problem: nil))
            return
        }
        Task {
            let (feed, problem) = await FeedSource.load()
            completion(FeedEntry(date: Date(), feed: feed, problem: problem))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FeedEntry>) -> Void) {
        Task {
            let (feed, problem) = await FeedSource.load()
            let now = Date()
            // Every minute while an agent works (owner ruling); iPadOS decides the real pace from its daily budget.
            let busy = feed?.tasks.contains { $0.state == "running" || $0.state == "waiting" } ?? false
            let next = now.addingTimeInterval(busy ? 60 : 900)
            completion(Timeline(entries: [FeedEntry(date: now, feed: feed, problem: problem)], policy: .after(next)))
        }
    }
}

@available(iOS 17.0, *)
struct RefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "Làm mới"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        // WidgetKit reloads the timeline after the widget's own button ran its intent.
        return .result()
    }
}

enum Sample {
    static let feed = Feed(
        at: Date().timeIntervalSince1970,
        tasks: [FeedTask(title: "Dựng cột tầng 2", state: "running", done: 3, total: 5, step: "Đặt cột trục C",
                         since: Date().addingTimeInterval(-240).timeIntervalSince1970, chat: nil, profile: nil)],
        mcp: FeedMcp(count: 42, errors: 1, items: [FeedCall(at: Date().timeIntervalSince1970, app: "Revit", year: "2024",
                                                            label: "Đổi type 8 cột", state: "ok", id: nil, chat: nil,
                                                            profile: nil)]))
}

// MARK: - Look

enum Ink {
    static let text = Color(red: 0.11, green: 0.11, blue: 0.13)
    static let soft = Color(red: 0.45, green: 0.46, blue: 0.5)
    static let line = Color(red: 0.9, green: 0.9, blue: 0.92)
    static let accent = Color(red: 0.0, green: 0.42, blue: 0.85)
    static let ok = Color(red: 0.13, green: 0.6, blue: 0.33)
    static let bad = Color(red: 0.85, green: 0.2, blue: 0.2)
    static let wait = Color(red: 0.9, green: 0.55, blue: 0.0)

    static func of(_ state: String) -> Color {
        switch state {
        case "running": return accent
        case "waiting": return wait
        case "error", "stopped": return bad
        case "ok", "done": return ok
        default: return soft
        }
    }

    static func word(_ state: String) -> String {
        switch state {
        case "running": return "đang làm"
        case "waiting": return "chờ anh"
        case "stopped": return "dừng"
        case "done", "ok": return "xong"
        case "error": return "lỗi"
        default: return state
        }
    }
}

struct WhiteBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(Color.white, for: .widget)
        } else {
            content.padding(14).background(Color.white)
        }
    }
}

struct Header: View {
    let entry: FeedEntry

    var body: some View {
        HStack(spacing: 8) {
            Text("KOSO AGENT").font(.system(size: 13, weight: .bold)).foregroundColor(Ink.text)
            if let problem = entry.problem {
                Text(problem).font(.system(size: 11)).foregroundColor(Ink.bad).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let at = entry.feed?.at, at > 0 {
                Text(Date(timeIntervalSince1970: at), style: .time).font(.system(size: 11)).foregroundColor(Ink.soft)
            }
            if #available(iOS 17.0, *) {
                Button(intent: RefreshIntent()) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Ink.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct TaskRow: View {
    let task: FeedTask

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(Ink.of(task.state)).frame(width: 7, height: 7)
                Text(task.title).font(.system(size: 13, weight: .semibold)).foregroundColor(Ink.text).lineLimit(1)
                Spacer(minLength: 4)
                if task.total > 0 {
                    Text("\(task.done)/\(task.total)").font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundColor(Ink.text)
                }
            }
            if task.total > 0 {
                ProgressView(value: Double(task.done), total: Double(max(task.total, 1)))
                    .tint(Ink.of(task.state))
            }
            HStack(spacing: 4) {
                Text(Ink.word(task.state)).font(.system(size: 11, weight: .medium)).foregroundColor(Ink.of(task.state))
                if !task.step.isEmpty {
                    Text(task.step).font(.system(size: 11)).foregroundColor(Ink.soft).lineLimit(1)
                }
                Spacer(minLength: 2)
                if let since = task.since, task.state == "running" || task.state == "waiting" {
                    // Ticks by itself between two refreshes.
                    Text(Date(timeIntervalSince1970: since), style: .relative).font(.system(size: 11).monospacedDigit())
                        .foregroundColor(Ink.soft).lineLimit(1)
                }
            }
        }
    }
}

struct CallRow: View {
    let call: FeedCall

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Date(timeIntervalSince1970: call.at), style: .time).font(.system(size: 11).monospacedDigit())
                .foregroundColor(Ink.soft)
            Text(call.year.isEmpty ? call.app : "\(call.app) \(call.year)").font(.system(size: 11, weight: .medium))
                .foregroundColor(Ink.text).lineLimit(1).fixedSize()
            Text(call.label).font(.system(size: 11)).foregroundColor(Ink.text).lineLimit(1)
            Spacer(minLength: 2)
            Text(Ink.word(call.state)).font(.system(size: 11, weight: .medium)).foregroundColor(Ink.of(call.state))
        }
    }
}

struct Block<Content: View>: View {
    let title: String
    let note: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(Ink.soft)
                Spacer()
                Text(note).font(.system(size: 11)).foregroundColor(Ink.soft)
            }
            content
        }
    }
}

struct TasksPart: View {
    let tasks: [FeedTask]
    let limit: Int

    var body: some View {
        let busy = tasks.filter { $0.state == "running" || $0.state == "waiting" }.count
        Block(title: "CÔNG VIỆC", note: busy > 0 ? "\(busy) đang chạy" : "không có việc đang chạy") {
            if tasks.isEmpty {
                Text("Chưa có chat nào").font(.system(size: 12)).foregroundColor(Ink.soft)
            }
            ForEach(Array(tasks.prefix(limit)), id: \.self) { task in
                Tappable(url: task.link) { TaskRow(task: task) }
            }
        }
    }
}

struct McpPart: View {
    let mcp: FeedMcp
    let limit: Int

    var body: some View {
        Block(title: "LỆNH MCP", note: "hôm nay \(mcp.count) lệnh, \(mcp.errors) lỗi") {
            if mcp.items.isEmpty {
                Text("Chưa có lệnh nào").font(.system(size: 12)).foregroundColor(Ink.soft)
            }
            ForEach(Array(mcp.items.prefix(limit)), id: \.self) { call in
                Tappable(url: call.link) { CallRow(call: call) }
            }
        }
    }
}

struct FeedView: View {
    @Environment(\.widgetFamily) var family
    let entry: FeedEntry

    var body: some View {
        let feed = entry.feed ?? Feed(at: 0, tasks: [], mcp: FeedMcp(count: 0, errors: 0, items: []))
        VStack(alignment: .leading, spacing: 10) {
            Header(entry: entry)
            switch family {
            case .systemExtraLarge:
                HStack(alignment: .top, spacing: 18) {
                    TasksPart(tasks: feed.tasks, limit: 6).frame(maxWidth: .infinity, alignment: .topLeading)
                    Rectangle().fill(Ink.line).frame(width: 1)
                    McpPart(mcp: feed.mcp, limit: 6).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            case .systemLarge:
                TasksPart(tasks: feed.tasks, limit: 3)
                Rectangle().fill(Ink.line).frame(height: 1)
                McpPart(mcp: feed.mcp, limit: 4)
            default:
                TasksPart(tasks: feed.tasks, limit: 1)
                McpPart(mcp: feed.mcp, limit: 1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(WhiteBackground())
    }
}

struct KosoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KosoWidget", provider: FeedProvider()) { entry in
            FeedView(entry: entry)
        }
        .configurationDisplayName("KOSO AGENT")
        .description("Công việc và lệnh MCP trên PC")
        .supportedFamilies([.systemExtraLarge, .systemLarge, .systemMedium])
    }
}

@main
struct KosoWidgetBundle: WidgetBundle {
    var body: some Widget {
        KosoWidget()
    }
}
