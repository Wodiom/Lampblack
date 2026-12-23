import AppKit
import SwiftUI

/// Another Wodiom app, listed under More from Wodiom.
struct WodiomApp: Codable, Equatable, Identifiable {
    let name: String
    /// What it does, in the words of the website's footer.
    let summary: String
    /// Its page's path on wodiom.com.
    let slug: String
    /// Its poster's path on wodiom.com, with a version that changes when the picture does.
    let cover: String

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

    var posterURL: URL { URL(string: "https://wodiom.com" + cover)! }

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
        WodiomApp(name: "Spyglass", summary: "Quick Look for the files Finder can't show", slug: "spyglass", cover: "/assets/spyglass-cover.webp"),
        WodiomApp(name: "Viaduct", summary: "Chrome extensions in Safari", slug: "viaduct", cover: "/assets/viaduct-cover.webp"),
        WodiomApp(name: "Lavaduct", summary: "Chrome extensions in Firefox", slug: "lavaduct", cover: "/assets/lavaduct-cover.webp"),
        WodiomApp(name: "Lector", summary: "Copy or translate any text on your screen", slug: "lector", cover: "/assets/lector-cover.webp"),
    ]
}

/// The other Wodiom apps, each card opening its page. A form draws a box around a section's rows but not its header, so
/// the cards are in the header, pulled out to line up with the boxes above.
struct MoreFromWodiomSection: View {
    var body: some View {
        Section {
        } header: {
            VStack(alignment: .leading, spacing: 10) {
                Text("More from Wodiom")
                WodiomCards()
                    .padding(.horizontal, -10)
            }
        }
    }
}

/// The other apps as the website's More from Wodiom shows them: each one's poster in a rounded card, two across. An odd
/// one out takes a whole row, with its text beside the poster.
private struct WodiomCards: View {
    @ObservedObject private var catalog = WodiomCatalog.shared

    var body: some View {
        let apps = catalog.apps
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            ForEach(Array(stride(from: 0, to: apps.count, by: 2)), id: \.self) { index in
                if index + 1 < apps.count {
                    GridRow {
                        WodiomCard(app: apps[index], tilt: -0.8)
                        WodiomCard(app: apps[index + 1], tilt: 0.8)
                    }
                } else {
                    WodiomCard(app: apps[index], tilt: 0, wide: true)
                        .gridCellColumns(2)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task { await catalog.refresh() }
    }
}

private struct WodiomCard: View {
    let app: WodiomApp
    let tilt: Double
    var wide = false

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lifted = hovered && !reduceMotion
        Button(action: app.open) {
            Group {
                if wide {
                    HStack(spacing: 14) {
                        poster(zoomed: lifted)
                        text.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(6)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        poster(zoomed: lifted)
                        text.padding(.horizontal, 8)
                    }
                    .padding(6)
                    .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.primary.opacity(hovered ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .offset(y: lifted ? -3 : 0)
        .rotationEffect(.degrees(lifted ? tilt : 0))
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.6), value: hovered)
        .onHover { hovered = $0 }
        .help("Open \(app.name)'s page on wodiom.com")
    }

    private func poster(zoomed: Bool) -> some View {
        WodiomPoster(url: app.posterURL)
            .scaleEffect(zoomed ? 1.05 : 1)
            .aspectRatio(1200 / 630, contentMode: .fit)
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(app.name)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
            Text(app.summary)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// An app's poster from the website. Its address changes when the picture does, so a downloaded copy never goes stale
/// and still shows offline.
private struct WodiomPoster: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Color.primary.opacity(0.06)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill().transition(.opacity)
                }
            }
            .accessibilityHidden(true)
            .task(id: url) {
                let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200, let loaded = NSImage(data: data) else { return }
                withAnimation(.easeOut(duration: 0.2)) { image = loaded }
            }
    }
}
