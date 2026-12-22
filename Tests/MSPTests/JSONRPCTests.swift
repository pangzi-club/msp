import Foundation
import Testing
@testable import MSP

struct JSONRPCTests {
    private func line(_ text: String) -> Data {
        Data(text.utf8)
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func refusal(_ text: String) -> (id: JSONRPCID?, failure: AgentFailure)? {
        if case .failure(let refused) = TestRequest.decode(line: line(text)) {
            return (refused.id, refused.failure)
        }
        return nil
    }

    private func decoded(_ text: String) throws -> (id: JSONRPCID?, request: TestRequest) {
        guard case .success(let value) = TestRequest.decode(line: line(text)) else {
            throw CocoaError(.fileReadUnknown)
        }
        return value
    }

    @Test func lineRoundTrip() throws {
        let body = line(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#)
        let framed = try #require(LineCodec.framed(body))
        #expect(framed.count == body.count + 1)
        #expect(framed.last == UInt8(ascii: "\n"))

        var buffer = framed
        #expect(LineCodec.popLines(from: &buffer) == [body])
        #expect(buffer.isEmpty)
    }

    @Test func lineReassembly() throws {
        let first = line("first")
        let second = line("second")
        let firstFramed = try #require(LineCodec.framed(first))
        let secondFramed = try #require(LineCodec.framed(second))

        var buffer = Data()
        #expect(LineCodec.popLines(from: &buffer).isEmpty)

        buffer.append(firstFramed.prefix(firstFramed.count - 1))
        #expect(LineCodec.popLines(from: &buffer).isEmpty)
        buffer.append(firstFramed.suffix(1))
        buffer.append(Data(" third\r\n\n".utf8))
        buffer.append(secondFramed)
        #expect(LineCodec.popLines(from: &buffer) == [first, line(" third"), second])
        #expect(buffer.isEmpty)
    }

    @Test func lineLengthGuard() {
        var buffer = Data(repeating: 0x61, count: LineCodec.maxLineLength + 1)
        #expect(LineCodec.popLines(from: &buffer).isEmpty)
        #expect(buffer.isEmpty)
        #expect(LineCodec.framed(Data(repeating: 0x61, count: LineCodec.maxLineLength + 1)) == nil)
    }

    @Test func framedGuards() {
        #expect(LineCodec.framed(Data("{\n}".utf8)) == nil)
        #expect(LineCodec.framed(Data()) == nil)
    }

    @Test func requestCoding() throws {
        let request = TestRequest(method: .echo, params: TestParams(text: "/tmp/Design", limit: 5))
        let encoded = try #require(request.encoded(id: 1))
        #expect(encoded.last == UInt8(ascii: "\n"))
        #expect(encoded.dropLast().contains(0x0A) == false)

        let dictionary = try object(Data(encoded.dropLast()))
        #expect(dictionary["jsonrpc"] as? String == "2.0")
        #expect(dictionary["id"] as? Int == 1)
        #expect(dictionary["method"] as? String == "echo")
        let params = try #require(dictionary["params"] as? [String: Any])
        #expect(params["text"] as? String == "/tmp/Design")
        #expect(params["limit"] as? Int == 5)

        guard case .success(let decoded) = TestRequest.decode(line: encoded) else {
            Issue.record("the encoded line should decode")
            return
        }
        #expect(decoded.id == 1)
        #expect(decoded.request == request)
    }

    @Test func absentParamsDecodeToTheEmptyParams() throws {
        let ping = try #require(TestRequest.ping.encoded(id: 2))
        let dictionary = try object(Data(ping.dropLast()))
        let params = try #require(dictionary["params"] as? [String: Any])
        #expect(params.isEmpty)
        #expect(try decoded(#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#).request == TestRequest.ping)
    }

    @Test func ids() throws {
        #expect(try decoded(#"{"jsonrpc":"2.0","id":"abc","method":"ping"}"#).id == .string("abc"))
        #expect(try decoded(#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#).id == .null)
        #expect(try decoded(#"{"jsonrpc":"2.0","id":7,"method":"ping"}"#).id == 7)
        #expect(try decoded(#"{"jsonrpc":"2.0","method":"ping"}"#).id == nil)
    }

    @Test func malformedLines() {
        var refused = refusal("not json")
        #expect(refused?.id == nil)
        #expect(refused?.failure == .parseError)

        refused = refusal(#"{"jsonrpc":"1.0","id":7,"method":"ping"}"#)
        #expect(refused?.id == 7)
        #expect(refused?.failure.code == JSONRPCCode.invalidRequest)
        #expect(refusal(#"{"jsonrpc":"2.0","id":1}"#)?.failure.code == JSONRPCCode.invalidRequest)
        #expect(refusal(#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#)?.failure.code == JSONRPCCode.invalidRequest)
        #expect(refusal(#"{"jsonrpc":"2.0","id":true,"method":"ping"}"#)?.failure.code == JSONRPCCode.invalidRequest)

        refused = refusal(#"{"jsonrpc":"2.0","id":3,"method":"agentSnapshot"}"#)
        #expect(refused?.failure.code == JSONRPCCode.methodNotFound)
        #expect(refused?.failure.detail == "agentSnapshot")

        #expect(refusal(#"{"jsonrpc":"2.0","id":4,"method":"echo","params":{"limit":"many"}}"#)?.failure.code == JSONRPCCode.invalidParams)
        #expect(refusal(#"{"jsonrpc":"2.0","id":4,"method":"echo","params":[1]}"#)?.failure.code == JSONRPCCode.invalidParams)
    }

    @Test func responseCoding() throws {
        let payload = Data(#"{"appVersion":"1.0","protocolVersion":"1.0","pid":42}"#.utf8)
        let body = try #require(JSONRPCResponse.result(payload, id: 1))
        #expect(body.contains(0x0A) == false)
        guard case .result(let data) = JSONRPCDecoder.outcome(from: body, id: 1) else {
            Issue.record("the response should carry the result")
            return
        }
        #expect(JSONCoding.decode(HelloReply.self, from: data)?.pid == 42)
        #expect(JSONRPCDecoder.outcome(from: body, id: 2) == .other)
        #expect(JSONRPCDecoder.outcome(from: line(#"{"jsonrpc":"2.0","id":1}"#), id: 1) == .failure(.internalError.with(detail: "the response carries neither result nor error")))

        let failure = AgentFailure(code: -32003, reason: "ambiguous-folder", message: "Several folders share that name")
            .with(candidates: ["/a", "/b"])
        let errorBody = try #require(JSONRPCResponse.error(failure, id: .string("x")))
        guard case .failure(let decoded) = JSONRPCDecoder.outcome(from: errorBody, id: .string("x")) else {
            Issue.record("the response should carry the error")
            return
        }
        #expect(decoded == failure)
        #expect(failure.isRefusal)

        let parse = try object(try #require(JSONRPCResponse.error(.parseError, id: nil)))
        #expect(parse["id"] is NSNull)
        #expect((parse["error"] as? [String: Any])?["code"] as? Int == JSONRPCCode.parseError)
    }

    @Test func failureConstants() {
        #expect(AgentFailure.notPermitted.rawValue == "not-permitted")
        #expect(AgentFailure.notPermitted.code == JSONRPCCode.notPermitted)
        #expect(AgentFailure.notPermitted.isRefusal)
        #expect(AgentFailure.invalidParams.code == -32602)
        #expect(AgentFailure.methodNotFound.isRefusal == false)
        #expect(AgentFailure.handlerUnavailable == AgentFailure(code: -32603, reason: "handler-unavailable", message: "The request handlers are not installed yet"))
        #expect(AgentProtocolVersion.major(of: "1.0") == 1)
        #expect(AgentProtocolVersion.major(of: "2.3") == 2)
        #expect(AgentProtocolVersion.major(of: "junk") == nil)
    }

    @Test func encodedResult() throws {
        let result: Result<Data, AgentFailure> = .encoded(EchoReply(text: "hi", limit: nil))
        let data = try result.get()
        #expect(JSONCoding.decode(EchoReply.self, from: data) == EchoReply(text: "hi", limit: nil))

        struct Broken: Encodable {
            let value = Double.nan
        }
        let failed: Result<Data, AgentFailure> = .encoded(Broken())
        #expect(try failed.getError() == .unknownRequest)
    }

    @Test func helloDecodesWithOnlyAProtocolVersion() {
        let minimal = JSONCoding.decode(Hello.self, from: Data(#"{"protocolVersion":"9.9"}"#.utf8))
        #expect(minimal == Hello(appVersion: nil, protocolVersion: "9.9", pid: nil))
        let full = JSONCoding.decode(Hello.self, from: Data(#"{"appVersion":"0.1","protocolVersion":"1.0","pid":4}"#.utf8))
        #expect(full == Hello(appVersion: "0.1", protocolVersion: "1.0", pid: 4))
    }
}

private extension Result {
    func getError() throws -> Failure {
        if case .failure(let error) = self { return error }
        throw CocoaError(.fileReadUnknown)
    }
}

