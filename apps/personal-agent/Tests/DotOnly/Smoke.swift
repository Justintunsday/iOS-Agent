import Foundation

@main
struct Smoke {
    @MainActor static func main() async throws {
        let session = DotSession()
        session.clearProfile()
        precondition(DotProfile.parse(Data(#"{"schema":"tutu.profile.v1","error":"profile_unavailable"}"#.utf8)) == nil)
        precondition((try? PortraitPack.unwrap(Data("TUTUPK1\0".utf8))) == nil)
        let url = CommandLine.arguments[1]
        func wait(_ check: () -> Bool) async throws {
            for _ in 0..<300 {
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
        session.sync()
        precondition(session.lines.count == 2)
        session.send("recover")
        try await wait { !session.busy }
        precondition(!session.connected && session.pendingID != nil)
        session.reconnect()
        try await wait { !session.busy }
        precondition(session.lines.last?.text == "recovered")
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
