#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UniformTypeIdentifiers
import PersonalAgentContracts

/// Primary native iMessage-style Chat interface with scroll-through floating chrome and frosted attachment popover.
@MainActor
struct ChatView: View {
    @EnvironmentObject private var store: AgentAppStore
    let onSelectConversation: (ConversationRecord?) -> Void

    @State private var following = true
    @State private var activeApproval: ApprovalRequestRecord?
    @State private var showingAttachmentMenu = false
    @State private var showingHistorySheet = false
    @State private var showingVoiceSheet = false
    @State private var showingFileImporter = false

    private var activeTasks: [TaskRecord] {
        store.tasks.filter { $0.conversationID == store.selectedConversationID && !$0.state.isTerminal }
    }

    private var latestUserMessageID: String? {
        store.messages.last(where: { $0.source == .user })?.id
    }

    private var hasAssistantReplyAfterLatestUser: Bool {
        guard let latestID = latestUserMessageID,
              let idx = store.messages.lastIndex(where: { $0.id == latestID }) else {
            return false
        }
        return idx < store.messages.count - 1 || !store.streamingDraftText.isEmpty
    }

    private var headerBadgeTitle: String {
        let raw = store.currentConversation?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty || raw == "新对话" {
            return "Personal"
        }
        return raw
    }

    var body: some View {
        GeometryReader { geo in
            let maxBubbleWidth = min(geo.size.width * 0.78, 520)

            ZStack(alignment: .bottom) {
                AgentPalette.canvas
                    .ignoresSafeArea()

                // 1. Scroll-through message stream
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if !store.connected {
                                InlineActionCardView(
                                    symbol: "bolt.slash",
                                    title: "本地服务未连接",
                                    subtitle: "等待 agentd 后台服务就绪",
                                    buttonTitle: "重新连接",
                                    maxWidth: maxBubbleWidth
                                ) {
                                    Task { await store.connect() }
                                }
                                .padding(.bottom, 14)
                            }

                            if store.messages.isEmpty && store.streamingDraftText.isEmpty {
                                EmptyMinimalPromptView(maxWidth: maxBubbleWidth) { prompt in
                                    store.draft = prompt
                                    store.saveDraft()
                                }
                                .padding(.top, 24)
                            }

                            ForEach(Array(store.messages.enumerated()), id: \.element.id) { index, message in
                                let previous = index > 0 ? store.messages[index - 1] : nil
                                let isSameSender = previous.map { ($0.source == .user) == (message.source == .user) } ?? false
                                let isLatestUser = message.id == latestUserMessageID
                                let deliveryLabel: String? = isLatestUser
                                    ? (store.sending ? "发送中" : (hasAssistantReplyAfterLatestUser ? "已读" : "已送达"))
                                    : nil

                                MessageRowView(
                                    message: message,
                                    maxBubbleWidth: maxBubbleWidth,
                                    statusText: deliveryLabel
                                )
                                .equatable()
                                .padding(.top, index == 0 ? 0 : (isSameSender ? 6 : 16))
                                .id(message.id)
                            }

                            if !store.streamingDraftText.isEmpty {
                                StreamingBubbleView(
                                    text: store.streamingDraftText,
                                    maxBubbleWidth: maxBubbleWidth
                                )
                                .padding(.top, store.messages.last?.source == .user ? 16 : 6)
                                .id("streaming")
                            }

                            // Pending approval cards inline in the conversation flow
                            ForEach(store.pendingApprovals) { approval in
                                InlineActionCardView(
                                    symbol: "hand.raised",
                                    title: approval.title,
                                    subtitle: "\(approval.targetResource) · \(approval.riskLevel.rawValue)",
                                    buttonTitle: "查看并确认",
                                    maxWidth: maxBubbleWidth
                                ) {
                                    activeApproval = approval
                                }
                                .padding(.top, 12)
                            }

                            // Active non-terminal task cards inline in the conversation flow
                            ForEach(activeTasks) { task in
                                InlineTaskCardView(
                                    task: task,
                                    maxWidth: maxBubbleWidth
                                ) {
                                    Task { await store.cancelTask(id: task.id) }
                                }
                                .padding(.top, 12)
                            }

                            Color.clear
                                .frame(height: 84)
                                .id("latest")
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 98)
                        .frame(maxWidth: 700)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 12).onChanged { _ in
                            following = false
                            if showingAttachmentMenu {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                                    showingAttachmentMenu = false
                                }
                            }
                        }
                    )
                    .onChange(of: store.messages.count) { _ in
                        if following {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo("latest", anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: store.streamingDraftText) { _ in
                        if following {
                            proxy.scrollTo("latest", anchor: .bottom)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !following && !store.messages.isEmpty && !showingAttachmentMenu {
                            Button {
                                following = true
                                withAnimation(.easeOut(duration: 0.22)) {
                                    proxy.scrollTo("latest", anchor: .bottom)
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                            .floatingGlassCircle()
                            .padding(.trailing, 18)
                            .padding(.bottom, 76)
                            .accessibilityLabel("滚动到最新消息")
                        }
                    }
                }

                // 2. Soft top edge fade mask (scroll-through transition)
                VStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: AgentPalette.canvas.opacity(0.98), location: 0.0),
                            .init(color: AgentPalette.canvas.opacity(0.86), location: 0.56),
                            .init(color: AgentPalette.canvas.opacity(0.0), location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 132)
                    Spacer()
                }
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)

                // 3. Floating top bar (left menu, center avatar + pill, right voice/call)
                VStack(spacing: 0) {
                    floatingTopBar
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                    Spacer()
                }

                // 4. Transparent dismiss layer + floating frosted glass attachment menu above `+`
                if showingAttachmentMenu {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                showingAttachmentMenu = false
                            }
                        }

                    HStack {
                        AttachmentPopoverMenu(
                            onPickCamera: {
                                dismissAttachmentMenu()
                                store.notice = "相机采集需要授权并在实机环境下运行。"
                            },
                            onPickPhotos: {
                                dismissAttachmentMenu()
                                store.notice = "可在系统相册中选择图片后通过文件或快捷指令传入。"
                            },
                            onPickFiles: {
                                dismissAttachmentMenu()
                                showingFileImporter = true
                            }
                        )
                        Spacer()
                    }
                    .padding(.leading, 14)
                    .padding(.bottom, 72)
                    .transition(.scale(scale: 0.88, anchor: .bottomLeading).combined(with: .opacity))
                }

                // 5. Floating pure-white capsule composer
                ComposerView(
                    showingAttachmentMenu: $showingAttachmentMenu,
                    onSend: {
                        following = true
                        dismissAttachmentMenu()
                    },
                    onMicTap: {
                        dismissAttachmentMenu()
                        showingVoiceSheet = true
                    }
                )
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $activeApproval) { approval in
            ApprovalConfirmationSheet(approval: approval)
        }
        .sheet(isPresented: $showingHistorySheet) {
            NavigationStack {
                ConversationsView(onOpenConversation: { conversation in
                    onSelectConversation(conversation)
                    showingHistorySheet = false
                })
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            showingHistorySheet = false
                        } label: {
                            ToolbarActionLabel("关闭", symbol: "xmark")
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            onSelectConversation(nil)
                            showingHistorySheet = false
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 16, weight: .medium))
                        }
                        .accessibilityLabel("新对话")
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingVoiceSheet) {
            VoiceQuickSheet(
                connected: store.connected,
                onNewChat: {
                    onSelectConversation(nil)
                    showingVoiceSheet = false
                },
                onReconnect: {
                    Task { await store.connect() }
                    showingVoiceSheet = false
                }
            )
            .presentationDetents([.height(260)])
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let pathText = url.path
                if store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.draft = "请帮我查看文件：\(pathText)"
                } else {
                    store.draft += "\n文件：\(pathText)"
                }
                store.saveDraft()
            }
        }
    }

    private var floatingTopBar: some View {
        GlassContainerCompat(spacing: 12) {
            HStack(alignment: .top) {
                Button {
                    dismissAttachmentMenu()
                    showingHistorySheet = true
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .floatingGlassCircle()
                .accessibilityLabel("会话菜单")

                Spacer()

                Button {
                    dismissAttachmentMenu()
                    onSelectConversation(nil)
                } label: {
                    VStack(spacing: -8) {
                        ZStack {
                            Circle()
                                .fill(AgentPalette.iconBacking)
                                .frame(width: 42, height: 42)
                                .overlay(
                                    Circle().strokeBorder(AgentPalette.elevatedSurface, lineWidth: 2)
                                )
                                .shadow(color: AgentPalette.softShadow, radius: 6, x: 0, y: 2)

                            Image(systemName: "cloud.fill")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(.primary)
                        }
                        .zIndex(1)

                        Text(headerBadgeTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(maxWidth: 140)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .floatingGlassCapsule(interactive: false)
                            .zIndex(2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("当前助手：\(headerBadgeTitle)，轻点新建对话")

                Spacer()

                Button {
                    dismissAttachmentMenu()
                    showingVoiceSheet = true
                } label: {
                    Image(systemName: "phone")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .floatingGlassCircle()
                .accessibilityLabel("语音与连接状态")
            }
        }
    }

    private func dismissAttachmentMenu() {
        guard showingAttachmentMenu else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
            showingAttachmentMenu = false
        }
    }
}

private struct EmptyMinimalPromptView: View {
    let maxWidth: CGFloat
    let onPick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("你好，有什么我可以帮你的？")
                .font(.body)
                .foregroundStyle(.primary)
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(AgentPalette.agentBubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .frame(maxWidth: maxWidth, alignment: .leading)

            InlineActionCardView(
                symbol: "iphone",
                title: "开始对话",
                subtitle: "查询设备状态或通过确认执行操作",
                buttonTitle: "查看当前系统版本",
                maxWidth: maxWidth
            ) {
                onPick("这台手机的系统版本是多少？")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private struct VoiceQuickSheet: View {
    let connected: Bool
    let onNewChat: () -> Void
    let onReconnect: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Capsule()
                .fill(Color.secondary.opacity(0.25))
                .frame(width: 36, height: 4)
                .padding(.top, 8)

            HStack(spacing: 12) {
                Image(systemName: connected ? "waveform" : "bolt.slash")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(AgentPalette.iconBacking, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(connected ? "语音与快捷入口" : "本地服务未连接")
                        .font(.subheadline.weight(.semibold))
                    Text(connected ? "支持系统键盘听写与 Siri 快捷指令调用" : "重新连接本机 agentd 后台进程")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)

            VStack(spacing: 10) {
                Button {
                    if connected {
                        onNewChat()
                    } else {
                        onReconnect()
                    }
                } label: {
                    Text(connected ? "开启新对话" : "重新连接服务")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(AgentPalette.agentBubble, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    dismiss()
                } label: {
                    Text("关闭")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 0)
        }
        .background(AgentPalette.canvas.ignoresSafeArea())
    }
}
#endif
