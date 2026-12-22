import Foundation

public protocol RPCMethod: RawRepresentable, Hashable, Sendable where RawValue == String {
    static var ping: Self { get }
}

public protocol RPCParams: Codable, Equatable, Sendable {
    init()
}

public protocol RPCRequestConvertible: Sendable {
    var methodName: String { get }
    static var ping: Self { get }
    func encoded(id: JSONRPCID) -> Data?
    static func decode(line: Data) -> Result<(id: JSONRPCID?, request: Self), JSONRPCDecoder.Failure>
}

public struct RPCRequest<Method: RPCMethod, Params: RPCParams>: RPCRequestConvertible, Equatable {
    public let method: Method
    public var params: Params

    public init(method: Method, params: Params = Params()) {
        self.method = method
        self.params = params
    }

    public var methodName: String { method.rawValue }

    public static var ping: RPCRequest {
        RPCRequest(method: .ping)
    }

    public func encoded(id: JSONRPCID) -> Data? {
        var object: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id.anyValue,
            "method": method.rawValue,
        ]
        if let encoded = try? JSONEncoder().encode(params),
           let decoded = try? JSONSerialization.jsonObject(with: encoded) {
            object["params"] = decoded
        }
        guard let body = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return LineCodec.framed(body)
    }

    public static func decode(line: Data) -> Result<(id: JSONRPCID?, request: RPCRequest), JSONRPCDecoder.Failure> {
        switch JSONRPCDecoder.envelope(from: line) {
        case .failure(let refused):
            return .failure(refused)
        case .success(let envelope):
            guard let method = Method(rawValue: envelope.method) else {
                return .failure(JSONRPCDecoder.Failure(
                    id: envelope.id,
                    failure: .methodNotFound.with(detail: envelope.method)
                ))
            }
            var params = Params()
            if let raw = envelope.params {
                guard let named = raw as? [String: Any],
                      let data = try? JSONSerialization.data(withJSONObject: named),
                      let decoded = try? JSONDecoder().decode(Params.self, from: data)
                else {
                    return .failure(JSONRPCDecoder.Failure(
                        id: envelope.id,
                        failure: .invalidParams.with(detail: "params must be an object that \(method.rawValue) accepts")
                    ))
                }
                params = decoded
            }
            return .success((envelope.id, RPCRequest(method: method, params: params)))
        }
    }
}

