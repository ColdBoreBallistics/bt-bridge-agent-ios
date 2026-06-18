import Foundation

/// Evaluate an arithmetic expression over a variable context. Total function:
/// never throws — div-by-zero → 0, unknown identifier → 0, unknown char → 0.
/// Grammar (recursive descent, left-associative + and *):
///   expr    := term (('+' | '-') term)*
///   term    := unary (('*' | '/') unary)*
///   unary   := '-' unary | '+' unary | primary
///   primary := number | identifier | '(' expr ')'
public func evalExpr(_ expr: String, _ context: [String: Double]) -> Double {
    var parser = ExprParser(expr, context)
    return parser.parse()
}

private struct ExprParser {
    private let chars: [Character]
    private var pos = 0
    private let context: [String: Double]

    init(_ s: String, _ context: [String: Double]) {
        self.chars = Array(s)
        self.context = context
    }

    mutating func parse() -> Double { parseExpr() }

    private func peek() -> Character? {
        var i = pos
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        return i < chars.count ? chars[i] : nil
    }

    private mutating func advanceToNonSpace() {
        while pos < chars.count, chars[pos] == " " || chars[pos] == "\t" { pos += 1 }
    }

    private mutating func consume() -> Character? {
        advanceToNonSpace()
        guard pos < chars.count else { return nil }
        let c = chars[pos]; pos += 1; return c
    }

    private mutating func parseExpr() -> Double {
        var value = parseTerm()
        while let op = peek(), op == "+" || op == "-" {
            _ = consume()
            let rhs = parseTerm()
            value = (op == "+") ? value + rhs : value - rhs
        }
        return value
    }

    private mutating func parseTerm() -> Double {
        var value = parseUnary()
        while let op = peek(), op == "*" || op == "/" {
            _ = consume()
            let rhs = parseUnary()
            if op == "*" {
                value *= rhs
            } else {
                value = (rhs == 0) ? 0 : value / rhs   // div-by-zero → 0
            }
        }
        return value
    }

    private mutating func parseUnary() -> Double {
        if let c = peek(), c == "-" { _ = consume(); return -parseUnary() }
        if let c = peek(), c == "+" { _ = consume(); return parseUnary() }
        return parsePrimary()
    }

    private mutating func parsePrimary() -> Double {
        guard let c = peek() else { return 0 }
        if c == "(" {
            _ = consume()
            let v = parseExpr()
            if peek() == ")" { _ = consume() }
            return v
        }
        if c.isNumber || c == "." { return parseNumber() }
        if c.isLetter || c == "_" { return parseIdentifier() }
        // Unknown char: consume it and treat as 0 to stay total.
        _ = consume()
        return 0
    }

    private mutating func parseNumber() -> Double {
        advanceToNonSpace()
        var s = ""
        while pos < chars.count {
            let c = chars[pos]
            if c.isNumber || c == "." {
                s.append(c); pos += 1
            } else if c == "e" || c == "E" {
                s.append(c); pos += 1
                if pos < chars.count, chars[pos] == "+" || chars[pos] == "-" {
                    s.append(chars[pos]); pos += 1
                }
            } else { break }
        }
        return Double(s) ?? 0
    }

    private mutating func parseIdentifier() -> Double {
        advanceToNonSpace()
        var s = ""
        while pos < chars.count {
            let c = chars[pos]
            if c.isLetter || c.isNumber || c == "_" { s.append(c); pos += 1 } else { break }
        }
        return context[s] ?? 0
    }
}
