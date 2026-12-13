import LinkPresentation
import SwiftUI
import UIKit

// MARK: - Finding links

/// Links members paste into posts and replies. Only web links count; the
/// detector also spots "www.example.com" with no scheme.
enum PostLinks {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func links(in text: String) -> [(url: URL, range: Range<String.Index>)] {
        guard let detector else { return [] }
        let all = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: all).compactMap { match in
            guard let url = match.url,
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let range = Range(match.range, in: text) else { return nil }
            return (url, range)
        }
    }

    /// The link a post's preview card shows.
    static func firstURL(in text: String) -> URL? { links(in: text).first?.url }

    /// The text with its links tappable and underlined.
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for link in links(in: text) {
            guard let lower = AttributedString.Index(link.range.lowerBound, within: result),
                  let upper = AttributedString.Index(link.range.upperBound, within: result) else { continue }
            result[lower..<upper].link = link.url
            result[lower..<upper].underlineStyle = .single
        }
        return result
    }

    /// For the feed list: a link that ends the post is dropped, because the
    /// preview card under it already shows where it goes.
    static func trimmingTrailingLink(_ text: String) -> String {
        guard let last = links(in: text).last,
              text[last.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        return String(text[..<last.range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "hbr.org" for https://www.hbr.org/...
    static func site(of url: URL) -> String {
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

// MARK: - Fetching previews

struct LinkPreviewData {
    let title: String?
    let image: UIImage?
}

/// Fetches a page's title and image with Apple's LinkPresentation, once per
/// link per launch. Each phone fetches on its own; nothing goes through 2CI.
@MainActor
final class LinkPreviewStore {
    static let shared = LinkPreviewStore()

    private var cache: [URL: LinkPreviewData] = [:]
    private var inFlight: [URL: Task<LinkPreviewData, Never>] = [:]

    func cached(_ url: URL) -> LinkPreviewData? { cache[url] }

    func load(_ url: URL) async -> LinkPreviewData {
        if let hit = cache[url] { return hit }
        if let running = inFlight[url] { return await running.value }
        let task = Task { await Self.fetch(url) }
        inFlight[url] = task
        let data = await task.value
        cache[url] = data
        inFlight[url] = nil
        return data
    }

    nonisolated private static func fetch(_ url: URL) async -> LinkPreviewData {
        let provider = LPMetadataProvider()
        provider.timeout = 12
        guard let metadata = try? await provider.startFetchingMetadata(for: url) else {
            return LinkPreviewData(title: nil, image: nil)
        }
        var image: UIImage?
        if let imageProvider = metadata.imageProvider {
            image = await loadImage(imageProvider)
        }
        let title = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return LinkPreviewData(title: title?.isEmpty == false ? title : nil, image: image)
    }

    nonisolated private static func loadImage(_ provider: NSItemProvider) async -> UIImage? {
        await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                let image = object as? UIImage
                // Keep big hero images from sitting in memory at full size.
                let thumbnail = image.flatMap { image -> UIImage? in
                    guard image.size.width > 1200 else { return image }
                    let scale = 1200 / image.size.width
                    return image.preparingThumbnail(of: CGSize(width: 1200, height: image.size.height * scale)) ?? image
                }
                continuation.resume(returning: thumbnail)
            }
        }
    }
}

// MARK: - The card

/// A link's preview under a post: the page's image, its site, and its title.
/// It shows the site straight away and fills in as the page loads, and falls
/// back to the address if the page has no title.
struct LinkPreviewCard: View {
    let url: URL
    @State private var data: LinkPreviewData?

    var body: some View {
        let shown = data ?? LinkPreviewStore.shared.cached(url)
        VStack(alignment: .leading, spacing: 0) {
            if let image = shown?.image {
                Color.clear
                    .aspectRatio(1.91, contentMode: .fit)
                    // Anchored to the top: share images put faces and
                    // headlines there more often than at the bottom.
                    .overlay(alignment: .top) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                    .transition(.opacity)
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(PostLinks.site(of: url))
                        .font(.display(.caption2, .bold))
                        .textCase(.uppercase)
                        .tracking(0.8)
                        .foregroundStyle(AppTheme.accent)
                        .lineLimit(1)
                    Text(shown == nil ? "Loading the page preview" : (shown?.title ?? url.absoluteString))
                        .font(.display(.subheadline, .semibold))
                        .foregroundStyle(AppTheme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .redacted(reason: shown == nil ? .placeholder : [])
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.muted)
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.pageBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppTheme.hairline, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.2), value: shown?.image != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Link: \(shown?.title ?? PostLinks.site(of: url)), \(PostLinks.site(of: url))")
        .task(id: url) {
            if data == nil { data = await LinkPreviewStore.shared.load(url) }
        }
    }
}

/// The card as a button, for a post's own page. It reads openURL from inside
/// opensLinksInApp(), so the page opens in the in-app browser.
struct LinkPreviewButton: View {
    @Environment(\.openURL) private var openURL
    let url: URL

    var body: some View {
        Button {
            openURL(url)
        } label: {
            LinkPreviewCard(url: url)
        }
        .buttonStyle(.plain)
    }
}

/// Opens links tapped in a post or reply in an in-app browser, so members
/// stay in 2CI.
struct OpensLinksInApp: ViewModifier {
    @State private var page: WebPage?

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                    return .systemAction
                }
                page = WebPage(url: url)
                return .handled
            })
            .brandSheet(item: $page) { page in
                SafariView(url: page.url)
                    .ignoresSafeArea()
            }
    }
}

extension View {
    func opensLinksInApp() -> some View { modifier(OpensLinksInApp()) }
}
