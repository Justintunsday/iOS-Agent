#if canImport(SwiftUI) && canImport(UIKit)
import Combine
import SwiftUI
import UIKit
import PersonalAgentContracts

/// Entry point for PersonalAgent.app (Spec §22.1–§22.3).
/// Connects strictly to non-root `agentd` via authenticated IPC.
@main
struct PersonalAgentApp: App {
    @StateObject private var store = AgentAppStore()
    @State private var selectedTab: RootTab = .chat
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootShellView(selectedTab: $selectedTab)
                .environmentObject(store)
                .task {
                    await store.connect()
                }
                .onOpenURL { url in
                    guard url.scheme?.lowercased() == "personalagent" else { return }
                    switch url.host?.lowercased() {
                    case "tasks", "approvals":
                        selectedTab = .home
                        Task {
                            await store.loadTasks()
                            await store.loadPermissions()
                        }
                    case "memory", "settings", "control":
                        selectedTab = .hub
                    default:
                        selectedTab = .chat
                    }
                }
                .onChange(of: scenePhase) { phase in
                    if phase != .active {
                        store.saveDraft()
                    }
                }
                .alert("提示", isPresented: Binding(
                    get: { store.notice != nil },
                    set: { if !$0 { store.notice = nil } }
                )) {
                    Button("好") { store.notice = nil }
                } message: {
                    Text(store.notice ?? "")
                }
        }
    }
}

private enum RootTab: CaseIterable, Hashable {
    case home
    case chat
    case hub

    var symbol: String {
        switch self {
        case .home: return "house"
        case .chat: return "bubble.left.and.bubble.right"
        case .hub: return "square.grid.2x2"
        }
    }

    var selectedSymbol: String {
        switch self {
        case .home: return "house.fill"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .hub: return "square.grid.2x2.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .home: return "任务与待办"
        case .chat: return "对话"
        case .hub: return "功能与设置"
        }
    }
}

@MainActor
private struct RootShellView: View {
    @EnvironmentObject private var store: AgentAppStore
    @Binding var selectedTab: RootTab
    @State private var isKeyboardVisible = false
    @Namespace private var tabNamespace

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch selectedTab {
                case .home:
                    NavigationStack {
                        TasksView()
                    }
                case .chat:
                    NavigationStack {
                        ChatView(onSelectConversation: { conversation in
                            store.openConversation(conversation)
                        })
                    }
                case .hub:
                    NavigationStack {
                        MoreHubView(onOpenConversation: { conversation in
                            store.openConversation(conversation)
                            selectedTab = .chat
                        })
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isKeyboardVisible {
                minimalBottomBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(AgentPalette.canvas.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.easeOut(duration: 0.2)) {
                isKeyboardVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.2)) {
                isKeyboardVisible = false
            }
        }
    }

    private var minimalBottomBar: some View {
        HStack(spacing: 0) {
            ForEach(RootTab.allCases, id: \.self) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        selectedTab = tab
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            Capsule()
                                .fill(AgentPalette.tabSelectionPill)
                                .frame(width: 66, height: 40)
                                .matchedGeometryEffect(id: "activeTabPill", in: tabNamespace)
                        }
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: isSelected ? tab.selectedSymbol : tab.symbol)
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)

                            if tab == .home && !store.pendingApprovals.isEmpty {
                                Circle()
                                    .fill(AgentPalette.userBubble)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 5, y: -3)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.accessibilityLabel)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .background(AgentPalette.canvas)
    }
}

@MainActor
private struct MoreHubView: View {
    @EnvironmentObject private var store: AgentAppStore
    let onOpenConversation: (ConversationRecord?) -> Void

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ConversationsView(onOpenConversation: onOpenConversation)
                } label: {
                    hubRow(title: "历史会话", symbol: "clock", count: store.conversations.count)
                }
                NavigationLink {
                    MemoryView()
                } label: {
                    hubRow(title: "个人记忆", symbol: "tray.full", count: store.memories.count)
                }
                NavigationLink {
                    AutomationsView()
                } label: {
                    hubRow(title: "预授权规则", symbol: "slider.horizontal.3", count: store.permissions?.preAuthorizations.count ?? 0)
                }
            }

            Section {
                NavigationLink {
                    PermissionsView()
                } label: {
                    hubRow(title: "权限与审计", symbol: "hand.raised", count: store.pendingApprovals.count)
                }
                NavigationLink {
                    SettingsAndModelsView()
                } label: {
                    hubRow(title: "模型与能力", symbol: "cpu", count: nil)
                }
                NavigationLink {
                    DiagnosticsView()
                } label: {
                    hubRow(title: "运行诊断", symbol: "waveform.path.ecg", count: nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AgentPalette.canvas)
        .navigationTitle("更多")
        .navigationBarTitleDisplayMode(.large)
    }

    private func hubRow(title: String, symbol: String, count: Int?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .background(AgentPalette.iconBacking, in: Circle())
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
            Spacer()
            if let count, count > 0 {
                Text("\(count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
#endif
