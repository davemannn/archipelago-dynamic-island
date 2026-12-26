// Finds the link of an online meeting in a calendar event.
import EventKit
import Foundation

struct Meeting: Equatable {
    let title: String, start: Date, end: Date, url: URL
    var isNow: Bool { start.timeIntervalSinceNow < 10 * 60 && end > Date() }

    static func service(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return nil }
        func isAt(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        let path = url.path
        if isAt("zoom.us") || isAt("zoomgov.com") { return ["/j/", "/my/", "/w/", "/s/"].contains(where: path.hasPrefix) ? "Zoom" : nil }
        if host == "meet.google.com" { return path.count > 3 ? "Meet" : nil }
        if host == "teams.microsoft.com" || host == "teams.live.com" { return path.contains("meet") ? "Teams" : nil }
        if isAt("webex.com") { return path.count > 3 ? "Webex" : nil }
        if host == "facetime.apple.com" { return "FaceTime" }
        if host == "whereby.com" || host == "meet.jit.si" { return path.count > 1 ? "call" : nil }
        return nil
    }

    /// The first link that really belongs to one of these services.
    static func link(in texts: [String?]) -> URL? {
        guard let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            for match in finder.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let url = match.url, service(url) != nil { return url }
            }
        }
        return nil
    }

    init(title: String, start: Date, end: Date, url: URL) { (self.title, self.start, self.end, self.url) = (title, start, end, url) }

    init?(_ event: EKEvent) {
        guard !event.isAllDay, event.status != .canceled, let start = event.startDate, let end = event.endDate,
              let url = Self.link(in: [event.url?.absoluteString, event.location, event.notes]) else { return nil }
        self.init(title: event.title ?? "Meeting", start: start, end: end, url: url)
    }

    var service: String { Self.service(url) ?? "call" }
}
