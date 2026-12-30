import Foundation

public enum ChatTimeline {
    public static func prompt(before id: String, in messages: [MessageRecord]) -> String? {
        guard let i = messages.firstIndex(where: { $0.id == id }),
              [.assistant, .flash, .localModel].contains(messages[i].source) else { return nil }
        return messages[..<i].last(where: { $0.source == .user })?.content
    }

    public static func quote(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n") + "\n\n"
    }

    public static func append(_ event: AgentEventEnvelope, to current: String, streamID: String?,
                              conversation: String?, completed: Set<String>) -> String? {
        guard let conversation, event.conversationID == conversation, event.kind == .assistantStreamDelta,
              let id = event.messageID, let delta = event.textDelta,
              let task = event.taskID, !completed.contains(task) else { return nil }
        return (streamID == id ? current : "") + delta
    }
}
