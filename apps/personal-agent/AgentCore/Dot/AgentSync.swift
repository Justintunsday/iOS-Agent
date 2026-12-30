import Foundation
import PersonalAgentContracts
import PersonalAgentPlatform
import PersonalAgentAdapters

public struct SyncAccess: Codable, Sendable {
    public let subscription: String
    public let secret: String
    public let grants: [String: Set<SyncScope>]
    public init(subscription: String, secret: String, grants: [String: Set<SyncScope>]) {
        self.subscription = subscription
        self.secret = secret
        self.grants = grants
    }

    struct Packet: Codable {
        let body: String
        let mac: String
    }

    func sign(_ message: AgentSyncMessage) throws -> String {
        let body = try JSONEncoder().encode(message).base64EncodedString()
        let packet = Packet(body: body, mac: CryptoUtilities.hmacSHA256Hex(key: Data(secret.utf8), message: body))
        return String(decoding: try JSONEncoder().encode(packet), as: UTF8.self)
    }

    func verify(_ text: String) -> AgentSyncMessage? {
        guard text.utf8.count <= 8192,
              let p = try? JSONDecoder().decode(Packet.self, from: Data(text.utf8)),
              CryptoUtilities.constantTimeEqual(p.mac, CryptoUtilities.hmacSHA256Hex(key: Data(secret.utf8), message: p.body)),
              let data = Data(base64Encoded: p.body),
              let m = try? JSONDecoder().decode(AgentSyncMessage.self, from: data),
              m.version == 1, UUID(uuidString: m.message_id) != nil,
              !m.correlation_id.isEmpty, m.correlation_id.utf8.count <= 128,
              Double(m.timestamp) <= Date().timeIntervalSince1970 + 300,
              grants[m.conversation_id]?.contains(m.scope) == true else { return nil }
        return m
    }
}

extension DotSyncCoordinator {
    public func enableSync(_ access: SyncAccess?) {
        syncAccess = access.flatMap { $0.secret.utf8.count >= 32 && !$0.subscription.isEmpty ? $0 : nil }
    }

    private func permitted(_ scope: SyncScope) async -> Bool {
        guard let c = bridgeClient?.config else { return false }
        let categories: Set<DataCategory> = scope == .preferences ? [.minimalContext, .longTermMemory] : [.minimalContext]
        if case .allowed = await policyEngine.evaluateOutboundSharing(providerID: c.providerID,
            modelID: c.modelID, requestedCategories: categories, rawUserMessage: nil, localOnlyRequested: false) {
            return true
        }
        return false
    }

    public func context(for conversation: String) async throws -> [AgentSyncMessage] {
        guard let access = syncAccess else { return [] }
        var result: [AgentSyncMessage] = []
        for scope in SyncScope.allCases where access.grants[conversation]?.contains(scope) == true {
            if await permitted(scope), let m = try await store.latestSync(conversation: conversation,
                scope: scope, account: access.subscription) {
                result.append(m)
            }
        }
        return result
    }

    // Never copy the initiating message, model prompt, memory or task title.
    public func requestContext(task: TaskRecord, scope: SyncScope, localOnly: Bool) async throws {
        guard !localOnly, let access = syncAccess,
              access.grants[task.conversationID]?.contains(scope) == true, await permitted(scope) else { return }
        let key = CryptoUtilities.sha256Hex([access.subscription, task.id, scope.rawValue].joined(separator: "|"))
        guard try await store.getOutbox(targetService: "agent-sync", idempotencyKey: key) == nil else { return }
        let query = AgentSyncMessage(conversation: task.conversationID, source: "flash", type: .agent_query,
            correlation: key, scope: scope, payload: .init(revision: 0, text: "latest"))
        try await store.upsertOutbox(OutboxRecord(taskID: task.id, targetService: "agent-sync",
            idempotencyKey: key, payloadJSON: try access.sign(query), status: "pending", attemptCount: 0))
    }

    private func accepts(_ m: AgentSyncMessage, access: SyncAccess) async throws -> Bool {
        guard m.source == "tutu", m.payload.revision > 0, !m.payload.text.isEmpty,
              m.payload.text.utf8.count <= 2048, SecretRedactor.detectEmbeddedSecretReason(in: m.payload.text) == nil,
              try await store.getConversation(id: m.conversation_id) != nil, await permitted(m.scope) else { return false }
        switch m.message_type {
        case .answer:
            guard let row = try await store.getOutbox(targetService: "agent-sync", idempotencyKey: m.correlation_id),
                  let q = access.verify(row.payloadJSON) else { return false }
            return q.source == "flash" && q.scope == m.scope && q.conversation_id == m.conversation_id
        case .memory_sync: return m.scope == .preferences
        case .task_status: return m.scope == .progress
        case .correction: return true
        case .user_request, .agent_query: return false
        }
    }

    public func pumpSync() async throws {
        guard !syncing, let access = syncAccess, let client = bridgeClient,
              let key = apiKeyProvider(), !key.isEmpty else { return }
        syncing = true
        defer { syncing = false }
        let channel = "agent-sync"
        let consumer = client.config.consumerID + "-sync-" + access.subscription
        let cursor = try await store.getDotConsumerCursor(consumerID: consumer, channel: channel)
        let batch = try await client.listReceived(after: cursor, limit: 100, channel: channel, apiKey: key)
        for item in batch.sorted(by: { $0.sequence < $1.sequence }) where item.sequence > cursor {
            guard item.channel == channel else { continue }
            if item.supersededBy == nil, [.push, .reply, .progress].contains(item.kind),
               let m = access.verify(item.text), try await accepts(m, access: access) {
                let json = String(decoding: try JSONEncoder().encode(m), as: UTF8.self)
                let inserted = try await store.recordInboxIfUnseen(InboxRecord(service: channel, account: access.subscription,
                    channel: channel, externalMessageID: m.message_id, sequence: item.sequence, payloadJSON: json))
                if inserted {
                    await eventBus.publish(kind: .proactiveNotification, conversationID: m.conversation_id)
                }
            }
            let ack = try await client.acknowledgeReceived(consumerID: consumer, sequence: item.sequence,
                channel: channel, apiKey: key)
            guard ack >= item.sequence else { return }
            try await store.saveDotConsumerCursor(consumerID: consumer, channel: channel, sequence: item.sequence)
        }
        for var row in try await store.listPendingOutbox(targetService: channel) {
            guard let q = access.verify(row.payloadJSON), q.source == "flash", q.message_type == .agent_query,
                  q.correlation_id == CryptoUtilities.sha256Hex([access.subscription, row.taskID, q.scope.rawValue].joined(separator: "|")),
                  await permitted(q.scope) else { continue }
            row.attemptCount += 1
            row.updatedAt = Date()
            try await store.upsertOutbox(row)
            let status = try await client.submitMessage(text: row.payloadJSON, channel: channel,
                subscriptionID: access.subscription, metadata: ["source": "flash"],
                idempotencyKey: row.idempotencyKey, apiKey: key)
            row.remoteRequestID = status.requestID
            row.status = "submitted"
            try await store.upsertOutbox(row)
        }
    }
}
