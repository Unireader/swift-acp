//
//  JSONMessageFramer.swift
//  ACP
//
//  Splits an agent's stdout byte stream into JSON-RPC messages.
//
//  Unireader fork (v0.1.0-unireader.2): this used to live in `ProcessManager.popNextMessage()`, which copied the
//  whole read buffer into a new array and counted brackets from byte 0 for every message, and shifted the buffer
//  down after each one. Agents such as Kimi stream tool arguments by re-sending everything generated so far on
//  every delta (thousands of messages of tens of KB for one long tool call), so that cost dominated. The framer
//  keeps the bracket-scan state between calls and only looks at bytes it has not seen yet; consumed bytes are
//  dropped in bulk. Recovery behaviour is unchanged: non-JSON prefixes and lines are skipped, a bracket-balanced
//  segment that does not parse loses one byte and the scan resyncs.
//

import Foundation

struct JSONMessageFramer {
    enum Event {
        case discardedPrefix(Int)
        case discardedLine(Int)
        case discardedNonJSON(Int)
        case discardedMalformedSegment(Int)
        case discardedMalformedLine(Int)
        case largeBuffer(Int)
    }

    static let largeBufferWarningThreshold = 200_000
    /// Consumed bytes are removed once there are at least this many and they make up more than half the storage.
    static let compactThreshold = 64 * 1024

    private var bytes: [UInt8] = []
    /// First byte not yet consumed.
    private var start = 0

    // Scan state for the message that begins at `start`: bytes before `pos` have been looked at.
    private var pos = 0
    private var depth = 0
    private var inString = false
    private var escaped = false
    private var firstNewline: Int?

    private let validate: (Data) -> Bool

    init(validate: @escaping (Data) -> Bool = JSONMessageFramer.isJSONObjectOrArray) {
        self.validate = validate
    }

    var count: Int { bytes.count - start }
    var isEmpty: Bool { count == 0 }

    mutating func append(_ data: Data) {
        bytes.append(contentsOf: data)
    }

    mutating func removeAll() {
        bytes.removeAll(keepingCapacity: true)
        start = 0
        resetScan()
    }

    /// Takes everything left (used when the process ends with an incomplete message in the buffer).
    mutating func takeRemaining() -> Data {
        let rest = Data(bytes[start...])
        removeAll()
        return rest
    }

    /// The next complete message, or nil when more data is needed. `report` receives what was skipped.
    mutating func next(report: (Event) -> Void = { _ in }) -> Data? {
        while true {
            var skip = 0
            while start + skip < bytes.count, Self.isWhitespace(bytes[start + skip]) { skip += 1 }
            if skip > 0 { consume(skip) }
            guard start < bytes.count else { return nil }

            let first = bytes[start]
            if first != 0x7B && first != 0x5B {
                if let j = firstIndex(from: start, where: { $0 == 0x7B || $0 == 0x5B }) {
                    let n = j - start
                    consume(n)
                    report(.discardedPrefix(n))
                    continue
                }
                if let nl = firstIndex(from: start, where: { $0 == 0x0A }) {
                    let n = nl - start
                    consume(n + 1)
                    if n > 0 { report(.discardedLine(n)) }
                    continue
                }
                if count > 4096 {
                    report(.discardedNonJSON(count))
                    removeAll()
                }
                return nil
            }

            if let end = scan() {
                let candidate = Data(bytes[start...end])
                if validate(candidate) {
                    consume(end - start + 1)
                    return candidate
                }
                report(.discardedMalformedSegment(candidate.count))
                consume(1)
                continue
            }

            if let nl = firstNewline {
                let line = Data(bytes[start..<nl])
                if !line.isEmpty, !validate(line) {
                    consume(nl - start + 1)
                    report(.discardedMalformedLine(line.count))
                    continue
                }
            }
            if count > Self.largeBufferWarningThreshold {
                report(.largeBuffer(count))
            }
            return nil
        }
    }

    static func isJSONObjectOrArray(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return false }
        return object is [String: Any] || object is [Any]
    }

    // MARK: - Private

    private static func isWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A
    }

    private mutating func resetScan() {
        pos = start
        depth = 0
        inString = false
        escaped = false
        firstNewline = nil
    }

    private mutating func consume(_ n: Int) {
        start += n
        if start >= bytes.count {
            bytes.removeAll(keepingCapacity: true)
            start = 0
        } else if start >= Self.compactThreshold, start * 2 > bytes.count {
            bytes.removeSubrange(0..<start)
            start = 0
        }
        resetScan()
    }

    private func firstIndex(from i: Int, where match: (UInt8) -> Bool) -> Int? {
        var k = i
        while k < bytes.count {
            if match(bytes[k]) { return k }
            k += 1
        }
        return nil
    }

    /// Continues the bracket scan from `pos`. Returns the index of the byte that closes the message, if it has arrived.
    private mutating func scan() -> Int? {
        if pos < start { resetScan() }
        var i = pos, d = depth, s = inString, e = escaped, nl = firstNewline
        var found: Int?
        bytes.withUnsafeBufferPointer { b in
            let end = b.count
            while i < end {
                let byte = b[i]
                if byte == 0x0A, nl == nil { nl = i }
                if s {
                    if e {
                        e = false
                    } else if byte == 0x5C {
                        e = true
                    } else if byte == 0x22 {
                        s = false
                    }
                } else if byte == 0x22 {
                    s = true
                } else if byte == 0x7B || byte == 0x5B {
                    d += 1
                } else if byte == 0x7D || byte == 0x5D {
                    d -= 1
                    if d == 0 {
                        found = i
                        i += 1
                        break
                    }
                }
                i += 1
            }
        }
        pos = i
        depth = d
        inString = s
        escaped = e
        firstNewline = nl
        return found
    }
}
