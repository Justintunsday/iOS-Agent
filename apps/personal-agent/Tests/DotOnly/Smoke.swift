import Foundation
import CryptoKit

@main
struct Smoke {
    @MainActor static func main() async throws {
        let session = DotSession()
        session.clearProfile()
        precondition(DotProfile.parse(Data(#"{"schema":"tutu.profile.v1","error":"profile_unavailable"}"#.utf8)) == nil)
        precondition((try? PortraitPack.unwrap(Data("TUTUPK1\0".utf8))) == nil)
        let url = CommandLine.arguments[1]
        func wait(_ check: () -> Bool) async throws {
            for _ in 0..<600 {
                if check() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            fatalError("fixture timeout")
        }
        for token in ["invalid", "expired", "fixture"] {
            session.configure(DotCredentials(endpoint: url, token: token))
            try await wait { !session.busy }
            precondition(session.connected == (token == "fixture"))
        }
        session.send("normal")
        try await wait { session.status == "progress" }
        try await wait { !session.busy }
        precondition(session.lines.map(\.text) == ["normal", "final"])
        try await wait { session.profile?.name == "Nova" }
        let payload = Data(Array("TUTUM02\0".utf8) + [6,0,0,0])
        let hash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let header = try JSONSerialization.data(withJSONObject: [
            "schema": "tutu.pack.v1", "compatibility": 3, "sdk": "0.24.0", "revision": hash,
            "sha256": hash, "length": payload.count, "color": "white",
            "appearance": ["shape": "diamond", "eyes": "dots", "accessories": [], "accessory_colors": [:]] as [String:Any]
        ] as [String:Any])
        var input = Data("TUTUPK1\0".utf8)
        withUnsafeBytes(of: UInt32(header.count).littleEndian) { input.append(contentsOf: $0) }
        input.append(header)
        input.append(payload)
        let (pack, body) = try PortraitPack.unwrap(input)
        precondition(pack!.matches(session.profile!) && body == payload)
        input[input.count - 1] ^= 1
        precondition((try? PortraitPack.unwrap(input)) == nil)
        session.sync()
        precondition(session.lines.count == 2)
        session.send("recover")
        try await wait { !session.busy }
        precondition(session.connected && session.lines.last?.text == "recovered")
        session.send("ordered")
        try await wait { !session.busy }
        precondition(!session.connected && session.pendingID == "ordered")
        session.reconnect()
        try await wait { !session.busy }
        precondition(session.lines.suffix(2).map(\.text) == ["ordered", "ordered final"])
        session.send("uncertain")
        try await wait { !session.busy }
        precondition(!session.connected && session.hasPending && session.pendingID == nil)
        session.reconnect()
        try await wait { !session.busy }
        precondition(session.lines.suffix(2).map(\.text) == ["uncertain", "final"])
        session.send("quiet")
        try await wait { !session.busy }
        precondition(session.lines.last?.text == "status final")
        session.send("limited")
        try await wait { session.status.contains("30 秒") }
        session.stop()
        precondition(session.canSend)
        session.send("remote")
        try await wait { !session.busy }
        precondition(session.status == "远端已取消")
        session.send("failed")
        try await wait { !session.busy }
        precondition(session.status == "请求失败或已过期")
        session.send("stop")
        try await wait { session.pendingID != nil }
        session.stop()
        try await Task.sleep(for: .milliseconds(300))
        precondition(session.canSend && session.lines.last?.text == "stop")
        print("Dot-only session fixture passed")
    }
}
