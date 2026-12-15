import Foundation
import SQLite3

/// Per-step execution telemetry decoded from Antigravity's local read-only SQLite conversation metadata
/// (`~/.gemini/antigravity*/conversations/<conversation-id>.db`, `steps.metadata` unencrypted protobuf wire layout).
public struct AntigravityStepTelemetry: Hashable, Sendable {
    public var stepIndex: Int
    public var stepType: Int?
    public var stepStatus: Int?
    public var startAt: Date?
    public var ttftSeconds: Double?
    public var durationSeconds: Double?
    public var modelEnumId: Int?
    public var responseId: String?
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var cacheWriteTokens: Int?
    public var cacheReadTokens: Int?
    public var reasoningTokens: Int?
    public var textTokens: Int?

    public var hasTokenUsage: Bool {
        (inputTokens ?? 0) > 0
            || (outputTokens ?? 0) > 0
            || (cacheReadTokens ?? 0) > 0
            || (cacheWriteTokens ?? 0) > 0
    }

    public init(
        stepIndex: Int,
        stepType: Int? = nil,
        stepStatus: Int? = nil,
        startAt: Date? = nil,
        ttftSeconds: Double? = nil,
        durationSeconds: Double? = nil,
        modelEnumId: Int? = nil,
        responseId: String? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        cacheWriteTokens: Int? = nil,
        cacheReadTokens: Int? = nil,
        reasoningTokens: Int? = nil,
        textTokens: Int? = nil
    ) {
        self.stepIndex = stepIndex
        self.stepType = stepType
        self.stepStatus = stepStatus
        self.startAt = startAt
        self.ttftSeconds = ttftSeconds
        self.durationSeconds = durationSeconds
        self.modelEnumId = modelEnumId
        self.responseId = responseId
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.cacheReadTokens = cacheReadTokens
        self.reasoningTokens = reasoningTokens
        self.textTokens = textTokens
    }
}

public enum AntigravityTelemetryReader {
    /// Resolves sibling `conversations/<conversation-id>.db` from a brain transcript path like
    /// `<root>/brain/<conversation-id>/.system_generated/logs/transcript_full.jsonl`.
    public static func siblingDatabasePath(forTranscriptPath transcriptPath: String, conversationId: String) -> String? {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: transcriptPath)
        // Walk up until we find a directory named "brain"
        var cursor = url.deletingLastPathComponent()
        for _ in 0..<6 {
            if cursor.lastPathComponent == "brain" {
                let root = cursor.deletingLastPathComponent()
                let candidate = root
                    .appendingPathComponent("conversations", isDirectory: true)
                    .appendingPathComponent("\(conversationId).db")
                    .path
                if fm.fileExists(atPath: candidate) {
                    return candidate
                }
                break
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        return nil
    }

    /// Reads per-step telemetry from a local Antigravity conversation SQLite database strictly read-only.
    public static func readStepTelemetry(databasePath: String) -> [Int: AntigravityStepTelemetry] {
        guard FileManager.default.fileExists(atPath: databasePath) else { return [:] }

        if let map = queryDatabase(path: databasePath, immutable: false) {
            return map
        }
        if let map = queryDatabase(path: databasePath, immutable: true) {
            return map
        }
        return [:]
    }

    private static func queryDatabase(path: String, immutable: Bool) -> [Int: AntigravityStepTelemetry]? {
        var encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        encoded = encoded.replacingOccurrences(of: "?", with: "%3F").replacingOccurrences(of: "#", with: "%23")
        let uri = immutable ? "file:\(encoded)?mode=ro&immutable=1" : "file:\(encoded)?mode=ro"

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 150)

        var stmt: OpaquePointer?
        let hasStepTypeCols: Bool
        let fullSQL = "SELECT idx, metadata, step_type, status FROM steps WHERE metadata IS NOT NULL ORDER BY idx"
        let legacySQL = "SELECT idx, metadata FROM steps WHERE metadata IS NOT NULL ORDER BY idx"
        if sqlite3_prepare_v2(db, fullSQL, -1, &stmt, nil) == SQLITE_OK, stmt != nil {
            hasStepTypeCols = true
        } else if sqlite3_prepare_v2(db, legacySQL, -1, &stmt, nil) == SQLITE_OK, stmt != nil {
            hasStepTypeCols = false
        } else {
            return nil
        }

        var results: [Int: AntigravityStepTelemetry] = [:]
        var stepRC = sqlite3_step(stmt)
        while stepRC == SQLITE_ROW {
            let idx = Int(sqlite3_column_int64(stmt, 0))
            if let bytes = sqlite3_column_blob(stmt, 1) {
                let length = Int(sqlite3_column_bytes(stmt, 1))
                if length > 0 {
                    let stepType: Int? = (hasStepTypeCols && sqlite3_column_type(stmt, 2) != SQLITE_NULL)
                        ? Int(sqlite3_column_int64(stmt, 2))
                        : nil
                    let stepStatus: Int? = (hasStepTypeCols && sqlite3_column_type(stmt, 3) != SQLITE_NULL)
                        ? Int(sqlite3_column_int64(stmt, 3))
                        : nil
                    let blob = Data(bytes: bytes, count: length)
                    if let decoded = decodeStepMetadata(blob, stepIndex: idx, stepType: stepType, stepStatus: stepStatus) {
                        results[idx] = decoded
                    }
                }
            }
            stepRC = sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        // Propagate SQLITE_BUSY / SQLITE_LOCKED / I/O errors as `nil` so `readStepTelemetry` falls back to `immutable=1`
        guard stepRC == SQLITE_DONE else {
            return nil
        }

        // Optional fallback enrichment from `gen_metadata` (fields 1.11 = TTFT duration, 1.12 = stream decode duration)
        var genStmt: OpaquePointer?
        let genSQL = "SELECT idx, data FROM gen_metadata WHERE data IS NOT NULL ORDER BY idx"
        if sqlite3_prepare_v2(db, genSQL, -1, &genStmt, nil) == SQLITE_OK, let genStmt {
            defer { sqlite3_finalize(genStmt) }
            while sqlite3_step(genStmt) == SQLITE_ROW {
                let idx = Int(sqlite3_column_int64(genStmt, 0))
                guard let bytes = sqlite3_column_blob(genStmt, 1) else { continue }
                let length = Int(sqlite3_column_bytes(genStmt, 1))
                guard length > 0 else { continue }
                let blob = Data(bytes: bytes, count: length)
                if let (ttft, decode) = decodeGenMetadataTimings(blob) {
                    var existing = results[idx] ?? AntigravityStepTelemetry(stepIndex: idx)
                    // Avoid stamping planner timings onto non-streaming background steps (e.g. step_type 23 compaction)
                    guard existing.stepType == nil || existing.stepType == 15 else { continue }
                    if existing.ttftSeconds == nil, let ttft {
                        existing.ttftSeconds = ttft
                    }
                    if existing.durationSeconds == nil, let t = existing.ttftSeconds ?? ttft, let dec = decode {
                        let total = t + dec
                        if total >= 0.05 && total <= 600 {
                            existing.durationSeconds = total
                        }
                    }
                    results[idx] = existing
                }
            }
        }

        return results
    }

    /// Decodes optional TTFT (`field 1 -> field 11`) and streaming duration (`field 1 -> field 12`) from `gen_metadata.data`.
    public static func decodeGenMetadataTimings(_ data: Data) -> (ttft: Double?, decode: Double?)? {
        var ttft: Double? = nil
        var decode: Double? = nil

        var outer = ProtobufCursor(data: data)
        while outer.hasMore {
            guard let (fieldNumber, wireType) = outer.readTag() else { break }
            if fieldNumber == 1 && wireType == 2, let sub = outer.readLengthDelimited() {
                var inner = ProtobufCursor(data: sub)
                while inner.hasMore {
                    guard let (iField, iWire) = inner.readTag() else { break }
                    if (iField == 11 || iField == 12) && iWire == 2, let durBlob = inner.readLengthDelimited() {
                        if let sec = decodeProtobufDuration(durBlob) {
                            if iField == 11 && sec >= 0.05 && sec <= 300 {
                                ttft = sec
                            } else if iField == 12 && sec >= 0.01 && sec <= 600 {
                                decode = sec
                            }
                        }
                    } else if (iField == 11 || iField == 12) && iWire == 0, let msRaw = inner.readVarint() {
                        let sec = Double(msRaw) / 1000.0
                        if iField == 11 && sec >= 0.05 && sec <= 300 {
                            ttft = sec
                        } else if iField == 12 && sec >= 0.01 && sec <= 600 {
                            decode = sec
                        }
                    } else {
                        if !inner.skipField(wireType: iWire) { break }
                    }
                }
            } else {
                if !outer.skipField(wireType: wireType) { break }
            }
        }

        guard ttft != nil || decode != nil else { return nil }
        return (ttft, decode)
    }

    /// Decodes `google.protobuf.Duration` (`int64 seconds = 1; int32 nanos = 2;`) to seconds.
    private static func decodeProtobufDuration(_ data: Data) -> Double? {
        var seconds: Int64 = 0
        var nanos: Int64 = 0
        var sawField = false
        var cursor = ProtobufCursor(data: data)
        while cursor.hasMore {
            guard let (fieldNumber, wireType) = cursor.readTag() else { break }
            if wireType == 0, let v = cursor.readVarint() {
                switch fieldNumber {
                case 1:
                    seconds = Int64(bitPattern: v)
                    sawField = true
                case 2:
                    nanos = Int64(bitPattern: v)
                    sawField = true
                default:
                    break
                }
            } else {
                if !cursor.skipField(wireType: wireType) { break }
            }
        }
        guard sawField, seconds >= 0, seconds <= 600 else { return nil }
        let clampedNanos = max(0, min(999_999_999, nanos))
        return Double(seconds) + Double(clampedNanos) / 1_000_000_000.0
    }

    /// Decodes an unencrypted `steps.metadata` protobuf message:
    /// - Field 1: `google.protobuf.Timestamp` step start time (`c.at`)
    /// - Field 6: `google.protobuf.Timestamp` first streamed chunk (`first`), TTFT = `first - c.at`
    /// - Field 7: `google.protobuf.Timestamp` last streamed chunk (`end`), duration = `end - c.at`
    /// - Field 9: Usage submessage (1=modelEnumId, 2=input, 3=output, 4=cacheWrite, 5=cacheRead, 7/11/12=responseId, 9=reasoning, 10=text)
    /// - Field 35: Fallback responseId string
    public static func decodeStepMetadata(
        _ data: Data,
        stepIndex: Int,
        stepType: Int? = nil,
        stepStatus: Int? = nil
    ) -> AntigravityStepTelemetry? {
        var startSec: Double? = nil
        var firstSec: Double? = nil
        var endSec: Double? = nil
        var modelEnumId: Int? = nil
        var responseId: String? = nil
        var fallbackResponseId: String? = nil
        var inputTokens: Int? = nil
        var outputTokens: Int? = nil
        var cacheWriteTokens: Int? = nil
        var cacheReadTokens: Int? = nil
        var reasoningTokens: Int? = nil
        var textTokens: Int? = nil

        var cursor = ProtobufCursor(data: data)
        outer: while cursor.hasMore {
            guard let (fieldNumber, wireType) = cursor.readTag() else { break }
            switch (fieldNumber, wireType) {
            case (1, 2):
                guard let sub = cursor.readLengthDelimited() else { break outer }
                startSec = decodeProtobufTimestamp(sub)
            case (6, 2):
                guard let sub = cursor.readLengthDelimited() else { break outer }
                firstSec = decodeProtobufTimestamp(sub)
            case (7, 2):
                guard let sub = cursor.readLengthDelimited() else { break outer }
                endSec = decodeProtobufTimestamp(sub)
            case (9, 2):
                guard let sub = cursor.readLengthDelimited() else { break outer }
                var u = ProtobufCursor(data: sub)
                while u.hasMore {
                    guard let (uField, uWire) = u.readTag() else { break }
                    if uWire == 0, let val = u.readVarint() {
                        let iv = Int(truncatingIfNeeded: val)
                        switch uField {
                        case 1:
                            if iv > 0 { modelEnumId = iv }
                        case 2: inputTokens = max(0, iv)
                        case 3: outputTokens = max(0, iv)
                        case 4: cacheWriteTokens = max(0, iv)
                        case 5: cacheReadTokens = max(0, iv)
                        case 9: reasoningTokens = max(0, iv)
                        case 10: textTokens = max(0, iv)
                        default: break
                        }
                    } else if uWire == 2, let sData = u.readLengthDelimited() {
                        if uField == 7, let rid = decodeResponseIdString(sData) {
                            responseId = rid
                        } else if (uField == 11 || uField == 12), fallbackResponseId == nil, let rid = decodeResponseIdString(sData) {
                            fallbackResponseId = rid
                        }
                    } else {
                        if !u.skipField(wireType: uWire) { break }
                    }
                }
            case (35, 2):
                guard let sData = cursor.readLengthDelimited() else { break outer }
                if fallbackResponseId == nil, let rid = decodeResponseIdString(sData) {
                    fallbackResponseId = rid
                }
            default:
                if !cursor.skipField(wireType: wireType) {
                    break outer
                }
            }
        }

        let resolvedResponseId = responseId ?? fallbackResponseId

        var ttft: Double? = nil
        var duration: Double? = nil
        if let s = startSec {
            if let f = firstSec {
                let d = f - s
                if d >= 0.05 && d <= 300 {
                    ttft = d
                }
            }
            if let e = endSec {
                let d = e - s
                if d >= 0.05 && d <= 600 {
                    duration = d
                }
            }
            if let t = ttft, let dur = duration, dur < t {
                duration = t
            }
        }

        let hasUseful = ttft != nil
            || duration != nil
            || resolvedResponseId != nil
            || reasoningTokens != nil
            || inputTokens != nil
            || outputTokens != nil
            || cacheReadTokens != nil
        guard hasUseful else { return nil }

        return AntigravityStepTelemetry(
            stepIndex: stepIndex,
            stepType: stepType,
            stepStatus: stepStatus,
            startAt: startSec.map { Date(timeIntervalSince1970: $0) },
            ttftSeconds: ttft,
            durationSeconds: duration,
            modelEnumId: modelEnumId,
            responseId: resolvedResponseId,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheWriteTokens: cacheWriteTokens,
            cacheReadTokens: cacheReadTokens,
            reasoningTokens: reasoningTokens,
            textTokens: textTokens
        )
    }

    private static func decodeResponseIdString(_ data: Data) -> String? {
        guard data.count >= 4, data.count <= 128,
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4,
              trimmed.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 33 && $0.value <= 126 }) else {
            return nil
        }
        return trimmed
    }

    /// Decodes `google.protobuf.Timestamp` (`int64 seconds = 1; int32 nanos = 2;`) to Unix epoch seconds.
    private static func decodeProtobufTimestamp(_ data: Data) -> Double? {
        var seconds: Int64? = nil
        var nanos: Int64 = 0
        var cursor = ProtobufCursor(data: data)
        while cursor.hasMore {
            guard let (fieldNumber, wireType) = cursor.readTag() else { break }
            if wireType == 0, let v = cursor.readVarint() {
                switch fieldNumber {
                case 1: seconds = Int64(bitPattern: v)
                case 2: nanos = Int64(bitPattern: v)
                default: break
                }
            } else {
                if !cursor.skipField(wireType: wireType) { break }
            }
        }
        guard let sec = seconds, sec > 1_577_836_800 && sec < 4_102_444_800 else {
            return nil
        }
        let clampedNanos = max(0, min(999_999_999, nanos))
        return Double(sec) + Double(clampedNanos) / 1_000_000_000.0
    }
}

/// Minimal zero-dependency protobuf wire-format reader (supports varint, 64-bit, length-delimited, 32-bit).
private struct ProtobufCursor {
    private let bytes: [UInt8]
    private var offset: Int = 0

    init(data: Data) {
        self.bytes = [UInt8](data)
    }

    var hasMore: Bool { offset < bytes.count }

    mutating func readTag() -> (fieldNumber: Int, wireType: UInt8)? {
        guard let raw = readVarint(), raw > 0 else { return nil }
        let wireType = UInt8(raw & 0x07)
        let fieldNumber = Int(raw >> 3)
        guard fieldNumber > 0 else { return nil }
        return (fieldNumber, wireType)
    }

    mutating func readVarint() -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let b = bytes[offset]
            offset += 1
            result |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 {
                return result
            }
            shift += 7
            if shift >= 64 { return nil }
        }
        return nil
    }

    mutating func readLengthDelimited() -> Data? {
        guard let lenRaw = readVarint() else { return nil }
        guard offset <= bytes.count, lenRaw <= UInt64(bytes.count - offset) else { return nil }
        let len = Int(lenRaw)
        let slice = Data(bytes[offset..<(offset + len)])
        offset += len
        return slice
    }

    mutating func skipField(wireType: UInt8) -> Bool {
        switch wireType {
        case 0:
            return readVarint() != nil
        case 1:
            guard offset + 8 <= bytes.count else { return false }
            offset += 8
            return true
        case 2:
            return readLengthDelimited() != nil
        case 5:
            guard offset + 4 <= bytes.count else { return false }
            offset += 4
            return true
        default:
            return false
        }
    }
}
