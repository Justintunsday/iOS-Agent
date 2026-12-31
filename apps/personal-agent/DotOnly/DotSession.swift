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
    @Published private(set) var profile: DotProfile?
    @Published private(set) var syncStatus = "尚未同步"
    private var syncTask: Task<Void, Never>?
    private let profileLane: Bool
    private let cache = UserDefaults.standard

    init(profileLane: Bool = false) { self.profileLane = profileLane }

    func clearProfile() {
        syncTask?.cancel()
        syncTask = nil
        profile = nil
        syncStatus = "尚未同步"
        for key in ["portraitJSON","portraitDate","portraitRetry"] { cache.removeObject(forKey: key) }
    }

    func sync(manual: Bool = false) {
        guard !profileLane, connected, let credentials, syncTask == nil else { return }
        let now = Date().timeIntervalSince1970
        let age = now - cache.double(forKey: "portraitDate")
        if age < 0 || age >= 86400 { profile = nil }
        if !manual && profile != nil && age >= 0 && age < 900 { return }
        let delay = cache.double(forKey: "portraitRetry") - now
        if delay > 0 && delay <= 180 {
            if manual { syncStatus = "请在约 \(Int(delay)+1) 秒后重试" }
            return
        }
        syncStatus = "同步中…"
        cache.set(now + 180, forKey: "portraitRetry")
        syncTask = Task {
            // A separate session owns its own HTTP client, cursor and cancellation.
            let lane = DotSession(profileLane: true)
            defer { lane.stop() }
            lane.configure(credentials)
            var submitted = false
            for _ in 0..<300 {
                if Task.isCancelled { return }
                if !lane.busy {
                    if submitted || !lane.canSend { break }
                    lane.send("/tutu-profile-sync v1")
                    submitted = true
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard !Task.isCancelled else { return }
            syncTask = nil
            let time = Date().timeIntervalSince1970
            guard let last = lane.lines.last, !last.user, last.text.utf8.count <= 4096,
                  let value = DotProfile.parse(Data(last.text.utf8)) else {
                syncStatus = "同步失败，保留本地形象"
                cache.set(time + 180, forKey: "portraitRetry")
                return
            }
            cache.set(Data(last.text.utf8), forKey: "portraitJSON")
            cache.set(time, forKey: "portraitDate")
            cache.set(time + 30, forKey: "portraitRetry")
            profile = value
            syncStatus = "配置已同步"
        }
    }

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
            if !profileLane {
                if credentials != nil { clearProfile() }
                let age = Date().timeIntervalSince1970 - cache.double(forKey: "portraitDate")
                if age >= 0, age < 86400, let data = cache.data(forKey: "portraitJSON") {
                    profile = DotProfile.parse(data)
                    if profile != nil { syncStatus = "上次同步的配置" }
                }
            }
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
            self.sync()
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
        if !profileLane && text == "/tutu-profile-sync v1" { sync(manual: true); return }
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
                case is DotReadDelay: status = "服务暂时限流，请稍后重连以继续等待"
                case Failure.invalid: status = "回复与当前请求不匹配"
                default: status = "Dot 连接失败，请检查地址并重连"
                }
            }
        }
    }

    // Only retry correlated reads. Keep the same cursor through transport failures.
    private func poll<T: Sendable>(_ read: @MainActor () async throws -> T) async throws -> T {
        let previous = status
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                let value = try await read()
                try Task.checkCancellation()
                if attempt > 0 { status = previous }
                return value
            } catch {
                try Task.checkCancellation()
                guard attempt < 2 else { throw error }
                let minimum: Int
                if let hint = error as? DotReadDelay {
                    guard hint.seconds <= 60 else { throw error }
                    minimum = hint.seconds
                } else if let failure = error as? DotsBridgeClientError, failure.isRetryable {
                    minimum = 0
                } else { throw error }
                let delay = max(minimum, 2 << attempt)
                attempt += 1
                status = "连接暂时中断，\(delay) 秒后重试…"
                try await Task.sleep(for: .seconds(delay))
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
        var idle = 0
        var rounds = 0
        while true {
            try Task.checkCancellation()
            let after = cursor
            let events = try await poll {
                try await client.listResponseMessages(requestID: id, after: after, apiKey: token)
            }
            try Task.checkCancellation()
            // Validate the whole page before committing any cursor or text.
            guard events.allSatisfy({ $0.requestID == id && $0.channel == "default" }) else {
                throw Failure.invalid
            }
            for event in events where event.sequence > cursor {
                cursor = event.sequence
                guard event.supersededBy == nil else { continue }
                switch event.kind {
                case .progress: status = event.text
                case .reply: finish("已回复", reply: event.text); return
                case .cancel: finish("远端已取消"); return
                case .push: continue
                }
            }
            // Prefer the response stream. Check status on the first quiet page,
            // then periodically for status-only terminals or a missing final.
            rounds += 1
            idle = cursor == after ? min(idle + 1, 3) : 0
            if (rounds == 1 && idle > 0) || rounds % 3 == 0 || missingReplies > 0 {
                let current = try await poll {
                    try await client.getMessage(requestID: id, apiKey: token)
                }
                try Task.checkCancellation()
                guard current.requestID == id, current.channel == nil || current.channel == "default" else {
                    throw Failure.invalid
                }
                if terminal(current) { return }
                if current.parsedReplyStatus == .replied {
                    missingReplies += 1
                    if missingReplies > 3 { throw Failure.invalid }
                } else { missingReplies = 0 }
            }
            let seconds = missingReplies > 0 ? 2 : 2 << max(0, idle - 1)
            try await Task.sleep(for: .seconds(seconds))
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
