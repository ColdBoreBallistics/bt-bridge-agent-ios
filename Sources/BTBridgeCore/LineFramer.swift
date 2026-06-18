import Foundation

/// Accumulates inbound TCP bytes and splits them into newline-delimited
/// UTF-8 JSON lines. Mirrors Android's `BufferedReader.readLine()`: strips the
/// `\n` terminator and a trailing `\r`, and never returns an empty line.
public struct LineFramer {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        let newline = UInt8(0x0a)

        while let idx = buffer.firstIndex(of: newline) {
            var lineData = buffer.subdata(in: buffer.startIndex..<idx)
            // Trim a trailing CR.
            if lineData.last == 0x0d { lineData.removeLast() }
            // Advance the buffer past the newline.
            buffer.removeSubrange(buffer.startIndex...idx)
            if lineData.isEmpty { continue }
            if let s = String(data: lineData, encoding: .utf8), !s.isEmpty {
                lines.append(s)
            }
        }
        return lines
    }
}
