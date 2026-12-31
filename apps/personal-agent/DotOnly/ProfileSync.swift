import Foundation
import CryptoKit

struct Look: Codable, Equatable, Sendable {
    let shape, eyes, eyewear, texture: String?
    let accessories: [String]
    let accessory_colors: [String:String]

    func valid(_ color: String?) -> Bool {
        let ids = [color, shape, eyes, eyewear, texture].compactMap { $0 } + accessories + Array(accessory_colors.values)
        return accessories.count <= 12 && Set(accessories).count == accessories.count &&
            Set(accessory_colors.keys).isSubset(of: Set(accessories)) &&
            ids.allSatisfy { !$0.isEmpty && $0.utf8.count <= 64 && $0.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45
            }}
    }
}

struct DotProfile: Codable, Equatable, Sendable {
    let schema, name: String
    let color: String?
    let appearance: Look

    static func parse(_ data: Data) -> Self? {
        guard data.count <= 4096,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              Set(object.keys) == ["schema","name","color","appearance"],
              let look = object["appearance"] as? [String:Any],
              Set(look.keys) == ["shape","eyes","eyewear","texture","accessories","accessory_colors"],
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.schema == "tutu.profile.v1", value.appearance.valid(value.color),
              !value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.name.utf8.count <= 96, value.name.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        return value
    }
}

struct PortraitPack: Decodable, Sendable {
    let schema, sdk, revision, sha256, color: String
    let length, compatibility: Int
    let appearance: Look

    func matches(_ profile: DotProfile) -> Bool {
        profile.color == color && profile.appearance == appearance
    }

    static func unwrap(_ bytes: Data) throws -> (PortraitPack?, Data) {
        guard bytes.starts(with: "TUTUPK1\0".utf8) else { return (nil, bytes) }
        let invalid = CocoaError(.fileReadCorruptFile)
        guard bytes.count >= 12, bytes.count <= 1_200_000 else { throw invalid }
        let end = 12 + bytes.dropFirst(8).prefix(4).reversed().reduce(0) { $0*256 + Int($1) }
        guard end <= 4108, end < bytes.count else { throw invalid }
        let pack = try JSONDecoder().decode(Self.self, from: bytes.subdata(in: 12..<end))
        let payload = bytes.subdata(in: end..<bytes.count)
        guard pack.schema == "tutu.pack.v1", pack.compatibility == 3, pack.sdk == "0.24.0",
              pack.revision.count == 64, pack.revision.allSatisfy({ $0.isHexDigit }),
              pack.length == payload.count, pack.appearance.valid(pack.color),
              payload.starts(with: Array("TUTUM02\0".utf8) + [6,0,0,0]),
              SHA256.hash(data: payload).map({ String(format: "%02x", $0) }).joined() == pack.sha256
        else { throw invalid }
        return (pack, payload)
    }
}
