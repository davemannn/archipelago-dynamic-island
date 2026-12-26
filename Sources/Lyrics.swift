// The words of the song, in time with it. Only when it's turned on: the title and artist go to lrclib.net,
// a free lyrics service. One timer waits for the next line, so nothing looks at the clock in between.
import AppKit
import Combine
import SwiftUI

struct LyricLine: Equatable {
    struct Word: Equatable { let start: Double; let text: String }
    let start: Double
    var end: Double
    let text: String
    var words: [Word]
}

enum LyricReader {
    /// Reads "[01:23.45] Words of a line". One line can have several times.
    static func lines(lrc: String) -> [LyricLine] {
        let time = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#)
        var found: [(Double, String)] = []
        for row in lrc.split(whereSeparator: \.isNewline).map(String.init) {
            let whole = NSRange(row.startIndex..., in: row), marks = time.matches(in: row, range: whole)
            guard let last = marks.last, let after = Range(last.range, in: row)?.upperBound else { continue }
            let text = row[after...].trimmingCharacters(in: .whitespaces)
            for mark in marks {
                guard let minutes = Range(mark.range(at: 1), in: row).flatMap({ Double(row[$0]) }),
                      let seconds = Range(mark.range(at: 2), in: row).flatMap({ Double(row[$0].replacingOccurrences(of: ":", with: ".")) }) else { continue }
                found.append((minutes * 60 + seconds, text))
            }
        }
        found.sort { $0.0 < $1.0 }
        return found.enumerated().compactMap { index, item in
            guard !item.1.isEmpty else { return nil }        // an empty line only says that the one before ends
            let next = index + 1 < found.count ? found[index + 1].0 : item.0 + 6
            return guessed(item.0, min(next, item.0 + 12), item.1)
        }
    }

    /// Reads the service's own format, which also knows when each word is sung.
    static func lines(file: String) -> [LyricLine] {
        var result: [LyricLine] = [], isInLines = false
        var text: String?, start: Double?, end: Double?, words: [LyricLine.Word] = [], word: String?
        func close() {
            if let text, let start, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                var line = guessed(start, end ?? start + 5, text.trimmingCharacters(in: .whitespaces))
                if !words.isEmpty { line.words = words }
                result.append(line)
            }
            (text, start, end, words, word) = (nil, nil, nil, [], nil)
        }
        for row in file.split(whereSeparator: \.isNewline).map(String.init) {
            if row.hasPrefix("lines:") { isInLines = true; continue }
            guard isInLines else { continue }
            if row.hasPrefix("- text:") { close(); text = plain(row.dropFirst(7)) }
            else if row.hasPrefix("  start_ms:") { start = Double(plain(row.dropFirst(11))).map { $0 / 1000 } }
            else if row.hasPrefix("  end_ms:") { end = Double(plain(row.dropFirst(9))).map { $0 / 1000 } }
            else if row.hasPrefix("  - text:") { word = plain(row.dropFirst(9)) }
            else if row.hasPrefix("    start_ms:"), let said = word, let at = Double(plain(row.dropFirst(13))) {
                let shown = said.trimmingCharacters(in: .whitespaces)
                if !shown.isEmpty { words.append(.init(start: at / 1000, text: shown)) }
                word = nil
            } else if !row.hasPrefix(" ") { break }
        }
        close()
        return result.sorted { $0.start < $1.start }
    }

    /// A piece of text as this format writes it, with or without quotes.
    private static func plain(_ piece: Substring) -> String {
        let text = piece.trimmingCharacters(in: .whitespaces)
        if text.count >= 2, text.hasPrefix("'"), text.hasSuffix("'") { return text.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'") }
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            return text.dropFirst().dropLast().replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        }
        return text
    }

    /// Without times for the words, longer words simply take longer.
    private static func guessed(_ start: Double, _ end: Double, _ text: String) -> LyricLine {
        let parts = text.split(separator: " ").map(String.init), letters = Double(text.count)
        let time = min((end - start) * 0.92, letters * 0.085 + 0.4)
        var at = start
        let words = parts.map { part -> LyricLine.Word in
            defer { at += time * Double(part.count + 1) / max(1, letters + 1) }
            return .init(start: at, text: part)
        }
        return LyricLine(start: start, end: end, text: text, words: words)
    }

    /// "Artist - Song (Official Video) | Film | 4K" says too much to find anything.
    static func clean(_ title: String) -> String {
        var text = title
        for cut in [" | ", " || ", " ｜ "] { if let at = text.range(of: cut), at.lowerBound > text.startIndex { text = String(text[..<at.lowerBound]) } }
        let extra = "official|video|audio|lyric|lyrics|lyrical|visuali[sz]er|remaster(ed)?|hd|hq|4k|8k|full song|feat\\.?|ft\\.?|from|clip"
        text = text.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*\\b(\(extra))\\b[^\\)\\]]*[\\)\\]]", with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "\\s+(official|lyric(al|s)?|music|full|audio|hd|4k)\\s+(lyric(al|s)?\\s+|music\\s+|song\\s+|hd\\s+)*(video|audio|song|version)\\b.*$",
                                         with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "\\s+-\\s+(remaster(ed)?|\\d{4} remaster(ed)?|single version|topic).*$", with: "", options: [.regularExpression, .caseInsensitive])
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: "-|–")))
        return trimmed.isEmpty ? title : trimmed
    }

    static func letters(_ text: String) -> String {
        String(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    struct Match: Decodable {
        let trackName: String?, artistName: String?, duration: Double?, syncedLyrics: String?, lyricsfile: String?, hasWordSync: Bool?
    }

    /// The best one that is really this song: the same title, and as long as what plays.
    static func best(_ all: [Match], title: String, artist: String, duration: Double) -> Match? {
        let wanted = letters(title), singer = letters(artist)
        return all.filter { match in
            guard !(match.syncedLyrics ?? "").isEmpty, let length = match.duration, abs(length - duration) <= 3 else { return false }
            let name = letters(match.trackName ?? "")
            return !name.isEmpty && !wanted.isEmpty && (name.contains(wanted) || wanted.contains(name))
        }
        .min { a, b in
            func points(_ match: Match) -> Double {
                let by = letters(match.artistName ?? ""), isSame = !singer.isEmpty && !by.isEmpty && (by.contains(singer) || singer.contains(by))
                return abs((match.duration ?? 0) - duration) + (isSame ? 0 : 4) + (match.hasWordSync == true ? 0 : 1)
            }
            return points(a) < points(b)
        }
    }
}

@MainActor
final class Lyrics: ObservableObject {
    static let shared = Lyrics()
    enum State { case off, looking, none, found }

    @Published private(set) var state = State.off
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var index: Int?          // the line being sung; nil between lines
    @Published private(set) var word = 0
    /// For videos with a longer start than the song. Seconds, for this song only.
    @Published var shift = 0.0 { didSet { follow() } }
    /// Words only matter in full screen.
    var followsWords = false { didSet { follow() } }

    var line: LyricLine? { index.flatMap { lines.indices.contains($0) ? lines[$0] : nil } }
    /// The line before and after, also between two lines.
    private(set) var last = -1
    var next: LyricLine? { lines.indices.contains(last + 1) ? lines[last + 1] : nil }
    var previous: LyricLine? { index != nil ? (lines.indices.contains(last - 1) ? lines[last - 1] : nil) : (lines.indices.contains(last) ? lines[last] : nil) }

    /// For the closed island and the Touch Bar. A short pause keeps the line, a long one gives nothing.
    var shown: String? {
        if let line { return line.text }
        guard lines.indices.contains(last), let next, next.start - lines[last].end < 10 else { return nil }
        return lines[last].text
    }

    private var song = ""
    private var kept: [(song: String, lines: [LyricLine])] = []      // the last few, in memory only
    private var search: Task<Void, Never>?
    private var timer: Timer?
    private var watcher: AnyCancellable?

    func start() {
        watcher = NowPlaying.shared.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    /// Another song, or the setting changed.
    func update() {
        let music = NowPlaying.shared
        guard Prefs.shared.lyrics, music.player != nil, !music.title.isEmpty else {
            if state != .off || !lines.isEmpty { forget(.off) }
            song = ""
            return
        }
        let now = music.title + "\n" + music.artist
        if now != song {
            song = now
            forget(.looking)
            find(now)
        }
        follow()
    }

    private func forget(_ new: State) {
        search?.cancel()
        timer?.invalidate()
        state = new
        lines = []
        index = nil
        last = -1
        word = 0
        if shift != 0 { shift = 0 }
    }

    private func find(_ wanted: String) {
        if let hit = kept.first(where: { $0.song == wanted }) { return show(hit.lines) }
        search = Task { [weak self] in
            // Skipping through songs asks nothing, and the length often comes a moment after the title.
            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 700_000_000)
                if Task.isCancelled { return }
                if NowPlaying.shared.duration > 20 { break }
            }
            let music = NowPlaying.shared, length = music.duration
            guard length > 20 else { self?.state = .none; return }
            var title = LyricReader.clean(music.title), artist = music.artist.replacingOccurrences(of: " - Topic", with: "")
            let sides = title.components(separatedBy: " - ")
            if sides.count == 2 { (artist, title) = (sides[0], LyricReader.clean(sides[1])) }      // how videos are often named
            var found: LyricReader.Match?
            for query in [["track_name": title, "artist_name": artist], ["q": title + " " + artist], ["q": title]] where found == nil {
                guard var address = URLComponents(string: "https://lrclib.net/api/search") else { return }
                address.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
                guard let url = address.url, let data = await Web.fetch(url), !Task.isCancelled else { if Task.isCancelled { return }; continue }
                found = LyricReader.best((try? JSONDecoder().decode([LyricReader.Match].self, from: data)) ?? [], title: title, artist: artist, duration: length)
            }
            guard !Task.isCancelled, let self, self.song == wanted else { return }
            var lines = found?.lyricsfile.map(LyricReader.lines(file:)) ?? []
            if lines.isEmpty { lines = LyricReader.lines(lrc: found?.syncedLyrics ?? "") }
            self.kept.append((wanted, lines))
            if self.kept.count > 20 { self.kept.removeFirst() }
            self.show(lines)
        }
    }

    private func show(_ new: [LyricLine]) {
        lines = new
        state = new.isEmpty ? .none : .found
        follow()
    }

    /// Finds the line of this moment, and waits for whatever comes next.
    private func follow() {
        timer?.invalidate()
        guard !lines.isEmpty else { return }
        let music = NowPlaying.shared, now = music.position(at: Date()) + shift + 0.12       // a touch early reads better
        let at = (lines.lastIndex { $0.start <= now }) ?? -1
        if last != at { last = at }
        let isSung = at >= 0 && now < max(lines[at].end + 0.8, lines[at].start + 1.5)
        let shown = isSung ? at : nil
        if index != shown { index = shown }
        let words = at >= 0 ? lines[at].words : [], said = max(0, (words.lastIndex { $0.start <= now }) ?? 0)
        if word != said { word = said }
        guard music.isPlaying else { return }
        var waits: [Double] = []
        if at + 1 < lines.count { waits.append(lines[at + 1].start) }
        if isSung { waits.append(max(lines[at].end + 0.8, lines[at].start + 1.5)) }
        if isSung, followsWords, said + 1 < words.count { waits.append(words[said + 1].start) }
        guard let next = waits.filter({ $0 > now }).min() else { return }
        let timer = Timer(timeInterval: max(0.02, next - now), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
