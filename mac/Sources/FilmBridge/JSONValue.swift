// Ported from Negs (macos/Sources/NegsApp/Parameters.swift, commit 8cff4c2).
// Copyright © 2026 Noah Haasis. GPL-3.0-only.
// Changes: dropped `restoring`; added `contains(path:)`, `int` and `object`.
import Foundation

/// The helper's JSON, untyped. Its params tree is large and versioned by Negs,
/// so we keep it as JSON and override only the fields our look owns.
enum JSONValue: Codable, Equatable, Sendable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(Double), bool(Bool), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    /// Dotted path access: `params["camera.exposure_compensation_ev"]`.
    subscript(_ path: String) -> JSONValue {
        get { value(at: path.split(separator: ".").map(String.init)[...]) }
        set { set(newValue, at: path.split(separator: ".").map(String.init)[...]) }
    }

    /// The helper silently ignores unknown fields, so every path we write must be checked against its defaults.
    func contains(path: String) -> Bool {
        var node = self
        for key in path.split(separator: ".").map(String.init) {
            guard case .object(let values) = node, let child = values[key] else { return false }
            node = child
        }
        return true
    }

    private func value(at path: ArraySlice<String>) -> JSONValue {
        guard let key = path.first else { return self }
        switch self {
        case .object(let values): return values[key]?.value(at: path.dropFirst()) ?? .null
        case .array(let values):
            guard let i = Int(key), values.indices.contains(i) else { return .null }
            return values[i].value(at: path.dropFirst())
        default: return .null
        }
    }

    private mutating func set(_ value: JSONValue, at path: ArraySlice<String>) {
        guard let key = path.first else { self = value; return }
        switch self {
        case .object(var values):
            var child = values[key] ?? .object([:])
            child.set(value, at: path.dropFirst()); values[key] = child; self = .object(values)
        case .array(var values):
            guard let i = Int(key), values.indices.contains(i) else { return }
            values[i].set(value, at: path.dropFirst()); self = .array(values)
        default: break
        }
    }

    var double: Double { if case .number(let v) = self { return v }; return 0 }
    var int: Int { Int(double) }
    var bool: Bool { if case .bool(let v) = self { return v }; return false }
    var string: String { if case .string(let v) = self { return v }; return "" }
    var array: [JSONValue] { if case .array(let v) = self { return v }; return [] }
    var object: [String: JSONValue] { if case .object(let v) = self { return v }; return [:] }
}
