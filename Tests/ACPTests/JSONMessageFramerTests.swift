import XCTest
@testable import ACP

/// `JSONMessageFramer` (Unireader fork, v0.1.0-unireader.2): same messages and same recovery as the old
/// `ProcessManager.popNextMessage()`, without rescanning / copying the whole buffer for every message.
final class JSONMessageFramerTests: XCTestCase {
    private func drain(_ f: inout JSONMessageFramer) -> [String] {
        var out: [String] = []
        while let m = f.next() { out.append(String(decoding: m, as: UTF8.self)) }
        return out
    }

    private func feed(_ s: String, chunk: Int) -> [String] {
        var f = JSONMessageFramer()
        let bytes = Array(s.utf8)
        var out: [String] = []
        var i = 0
        while i < bytes.count {
            f.append(Data(bytes[i..<min(i + chunk, bytes.count)]))
            i += chunk
            out += drain(&f)
        }
        return out
    }

    func testSplitsMessagesInOneChunkAndAcrossChunks() {
        let a = #"{"jsonrpc":"2.0","method":"x","params":{"t":"a {b} [c] \"q\" \\"}}"#
        let b = #"[{"id":1},{"id":2}]"#
        let stream = a + "\n" + b + "\n"
        XCTAssertEqual(feed(stream, chunk: 1 << 16), [a, b], "one chunk")
        XCTAssertEqual(feed(stream, chunk: 1), [a, b], "one byte at a time: brackets and escaped quotes inside strings do not count")
        XCTAssertEqual(feed(stream, chunk: 7), [a, b])
    }

    func testSkipsNonJSONAndResyncsAfterMalformedSegment() {
        let ok = #"{"id":3}"#
        // log line before a message, a junk line, a balanced but unparsable segment, whitespace between messages
        let stream = "starting agent...\n" + "noise " + ok + "\n" + "{oops}" + ok + "\n\n  " + ok + "\n"
        XCTAssertEqual(feed(stream, chunk: 1 << 16), [ok, ok, ok])
        XCTAssertEqual(feed(stream, chunk: 3), [ok, ok, ok])
    }

    func testIncompleteMessageWaitsAndRemainingCanBeTaken() {
        var f = JSONMessageFramer()
        f.append(Data(#"{"id":4,"partial":"#.utf8))
        XCTAssertNil(f.next())
        XCTAssertEqual(String(decoding: f.takeRemaining(), as: UTF8.self), #"{"id":4,"partial":"#)
        XCTAssertTrue(f.isEmpty)
    }

    /// Random streams (valid messages with tricky strings, junk lines, malformed segments, whitespace), random chunking:
    /// the new framer yields exactly what the old algorithm yielded.
    func testMatchesTheOldAlgorithmOnRandomStreams() {
        var rng = SystemRandomNumberGenerator()
        let pieces: [() -> String] = [
            { #"{"jsonrpc":"2.0","id":\#(Int.random(in: 0...999)),"result":{"t":"x{y}[z]\"w\"\\ \#(String(repeating: "中", count: Int.random(in: 0...50)))"}}"# },
            { #"[1,{"a":[2,3]},"]"]"# },
            { "log line \(Int.random(in: 0...9))\n" },
            { "{bad json}" },
            { " \n\t" },
        ]
        for round in 0..<200 {
            var stream = ""
            for _ in 0..<Int.random(in: 1...30) {
                stream += pieces.randomElement(using: &rng)!()
                if Bool.random() { stream += "\n" }
            }
            let bytes = Array(stream.utf8)
            var new = JSONMessageFramer(), old = OldFramer()
            var gotNew: [Data] = [], gotOld: [Data] = []
            var i = 0
            while i < bytes.count {
                let n = Int.random(in: 1...40)
                let chunk = Data(bytes[i..<min(i + n, bytes.count)])
                i += n
                new.append(chunk); old.buffer.append(chunk)
                while let m = new.next() { gotNew.append(m) }
                while let m = old.pop() { gotOld.append(m) }
            }
            XCTAssertEqual(gotNew, gotOld, "round \(round): \(stream.debugDescription)")
            XCTAssertEqual(new.count, old.buffer.count, "round \(round): same bytes left over")
        }
    }

    /// Kimi streams a long tool argument by re-sending everything generated so far on every delta
    /// (`import_exercises`: up to ~24k characters, ~6000 messages, ~160 MB). Fed in 64 KB pipe reads.
    func testLongArgumentStreamIsLinear() {
        var acc = ""
        var stream = Data()
        let unit = #"{\"stem\":\"第一题：下列关于进程调度的说法中，正确的是哪一项？\",\"answer\":\"A\"},"#
        var messages = 0
        while acc.count < 24_000 {
            acc += unit
            let msg = #"{"jsonrpc":"2.0","method":"session/update","params":{"update":{"sessionUpdate":"tool_call_update","content":[{"type":"text","text":"\#(acc)"}]}}}"#
            stream.append(Data(msg.utf8)); stream.append(0x0A)
            messages += 1
        }
        // repeat the deltas so the total resembles a real long call
        var big = Data()
        for _ in 0..<(6000 / messages + 1) { big.append(stream) }
        let expected = (6000 / messages + 1) * messages

        var f = JSONMessageFramer(validate: { _ in true })
        let t0 = Date()
        var got = 0, off = 0
        while off < big.count {
            let end = min(off + 65536, big.count)
            f.append(big[off..<end]); off = end
            while f.next() != nil { got += 1 }
        }
        let secs = Date().timeIntervalSince(t0)
        print(String(format: "[JSONMessageFramer] %d messages, %.0f MB in %.2f s", got, Double(big.count) / 1e6, secs))
        XCTAssertEqual(got, expected)
        XCTAssertTrue(f.isEmpty)
    }
}

/// The pre-fork algorithm (`ProcessManager.popNextMessage()` at v0.1.0-unireader.1), kept as the reference.
private struct OldFramer {
    var buffer = Data()

    mutating func pop() -> Data? {
        let whitespace: Set<UInt8> = [0x20, 0x09, 0x0D, 0x0A]
        parseLoop: while true {
            while let first = buffer.first, whitespace.contains(first) { buffer.removeFirst() }
            guard let first = buffer.first else { return nil }
            if first != 0x7B && first != 0x5B {
                if let jsonStart = buffer.firstIndex(where: { $0 == 0x7B || $0 == 0x5B }) {
                    let drop = buffer.distance(from: buffer.startIndex, to: jsonStart)
                    if drop > 0 { buffer.removeFirst(min(drop, buffer.count)) }
                    continue
                }
                if let nl = buffer.firstIndex(of: 0x0A) {
                    buffer.removeFirst(min(buffer.distance(from: buffer.startIndex, to: nl) + 1, buffer.count))
                    continue
                }
                if buffer.count > 4096 { buffer.removeAll(keepingCapacity: true) }
                return nil
            }
            let bytes = Array(buffer)
            var depth = 0, inString = false, escaped = false
            for endIndex in 0..<bytes.count {
                let byte = bytes[endIndex]
                if inString {
                    if escaped { escaped = false; continue }
                    if byte == 0x5C { escaped = true; continue }
                    if byte == 0x22 { inString = false }
                    continue
                }
                if byte == 0x22 { inString = true; continue }
                if byte == 0x7B || byte == 0x5B {
                    depth += 1
                } else if byte == 0x7D || byte == 0x5D {
                    depth -= 1
                    if depth == 0 {
                        let candidate = Data(bytes[0...endIndex])
                        if JSONMessageFramer.isJSONObjectOrArray(candidate) {
                            buffer.removeFirst(min(endIndex + 1, buffer.count))
                            return candidate
                        }
                        buffer.removeFirst(min(1, buffer.count))
                        continue parseLoop
                    }
                }
            }
            if let nl = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer.prefix(upTo: nl))
                if !line.isEmpty, !JSONMessageFramer.isJSONObjectOrArray(line) {
                    buffer.removeFirst(min(buffer.distance(from: buffer.startIndex, to: nl) + 1, buffer.count))
                    continue
                }
            }
            return nil
        }
    }
}
