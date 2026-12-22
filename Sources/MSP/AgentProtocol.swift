import Foundation

public enum AgentProtocolVersion {
    public static let major = 1
    public static let minor = 0
    public static var description: String { "\(major).\(minor)" }

    public static func major(of version: String) -> Int? {
        Int(version.split(separator: ".").first ?? "")
    }
}

public enum JSONRPCCode {
    public static let parseError = -32700
    public static let invalidRequest = -32600
    public static let methodNotFound = -32601
    public static let invalidParams = -32602
    public static let internalError = -32603
    public static let notPermitted = -32001
    public static let appRefusals = -32099 ... -32000
}

public struct AgentFailure: Error, Equatable, Sendable {
    public let code: Int
    public let reason: String
    public let message: String
    public var detail: String?
    public var candidates: [String]?

    public init(
        code: Int,
        reason: String,
        message: String,
        detail: String? = nil,
        candidates: [String]? = nil
    ) {
        self.code = code
        self.reason = reason
        self.message = message
        self.detail = detail
        self.candidates = candidates
    }

    public var rawValue: String { reason }

    public func with(detail: String) -> AgentFailure {
        var copy = self
        copy.detail = detail
        return copy
    }

    public func with(candidates: [String]) -> AgentFailure {
        var copy = self
        copy.candidates = candidates
        return copy
    }

    public var isRefusal: Bool {
        JSONRPCCode.appRefusals.contains(code)
    }

    public static let parseError = AgentFailure(code: JSONRPCCode.parseError, reason: "parse-error", message: "Parse error")
    public static let invalidRequest = AgentFailure(code: JSONRPCCode.invalidRequest, reason: "invalid-request", message: "Invalid Request")
    public static let methodNotFound = AgentFailure(code: JSONRPCCode.methodNotFound, reason: "method-not-found", message: "Method not found")
    public static let invalidParams = AgentFailure(code: JSONRPCCode.invalidParams, reason: "invalid-params", message: "Invalid params")
    public static let internalError = AgentFailure(code: JSONRPCCode.internalError, reason: "internal-error", message: "Internal error")
    public static let handlerUnavailable = AgentFailure(code: JSONRPCCode.internalError, reason: "handler-unavailable", message: "The request handlers are not installed yet")
    public static let unknownRequest = AgentFailure(code: JSONRPCCode.internalError, reason: "unknown-request", message: "Internal error")
    public static let notPermitted = AgentFailure(code: JSONRPCCode.notPermitted, reason: "not-permitted", message: "Not permitted")
}

extension Result where Success == Data, Failure == AgentFailure {
    public static func encoded<T: Encodable>(_ value: T) -> Result<Data, AgentFailure> {
        guard let data = JSONCoding.encode(value) else { return .failure(.unknownRequest) }
        return .success(data)
    }
}

