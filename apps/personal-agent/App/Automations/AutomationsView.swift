#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import PersonalAgentContracts

@MainActor
struct AutomationsView: View {
    @EnvironmentObject private var store: AgentAppStore

    var body: some View {
        List {
            Section("低风险预授权规则") {
                let rules = store.permissions?.preAuthorizations ?? []
                if rules.isEmpty {
                    Text("尚未配置预授权规则，写入操作默认需逐次确认。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(rules) { rule in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(rule.operation) · \(rule.targetResource)")
                                    .font(.body.weight(.medium))
                                Spacer()
                                Button("撤销", role: .destructive) {
                                    Task { await store.revokePermission(id: rule.id, kind: "pre_authorization") }
                                }
                                .font(.caption)
                            }
                            Text("时段 \(rule.activeStartHour):00–\(rule.activeEndHour):00 · 每日上限 \(rule.maxExecutionsPerDay) 次 · 锁屏\(rule.allowWhileLocked ? "允许" : "禁止")")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                Button {
                    let rule = PreAuthorizationRule(
                        userIdentity: "owner",
                        deviceID: "",
                        operation: "settings.set",
                        targetResource: "settings.volume",
                        maxNumericValue: 0.25,
                        activeWeekdays: [2, 3, 4, 5, 6],
                        activeStartHour: 22,
                        activeEndHour: 23,
                        timeZoneIdentifier: TimeZone.current.identifier,
                        maxExecutionsPerDay: 1,
                        expiresAt: Date().addingTimeInterval(30 * 86400),
                        allowWhileLocked: false
                    )
                    Task { await store.createPreAuthorization(rule) }
                } label: {
                    Label {
                        Text("添加示例：工作日 22:00 音量上限 25%").monospacedDigit()
                    } icon: {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 16, weight: .medium))
                    }
                }
            }

            Section("保护原则") {
                Text("默认禁用后台持续采集与未授权主动写入；高风险操作始终需要逐次确认。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AgentPalette.canvas)
        .navigationTitle("预授权规则")
        .refreshable { await store.loadPermissions() }
    }
}
#endif
