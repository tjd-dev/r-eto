import SwiftUI

/// Only explicit submissions leave the device. Avoid sending malformed URLs,
/// credentials, or non-web links to the search engine as search terms.
enum EtoBrowserAddress {
    static func destination(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let explicit = text.contains("://")
        let candidate = explicit ? text : "https://" + text
        let url = URL(string: candidate)
        let host = url?.host ?? ""
        if explicit || (!host.isEmpty && (host.contains(".") || host == "localhost" || host.contains(":"))) {
            guard let url, isWebURL(url) else { return nil }
            return url
        }
        guard !text.hasPrefix("/"), !text.hasPrefix("~"), !text.hasPrefix("#/"),
              text.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*:[^\s]"#, options: .regularExpression) == nil,
              !text.contains("@") || text.contains(" ") else { return nil }
        guard var search = URLComponents(string: "https://duckduckgo.com/") else { return nil }
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        search.percentEncodedQuery = search.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return search.url
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return true
    }
}

struct EtoBrowserFavorite: Codable, Identifiable {
    let title: String
    let url: URL
    var id: URL { url }

    static let defaults = [
        Self(title: "Apple", url: URL(string: "https://www.apple.com/")!),
        Self(title: "Google", url: URL(string: "https://www.google.com/")!),
        Self(title: "YouTube", url: URL(string: "https://www.youtube.com/")!),
        Self(title: "Wikipedia", url: URL(string: "https://www.wikipedia.org/")!)
    ]
}

/// Shared only by explicit user action. A blank tab never surfaces another
/// conversation's history or contacts any of the favorite sites.
struct EtoBrowserFavorites: DynamicProperty {
    @AppStorage("eto.browser.favorites") private var data = Data()

    var items: [EtoBrowserFavorite] {
        (try? JSONDecoder().decode([EtoBrowserFavorite].self, from: data)) ?? EtoBrowserFavorite.defaults
    }

    func toggle(_ url: URL, title: String) {
        guard EtoBrowserAddress.isWebURL(url) else { return }
        var next = items
        if let index = next.firstIndex(where: { $0.url == url }) {
            next.remove(at: index)
        } else {
            let name = title.isEmpty ? BrowserSiteIcon.host(url.absoluteString) : title
            next.append(EtoBrowserFavorite(title: String(name.prefix(100)), url: url))
        }
        if let encoded = try? JSONEncoder().encode(next) { data = encoded }
    }
}

struct EtoBrowserStart: View {
    let open: (URL) -> Void
    private var favorites = EtoBrowserFavorites()
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if favorites.items.isEmpty {
                    ContentUnavailableView("No Favorites", systemImage: "star",
                                           description: Text("Open a page and choose Add to Favorites from the browser menu."))
                } else {
                    Text("Favorites").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 125 : 68), spacing: 8)],
                              alignment: .leading, spacing: 22) {
                        ForEach(favorites.items) { site in
                            Button { open(site.url) } label: {
                                VStack(spacing: 8) {
                                    icon(site.url)
                                        .frame(width: 60, height: 60)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                                        .shadow(color: .black.opacity(0.1), radius: 6, y: 3)
                                        .accessibilityHidden(true)
                                    Text(verbatim: site.title).font(.caption.weight(.medium)).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                ShareLink(item: site.url)
                                Button(role: .destructive) { favorites.toggle(site.url, title: site.title) } label: {
                                    Label("Remove from Favorites", systemImage: "star.slash")
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 52)
            .padding(.bottom, EtoBottomBar.height + 2 * EtoBottomBar.verticalInset + 12)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
    }

    // Draw the starter set locally. User-added sites get a domain monogram.
    @ViewBuilder private func icon(_ url: URL) -> some View {
        switch BrowserSiteIcon.host(url.absoluteString) {
        case "apple.com":
            Image(systemName: "apple.logo").font(.system(size: 35)).foregroundStyle(.black)
        case "google.com":
            Text(verbatim: "G").font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(AngularGradient(colors: [.blue, .blue, .green, .green, .yellow, .red, .red, .blue], center: .center))
        case "youtube.com":
            Image(systemName: "play.rectangle.fill").font(.system(size: 33)).foregroundStyle(.red)
        case "wikipedia.org":
            Text(verbatim: "W").font(.system(size: 40, design: .serif)).foregroundStyle(.black)
        default:
            BrowserSiteIcon(urlString: url.absoluteString, size: 60)
        }
    }
}

/// The start page and its miniature in the tab switcher share the same landscape.
struct EtoBrowserWallpaper: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let sky = dark ? [0x101633, 0x413968, 0xC47982] : [0xDBEEFF, 0xE7E6FF, 0xFFCFAB]
        ZStack {
            LinearGradient(colors: sky.map(color), startPoint: .topLeading, endPoint: .bottomTrailing)
            ridge(0.62, 0.68, 0.47, 0.44, dark ? 0x756796 : 0xB1A5E2, dark ? 0x343361 : 0x717DD0)
            ridge(0.52, 0.57, 0.81, 0.72, dark ? 0x43467C : 0x7897E6, dark ? 0x1D2850 : 0x375CC0)
            ridge(0.86, 0.61, 0.71, 0.56, dark ? 0x315B83 : 0x66B5E2, dark ? 0x101F4C : 0x2143A0)
            ridge(0.71, 0.78, 0.94, 0.78, dark ? 0x192F57 : 0x416BD1, dark ? 0x080F29 : 0x183779)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func color(_ rgb: Int) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    private func ridge(_ start: CGFloat, _ a: CGFloat, _ b: CGFloat, _ end: CGFloat, _ tint: Int, _ base: Int) -> some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            Path { path in
                path.move(to: CGPoint(x: 0, y: start * h))
                path.addCurve(to: CGPoint(x: w, y: end * h),
                              control1: CGPoint(x: 0.36 * w, y: a * h), control2: CGPoint(x: 0.59 * w, y: b * h))
                path.addLine(to: CGPoint(x: w, y: h))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.closeSubpath()
            }
            .fill(LinearGradient(colors: [color(tint), color(base)], startPoint: .top, endPoint: .bottom))
        }
    }
}
