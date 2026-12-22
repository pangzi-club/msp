import Foundation

public enum JSONRPCID: Equatable, Sendable {
    case number(Int)
    case string(String)
    case null

    public init?(_ any: Any) {
        switch any {
        case let number as NSNumber:
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let value = number.doubleValue
            guard value.isFinite, value == value.rounded(.towardZero), abs(value) < 9_000_000_000_000_000 else {
                return nil
            }
            self = .number(Int(value))
        case let string as String:
            self = .string(string)
        case is NSNull:
            self = .null
        default:
            return nil
        }
    }

    public var anyValue: Any {
        switch self {
        case .number(let value): return NSNumber(value: value)
        case .string(let value): return value
        case .null: return NSNull()
        }
    }
}

extension JSONRPCID: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) {
        self = .number(value)
    }
}

public enum JSONRPCDecoder {
    public struct Failure: Error, Equatable, Sendable {
        public let id: JSONRPCID?
        public let failure: AgentFailure

        public init(id: JSONRPCID?, failure: AgentFailure) {
            self.id = id
            self.failure = failure
        }
    }

    public struct Envelope {
        public let id: JSONRPCID?
        public let method: String
        public let params: Any?
    }

    public enum Outcome: Equatable {
        case other
        case result(Data)
        case failure(AgentFailure)
    }

    public static func envelope(from line: Data) -> Result<Envelope, Failure> {
        func refused(_ id: JSONRPCID?, _ failure: AgentFailure) -> Failure {
            Failure(id: id, failure: failure)
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: line) else {
            return .failure(refused(nil, .parseError))
        }
        guard let dictionary = parsed as? [String: Any] else {
            return .failure(refused(nil, .invalidRequest.with(detail: "a request must be an object")))
        }
        var id: JSONRPCID?
        if let raw = dictionary["id"] {
            guard let parsed = JSONRPCID(raw) else {
                return .failure(refused(nil, .invalidRequest.with(detail: "id must be a number, a string or null")))
            }
            id = parsed
        }
        guard dictionary["jsonrpc"] as? String == "2.0" else {
            return .failure(refused(id, .invalidRequest.with(detail: "jsonrpc must be \"2.0\"")))
        }
        guard let method = dictionary["method"] as? String, !method.isEmpty else {
            return .failure(refused(id, .invalidRequest.with(detail: "method must be a non-empty string")))
        }
        let params = dictionary["params"]
        return .success(Envelope(id: id, method: method, params: params is NSNull ? nil : params))
    }

    public static func outcome(from line: Data, id expected: JSONRPCID) -> Outcome {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let raw = object["id"], let id = JSONRPCID(raw), id == expected else {
            return .other
        }
        if let error = object["error"] as? [String: Any] {
            return .failure(failure(from: error))
        }
        guard let result = object["result"],
              let data = try? JSONSerialization.data(withJSONObject: result) else {
            return .failure(.internalError.with(detail: "the response carries neither result nor error"))
        }
        return .result(data)
    }

    public static func failure(from error: [String: Any]) -> AgentFailure {
        let data = error["data"] as? [String: Any]
        return AgentFailure(
            code: (error["code"] as? Int) ?? JSONRPCCode.internalError,
            reason: (data?["reason"] as? String) ?? "rpc-error",
            message: (error["message"] as? String) ?? "Internal error",
            detail: data?["detail"] as? String,
            candidates: data?["candidates"] as? [String]
        )
    }
}

enum JSONRPCResponse {
    static func result(_ payload: Data, id: JSONRPCID?) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) else { return nil }
        return encode([
            "jsonrpc": "2.0",
            "id": (id ?? .null).anyValue,
            "result": object,
        ])
    }

    static func error(_ failure: AgentFailure, id: JSONRPCID?) -> Data? {
        var data: [String: Any] = ["reason": failure.reason]
        if let detail = failure.detail { data["detail"] = detail }
        if let candidates = failure.candidates { data["candidates"] = candidates }
        return encode([
            "jsonrpc": "2.0",
            "id": (id ?? .null).anyValue,
            "error": ["code": failure.code, "message": failure.message, "data": data],
        ])
    }

    private static func encode(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

public enum LineCodec {
    public static let maxLineLength = 4 * 1024 * 1024

    private static let newline = UInt8(ascii: "\n")
    private static let carriageReturn = UInt8(ascii: "\r")

    public static func framed(_ body: Data) -> Data? {
        guard !body.isEmpty, body.count <= maxLineLength, !body.contains(newline) else { return nil }
        var data = body
        data.append(newline)
        return data
    }

    public static func popLines(from buffer: inout Data) -> [Data] {
        var lines: [Data] = []
        while let index = buffer.firstIndex(of: newline) {
            var line = Data(buffer[buffer.startIndex..<index])
            buffer.removeSubrange(buffer.startIndex...index)
            if line.last == carriageReturn { line.removeLast() }
            if !line.isEmpty { lines.append(line) }
        }
        if buffer.count > maxLineLength {
            buffer.removeAll()
        }
        return lines
    }
}

