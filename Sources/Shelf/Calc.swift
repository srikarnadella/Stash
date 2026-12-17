// The shelf calculator: type "1200*0.15+40" in Glance or Shortcuts and the answer shows; Return copies it.
// A small recursive-descent parser: + - * / × ÷ ^ (right-assoc), unary minus, postfix %, parentheses,
// pi/π/e and a few functions, implicit multiplication (2x, 3(x+1)). One equation in one unknown is solved
// (0.2x + 5 = 45 → x = 200). Anything half-typed or odd gives nil, never a crash.
import Foundation

private let calcFuncs: [String: (Double) -> Double] = [
    "sqrt": { $0.squareRoot() }, "abs": { Swift.abs($0) }, "round": { $0.rounded() }, "floor": { $0.rounded(.down) },
    "ceil": { $0.rounded(.up) }, "sin": sin, "cos": cos, "tan": tan, "log": log10, "ln": log,
]
private let calcConsts: [String: Double] = ["pi": .pi, "π": .pi, "e": M_E]

private struct CalcParser {
    var s: [Character]
    var unknown: String? = nil // the letter being solved for, and its value
    var x = 0.0
    var i = 0
    var depth = 0
    var isMath = false // saw an operator, %, a function or parentheses: a bare number or constant isn't math

    mutating func skip() { while i < s.count, s[i] == " " { i += 1 } }
    mutating func eat(_ c: Character) -> Bool { skip(); if i < s.count, s[i] == c { i += 1; return true }; return false }
    mutating func eatAny(_ cs: String) -> Character? { skip(); if i < s.count, cs.contains(s[i]) { i += 1; return s[i - 1] }; return nil }

    mutating func expr() -> Double? {
        guard var v = term() else { return nil }
        while let op = eatAny("+-") { guard let r = term() else { return nil }; v = op == "+" ? v + r : v - r; isMath = true }
        return v
    }
    mutating func term() -> Double? {
        guard var v = unary() else { return nil }
        while true {
            if let op = eatAny("*/×÷") { guard let r = unary() else { return nil }; v = op == "*" || op == "×" ? v * r : v / r }
            else if i < s.count, s[i] == "(" || s[i].isLetter { guard let r = power() else { return nil }; v *= r } // 2x, 3(x+1), 2π
            else { return v }
            isMath = true
        }
    }
    // Minus binds looser than ^, so -2^2 = -4; 2^-1 and 2^3^2 = 2^9 work through the unary() on the right.
    mutating func unary() -> Double? {
        depth += 1; defer { depth -= 1 }
        guard depth <= 100 else { return nil }
        if eat("-") { return unary().map { -$0 } }
        if eat("+") { return unary() }
        return power()
    }
    mutating func power() -> Double? {
        guard var b = primary() else { return nil }
        while eat("%") { b /= 100; isMath = true }
        if eat("^") { guard let x = unary() else { return nil }; isMath = true; return pow(b, x) }
        return b
    }
    mutating func primary() -> Double? {
        skip()
        guard i < s.count else { return nil }
        if eat("(") { isMath = true; guard let v = expr(), eat(")") else { return nil }; return v }
        if s[i].isNumber || s[i] == "." {
            let start = i
            while i < s.count, s[i].isNumber || s[i] == "." { i += 1 }
            return Double(String(s[start..<i]))
        }
        if s[i] == "π" { i += 1; return .pi }
        let start = i
        while i < s.count, s[i].isLetter { i += 1 }
        let name = String(s[start..<i]).lowercased()
        if let c = calcConsts[name] { return c }
        if name == unknown { return x }
        if let f = calcFuncs[name], eat("(") { isMath = true; guard let v = expr(), eat(")") else { return nil }; return f(v) }
        return nil
    }
}

func calc(_ s: String) -> Double? {
    // "1,200" → "1200"; a comma anywhere else stays and fails the parse.
    let cleaned = s.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)
    var p = CalcParser(s: Array(cleaned))
    guard let v = p.expr() else { return nil }
    p.skip()
    guard p.i == p.s.count, p.isMath, v.isFinite else { return nil }
    return v
}

func calcNumber(_ v: Double) -> String { String(format: "%.10g", v == 0 ? 0 : v) } // no "-0"
func calcText(_ s: String) -> String? { calc(s).map(calcNumber) }

// What Glance shows for the search text, and what Return copies (nil: nothing to copy, Return shakes).
struct CalcAnswer: Equatable { var shown: String; var copied: String? }

func calcAnswer(_ s: String) -> CalcAnswer? {
    if let v = calcText(s) { return CalcAnswer(shown: "= " + v, copied: v) }
    guard let (name, roots) = solve(s) else { return nil }
    guard let roots else { return CalcAnswer(shown: "\(name) can be anything", copied: nil) }
    if roots.isEmpty { return CalcAnswer(shown: "no solution", copied: nil) }
    let shown = roots.map(calcNumber)
    return CalcAnswer(shown: "\(name) = " + shown.joined(separator: " or "), copied: shown.joined(separator: ", "))
}

// The letter words in s: nil if any is unknown and longer than one letter.
private func calcWords(_ s: String) -> [String]? {
    var words: [String] = [], cur = ""
    for c in s.lowercased() + " " {
        if c.isLetter && c != "π" { cur.append(c); continue }
        if !cur.isEmpty { words.append(cur); cur = "" }
    }
    let known = Set(calcFuncs.keys).union(calcConsts.keys)
    return words.contains { !known.contains($0) && $0.count > 1 } ? nil : words.filter { !known.contains($0) }
}

// "lhs = rhs" in one single-letter unknown → its roots: [] none, nil true for every value.
// Straight lines are solved exactly; anything else by scanning ±1e-6…1e6 for sign changes and bisecting.
// ponytail: misses roots that touch zero without crossing (other than exactly 0) and roots past ±1e6; symbolic algebra if that bites.
func solve(_ s: String) -> (String, [Double]?)? {
    let sides = s.split(separator: "=", omittingEmptySubsequences: false)
    guard sides.count == 2, let words = calcWords(s), Set(words).count == 1, let name = words.first else { return nil }
    let cleaned = { (t: Substring) in Array(t.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)) }
    let l = cleaned(sides[0]), r = cleaned(sides[1])
    func side(_ chars: [Character], _ x: Double) -> Double? {
        var p = CalcParser(s: chars, unknown: name, x: x)
        guard let v = p.expr() else { return nil }
        p.skip()
        return p.i == chars.count ? v : nil
    }
    func f(_ x: Double) -> (Double, Double)? { guard let a = side(l, x), let b = side(r, x) else { return nil }; return (a - b, max(1, abs(a), abs(b))) }
    // Half-typed ("x = ") never parses at any x; check once with a value that keeps sqrt and log defined.
    guard f(1.5) != nil || f(-1.5) != nil else { return nil }

    // A straight line? Two points give the line; two more confirm it.
    if let (f1, _) = f(1.5), let (f2, _) = f(2.5), f1.isFinite, f2.isFinite {
        let m = f2 - f1
        let line = [-3.7, 7.3].allSatisfy { p in f(p).map { abs($0.0 - (f1 + m * (p - 1.5))) <= 1e-9 * $0.1 } ?? false }
        if line {
            if abs(m) <= 1e-12 * max(1, abs(f1)) { return (name, abs(f1) <= 1e-12 ? nil : []) }
            return (name, [snap(1.5 - f1 / m)])
        }
    }

    let pos = (-600...600).map { pow(10, Double($0) / 100) }
    let grid = pos.reversed().map { -$0 } + [0] + pos
    var roots: [Double] = []
    var prev: (Double, Double)? = nil
    for g in grid {
        guard let (v, _) = f(g), v.isFinite else { prev = nil; continue }
        if v == 0 { roots.append(g) }
        else if let (pg, pv) = prev, pv != 0, (pv < 0) != (v < 0) {
            var a = pg, b = g, fa = pv
            for _ in 0..<200 {
                let mid = (a + b) / 2
                guard mid != a, mid != b, let (fm, _) = f(mid) else { break }
                if (fm < 0) == (fa < 0) { a = mid; fa = fm } else { b = mid }
            }
            let x = abs(fa) < abs(f(b)?.0 ?? .infinity) ? a : b
            if let (fx, scale) = f(x), abs(fx) <= 1e-6 * scale { roots.append(snap(x)) } // a pole flips sign too: reject it
        }
        prev = (g, v)
    }
    var out: [Double] = []
    for x in roots.sorted(by: { abs($0) < abs($1) }) where !out.contains(where: { abs($0 - x) <= 1e-7 * max(1, abs(x)) }) { out.append(x) }
    return (name, Array(out.prefix(4)).sorted())
}

private func snap(_ x: Double) -> Double { abs(x - x.rounded()) <= 1e-9 * max(1, abs(x)) ? x.rounded() : x }

// Only math characters, known names and single-letter unknowns (so "(notes" never turns the search box red), with a digit.
func calcLooksLikeMath(_ s: String) -> Bool {
    s.contains(where: \.isNumber) && calcWords(s) != nil && s.allSatisfy { $0.isNumber || $0.isLetter || " .,+-*/×÷^%()=".contains($0) }
}

// Open "(" minus ")"; -1 as soon as a ")" has nothing to close.
func parenBalance(_ s: String) -> Int {
    var n = 0
    for c in s {
        if c == "(" { n += 1 } else if c == ")" { n -= 1; if n < 0 { return -1 } }
    }
    return n
}
