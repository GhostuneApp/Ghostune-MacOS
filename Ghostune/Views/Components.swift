import AppKit
import CoreImage
import SwiftData
import SwiftUI

/// Keeps artworks in memory, already decoded, so views don't re-read and re-decode the file on every refresh.
///
/// Small artworks (rows, grids) are cached as thumbnails at the size they're shown, decoded off the
/// main thread: scrolling never waits for a JPEG decode, and a 32 pt row doesn't hold a 600 px image.
@MainActor
enum ImageCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.totalCostLimit = 120 * 1024 * 1024
        return c
    }()

    /// Bumped by `invalidate` so every cached size of a replaced file is ignored.
    private static var versions: [String: Int] = [:]

    /// Max pixel side for an image shown at `points`; nil = full size. A few buckets keep the cache small.
    static func pixelBucket(forPoints points: CGFloat, scale: CGFloat) -> Int? {
        let px = points * scale
        if px <= 100 { return 100 }
        if px <= 200 { return 200 }
        if px <= 400 { return 400 }
        return nil
    }

    private static func key(_ url: URL, _ maxPixel: Int?) -> NSString {
        "\(url.path)|\(versions[url.path] ?? 0)|\(maxPixel ?? 0)" as NSString
    }

    /// Cached image only (no disk access): used by views during render.
    static func cached(_ url: URL, maxPixel: Int? = nil) -> NSImage? {
        cache.object(forKey: key(url, maxPixel))
    }

    /// Synchronous load (full size, decoded), for the few places that need it right away (Now Playing, colors).
    static func image(_ url: URL) -> NSImage? {
        if let hit = cached(url) { return hit }
        guard let cg = ImageTools.thumbnail(url: url, maxPixel: nil) else { return nil }
        return store(cg, url: url, maxPixel: nil)
    }

    /// Loads and decodes off the main thread, then caches.
    static func load(_ url: URL, maxPixel: Int?) async -> NSImage? {
        if let hit = cached(url, maxPixel: maxPixel) { return hit }
        let cg = await Task.detached(priority: .userInitiated) { ImageTools.thumbnail(url: url, maxPixel: maxPixel) }.value
        guard let cg else { return nil }
        return store(cg, url: url, maxPixel: maxPixel)
    }

    /// A small, already-blurred version of the artwork for full-window backgrounds: far cheaper than a live blur.
    static func blurred(_ url: URL) -> NSImage? {
        let k = key(url, -1)
        if let hit = cache.object(forKey: k) { return hit }
        guard let small = ImageTools.thumbnail(url: url, maxPixel: 64) else { return nil }
        let input = CIImage(cgImage: small)
        guard let filter = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: input.clampedToExtent(),
                                                                         kCIInputRadiusKey: 4.5]),
              let output = filter.outputImage?.cropped(to: input.extent),
              let blurredCG = blurContext.createCGImage(output, from: input.extent)
        else { return nil }
        let image = NSImage(cg: blurredCG)
        cache.setObject(image, forKey: k, cost: blurredCG.width * blurredCG.height * 4)
        return image
    }

    private static let blurContext = CIContext(options: [.cacheIntermediates: false])

    static func invalidate(_ url: URL) { versions[url.path, default: 0] += 1 }

    private static func store(_ cg: CGImage, url: URL, maxPixel: Int?) -> NSImage {
        let image = NSImage(cg: cg)
        cache.setObject(image, forKey: key(url, maxPixel), cost: cg.width * cg.height * 4)
        return image
    }
}

/// Main color of an artwork, darkened enough for white text on top (Spotify-like backgrounds).
@MainActor
enum ArtworkColor {
    private static var cache: [String: Color] = [:]

    static func color(for url: URL) -> Color {
        if let c = cache[url.path] { return c }
        let c = compute(url) ?? Color(white: 0.16)
        if cache.count > 400 { cache.removeAll() }
        cache[url.path] = c
        return c
    }

    private static func compute(_ url: URL) -> Color? {
        guard let cg = ImageTools.thumbnail(url: url, maxPixel: 32) else { return nil }
        let side = 16
        var px = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(data: &px, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Average weighted toward colorful, mid-bright pixels (skips black borders and white glare).
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let pr = Double(px[i]) / 255, pg = Double(px[i + 1]) / 255, pb = Double(px[i + 2]) / 255
            let mx = max(pr, pg, pb), mn = min(pr, pg, pb)
            let sat = mx > 0 ? (mx - mn) / mx : 0
            let w = 0.05 + sat * sat * (mx > 0.12 && mx < 0.97 ? 1 : 0.2)
            r += pr * w; g += pg * w; b += pb * w; total += w
        }
        guard total > 0 else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        NSColor(srgbRed: r / total, green: g / total, blue: b / total, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        // Rich but dark: readable white text, never a washed-out grey (unless the artwork is grey).
        if s < 0.12 { return Color(hue: h, saturation: s, brightness: min(max(v, 0.24), 0.3)) }
        let sat = min(max(s * 1.25, 0.45), 0.85)
        return Color(hue: h, saturation: sat, brightness: min(max(v, 0.42), 0.52))
    }
}

struct ArtworkView: View {
    let url: URL?
    var size: CGFloat = 48
    var corner: CGFloat = 6

    @Environment(\.displayScale) private var displayScale
    /// Set once the off-main-thread load finishes (cache misses only).
    @State private var loaded: NSImage?
    @State private var loadedKey: String?

    private var maxPixel: Int? { ImageCache.pixelBucket(forPoints: size, scale: displayScale) }
    private var loadKey: String? { url.map { "\($0.path)|\(maxPixel ?? 0)" } }

    var body: some View {
        Group {
            if let image = current {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                ZStack {
                    Theme.gradient.opacity(0.35)
                    Icon("music", size: size * 0.4)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: loadKey) {
            guard let url, ImageCache.cached(url, maxPixel: maxPixel) == nil else { return }
            let image = await ImageCache.load(url, maxPixel: maxPixel)
            loaded = image
            loadedKey = loadKey
        }
    }

    /// Cache hit (instant, no disk access), or the image this view just loaded.
    private var current: NSImage? {
        guard let url else { return nil }
        if let hit = ImageCache.cached(url, maxPixel: maxPixel) { return hit }
        return loadedKey == loadKey ? loaded : nil
    }
}

/// 2×2 mosaic of the first artworks, used as a collection / playlist cover.
struct CollectionCover: View {
    let urls: [URL?]
    var size: CGFloat = 56
    var corner: CGFloat? = nil

    var body: some View {
        let picks = Array(urls.compactMap { $0 }.prefix(4))
        Group {
            if picks.count >= 4 {
                let half = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) { ArtworkView(url: picks[0], size: half, corner: 0); ArtworkView(url: picks[1], size: half, corner: 0) }
                    HStack(spacing: 0) { ArtworkView(url: picks[2], size: half, corner: 0); ArtworkView(url: picks[3], size: half, corner: 0) }
                }
            } else {
                ArtworkView(url: picks.first, size: size, corner: 0)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner ?? min(size * 0.05, 8), style: .continuous))
    }
}

/// A collection / playlist cover: the custom image if any, otherwise a mosaic of the artworks.
struct ListCover: View {
    let cover: URL?
    let urls: [URL?]
    var size: CGFloat = 56
    var corner: CGFloat? = nil

    var body: some View {
        if let cover {
            ArtworkView(url: cover, size: size, corner: corner ?? min(size * 0.05, 8))
        } else {
            CollectionCover(urls: urls, size: size, corner: corner)
        }
    }
}

/// Gradient square with an SF Symbol (Titres likés, Tous les sons…).
struct SymbolCover: View {
    let symbol: String
    var size: CGFloat = 56
    var colors: [Color] = [Theme.secondary, Theme.accent]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.12, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            Icon(symbol, size: size * 0.42, filled: symbol == "heart")
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

func sonsLabel(_ n: Int) -> String { n <= 1 ? "\(n) son" : "\(n) sons" }

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

func durationText(_ s: Double) -> String {
    let m = Int(s / 60)
    return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
}

/// "0,85×"
func speedLabel(_ r: Float) -> String {
    let s = String(format: "%.2f", r).replacingOccurrences(of: ".", with: ",")
    return (s.hasSuffix("0") ? String(s.dropLast()) : s) + "×"
}

/// The tracks with these ids, in this order.
func lookup(_ all: [Track], _ ids: [String]) -> [Track] {
    let byID = Dictionary(all.map { ($0.videoID, $0) }, uniquingKeysWith: { a, _ in a })
    return ids.compactMap { byID[$0] }
}

// MARK: - Navigation

/// A library list the player can come from. Its `contextKey` is what the player stores
/// (same keys as the iPhone app, so shuffle / repeat are remembered per list).
enum ListRoute: Hashable {
    case collection(String)   // TTCollection.sourceURL
    case playlist(Double)     // Playlist.createdAt.timeIntervalSinceReferenceDate
    case favorites, all, recent

    var contextKey: String {
        switch self {
        case .collection(let url): "collection:\(url)"
        case .playlist(let t): "playlist:\(t)"
        case .favorites: "favorites"
        case .all: "all"
        case .recent: "recent"
        }
    }

    init?(contextKey: String?) {
        guard let key = contextKey else { return nil }
        switch key {
        case "favorites": self = .favorites
        case "all": self = .all
        case "recent": self = .recent
        default:
            if key.hasPrefix("collection:") { self = .collection(String(key.dropFirst("collection:".count))) }
            else if key.hasPrefix("playlist:"), let t = Double(key.dropFirst("playlist:".count)) { self = .playlist(t) }
            else { return nil }
        }
    }
}

/// Small rounded "pill" button used on the page headers (Lecture / Aléatoire).
struct PillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 18).padding(.vertical, 8)
            .foregroundStyle(prominent ? Theme.accentInk : .white)
            .background(prominent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.1)), in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(.capsule)
    }
}

extension View {
    /// Text field in the app's style: a raised dark row with a violet ring while focused (no system blue ring).
    func themedField(focused: Bool) -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Theme.row, in: .rect(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(focused ? Theme.accent.opacity(0.75) : Color.white.opacity(0.08), lineWidth: 1)
            }
            .focusEffectDisabled()
            .tint(Theme.accent)
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Soft secondary button for sheets (Annuler): a quiet pill, the prominent one being `PillButtonStyle`.
struct QuietPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .foregroundStyle(Theme.textSecondary)
            .background(Color.white.opacity(configuration.isPressed ? 0.12 : 0.06), in: .capsule)
            .contentShape(.capsule)
    }
}

/// One row of a custom dropdown: icon, label, shortcut hint; lights up on hover.
struct MenuRow: View {
    let icon: String
    let title: String
    var hint: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Icon(icon, size: 16).foregroundStyle(hover ? Theme.accent : Theme.textSecondary).frame(width: 20)
                Text(title).font(.body.weight(.medium))
                Spacer(minLength: 12)
                if let hint { Text(hint).font(.callout).foregroundStyle(Theme.textSecondary) }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(hover ? Color.white.opacity(0.08) : .clear, in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Borderless icon button that lights up on hover (player bar, headers).
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    var lit = false

    func makeBody(configuration: Configuration) -> some View {
        HoverIcon(configuration: configuration, size: size, lit: lit)
    }

    private struct HoverIcon: View {
        let configuration: Configuration
        let size: CGFloat
        let lit: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .foregroundStyle(lit ? Theme.accent : (hover && enabled ? .white : Theme.textSecondary))
                .frame(width: size, height: size)
                .contentShape(.rect)
                .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
                .onHover { hover = $0 }
        }
    }
}

// MARK: - Lucide icons

/// A Lucide icon (lucide.dev, ISC) from the asset catalog, drawn as a template so it takes the foreground colour.
struct Icon: View {
    let name: String
    var size: CGFloat
    var filled: Bool

    init(_ name: String, size: CGFloat = 16, filled: Bool = false) {
        self.name = name
        self.size = size
        self.filled = filled
    }

    var body: some View {
        Image("Lucide/\(name)\(filled ? "-fill" : "")")
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A text label with a Lucide icon in front.
struct IconLabel: View {
    let title: String
    let icon: String
    var size: CGFloat = 14

    init(_ title: String, icon: String, size: CGFloat = 14) {
        self.title = title
        self.icon = icon
        self.size = size
    }

    var body: some View {
        Label { Text(title) } icon: { Icon(icon, size: size) }
    }
}

/// Three bars bouncing: the sound playing right now (Lucide has no animated glyph).
struct PlayingBars: View {
    var size: CGFloat = 14
    var animating = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !animating)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: size * 0.14) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = sin(t * (5.2 + Double(i) * 1.3) + Double(i) * 1.7)
                    Capsule()
                        .frame(width: size * 0.2, height: size * (animating ? 0.35 + 0.65 * (phase + 1) / 2 : 0.35))
                }
            }
            .frame(width: size, height: size, alignment: .bottom)
        }
        .accessibilityLabel("En lecture")
    }
}
