#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import PersonalAgentContracts

@MainActor
struct TasksView: View {
    @EnvironmentObject private var store: AgentAppStore
    @State private var selectedApproval: ApprovalRequestRecord?

    private var activeTasks: [TaskRecord] { store.tasks.filter { !$0.state.isTerminal } }
    private var historyTasks: [TaskRecord] { store.tasks.filter { $0.state.isTerminal } }

    var body: some View {
        List {
            if !store.pendingApprovals.isEmpty {
                Section("待确认") {
                    ForEach(store.pendingApprovals) { approval in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: "hand.raised")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .frame(width: 40, height: 40)
                                    .background(AgentPalette.iconBacking, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(approval.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text("\(approval.targetResource) · \(approval.riskLevel.rawValue)")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }

                            Button {
                                selectedApproval = approval
                            } label: {
                                Text("查看并确认")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(AgentPalette.agentBubble, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("进行中") {
                if activeTasks.isEmpty {
                    Text("当前无进行中任务")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activeTasks) { task in
                        taskRow(task, cancellable: true)
                    }
                }
            }

            Section("历史记录") {
                if historyTasks.isEmpty {
                    Text("暂无历史任务")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(historyTasks) { task in
                        taskRow(task, cancellable: false)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AgentPalette.canvas)
        .navigationTitle("任务")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await store.loadTasks() }
        .sheet(item: $selectedApproval) { ApprovalConfirmationSheet(approval: $0) }
    }

    private func taskRow(_ task: TaskRecord, cancellable: Bool) -> some View {
        let steps = store.taskStepsByTaskID[task.id] ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(task.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text(task.state.rawValue)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            if let summary = task.summary, !summary.isEmpty {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(steps) { step in
                        HStack(spacing: 6) {
                            Image(systemName: stepIcon(step.status))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text("\(step.stepIndex + 1). \(step.operation)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(step.status.rawValue)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 2)
            }
            if task.state == .unknown {
                Text("写入状态待核对，不会自动重试。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Text(task.executor.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(steps.isEmpty ? "查看步骤" : "刷新") {
                    Task { await store.loadTaskDetail(id: task.id) }
                }
                .font(.caption)
                if task.state == .unknown {
                    Button("只读核对") {
                        Task { await store.reconcileTask(id: task.id) }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AgentPalette.userBubble)
                }
                if cancellable {
                    Button("取消", role: .destructive) {
                        Task { await store.cancelTask(id: task.id) }
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.vertical, 4)
        .task {
            if store.taskStepsByTaskID[task.id] == nil {
                await store.loadTaskDetail(id: task.id)
            }
        }
    }

    private func stepIcon(_ state: TaskState) -> String {
        switch state {
        case .succeeded: return "checkmark.circle"
        case .awaitingApproval: return "hand.raised"
        case .unknown: return "questionmark.circle"
        case .failed, .cancelled: return "xmark.circle"
        default: return "clock"
        }
    }
}
#endif
