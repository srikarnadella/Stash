# Shelf Calculator Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Typing math into the Glance or Shortcuts search box shows the answer live; Return copies it. Unbalanced parens → red outline; Return with no answer → shake.

**Architecture:** A pure recursive-descent evaluator in a new file, checked by `--selftest`; the shelf reads it in its status chip, Glance body and Return handling.

**Tech Stack:** Swift 5, SwiftUI, AppKit. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-17-shelf-calculator-design.md`

## Global Constraints
- No new dependencies; built by `./build.sh` (swiftc over `Sources/**/*.swift`), which runs `Stash --selftest`.
- Never crash or hang on any input string.
- A bare number is never math.

## Review Focus
- Half-typed input on every keystroke (`2+`, `(`, `sqrt(`, `.`, `-`) → nil, no crash. Pinned in Task 1 tests.
- App names that contain digits/letters (`1password`, `2048`, `Excel`, `e`, `pi`) → not math, app search unchanged. Pinned in Task 1 (`calc("e") == nil`, `calcLooksLikeMath("1password") == false`).
- Very deep nesting / very long input → no stack overflow. Pinned: depth cap 100 → nil.
- `%` after an expression vs before a number (`50%`, `%5`) → `0.5`, nil.
- Huge/tiny results (`10^30`, `1/3`) display sensibly. Pinned in Task 1 `calcText` asserts.

---

### Task 1: Evaluator (`Sources/Shelf/Calc.swift`)

**Interfaces — Produces:**
- `func calc(_ s: String) -> Double?` — nil unless the whole string parses, contains at least one operator/function/paren-group (not a bare number or bare constant), and the result is finite.
- `func calcText(_ s: String) -> String?` — `calc` formatted: `String(format: "%.10g", x)` (10 significant digits, no trailing zeros, scientific past that).
- `func calcLooksLikeMath(_ s: String) -> Bool` — non-empty, has a digit, and every char is digit, `.`, `,`, space, `+-*/×÷^%()`, `π`, or part of a known name (`pi e sqrt abs round floor ceil sin cos tan log ln`).
- `func parenBalance(_ s: String) -> Int` — `(` count minus `)` count, but returns -1 as soon as a `)` would go below zero.

Grammar (lowest → highest): `expr = term (('+'|'-') term)*`, `term = power (('*'|'/'|'×'|'÷') power)*`, `power = unary ('^' power)?` (right-assoc), `unary = '-' unary | '+' unary | postfix`, `postfix = primary '%'*`, `primary = number | constant | func '(' expr ')' | '(' expr ')'`. Implicit multiplication is not supported. Commas between digits are dropped before parsing. Nesting deeper than 100 → nil.

- [ ] **Step 1: Write failing asserts in `runSelfTest()` (`Sources/Checks/SelfTest.swift`)**

```swift
// calculator
let cases: [(String, String?)] = [
    ("2+2", "4"), ("1200*0.15+40", "220"), ("(2+3)*(4-1)", "15"), ("((1+2)*(3+4))", "21"), ("7/2", "3.5"),
    ("2^3^2", "512"), ("-2^2", "-4"), ("80*15%", "12"), ("50%", "0.5"), ("1,200+1", "1201"), ("6×7", "42"), ("9÷3", "3"),
    ("0.1+0.2", "0.3"), ("sqrt(16)+1", "5"), ("2*pi", "6.283185307"), ("ln(e)", "1"), ("log(1000)", "3"), ("abs(-3)", "3"),
    ("10^30", "1e+30"), ("1/3", "0.3333333333"),
    ("2048", nil), ("e", nil), ("pi", nil), ("2+", nil), ("(3", nil), ("2*(1+2))", nil), ("1/0", nil), ("sqrt(", nil),
    ("%5", nil), ("", nil), ("hello", nil), (String(repeating: "(", count: 200) + "1" + String(repeating: ")", count: 200), nil),
]
for (s, want) in cases { precondition(calcText(s) == want, "calc \(s) → \(calcText(s) ?? "nil"), want \(want ?? "nil")") }
precondition(calcLooksLikeMath("(3+4") && calcLooksLikeMath("2*(1+2))") && !calcLooksLikeMath("1password") && !calcLooksLikeMath("(notes"))
precondition(parenBalance("(3+4") == 1 && parenBalance("(1)") == 0 && parenBalance("2*(1+2))") == -1 && parenBalance(")(") == -1)
```

- [ ] **Step 2: `./build.sh` → fails to compile (`cannot find 'calcText'`).**
- [ ] **Step 3: Implement the four functions in `Sources/Shelf/Calc.swift`** per the grammar above (scanner over `[Character]` with an index; `Double(String)` for numbers).
- [ ] **Step 4: `./build.sh` → selftest passes.**
- [ ] **Step 5: Commit** `Sources/Shelf/Calc.swift Sources/Checks/SelfTest.swift`.

### Task 2: Shelf UI and keys

**Interfaces — Consumes:** Task 1's four functions. **Produces:** `PickerModel.shakes: Int` (`@Published`, bumped to trigger a shake).

- [ ] **Step 1: `PickerModel`** (`ShelfView.swift`): add `@Published var shakes = 0`; computed `var calcAnswer: String? { mode == .clips ? nil : calcText(query) }` and `var calcBadParens: Bool { mode != .clips && calcLooksLikeMath(query) && parenBalance(query) != 0 }`.
- [ ] **Step 2: `status`**: in the glance and shortcuts branches, check first: `calcAnswer` → `chip("= \(a)  ↩ copy", symbol: "equal.circle.fill", color: .accentColor)`; else `calcBadParens` → `chip(parenBalance(q) > 0 ? "missing )" : "extra )", symbol: "exclamationmark.triangle.fill", color: .red)`.
- [ ] **Step 3: `queryRow`**: the inner search HStack gets a red rounded-rect stroke (`Color.red`, 1.5pt, radius 8, padding 4) when `m.calcBadParens`, and `.modifier(Shake(n: m.shakes))` — a `GeometryEffect` with `animatableData = CGFloat(n)` and offset `sin(n * .pi * 4) * 6` px; bump with `withAnimation(.linear(duration: 0.3))`.
- [ ] **Step 4: `glanceApps`**: when `m.calcAnswer` is non-nil, show `Text("= \(a)")` at 44pt semibold, rounded, centered, `.textSelection(.enabled)`, same frame height, instead of the app list / "No apps match".
- [ ] **Step 5: `handleShortcutKey`** (`AppDelegate.swift`), Return case: if `m.calcAnswer` → `m.act { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a, forType: .string) }` (not `copyText`, so the watcher records it into history); else if `calcLooksLikeMath(m.query)` and no app/tool is selected → `withAnimation(.linear(duration: 0.3)) { m.shakes += 1 }`; else the existing behavior.
- [ ] **Step 6: `./build.sh`, install, and check by hand:** Glance `1200*0.15+40` shows `= 220`, Return → pasteboard holds `220`; `(3+4` red outline + `missing )`, Return shakes; `safari` still opens Safari.
- [ ] **Step 7: Commit** `Sources/Shelf/ShelfView.swift Sources/App/AppDelegate.swift`.
