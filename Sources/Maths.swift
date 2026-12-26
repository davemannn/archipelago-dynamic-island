// Quick sums on the island: "18% of 2400", "3 lakh / 12", "5 miles to km", "500 usd to inr".
import AppKit
import SwiftUI

/// Works out a sum by itself. Nothing typed here ever leaves the Mac.
struct Sum {
    struct Value { var number: Double; var isPercent = false }
    struct Mistake: Error {}

    static let names: [String: Double] = ["pi": .pi, "π": .pi, "e": M_E]
    static let sizes: [String: Double] = ["k": 1e3, "thousand": 1e3, "lakh": 1e5, "lakhs": 1e5, "lac": 1e5, "m": 1e6, "mn": 1e6, "million": 1e6,
                                          "cr": 1e7, "crore": 1e7, "crores": 1e7, "bn": 1e9, "b": 1e9, "billion": 1e9]
    static let functions: [String: (Double) -> Double] = [
        "sqrt": sqrt, "abs": abs, "round": { $0.rounded() }, "ln": log, "log": log10,
        "sin": { sin($0 * .pi / 180) }, "cos": { cos($0 * .pi / 180) }, "tan": { tan($0 * .pi / 180) },
    ]

    private enum Piece: Equatable { case number(Double), word(String), sign(Character) }
    private var pieces: [Piece] = [], at = 0, depth = 0

    static func solve(_ text: String) -> Double? {
        var sum = Sum()
        guard sum.read(text), let value = try? sum.plus(), sum.at == sum.pieces.count else { return nil }
        let result = value.isPercent ? value.number / 100 : value.number
        return result.isFinite ? result : nil
    }

    private mutating func read(_ text: String) -> Bool {
        let letters = Array(text.lowercased().replacingOccurrences(of: "**", with: "^"))
        var i = 0
        while i < letters.count {
            let c = letters[i]
            if c.isWhitespace || "₹$€£=?".contains(c) { i += 1; continue }
            if c.isNumber && c.isASCII || c == "." {
                var digits = ""
                while i < letters.count, (letters[i].isASCII && letters[i].isNumber) || letters[i] == "." || (letters[i] == "," && i + 1 < letters.count && letters[i + 1].isNumber) {
                    if letters[i] != "," { digits.append(letters[i]) }
                    i += 1
                }
                guard let number = Double(digits) else { return false }
                pieces.append(.number(number))
            } else if c.isLetter {
                var word = ""
                while i < letters.count, letters[i].isLetter { word.append(letters[i]); i += 1 }
                pieces.append(word == "x" ? .sign("*") : word == "of" ? .sign("*") : word == "plus" ? .sign("+") : word == "minus" ? .sign("-")
                              : word == "times" ? .sign("*") : word == "by" ? .sign("/") : .word(word))
            } else {
                let sign: Character = c == "×" || c == "·" ? "*" : c == "÷" ? "/" : c == "−" || c == "–" ? "-" : c
                guard "+-*/^()%".contains(sign) else { return false }
                pieces.append(.sign(sign))
                i += 1
            }
        }
        return !pieces.isEmpty && pieces.count < 200
    }

    private mutating func take(_ sign: Character) -> Bool {
        guard at < pieces.count, pieces[at] == .sign(sign) else { return false }
        at += 1
        return true
    }

    private mutating func plus() throws -> Value {
        depth += 1
        defer { depth -= 1 }
        guard depth < 60 else { throw Mistake() }
        var left = try times()
        while true {
            let isMinus: Bool
            if take("+") { isMinus = false } else if take("-") { isMinus = true } else { return left }
            let right = try times()
            // "2400 + 18%" adds 18% of the 2400.
            let part = right.isPercent && !left.isPercent ? left.number * right.number / 100 : right.number
            left = Value(number: left.number + (isMinus ? -part : part), isPercent: left.isPercent && right.isPercent)
        }
    }

    private mutating func times() throws -> Value {
        var left = try power()
        while true {
            let isOver: Bool
            if take("*") { isOver = false } else if take("/") { isOver = true } else { return left }
            let right = try power()
            let a = left.isPercent ? left.number / 100 : left.number, b = right.isPercent ? right.number / 100 : right.number
            left = Value(number: isOver ? a / b : a * b)
        }
    }

    private mutating func power() throws -> Value {
        depth += 1
        defer { depth -= 1 }
        guard depth < 60 else { throw Mistake() }
        if take("-") { let value = try power(); return Value(number: -value.number, isPercent: value.isPercent) }
        if take("+") { return try power() }
        let base = try single()
        guard take("^") else { return base }
        return Value(number: pow(base.number, try power().number))
    }

    private mutating func single() throws -> Value {
        guard at < pieces.count else { throw Mistake() }
        var value: Double
        switch pieces[at] {
        case .number(let number): at += 1; value = number
        case .word(let word):
            at += 1
            if let constant = Self.names[word] { value = constant } else if let function = Self.functions[word] {
                value = function(try single().number)
            } else { throw Mistake() }
        case .sign("("):
            at += 1
            value = try plus().number
            guard take(")") else { throw Mistake() }
        default: throw Mistake()
        }
        while at < pieces.count, case .word(let word) = pieces[at], let size = Self.sizes[word] { value *= size; at += 1 }
        return take("%") ? Value(number: value, isPercent: true) : Value(number: value)
    }
}

enum Units {
    /// What it measures, and how many of the smallest it is.
    private static let all: [String: (kind: String, size: Double)] = {
        var list: [String: (String, Double)] = [:]
        func add(_ kind: String, _ units: [(String, Double)]) { for (names, size) in units { for name in names.split(separator: " ") { list[String(name)] = (kind, size) } } }
        add("length", [("mm", 0.001), ("cm", 0.01), ("m meter meters metre metres", 1), ("km kms kilometer kilometers kilometre kilometres", 1000),
                       ("in inch inches", 0.0254), ("ft foot feet", 0.3048), ("yd yard yards", 0.9144), ("mi mile miles", 1609.344)])
        add("weight", [("mg", 1e-6), ("g gram grams", 0.001), ("kg kgs kilo kilos", 1), ("lb lbs pound pounds", 0.45359237), ("oz ounce ounces", 0.028349523125), ("t tonne tonnes", 1000)])
        add("volume", [("ml", 0.001), ("l liter liters litre litres", 1), ("cup cups", 0.2365882365), ("gal gallon gallons", 3.785411784)])
        add("time", [("s sec secs second seconds", 1), ("min mins minute minutes", 60), ("h hr hrs hour hours", 3600), ("day days", 86400), ("week weeks", 604800)])
        add("data", [("kb", 1e3), ("mb", 1e6), ("gb", 1e9), ("tb", 1e12)])
        add("speed", [("kmh kph", 1 / 3.6), ("mph", 0.44704), ("ms", 1), ("knots knot", 0.514444)])
        add("area", [("sqm", 1), ("sqft", 0.09290304), ("acre acres", 4046.8564224), ("hectare hectares ha", 10000)])
        return list
    }()

    static func convert(_ value: Double, _ from: String, _ to: String) -> Double? {
        let heat = ["c": "c", "°c": "c", "celsius": "c", "f": "f", "°f": "f", "fahrenheit": "f"]
        if let a = heat[from], let b = heat[to] { return a == b ? value : a == "c" ? value * 9 / 5 + 32 : (value - 32) * 5 / 9 }
        guard let a = all[from], let b = all[to], a.kind == b.kind else { return nil }
        return value * a.size / b.size
    }

    private static let money = Set("usd eur gbp inr jpy cny aud cad nzd chf sek nok dkk sgd hkd krw aed sar qar kwd bhd omr zar brl mxn thb idr myr php vnd pkr bdt lkr npr try rub pln czk huf ils egp ngn kes twd".split(separator: " ").map(String.init))
    private static let moneyNames = ["$": "usd", "dollar": "usd", "dollars": "usd", "€": "eur", "euro": "eur", "euros": "eur", "£": "gbp", "₹": "inr", "rs": "inr",
                                     "rupee": "inr", "rupees": "inr", "yen": "jpy", "¥": "jpy", "yuan": "cny", "dirham": "aed", "dirhams": "aed"]
    static func currency(_ name: String) -> String? { money.contains(name) ? name : moneyNames[name] }

    /// Splits "500 usd to inr" into its parts.
    static func question(_ text: String) -> (sum: String, from: String, to: String)? {
        let low = text.lowercased().trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: "?=")))
        let pattern = try! NSRegularExpression(pattern: #"^(.+?)\s*(°?[a-z]+|[$€£₹¥])\s+(?:to|in|into|as)\s+(°?[a-z]+|[$€£₹¥])$"#)
        if let match = pattern.firstMatch(in: low, range: NSRange(low.startIndex..., in: low)),
           let a = Range(match.range(at: 1), in: low), let b = Range(match.range(at: 2), in: low), let c = Range(match.range(at: 3), in: low) {
            return (String(low[a]), String(low[b]), String(low[c]))
        }
        // "$500 to inr"
        if let sign = low.first, let from = moneyNames[String(sign)], let cut = low.range(of: #"\s+(to|in)\s+"#, options: .regularExpression) {
            return (String(low[low.index(after: low.startIndex)..<cut.lowerBound]), from, String(low[cut.upperBound...]))
        }
        return nil
    }
}

@MainActor
final class Calculator: ObservableObject {
    static let shared = Calculator()
    struct Answer: Identifiable, Equatable { let id = UUID(); let question: String; let shown: String; let plain: String }

    @Published var text = "" { didSet { if text != oldValue { think() } } }
    @Published private(set) var answer: Answer?
    @Published private(set) var note: String?
    @Published private(set) var earlier: [Answer] = []       // in memory only
    private var rates: [String: Double] = [:], ratesAt = Date.distantPast, isAsking = false

    private func think() {
        answer = nil
        note = nil
        let question = text.trimmingCharacters(in: .whitespaces)
        guard !question.isEmpty else { return }
        if let parts = Units.question(question), let value = Sum.solve(parts.sum) {
            if let from = Units.currency(parts.from), let to = Units.currency(parts.to) { return money(value, from, to) }
            if let result = Units.convert(value, parts.from, parts.to) { return say(result, " " + parts.to) }
        }
        if let result = Sum.solve(question) { say(result, "") }
    }

    private func money(_ value: Double, _ from: String, _ to: String) {
        if Date().timeIntervalSince(ratesAt) > 12 * 3600 {
            note = "Getting today's rates…"
            guard !isAsking else { return }
            isAsking = true
            Task {
                // The whole list, always the same request. What you typed isn't in it.
                struct Reply: Decodable { let rates: [String: Double] }
                let data = await Web.fetch(URL(string: "https://open.er-api.com/v6/latest/USD")!)
                isAsking = false
                guard let data, let reply = try? JSONDecoder().decode(Reply.self, from: data) else { note = "Couldn't get the rates. Are you online?"; return }
                rates = reply.rates
                ratesAt = Date()
                think()
            }
            return
        }
        guard let a = rates[from.uppercased()], let b = rates[to.uppercased()], a > 0 else { note = "No rate for that currency"; return }
        say(value / a * b, " " + to.uppercased(), digits: 2)
    }

    private func say(_ result: Double, _ unit: String, digits: Int = 6) {
        let format = NumberFormatter()
        format.numberStyle = abs(result) >= 1e15 || (result != 0 && abs(result) < 1e-6) ? .scientific : .decimal
        format.maximumFractionDigits = abs(result) >= 1000 ? min(2, digits) : digits
        format.usesSignificantDigits = false
        let shown = format.string(from: NSNumber(value: result)) ?? "\(result)"
        format.usesGroupingSeparator = false
        answer = Answer(question: text, shown: shown + unit, plain: format.string(from: NSNumber(value: result)) ?? "\(result)")
    }

    /// Return copies the answer and keeps it in the list.
    func finish() {
        guard let answer else { return }
        copy(answer)
        earlier.removeAll { $0.question == answer.question }
        earlier.insert(answer, at: 0)
        earlier = Array(earlier.prefix(6))
        text = ""
        note = "Copied \(answer.plain)"
    }

    func copy(_ answer: Answer) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer.plain, forType: .string)
    }
}
