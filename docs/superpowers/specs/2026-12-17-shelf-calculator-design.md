# Shelf calculator (Glance + Shortcuts)

## Why
User feedback: "I want to hit a hotkey, type a quick equation and get an answer instead of switching apps."
⌘Space is Spotlight (which already does math), so the answer goes in Stash's own hotkey search box instead.

## What
- In the Glance and Shortcuts tabs, if the search text is a complete expression with at least one operator or function,
  the answer shows live: a chip on the right of the search row (`= 220  ↩ copy`), and in Glance a big `= 220`
  in place of "No apps match …".
- Return copies the answer (plain number, lands in clip history) and closes the shelf.
- Not math → today's app/tool search, unchanged. A bare number (`2048`) is never math.
- Unbalanced parentheses (`(3+4`, `2*(1+2))`): while the text is math-shaped (only digits, operators, parens,
  known function/constant names), the search box gets a red outline and the chip says `missing )` or `extra )`.
  Text that isn't math-shaped (`(notes`) never turns red.
- Return with no valid answer on math-shaped text (unbalanced parens or half-typed like `2+`): the search box
  shakes left-right once (~0.3 s) and nothing is copied; the shelf stays open.

## The parser (our own, ~60 lines, no dependencies)
- Numbers: `12`, `3.5`, `.5`, `1,200` (thousands commas dropped).
- Operators: `+ - * /`, `×` `÷` too, `^` (power, right-assoc), unary minus, postfix `%` (= ÷100, so `80*15%` = 12).
- Parentheses, nested.
- Constants: `pi`/`π`, `e`. Functions: `sqrt`, `abs`, `round`, `floor`, `ceil`, `sin`, `cos`, `tan` (radians), `log` (base 10), `ln`.
- Bad or half-typed input (`2+`, `(3`) → no result, never a crash. Division by zero / non-finite → no result.
- Output: up to 10 significant digits, no trailing zeros (`0.1+0.2` → `0.3`, `1e21`-size → scientific).

## Goals / non-goals
- Goal: instant arithmetic without leaving what you're doing.
- Non-goals: unit/currency conversion, variables, history of past answers, degrees mode. Add when asked.
- Anti-goal: anything that can freeze or crash the shelf while typing.

## Approaches considered
1. **Own small parser (picked):** safe, exact control over syntax, testable in SelfTest.
2. `NSExpression`: crashes the app on half-typed input, integer division. Rejected.
3. JavaScriptCore: `^` is XOR, arbitrary code can hang the shelf. Rejected.

## Where
- New `Sources/Shelf/Calc.swift`: `func calc(_ s: String) -> Double?` and `func calcText(_ s: String) -> String?`.
- `ShelfView.swift`: status chip + Glance big answer.
- `AppDelegate.handleShortcutKey`: Return copies when there's an answer.
- `Calc.swift` also: `func calcLooksLikeMath(_ s: String) -> Bool` and `func parenBalance(_ s: String) -> Int`.
- `ShelfView.swift`: red outline on the search field + shake (a `shakes` counter on the model drives the offset).
- `SelfTest.swift`: a table of expression → expected answer, including the bad-input cases.
