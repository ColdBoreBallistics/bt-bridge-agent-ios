import Testing
@testable import BTBridgeCore

struct ExprParserTests {
    @Test func precedenceAndAssociativity() {
        #expect(evalExpr("2 + 3 * 4", [:]) == 14.0)
        #expect(evalExpr("10 - 2 - 3", [:]) == 5.0)        // left assoc
        #expect(evalExpr("(2 + 3) * 4", [:]) == 20.0)
    }

    @Test func identifierResolution() {
        #expect(evalExpr("temp_c * 9 / 5 + 32", ["temp_c": 20.0]) == 68.0)
    }

    @Test func tokenLevelIdentifierNoBleed() {
        // temp_c must not match inside temp_c_hidden
        #expect(evalExpr("temp_c", ["temp_c": 5.0, "temp_c_hidden": 99.0]) == 5.0)
    }

    @Test func unaryMinus() {
        #expect(evalExpr("-5 + 3", [:]) == -2.0)
        #expect(evalExpr("-(2 + 3)", [:]) == -5.0)
    }

    @Test func divByZeroIsZero() {
        #expect(evalExpr("5 / 0", [:]) == 0.0)
    }

    @Test func unknownIdentifierIsZero() {
        #expect(evalExpr("missing + 7", [:]) == 7.0)
    }

    @Test func scientificNotation() {
        #expect(evalExpr("1.5e2", [:]) == 150.0)
    }

    @Test func emptyExpressionIsZero() {
        #expect(evalExpr("", [:]) == 0.0)
    }
}
