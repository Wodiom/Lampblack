import AppKit
import SwiftUI

/// Another Wodiom app, listed under More from Wodiom.
struct WodiomApp: Codable, Equatable, Identifiable {
    let name: String
    /// What it does, in the words of the website's footer.
    let summary: String
    /// Its page's path on wodiom.com.
    let slug: String

    var id: String { slug }

    /// Its page, tagged so the website's stats show the visit came from Lampblack.
    var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "wodiom.com"
        components.path = "/\(slug)/"
        components.queryItems = [
            URLQueryItem(name: "utm_source", value: "lampblack-app"),
            URLQueryItem(name: "utm_medium", value: "app"),
            URLQueryItem(name: "utm_campaign", value: "more-from-wodiom"),
        ]
        return components.url!
    }

    func open() { NSWorkspace.shared.open(url) }
}

/// The other Wodiom apps, from the list the website publishes, so a new app shows up here without an update. The last
/// list that loaded is kept for when the Mac is offline.
@MainActor
final class WodiomCatalog: ObservableObject {
    static let shared = WodiomCatalog()
    nonisolated static let feed = URL(string: "https://wodiom.com/apps.json")!

    @Published private(set) var apps: [WodiomApp]

    private static let savedKey = "wodiomApps"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        apps = defaults.data(forKey: Self.savedKey).flatMap(Self.others(in:)) ?? Self.bundled
    }

    /// Loads the published list. The one showing stays if that fails.
    func refresh(from feed: URL = WodiomCatalog.feed) async {
        guard let (data, response) = try? await URLSession.shared.data(from: feed) else { return }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { return }
        guard let others = Self.others(in: data) else { return }
        defaults.set(data, forKey: Self.savedKey)
        if others != apps { apps = others }
    }

    /// Every app in a published list except this one; nil when it isn't a list.
    private static func others(in data: Data) -> [WodiomApp]? {
        struct Feed: Decodable { let apps: [WodiomApp] }
        guard let feed = try? JSONDecoder().decode(Feed.self, from: data) else { return nil }
        let others = feed.apps.filter { $0.slug != "lampblack" }
        return others.isEmpty ? nil : others
    }

    /// Shown until the published list has loaded once.
    private static let bundled = [
        WodiomApp(name: "Spyglass", summary: "Quick Look for the files Finder can't show", slug: "spyglass"),
        WodiomApp(name: "Viaduct", summary: "Chrome extensions in Safari", slug: "viaduct"),
        WodiomApp(name: "Lavaduct", summary: "Chrome extensions in Firefox", slug: "lavaduct"),
        WodiomApp(name: "Lector", summary: "Copy or translate any text on your screen", slug: "lector"),
    ]
}

/// The other Wodiom apps, each opening its page. The rows share one form row, so no lines are drawn between them.
struct MoreFromWodiomSection: View {
    @ObservedObject private var catalog = WodiomCatalog.shared

    var body: some View {
        Section("More from Wodiom") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(catalog.apps) { app in
                    Button(action: app.open) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name)
                                Text(app.summary)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .imageScale(.small)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open \(app.name)'s page on wodiom.com")
                }
            }
            .task { await catalog.refresh() }
        }
    }
}
