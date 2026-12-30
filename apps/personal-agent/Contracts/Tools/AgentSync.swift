import Foundation

public enum SyncScope: String, Codable, Sendable, CaseIterable {
    case background, progress, preferences, advice
}

public struct AgentSyncMessage: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case user_request, agent_query, answer, correction, memory_sync, task_status
    }
    public struct Payload: Codable, Sendable, Equatable {
        public let revision: Int
        public let text: String
        public init(revision: Int, text: String) {
            self.revision = revision
            self.text = text
        }
    }
    public let version: Int
    public let message_id: String
    public let conversation_id: String
    public let source: String
    public let message_type: Kind
    public let correlation_id: String
    public let timestamp: Int
    public let scope: SyncScope
    public let payload: Payload

    public init(id: String = UUID().uuidString, conversation: String, source: String,
                type: Kind, correlation: String, scope: SyncScope, payload: Payload) {
        version = 1
        message_id = id
        conversation_id = conversation
        self.source = source
        message_type = type
        correlation_id = correlation
        timestamp = Int(Date().timeIntervalSince1970)
        self.scope = scope
        self.payload = payload
    }
}
