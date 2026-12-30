#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import PersonalAgentContracts

/// Per-action confirmation sheet displaying exact target, parameters, risk level, and impact (Spec §10.2, §17.4).
@MainActor
struct ApprovalConfirmationSheet: View {
    let approval: ApprovalRequestRecord
    @EnvironmentObject private var store: AgentAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var submitting = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "hand.raised")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 42, height: 42)
                            .background(AgentPalette.iconBacking, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(approval.title)
                                .font(.headline)
                            Text("\(approval.targetResource) · \(approval.riskLevel.rawValue)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    LabeledContent("操作", value: approval.operation)
                    LabeledContent("影响", value: approval.impactDescription)
                }

                Section("参数") {
                    Text(approval.normalizedParamsJSON)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }

                Section {
                    Button {
                        decide(approve: true)
                    } label: {
                        Text("确认允许")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(AgentPalette.userBubble, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                    Button(role: .destructive) {
                        decide(approve: false)
                    } label: {
                        Text("拒绝")
                            .font(.body.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(AgentPalette.agentBubble, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                .disabled(submitting)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AgentPalette.canvas)
            .navigationTitle("操作确认")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        ToolbarActionLabel("关闭", symbol: "xmark")
                    }
                    .disabled(submitting)
                }
            }
            .interactiveDismissDisabled(submitting)
        }
    }

    private func decide(approve: Bool) {
        submitting = true
        Task {
            await store.resolveApproval(approval, approve: approve)
            submitting = false
            dismiss()
        }
    }
}

@MainActor
struct PermissionsView: View {
    @EnvironmentObject private var store: AgentAppStore
    @State private var activeApproval: ApprovalRequestRecord?

    var body: some View {
        List {
            Section("待确认操作") {
                if store.pendingApprovals.isEmpty {
                    Text("无待确认操作").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(store.pendingApprovals) { req in
                        Button { activeApproval = req } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(req.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                Text("\(req.operation) · \(req.riskLevel.rawValue)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("外部模型外发授权") {
                let grants = store.permissions?.providerAuthorizations ?? []
                if grants.isEmpty {
                    Text("尚未授权外部模型提供商").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(grants) { grant in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(grant.providerID) / \(grant.modelID)").font(.body.weight(.medium))
                            Text("范围：\(grant.allowedCategories.map(\.rawValue).sorted().joined(separator: ", "))")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("撤销授权", role: .destructive) {
                                Task { await store.revokePermission(id: grant.id, kind: "provider_authorization") }
                            }
                            .font(.caption)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("预授权规则") {
                let rules = store.permissions?.preAuthorizations ?? []
                if rules.isEmpty {
                    Text("暂无预授权规则").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(rules) { rule in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(rule.operation) · \(rule.targetResource)").font(.body.weight(.medium))
                            Text("时段 \(rule.activeStartHour):00–\(rule.activeEndHour):00 · 锁屏\(rule.allowWhileLocked ? "允许" : "禁止") · 上限 \(rule.maxExecutionsPerDay) 次/日")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button("立即撤销", role: .destructive) {
                                Task { await store.revokePermission(id: rule.id, kind: "pre_authorization") }
                            }
                            .font(.caption)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("近期审计记录") {
                let audits = store.permissions?.recentAuditEvents ?? []
                if audits.isEmpty {
                    Text("暂无审计记录").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(audits.prefix(25)) { ev in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(ev.category) · \(ev.action)").font(.caption.weight(.semibold))
                                Spacer()
                                Text(ev.decision).font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(ev.detail).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AgentPalette.canvas)
        .navigationTitle("权限与审计")
        .refreshable { await store.loadPermissions() }
        .sheet(item: $activeApproval) { ApprovalConfirmationSheet(approval: $0) }
    }
}
#endif
