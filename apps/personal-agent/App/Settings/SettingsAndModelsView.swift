#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import PersonalAgentContracts
import PersonalAgentAdapters

@MainActor
struct SettingsAndModelsView: View {
    @EnvironmentObject private var store: AgentAppStore
    @StateObject private var alarmKitController = PersonalAgentAlarmKitController()
    @State private var flashBaseURL = "https://api.deepseek.com"
    @State private var flashModelID = "deepseek-chat"
    @State private var flashAPIKey = ""
    @State private var dotBaseURL = ""
    @State private var dotAPIKey = ""
    @State private var quietHoursEnabled = true
    @State private var savedBanner: String?

    var body: some View {
        List {
            Section("TUTU") {
                LabeledContent("表达风格", value: "v\(Persona.version)")
                Text(Persona.style).font(.footnote).foregroundStyle(.secondary)
                Text("协作信息需要单独授权。照片只在本机识别文字，发送前可在草稿中检查。").font(.caption)
            }
            Section("对话模型") {
                TextField("API 地址", text: $flashBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("模型 ID", text: $flashModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Key（保存在本机 Keychain）", text: $flashAPIKey)
                Button("保存到 Keychain") {
                    let ok = AgentKeychainStore.shared.saveSecret(flashAPIKey, account: "flash_api_key")
                    savedBanner = ok ? "已保存到本机 Keychain" : "Keychain 保存失败"
                    flashAPIKey = ""
                }
                if let savedBanner {
                    Text(savedBanner).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("远程协作与静默时段") {
                TextField("dots-bridge 地址", text: $dotBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Bearer Key（Keychain）", text: $dotAPIKey)
                Button("保存 Dot Key") {
                    let ok = AgentKeychainStore.shared.saveSecret(dotAPIKey, account: "dots_bridge_api_key")
                    savedBanner = ok ? "已保存到本机 Keychain" : "Keychain 保存失败"
                    dotAPIKey = ""
                }
                Toggle(isOn: $quietHoursEnabled) {
                    Text("夜间静默时段（23:00–07:00）").monospacedDigit()
                }
            }

            Section("系统能力") {
                LabeledContent("AlarmKit 授权", value: alarmKitController.authState.rawValue)
                Text(alarmKitController.statusDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if alarmKitController.authState == .notDetermined {
                    Button("请求 AlarmKit 授权") {
                        Task { await alarmKitController.requestAuthorization() }
                    }
                }
                LabeledContent("快捷指令", value: "App Intents")
                LabeledContent("小组件与灵动岛", value: "已启用")
            }
            .task {
                await alarmKitController.refresh()
            }

            Section("本机能力清单") {
                if store.capabilities.isEmpty {
                    Text("尚未加载能力注册表").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(store.capabilities) { cap in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(cap.key.subSetting.map { "\(cap.key.operation) (\($0))" } ?? cap.key.operation)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text(cap.verificationStatus.rawValue)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            Text(cap.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(cap.key.backend.rawValue) · \(cap.key.osBuild) · \(cap.defaultRiskLevel.rawValue)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let reason = cap.reason {
                                Text(reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AgentPalette.canvas)
        .navigationTitle("模型与能力")
        .refreshable { await store.loadCapabilities() }
    }
}
#endif
