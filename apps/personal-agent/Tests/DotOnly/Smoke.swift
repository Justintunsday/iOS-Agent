import Foundation
import CryptoKit

@main
struct Smoke {
    @MainActor static func main() async throws {
        let session = DotSession(receiptURL: nil)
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
        let credentials = DotCredentials(endpoint: url, token: "fixture")
        if CommandLine.arguments.count == 4 {
            let file = URL(fileURLWithPath: CommandLine.arguments[3])
            let relaunched = DotSession(receiptURL: file)
            switch CommandLine.arguments[2] {
            case "seed":
                UserDefaults.standard.set(Date().timeIntervalSince1970 + 150, forKey: "portraitRetry")
                relaunched.configure(credentials)
                try await wait { relaunched.canSend }
                relaunched.send("only in memory")
                try await wait { relaunched.status == "before restart" }
                precondition(relaunched.pendingID == "receipt-1")
                // Leave the worker suspended. The process exits without stop().
            case "recover":
                relaunched.configure(credentials)
                precondition(relaunched.recoveryAvailable && !relaunched.busy && !relaunched.canSend)
                relaunched.reconnect()
                precondition(!relaunched.busy && relaunched.lines.isEmpty)
                relaunched.restore()
                try await wait { !relaunched.busy }
                precondition(relaunched.pendingID == "receipt-1" && !relaunched.connected)
                relaunched.reconnect()
                try await wait { !relaunched.busy }
                precondition(relaunched.lines.map(\.text) == ["after restart"])
                precondition(!FileManager.default.fileExists(atPath: file.path))
            default:
                func seed() throws { try PendingReceipt.write("receipt-1", to: file, account: credentials) }
                try seed()
                relaunched.configure(credentials)
                precondition(relaunched.recoveryAvailable)
                relaunched.discardRecovery()
                precondition(!FileManager.default.fileExists(atPath: file.path))
                try seed()
                let cancelled = DotSession(receiptURL: file)
                cancelled.configure(credentials)
                cancelled.restore()
                cancelled.stop()
                precondition(!FileManager.default.fileExists(atPath: file.path))
                for other in [DotCredentials(endpoint: url, token: "other"), DotCredentials(endpoint: url+"/other", token: "fixture")] {
                    try seed()
                    let found = try PendingReceipt.read(file, account: other)
                    precondition(found == nil)
                }
                try seed()
                let foreign = try PendingReceipt.read(file, account: credentials, channel: "other")
                precondition(foreign == nil)
                try seed()
                let expired = try PendingReceipt.read(file, account: credentials, now: Date().addingTimeInterval(86401))
                precondition(expired == nil)
                try Data("bad".utf8).write(to: file)
                let corrupt = try PendingReceipt.read(file, account: credentials)
                precondition(corrupt == nil)
            }
            return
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
