import Foundation

public enum JSONCoding {
    /// Sorted keys and bare slashes: the same object always becomes the
    /// same bytes, so a line can be framed and compared.
    static let wireOptions: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]

    public static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    /// Any JSON value from wire data; nil when the data is not JSON.
    static func jsonObject(from data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data)
    }

    /// The top-level object as a dictionary; nil when the data is not a JSON object.
    static func dictionary(from data: Data) -> [String: Any]? {
        jsonObject(from: data) as? [String: Any]
    }

    /// A JSON value back to bytes, with the wire options unless told otherwise.
    static func data(
        withJSONObject object: Any,
        options: JSONSerialization.WritingOptions = wireOptions
    ) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: options)
    }

    public static func prettyPrinted(_ data: Data) -> String {
        guard let object = jsonObject(from: data),
              let pretty = self.data(
                withJSONObject: object,
                options: JSONSerialization.WritingOptions.prettyPrinted.union(wireOptions)
              ),
              let text = String(data: pretty, encoding: .utf8)
        else {
            return String(data: data, encoding: .utf8) ?? ""
        }
        return text
    }
}

