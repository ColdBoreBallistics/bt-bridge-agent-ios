import Testing
import Foundation
@testable import BTBridgeCore

struct LineFramerTests {
    @Test func splitsOnNewline() {
        var f = LineFramer()
        let out = f.append(Data(#"{"a":1}"# .utf8) + Data("\n".utf8))
        #expect(out == [#"{"a":1}"#])
    }

    @Test func buffersPartialLine() {
        var f = LineFramer()
        #expect(f.append(Data(#"{"a""#.utf8)) == [])
        #expect(f.append(Data(#":1}"#.utf8) + Data("\n".utf8)) == [#"{"a":1}"#])
    }

    @Test func multipleLinesInOneChunk() {
        var f = LineFramer()
        let out = f.append(Data("one\ntwo\nthree\n".utf8))
        #expect(out == ["one", "two", "three"])
    }

    @Test func stripsTrailingCarriageReturn() {
        var f = LineFramer()
        let out = f.append(Data("hello\r\nworld\r\n".utf8))
        #expect(out == ["hello", "world"])
    }

    @Test func skipsEmptyLines() {
        var f = LineFramer()
        let out = f.append(Data("a\n\n\nb\n".utf8))
        #expect(out == ["a", "b"])
    }

    @Test func partialLineWithoutNewlineYieldsNothing() {
        var f = LineFramer()
        #expect(f.append(Data("partial".utf8)) == [])
    }
}
