// archipelago://show?text=Build%20done&symbol=hammer&color=green, for your own scripts. Off until you turn it on.
// Look codes are here too: a theme, banner and visualizer in one short text to share.
import AppKit
import SwiftUI

enum ScriptLink: Equatable {
    case show(text: String, symbol: String, color: String?)
    case open(IslandPage)

    static let colors: [String: Color] = ["red": .red, "orange": .orange, "yellow": .yellow, "green": .green, "blue": .blue, "purple": .purple, "pink": .pink]
    static let pages: [String: IslandPage] = ["home": .home, "shelf": .shelf, "clipboard": .clips, "stats": .stats, "visualizer": .visualizer,
                                              "todo": .todo, "maths": .maths, "agents": .agents, "messages": .messages]

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "archipelago", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        switch url.host?.lowercased() {
        case "show":
            // One short line of plain text.
            let text = (value("text") ?? "").components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            let symbol = value("symbol") ?? "bell.fill"
            self = .show(text: String(text.prefix(80)), symbol: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "bell.fill" : symbol,
                         color: value("color").flatMap { Self.colors[$0.lowercased()] == nil ? nil : $0.lowercased() })
        case "open":
            guard let page = value("page").flatMap({ Self.pages[$0.lowercased()] }) else { return nil }
            self = .open(page)
        default: return nil
        }
    }
}

struct LookCode: Codable, Equatable {
    var theme: String, banner: String, paint: String, speed: Double, lines: String, linePaint: String
    var eyes: String, glow: String, icons: Bool, colors: String
    private static let start = "ISLAND-"

    var text: String {
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        let data = (try? coder.encode(self)) ?? Data()
        return Self.start + data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init(theme: String, banner: String, paint: String, speed: Double, lines: String, linePaint: String, eyes: String, glow: String, icons: Bool, colors: String) {
        (self.theme, self.banner, self.paint, self.speed, self.lines, self.linePaint) = (theme, banner, paint, speed, lines, linePaint)
        (self.eyes, self.glow, self.icons, self.colors) = (eyes, glow, icons, colors)
    }

    init?(_ text: String) {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.hasPrefix(Self.start), code.count < 2000 else { return nil }
        var body = code.dropFirst(Self.start.count).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        guard let data = Data(base64Encoded: body), let look = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = look
    }

    @MainActor static var now: LookCode {
        let prefs = Prefs.shared
        return LookCode(theme: prefs.theme, banner: prefs.bannerStyle, paint: prefs.bannerPaint, speed: prefs.bannerSpeed, lines: prefs.linesStyle.rawValue,
                        linePaint: prefs.linesPaint.rawValue, eyes: prefs.eyes.rawValue, glow: prefs.islandGlow.rawValue, icons: prefs.islandColors, colors: prefs.colors.rawValue)
    }

    /// Anything this version doesn't know stays as it is.
    @MainActor func use() {
        let prefs = Prefs.shared
        if theme == "system" || Theme.premade.contains(where: { $0.id == theme }) { prefs.theme = theme }
        if BannerStyle(rawValue: banner) != nil { prefs.bannerStyle = banner }
        if BannerPaint(rawValue: paint) != nil { prefs.bannerPaint = paint }
        if speed.isFinite { prefs.bannerSpeed = min(160, max(15, speed)) }
        if let style = LineStyle(rawValue: lines) { prefs.linesStyle = style }
        if let style = LinePaint(rawValue: linePaint) { prefs.linesPaint = style }
        if let kind = EyeKind(rawValue: eyes) { prefs.eyes = kind }
        if let kind = IslandGlowKind(rawValue: glow) { prefs.islandGlow = kind }
        if let kind = Prefs.Colors(rawValue: colors) { prefs.colors = kind }
        prefs.islandColors = icons
    }
}
