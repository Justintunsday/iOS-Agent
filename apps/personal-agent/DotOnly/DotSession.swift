import Foundation
import Combine
import PersonalAgentContracts

struct DotCredentials: Codable, Equatable {
    let endpoint: String
    let token: String

    var valid: Bool {
        guard let url = URLComponents(string: endpoint), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.url != nil, !token.isEmpty,
              !token.contains(where: { $0.isWhitespace || $0.isNewline }) else { return false }
        #if DOT_FIXTURE
        return url.scheme == "http" && url.host == "127.0.0.1"
        #else
        return url.scheme == "https"
        #endif
    }
}

struct DotLine: Identifiable {
    let id = UUID()
    let text: String
    let user: Bool
}

@MainActor
final class DotSession: ObservableObject {
    @Published private(set) var lines: [DotLine] = []
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published private(set) var status = "请配置 Dot 连接"
    @Published private(set) var pendingID: String?
    private var credentials: DotCredentials?
    private var worker: Task<Void, Never>?
    private var cursor = 0
    private var client: DotsBridgeHTTPClient?
    private var submission: (text: String, key: String)?
    var endpoint: String { credentials?.endpoint ?? "" }
    var hasPending: Bool { pendingID != nil || submission != nil }
    var canSend: Bool { connected && !busy && !hasPending }

    func configure(_ value: DotCredentials?) {
        if value != credentials {
            stop()
            lines.removeAll()
            credentials = value
            client = nil
        }
        guard let value, value.valid else {
            connected = false
            status = "请配置 Dot 连接"
            return
        }
        client = DotsBridgeHTTPClient(config: DotBridgeConfig(baseURL: value.endpoint))
        reconnect()
    }

    func reconnect() {
        guard !busy, let client, let credentials else { return }
        connected = false
        status = "正在验证 default 频道…"
        start {
            let health = try await client.checkHealth()
            try Task.checkCancellation()
            guard health.status == "ok" else { throw Failure.unavailable }
            let subscriptions = try await client.listSubscriptions(apiKey: credentials.token)
            try Task.checkCancellation()
            guard subscriptions.contains(where: Self.activeDefault) else { throw Failure.noChannel }
            self.connected = true
            self.status = "Dot 已连接"
            try await self.resume(client, credentials.token)
        }
    }

    nonisolated private static func activeDefault(_ item: DotSubscriptionInfo) -> Bool {
        guard item.channel == "default" else { return false }
        let parser = ISO8601DateFormatter()
        parser.formatOptions.insert(.withFractionalSeconds)
        let expiry = parser.date(from: item.expiresAt) ?? ISO8601DateFormatter().date(from: item.expiresAt)
        return expiry.map { $0 > Date() } ?? false
    }

    func send(_ draft: String) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, !text.isEmpty, let client, let credentials else { return }
        lines.append(DotLine(text: text, user: true))
        submission = (text, UUID().uuidString)
        cursor = 0
        start { try await self.resume(client, credentials.token) }
    }

    func stop() {
        worker?.cancel()
        worker = nil
        submission = nil
        pendingID = nil
        busy = false
        status = "已停止本机等待，远端可能仍在处理"
    }

    private enum Failure: Error { case noChannel, unavailable, invalid }

    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        worker = Task {
            defer {
                if !Task.isCancelled {
                    busy = false
                    worker = nil
                }
            }
            do {
                try Task.checkCancellation()
                try await operation()
            } catch {
                guard !Task.isCancelled else { return }
                connected = false
                switch error {
                case Failure.noChannel: status = "default 频道没有有效订阅"
                case DotsBridgeClientError.httpError(let code, _, _, _) where code == 401 || code == 403:
                    status = "认证失败，请检查密钥"
                case Failure.invalid: status = "回复与当前请求不匹配"
                default: status = "Dot 连接失败，请检查地址并重连"
                }
            }
        }
    }

    private func resume(_ client: DotsBridgeHTTPClient, _ token: String) async throws {
        if let submission {
            status = "正在发送…"
            let ack = try await client.submitMessage(text: submission.text, channel: "default",
                subscriptionID: nil, metadata: [:], idempotencyKey: submission.key, apiKey: token)
            try Task.checkCancellation()
            guard !ack.requestID.isEmpty, ack.channel == nil || ack.channel == "default" else { throw Failure.invalid }
            pendingID = ack.requestID
            self.submission = nil
            if terminal(ack) { return }
        }
        guard let id = pendingID else { return }
        status = "等待 Dot 回复…"
        var missingReplies = 0
        while true {
            try Task.checkCancellation()
            let events = try await client.listResponseMessages(requestID: id, after: cursor, apiKey: token)
            try Task.checkCancellation()
            for event in events where event.sequence > cursor {
                guard event.requestID == id, event.channel == "default" else { throw Failure.invalid }
                cursor = event.sequence
                guard event.supersededBy == nil else { continue }
                switch event.kind {
                case .progress: status = event.text
                case .reply: finish("已回复", reply: event.text); return
                case .cancel: finish("远端已取消"); return
                case .push: continue
                }
            }
            let current = try await client.getMessage(requestID: id, apiKey: token)
            try Task.checkCancellation()
            guard current.requestID == id, current.channel == nil || current.channel == "default" else { throw Failure.invalid }
            if terminal(current) { return }
            if current.parsedReplyStatus == .replied && events.isEmpty {
                missingReplies += 1
                if missingReplies > 3 { throw Failure.invalid }
            }
            try await Task.sleep(for: .seconds(2))
        }
    }

    private func terminal(_ result: DotMessageStatus) -> Bool {
        if result.parsedDeliveryStatus == .cancelled || result.parsedReplyStatus == .cancelled {
            finish("远端已取消")
        } else if result.parsedDeliveryStatus == .failed || result.parsedReplyStatus == .expired {
            finish("请求失败或已过期")
        } else if result.parsedReplyStatus == .replied, let reply = result.reply, !reply.isEmpty {
            finish("已回复", reply: reply)
        } else { return false }
        return true
    }

    private func finish(_ message: String, reply: String? = nil) {
        if let reply { lines.append(DotLine(text: reply, user: false)) }
        status = message
        pendingID = nil
    }
}
