// The words over the visualizer in full screen, lighting up as they are sung.
import SwiftUI

/// Puts words next to each other and starts a new row when one is full, all of them centred.
struct Words: Layout {
    var gap: CGFloat = 16, row: CGFloat = 6
    private func rows(_ width: CGFloat, _ parts: Subviews) -> [(items: [(Int, CGSize)], width: CGFloat, height: CGFloat)] {
        var all: [(items: [(Int, CGSize)], width: CGFloat, height: CGFloat)] = []
        for (index, part) in parts.enumerated() {
            let size = part.sizeThatFits(.unspecified)
            if var last = all.last, last.width + gap + size.width <= width {
                last.items.append((index, size))
                last.width += gap + size.width
                last.height = max(last.height, size.height)
                all[all.count - 1] = last
            } else { all.append(([(index, size)], size.width, size.height)) }
        }
        return all
    }
    /// As narrow as it can be with the same number of rows, so no word is left alone on the last one.
    private func even(_ width: CGFloat, _ parts: Subviews) -> CGFloat {
        let count = rows(width, parts).count
        guard count > 1 else { return width }
        var low = width / 2, high = width
        for _ in 0..<7 {
            let middle = (low + high) / 2
            if rows(middle, parts).count > count { low = middle } else { high = middle }
        }
        return high
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(even(proposal.width ?? 900, subviews), subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in rows(bounds.width + 0.5, subviews) {
            var x = bounds.midX - line.width / 2
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: .unspecified)
                x += size.width + gap
            }
            y += line.height + row
        }
    }
}

enum LyricStyle: String, CaseIterable, Identifiable {
    case lines, words
    var id: String { rawValue }
    var name: String { self == .lines ? "Lines" : "Word by word" }
}

struct FullLyrics: View {
    @ObservedObject private var lyrics = Lyrics.shared
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        GeometryReader { area in
            let unit = min(area.size.width / 1440, area.size.height / 900)
            Group {
                if prefs.lyricStyle == .lines { lines(unit, area.size.width) } else { words(unit) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .shadow(color: .black.opacity(0.75), radius: 18 * unit)
        }
        .allowsHitTesting(false)
        .onAppear { lyrics.followsWords = true }
        .onDisappear { lyrics.followsWords = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lyrics.line?.text ?? "")
    }

    private func lines(_ unit: CGFloat, _ width: CGFloat) -> some View {
        VStack(spacing: 34 * unit) {
            side(lyrics.previous?.text, unit).opacity(0.30)
            ZStack {
                if let line = lyrics.line {
                    let size = (line.text.count < 24 ? 84 : line.text.count < 48 ? 66 : 50) * unit
                    Words(gap: size * 0.26, row: size * 0.05) {
                        ForEach(Array(line.words.enumerated()), id: \.offset) { index, word in
                            Text(word.text).font(.system(size: size, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                                .opacity(index <= lyrics.word ? 1 : 0.32)
                                .shadow(color: .white.opacity(index == lyrics.word ? 0.55 : 0), radius: size * 0.22)
                                .scaleEffect(index == lyrics.word ? 1.05 : 1)
                                .animation(.easeOut(duration: 0.22), value: lyrics.word)
                        }
                    }
                    .frame(maxWidth: width * 0.84)
                    .id(line.start)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 46 * unit)).combined(with: .scale(scale: 0.86)),
                                            removal: .opacity.combined(with: .offset(y: -46 * unit)).combined(with: .scale(scale: 0.9))))
                } else {
                    Image(systemName: "music.note").font(.system(size: 46 * unit, weight: .bold)).foregroundStyle(.white.opacity(0.35)).transition(.opacity)
                }
            }
            .frame(minHeight: 120 * unit)
            side(lyrics.next?.text, unit).opacity(0.45)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: lyrics.index)
    }

    private func side(_ text: String?, _ unit: CGFloat) -> some View {
        Text(text ?? " ").font(.system(size: 30 * unit, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            .id(text).transition(.opacity)
    }

    /// One huge word at a time, with its neighbours above and below.
    private func words(_ unit: CGFloat) -> some View {
        let all = lyrics.line?.words ?? [], at = min(lyrics.word, max(0, all.count - 1))
        return VStack(spacing: 6 * unit) {
            Text(all.indices.contains(at - 1) ? all[at - 1].text : " ").font(.system(size: 54 * unit, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.35))
            Text(all.indices.contains(at) ? all[at].text : "♪").font(.system(size: 190 * unit, weight: .black, design: .rounded))
                .foregroundStyle(.white.opacity(all.isEmpty ? 0.35 : 1)).lineLimit(1).minimumScaleFactor(0.3)
                .shadow(color: .white.opacity(0.45), radius: 34 * unit)
                .id("\(lyrics.last) \(at)")
                .transition(.asymmetric(insertion: .scale(scale: 0.72).combined(with: .opacity), removal: .opacity))
            Text(all.indices.contains(at + 1) ? all[at + 1].text : " ").font(.system(size: 54 * unit, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.35))
            Text(lyrics.line?.text ?? " ").font(.system(size: 22 * unit, weight: .medium)).foregroundStyle(.white.opacity(0.5)).padding(.top, 26 * unit)
        }
        .padding(.horizontal, 60 * unit)
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: "\(lyrics.last) \(at)")
    }
}
