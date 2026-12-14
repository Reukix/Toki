import AppKit
import ImageIO
import RetokenCore
import SwiftUI

/// Loads and caches the bundled official PNG logos and the masked Toki App Icon.
@MainActor
enum AgentIconCache {
    private static var agentCache: [AgentSource: NSImage] = [:]
    private static var providerCache: [ModelProviderGroup: NSImage] = [:]
    private static let fileImageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 120
        return cache
    }()
    private static var missingFilePaths: Set<String> = []
    private static var cachedAppIconLight: NSImage? = nil
    private static var cachedAppIconDark: NSImage? = nil
    private static var cachedDockIconLight: NSImage? = nil
    private static var cachedDockIconDark: NSImage? = nil
    private static var cachedMenuBarIcon: NSImage? = nil

    static func appIconImage(isDark: Bool) -> NSImage? {
        if isDark {
            if let cached = cachedAppIconDark { return cached }
            if let img = loadPNG(named: "toki-appicon-dark") ?? loadPNG(named: "toki-appicon-light") {
                cachedAppIconDark = img
                return img
            }
            return nil
        } else {
            if let cached = cachedAppIconLight { return cached }
            if let img = loadPNG(named: "toki-appicon-light") ?? loadPNG(named: "toki-appicon-dark") {
                cachedAppIconLight = img
                return img
            }
            return nil
        }
    }

    static func dockIconImage(isDark: Bool) -> NSImage? {
        if isDark {
            if let cached = cachedDockIconDark { return cached }
            if let img = loadPNG(named: "toki-dock-dark") ?? appIconImage(isDark: true) {
                cachedDockIconDark = img
                return img
            }
            return nil
        } else {
            if let cached = cachedDockIconLight { return cached }
            if let img = loadPNG(named: "toki-dock-light") ?? appIconImage(isDark: false) {
                cachedDockIconLight = img
                return img
            }
            return nil
        }
    }

    static func menuBarTemplateImage() -> NSImage? {
        if let cached = cachedMenuBarIcon { return cached }
        if let img = loadPNG(named: "toki-menubar-template") {
            img.isTemplate = true
            cachedMenuBarIcon = img
            return img
        }
        return nil
    }

    static func image(for source: AgentSource) -> NSImage? {
        if let cached = agentCache[source] {
            return cached
        }
        let resourceName: String
        switch source {
        case .claudeCode: resourceName = "claude-color"
        case .codex: resourceName = "codex-color"
        case .antigravity: resourceName = "antigravity-color"
        }
        if let img = loadPNG(named: resourceName) {
            agentCache[source] = img
            return img
        }
        return nil
    }

    /// Bounded disk image cache (eliminates synchronous main-thread `NSImage(contentsOfFile:)` per render in SkillsView without unbounded RAM growth).
    static func fileImage(at path: String) -> NSImage? {
        let key = path as NSString
        if let cached = fileImageCache.object(forKey: key) { return cached }
        if missingFilePaths.contains(path) { return nil }
        if let img = NSImage(contentsOfFile: path) {
            fileImageCache.setObject(img, forKey: key)
            return img
        }
        if missingFilePaths.count > 256 {
            missingFilePaths.removeAll(keepingCapacity: true)
        }
        missingFilePaths.insert(path)
        return nil
    }

    /// Returns the official bundled PNG brand logo for a model provider (Claude / OpenAI / Google Gemini / DeepSeek).
    static func image(for provider: ModelProviderGroup) -> NSImage? {
        if let cached = providerCache[provider] {
            return cached
        }
        let img: NSImage?
        switch provider {
        case .anthropic:
            img = image(for: .claudeCode)
        case .openai:
            if let openAI = loadPNG(named: "openai") {
                openAI.isTemplate = true
                img = openAI
            } else {
                img = image(for: .codex)
            }
        case .google:
            img = loadPNG(named: "gemini-color")
        case .deepseek:
            img = loadPNG(named: "deepseek-color")
        case .other:
            img = nil
        }
        if let img {
            providerCache[provider] = img
        }
        return img
    }

    private static func loadPNG(named resourceName: String) -> NSImage? {
        let candidateURLs: [URL?] = [
            Bundle.main.url(forResource: resourceName, withExtension: "png", subdirectory: "Icons"),
            Bundle.main.url(forResource: resourceName, withExtension: "png"),
            Bundle.module.url(forResource: resourceName, withExtension: "png", subdirectory: "Icons"),
            Bundle.module.url(forResource: resourceName, withExtension: "png")
        ]
        for maybeURL in candidateURLs {
            if let url = maybeURL, let img = NSImage(contentsOf: url) {
                return img
            }
        }
        return nil
    }
}

/// Displays Toki's adaptive Light (Sun) / Dark (Moon) App Icon cleanly in toolbars, popovers, and settings.
struct TokiGlyph: View {
    var size: CGFloat = 20
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let img = AgentIconCache.appIconImage(isDark: colorScheme == .dark) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.85, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: size, height: size)
        }
    }
}

/// Displays the official real brand logo for Claude Code, Codex, and Antigravity.
struct AgentLogoView: View {
    let source: AgentSource
    var size: CGFloat = 16
    var badged: Bool = false

    var body: some View {
        Group {
            if let nsImage = AgentIconCache.image(for: source) {
                if badged {
                    ZStack {
                        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                            .fill(.quaternary.opacity(0.45))
                        Image(nsImage: nsImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(size * 0.14)
                    }
                    .frame(width: size, height: size)
                } else {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size, height: size)
                }
            } else {
                Image(systemName: source.symbolName)
                    .font(.system(size: size * 0.72, weight: .semibold))
                    .foregroundStyle(source.accentColor)
                    .frame(width: size, height: size)
            }
        }
    }
}

/// Displays the official bundled PNG AI brand logo inferred from a model identifier (Google Gemini / Claude / OpenAI / DeepSeek).
struct ModelBrandIconView: View {
    let model: String
    var provider: ModelProviderGroup? = nil
    var size: CGFloat = 14

    var body: some View {
        let resolvedProvider = provider ?? ModelProviderGroup.infer(from: model)
        if let img = AgentIconCache.image(for: resolvedProvider) {
            if img.isTemplate {
                Image(nsImage: img)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(.primary.opacity(0.88))
                    .frame(width: size, height: size)
            } else {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            }
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.78, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

/// Bounded in-memory remote image cache so GitHub user/org avatars never flicker or re-decode during scrolling or tab switches.
@MainActor
enum RemoteImageCache {
    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 100
        return cache
    }()
    private static var inFlight: [String: Task<NSImage?, Never>] = [:]

    static func cachedImage(for urlString: String) -> NSImage? {
        images.object(forKey: urlString as NSString)
    }

    static func loadImage(for urlString: String) async -> NSImage? {
        let key = urlString as NSString
        if let cached = images.object(forKey: key) { return cached }
        if let existing = inFlight[urlString] { return await existing.value }
        guard let url = URL(string: urlString) else { return nil }

        let task = Task<NSImage?, Never> {
            var req = URLRequest(url: url)
            req.cachePolicy = .returnCacheDataElseLoad
            req.timeoutInterval = 10
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let img = NSImage(data: data) else {
                return nil
            }
            return img
        }
        inFlight[urlString] = task
        let result = await task.value
        inFlight.removeValue(forKey: urlString)
        if let result {
            images.setObject(result, forKey: key)
        }
        return result
    }
}

/// Zero-flicker cached avatar view replacing SwiftUI `AsyncImage` inside scrolling GitHub views.
struct CachedRemoteAvatarView<Fallback: View>: View {
    let urlString: String?
    let size: CGFloat
    var cornerRadius: CGFloat? = nil // nil => Circle
    @ViewBuilder let fallback: () -> Fallback

    @State private var loadedImage: NSImage? = nil

    var body: some View {
        let displayImage = loadedImage ?? urlString.flatMap { RemoteImageCache.cachedImage(for: $0) }
        Group {
            if let displayImage {
                Image(nsImage: displayImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                fallback()
            }
        }
        .frame(width: size, height: size)
        .modifier(OptionalClipCornerModifier(cornerRadius: cornerRadius))
        .task(id: urlString) {
            guard let urlString, !urlString.isEmpty else {
                loadedImage = nil
                return
            }
            if let cached = RemoteImageCache.cachedImage(for: urlString) {
                loadedImage = cached
                return
            }
            loadedImage = await RemoteImageCache.loadImage(for: urlString)
        }
    }
}

private struct OptionalClipCornerModifier: ViewModifier {
    let cornerRadius: CGFloat?

    func body(content: Content) -> some View {
        if let r = cornerRadius {
            content.clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        } else {
            content.clipShape(Circle())
        }
    }
}

/// Bounded ImageIO thumbnail downsampler + cache so scrolling screenshot-heavy sessions stays <20MB RAM and 120Hz.
@MainActor
enum AttachmentThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 80
        return c
    }()
    private static var inFlight: [String: Task<NSImage?, Never>] = [:]

    static func cached(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    static func loadThumbnail(
        id: String,
        filePath: String?,
        inlineData: Data?,
        maxPixelSize: Int = 280
    ) async -> NSImage? {
        let key = "\(id):\(maxPixelSize)"
        if let existing = cache.object(forKey: key as NSString) {
            return existing
        }
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task.detached(priority: .utility) { () -> NSImage? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            let source: CGImageSource?
            if let inlineData {
                source = CGImageSourceCreateWithData(inlineData as CFData, nil)
            } else if let filePath {
                source = CGImageSourceCreateWithURL(URL(fileURLWithPath: filePath) as CFURL, nil)
            } else {
                source = nil
            }
            guard let source else { return nil }
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
            if let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
            return nil
        }
        inFlight[key] = task
        let img = await task.value
        inFlight.removeValue(forKey: key)
        if let img {
            cache.setObject(img, forKey: key as NSString)
        }
        return img
    }
}

/// Extension-keyed NSWorkspace file icon cache (eliminates per-render main-thread stat + Workspace IPC inside LazyVStack).
@MainActor
enum FileIconCache {
    private static var iconsByExt: [String: NSImage] = [:]

    static func icon(forPath path: String?, fileName: String) -> NSImage {
        let ext = ((path ?? fileName) as NSString).pathExtension.lowercased()
        let key = ext.isEmpty ? "__generic__" : ext
        if let cached = iconsByExt[key] {
            return cached
        }
        let img = SystemActions.fileIcon(forPath: nil, fileName: ext.isEmpty ? fileName : "file.\(ext)")
        iconsByExt[key] = img
        return img
    }
}

/// Renders a crisp Retina macOS Menu Bar template NSImage:
/// solid monochrome vector Toki emblem (adapting automatically to light/dark menu bars),
/// paired with optically balanced two-line (primary + subtle secondary alpha hierarchy) or single-line tabular metrics.
@MainActor
enum MenuBarImageRenderer {
    private struct CacheKey: Equatable {
        let mode: MenuBarDisplayMode
        let tokensText: String
        let costText: String
        let quotaText: String
        let alertLevel: BudgetAlertLevel
    }

    private static var lastKey: CacheKey?
    private static var lastImage: NSImage?

    static func render(
        mode: MenuBarDisplayMode,
        tokensText: String,
        costText: String,
        quotaText: String = "--",
        alertLevel: BudgetAlertLevel = .normal
    ) -> NSImage {
        let key = CacheKey(
            mode: mode,
            tokensText: tokensText,
            costText: costText,
            quotaText: quotaText,
            alertLevel: alertLevel
        )
        if key == lastKey, let cached = lastImage {
            return cached
        }

        let height: CGFloat = 22
        let leftPad: CGFloat = 2
        let rightPad: CGFloat = 2
        let gap: CGFloat = 4.5

        let tokiTemplate = AgentIconCache.menuBarTemplateImage()
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Toki")?
                .withSymbolConfiguration(.init(pointSize: 14.5, weight: .medium))

        let glyphHeight: CGFloat = 15.5
        let glyphAspect: CGFloat = {
            guard let img = tokiTemplate, img.size.height > 0 else { return 1.0 }
            return img.size.width / img.size.height
        }()
        let glyphWidth = ceil(glyphHeight * glyphAspect)

        let decoratedCostText: String
        switch alertLevel {
        case .normal: decoratedCostText = costText
        case .warning: decoratedCostText = "\(costText)•"
        case .exceeded: decoratedCostText = "\(costText)!"
        }

        let topSmallFont = NSFont.monospacedDigitSystemFont(ofSize: 8.6, weight: .semibold)
        let botSmallFont = NSFont.monospacedDigitSystemFont(ofSize: 8.4, weight: alertLevel == .exceeded ? .bold : .medium)
        let singleFont = NSFont.monospacedDigitSystemFont(ofSize: 11.8, weight: alertLevel == .exceeded ? .bold : .medium)
        let topSmallAttrs: [NSAttributedString.Key: Any] = [
            .font: topSmallFont,
            .foregroundColor: NSColor.black
        ]
        // macOS template images preserve alpha channel -> 0.72 alpha gives clean primary/secondary visual hierarchy in both light & dark menu bars.
        let botSmallAttrs: [NSAttributedString.Key: Any] = [
            .font: botSmallFont,
            .foregroundColor: alertLevel == .exceeded ? NSColor.black : NSColor.black.withAlphaComponent(0.72)
        ]
        let singleAttrs: [NSAttributedString.Key: Any] = [
            .font: singleFont,
            .foregroundColor: NSColor.black
        ]

        let textWidth: CGFloat
        switch mode {
        case .iconOnly:
            textWidth = alertLevel == .normal ? 0 : 7
        case .twoLine:
            let topW = (tokensText as NSString).size(withAttributes: topSmallAttrs).width
            let botW = (decoratedCostText as NSString).size(withAttributes: botSmallAttrs).width
            textWidth = ceil(max(topW, botW))
        case .quotaAndCost:
            let topW = (quotaText as NSString).size(withAttributes: topSmallAttrs).width
            let botW = (decoratedCostText as NSString).size(withAttributes: botSmallAttrs).width
            textWidth = ceil(max(topW, botW))
        case .iconAndQuota:
            textWidth = ceil((quotaText as NSString).size(withAttributes: singleAttrs).width)
        case .iconAndCost:
            textWidth = ceil((decoratedCostText as NSString).size(withAttributes: singleAttrs).width)
        case .iconAndTokens:
            textWidth = ceil((tokensText as NSString).size(withAttributes: singleAttrs).width)
        }

        let totalWidth = max(20, leftPad + glyphWidth + (textWidth > 0 ? gap + textWidth + rightPad : rightPad))
        let size = NSSize(width: totalWidth, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            if let img = tokiTemplate {
                let drawW = glyphHeight * glyphAspect
                let rect = NSRect(
                    x: leftPad,
                    y: (height - glyphHeight) / 2,
                    width: drawW,
                    height: glyphHeight
                )
                img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            // Right-aligned tabular metric text with clean optical baseline spacing
            let textX = leftPad + glyphWidth + gap
            switch mode {
            case .iconOnly:
                if alertLevel != .normal {
                    let badge: NSString = alertLevel == .exceeded ? "!" : "•"
                    let sz = badge.size(withAttributes: singleAttrs)
                    badge.draw(at: NSPoint(x: textX - 2, y: (height - sz.height) / 2), withAttributes: singleAttrs)
                }
            case .twoLine:
                let topStr = tokensText as NSString
                let botStr = decoratedCostText as NSString
                let topSize = topStr.size(withAttributes: topSmallAttrs)
                let botSize = botStr.size(withAttributes: botSmallAttrs)
                topStr.draw(
                    at: NSPoint(x: textX + (textWidth - topSize.width), y: height - topSize.height - 0.5),
                    withAttributes: topSmallAttrs
                )
                botStr.draw(
                    at: NSPoint(x: textX + (textWidth - botSize.width), y: 0.5),
                    withAttributes: botSmallAttrs
                )
            case .quotaAndCost:
                let topStr = quotaText as NSString
                let botStr = decoratedCostText as NSString
                let topSize = topStr.size(withAttributes: topSmallAttrs)
                let botSize = botStr.size(withAttributes: botSmallAttrs)
                topStr.draw(
                    at: NSPoint(x: textX + (textWidth - topSize.width), y: height - topSize.height - 0.5),
                    withAttributes: topSmallAttrs
                )
                botStr.draw(
                    at: NSPoint(x: textX + (textWidth - botSize.width), y: 0.5),
                    withAttributes: botSmallAttrs
                )
            case .iconAndQuota:
                let str = quotaText as NSString
                let sz = str.size(withAttributes: singleAttrs)
                str.draw(at: NSPoint(x: textX, y: (height - sz.height) / 2), withAttributes: singleAttrs)
            case .iconAndCost:
                let str = decoratedCostText as NSString
                let sz = str.size(withAttributes: singleAttrs)
                str.draw(at: NSPoint(x: textX, y: (height - sz.height) / 2), withAttributes: singleAttrs)
            case .iconAndTokens:
                let str = tokensText as NSString
                let sz = str.size(withAttributes: singleAttrs)
                str.draw(at: NSPoint(x: textX, y: (height - sz.height) / 2), withAttributes: singleAttrs)
            }

            return true
        }
        image.isTemplate = true
        lastKey = key
        lastImage = image
        return image
    }
}
