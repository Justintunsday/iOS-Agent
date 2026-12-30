#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit
import PersonalAgentContracts

/// Native iMessage-style message bubbles without AI-console headers, repeated avatars, or inline toolbars.
struct MessageRowView: View {
    @EnvironmentObject private var store: AgentAppStore
    @State private var retry = false
    private var prompt: String? { ChatTimeline.prompt(before: message.id, in: store.messages) }

    private var quoteButton: some View {
        Button {
            store.draft = ChatTimeline.quote(message.content) + store.draft
            store.saveDraft()
            UISelectionFeedbackGenerator().selectionChanged()
        } label: { Label("引用", systemImage: "text.quote") }
    }
    let message: MessageRecord
    let maxBubbleWidth: CGFloat
    let statusText: String?

    private var isUser: Bool { message.source == .user }

    private var trimmedText: String {
        message.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isShortCircularReply: Bool {
        isUser && !trimmedText.contains("\n") && trimmedText.count <= 4
    }

    private var isSingleLineCapsule: Bool {
        isUser && !trimmedText.contains("\n") && trimmedText.count <= 20
    }

    var body: some View {
        VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
            if isUser {
                userBubble
                    .contextMenu {
                        quoteButton
                        Button {
                            UIPasteboard.general.string = message.content
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                    }

                if let statusText, !statusText.isEmpty {
                    Text(statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 6)
                }
            } else {
                agentBubble
                    .contextMenu {
                        quoteButton
                        Button {
                            UIPasteboard.general.string = message.content
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                        if prompt != nil {
                            Button { retry = true } label: {
                                Label("重新生成", systemImage: "arrow.clockwise")
                            }.disabled(store.sending || !store.connected || !store.draft.isEmpty)
                        }
                        if let attribution = message.attribution {
                            Button {
                                UIPasteboard.general.string = attribution.summaryBadge
                            } label: {
                                Label(attribution.summaryBadge, systemImage: "info.circle")
                            }
                        }
                    }
            }
        }
        .confirmationDialog("将重新发送原问题，可能再次发起任务。", isPresented: $retry, titleVisibility: .visible) {
            Button("重新发送") {
                guard let prompt, store.draft.isEmpty, !store.sending else { return }
                store.draft = prompt
                Task { await store.sendCurrentDraft() }
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    @ViewBuilder
    private var userBubble: some View {
        if isShortCircularReply {
            Text(trimmedText)
                .font(.body)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .background(AgentPalette.userBubble, in: Capsule())
        } else if isSingleLineCapsule {
            Text(trimmedText)
                .font(.body)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(AgentPalette.userBubble, in: Capsule())
                .frame(maxWidth: maxBubbleWidth, alignment: .trailing)
        } else {
            Text(message.content)
                .font(.body)
                .lineSpacing(3)
                .foregroundStyle(.white)
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(
                    AgentPalette.userBubble,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .frame(maxWidth: maxBubbleWidth, alignment: .trailing)
        }
    }

    private var agentBubble: some View {
        MarkdownMessage(text: message.content, fillsWidth: true)
            .equatable()
            .foregroundStyle(.primary)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Live streaming reply bubble matching standard Agent bubble chrome.
struct StreamingBubbleView: View {
    let text: String
    let maxBubbleWidth: CGFloat

    var body: some View {
        MarkdownMessage(text: text, fillsWidth: true)
            .foregroundStyle(.primary)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Unified embedded action / confirmation / setup card matching Agent bubble tone (24pt radius + white capsule CTA).
struct InlineActionCardView: View {
    let symbol: String
    let title: String
    let subtitle: String
    let buttonTitle: String
    let maxWidth: CGFloat
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(
                        AgentPalette.elevatedSurface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .shadow(color: AgentPalette.softShadow, radius: 4, x: 0, y: 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            Button(action: action) {
                Text(buttonTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(AgentPalette.elevatedSurface, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(
            AgentPalette.agentBubble,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .frame(maxWidth: maxWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Embedded active-task card styled with the unified rounded light-gray action card language.
struct InlineTaskCardView: View {
    let task: TaskRecord
    let maxWidth: CGFloat
    let onCancel: () -> Void

    private var subtitleText: String {
        if let summary = task.summary, !summary.isEmpty {
            return summary
        }
        return "\(task.state.rawValue) · \(task.executor.rawValue)"
    }

    var body: some View {
        InlineActionCardView(
            symbol: taskSymbol,
            title: task.title,
            subtitle: subtitleText,
            buttonTitle: task.state.isTerminal ? "已完成" : "取消任务",
            maxWidth: maxWidth,
            action: {
                if !task.state.isTerminal {
                    onCancel()
                }
            }
        )
    }

    private var taskSymbol: String {
        switch task.state {
        case .succeeded: return "checkmark.circle"
        case .awaitingApproval: return "hand.raised"
        case .unknown, .partial: return "questionmark.circle"
        case .failed, .cancelled: return "xmark.circle"
        default: return "clock"
        }
    }
}
#endif
