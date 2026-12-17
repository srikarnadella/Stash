// The shelf calculator: type "1200*0.15+40" in Glance or Shortcuts and the answer shows; Return copies it.
// A small recursive-descent parser: + - * / × ÷ ^ (right-assoc), unary minus, postfix %, parentheses,
// pi/π/e and a few functions. Anything half-typed or odd gives nil, never a crash.
import Foundation

private let calcFuncs: [String: (Double) -> Double] = [
    "sqrt": { $0.squareRoot() }, "abs": { Swift.abs($0) }, "round": { $0.rounded() }, "floor": { $0.rounded(.down) },
    "ceil": { $0.rounded(.up) }, "sin": sin, "cos": cos, "tan": tan, "log": log10, "ln": log,
]
private let calcConsts: [String: Double] = ["pi": .pi, "π": .pi, "e": M_E]

private struct CalcParser {
    var s: [Character]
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
        while let op = eatAny("*/×÷") { guard let r = unary() else { return nil }; v = op == "*" || op == "×" ? v * r : v / r; isMath = true }
        return v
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

func calcText(_ s: String) -> String? { calc(s).map { String(format: "%.10g", $0 == 0 ? 0 : $0) } } // no "-0"

// Only math characters (so "(notes" never turns the search box red), with at least one digit.
func calcLooksLikeMath(_ s: String) -> Bool {
    var rest = s.lowercased()
    for name in (Array(calcFuncs.keys) + Array(calcConsts.keys)).sorted(by: { $0.count > $1.count }) {
        rest = rest.replacingOccurrences(of: name, with: "")
    }
    return s.contains(where: \.isNumber) && rest.allSatisfy { $0.isNumber || " .,+-*/×÷^%()".contains($0) }
}

// Open "(" minus ")"; -1 as soon as a ")" has nothing to close.
func parenBalance(_ s: String) -> Int {
    var n = 0
    for c in s {
        if c == "(" { n += 1 } else if c == ")" { n -= 1; if n < 0 { return -1 } }
    }
    return n
}
