#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import PersonalAgentContracts

@MainActor
struct ConversationsView: View {
    @EnvironmentObject private var store: AgentAppStore
    var onOpenConversation: ((ConversationRecord?) -> Void)? = nil

    var body: some View {
        List {
            if store.conversations.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(.secondary)
                    Text("暂无历史会话")
                        .font(.subheadline.weight(.medium))
                    Text("发起消息后会自动保存在本机。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .listRowBackground(Color.clear)
            } else {
                ForEach(store.conversations) { conversation in
                    Button {
                        if let onOpenConversation {
                            onOpenConversation(conversation)
                        } else {
                            store.openConversation(conversation)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                if conversation.id == store.selectedConversationID { Image(systemName: "checkmark.circle.fill").accessibilityLabel("当前会话") }
                                Text(conversation.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Text(conversation.updatedAt, style: .relative)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let summary = conversation.summary, !summary.isEmpty {
                                Text(summary)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AgentPalette.canvas)
        .navigationTitle("会话")
        .searchable(text: $store.searchQuery, prompt: "搜索会话")
        .task(id: store.searchQuery) {
            do { try await Task.sleep(nanoseconds: 250_000_000) }
            catch { return }
            await store.loadConversations()
        }
        .refreshable { await store.loadConversations() }
    }
}
#endif
