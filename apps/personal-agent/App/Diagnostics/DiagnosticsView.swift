#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import PersonalAgentContracts

@MainActor
struct DiagnosticsView: View {
    @EnvironmentObject private var store: AgentAppStore

    var body: some View {
        List {
            if let diag = store.diagnostics {
                Section("运行环境") {
                    LabeledContent("Bootstrap", value: diag.environment.bootstrapType.rawValue)
                    LabeledContent("根目录", value: diag.environment.bootstrapRoot ?? "未检测到")
                    LabeledContent("系统版本") {
                        Text("\(diag.environment.iosVersion) (\(diag.environment.iosBuild))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("架构", value: diag.environment.debianArchitecture)
                    LabeledContent("运行身份") {
                        Text("\(diag.environment.executionUser) · UID \(diag.environment.executionUID)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("IPC 状态", value: diag.environment.ipcHealthy ? "正常" : "异常")
                }

                Section("资源与状态") {
                    LabeledContent("数据库日志模式", value: diag.sqliteJournalMode)
                    if let bytes = diag.memoryResidentBytes {
                        let mb = String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
                        LabeledContent("常驻内存") {
                            Text(mb).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("可用能力") {
                        Text("\(diag.capabilitiesExecutable) / \(diag.capabilitiesTotal)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("活跃任务 / 待确认") {
                        Text("\(diag.activeTasksCount) / \(diag.pendingApprovalsCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Section("已发现组件") {
                    ForEach(diag.environment.components, id: \.name) { comp in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(comp.name).font(.subheadline.weight(.medium))
                                if let path = comp.path {
                                    Text(path).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(comp.available ? "可用" : "未安装")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("近期链路延迟") {
                    if diag.recentTraces.isEmpty {
                        Text("暂无记录").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(diag.recentTraces.prefix(10), id: \.traceID) { trace in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(trace.executorUsed).font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(trace.outcomeStatus).font(.caption2).foregroundStyle(.secondary)
                                }
                                let t1 = trace.t1PersistedMs.map { String(format: "T1 %.1fms", $0) } ?? "-"
                                let t4 = trace.t4FirstTokenMs.map { String(format: "T4 %.1fms", $0) } ?? "-"
                                let t10 = trace.t10UIPresentedMs.map { String(format: "T10 %.1fms", $0) } ?? "-"
                                Text("\(t1) · \(t4) · \(t10)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else {
                Section {
                    Text("尚未连接到本地 agentd 服务。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("重新连接") {
                        Task { await store.connect() }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AgentPalette.canvas)
        .navigationTitle("运行诊断")
        .refreshable { await store.loadDiagnostics() }
    }
}
#endif
