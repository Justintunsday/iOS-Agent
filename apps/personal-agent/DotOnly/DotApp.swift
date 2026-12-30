import SwiftUI
import Security

private enum Account {
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "TUTU.DotOnly",
         kSecAttrAccount as String: "default"]
    }

    static func read() throws -> DotCredentials? {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw CocoaError(.fileReadNoPermission) }
        return try JSONDecoder().decode(DotCredentials.self, from: data)
    }

    static func save(_ value: DotCredentials?) throws {
        let status: OSStatus
        if let value {
            let attrs: [String: Any] = [
                kSecValueData as String: try JSONEncoder().encode(value),
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let result = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
            status = result == errSecItemNotFound
                ? SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil) : result
        } else {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw CocoaError(.fileWriteNoPermission) }
    }
}

@main
struct DotApp: App {
    var body: some Scene { WindowGroup { DotChat() } }
}

private struct DotChat: View {
    @StateObject private var session = DotSession()
    @State private var avatar = AvatarDescriptor()
    @State private var profile = false
    @State private var settings = false
    @State private var draft = ""
    @State private var locked = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 4) {
                Button { settings = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }.floatingGlassCircle().accessibilityLabel("Dot 连接设置")
                Spacer(minLength: 0)
                TutuHeader(avatar: avatar, avatarState: .resolve(connected: session.connected,
                    sending: session.busy, processing: session.pendingID != nil, speaking: false),
                    visible: !settings && !profile) { profile = true }
                Spacer(minLength: 0)
                Button {
                    if session.endpoint.isEmpty { settings = true } else { session.reconnect() }
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }.floatingGlassCircle().disabled(session.busy).accessibilityLabel("重新连接 Dot")
            }.buttonStyle(.plain).fixedSize(horizontal: false, vertical: true)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(session.lines) { line in
                            Text(line.text).textSelection(.enabled)
                                .foregroundStyle(line.user ? Color.white : Color.primary)
                                .padding(13)
                                .background(line.user ? AgentPalette.userBubble : AgentPalette.agentBubble,
                                            in: RoundedRectangle(cornerRadius: 20))
                                .padding(line.user ? .leading : .trailing, 44)
                                .frame(maxWidth: .infinity, alignment: line.user ? .trailing : .leading)
                        }
                        Text(session.status).font(.footnote).foregroundStyle(.secondary)
                            .textSelection(.enabled).id("status")
                        if !session.connected && !session.busy {
                            Button("配置 Dot") { settings = true }.buttonStyle(.bordered)
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: session.lines.count) { _ in proxy.scrollTo("status", anchor: .bottom) }
            }
            HStack {
                TextField("发给 Dot", text: $draft, axis: .vertical)
                    .lineLimit(1...5).padding(12).floatingGlassCapsule(interactive: false)
                if session.busy || session.hasPending {
                    Button("停止等待") { session.stop() }
                } else {
                    Button {
                        session.send(draft)
                        draft = ""
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.largeTitle).frame(width: 44, height: 44)
                    }.disabled(!session.canSend || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("发送")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(AgentPalette.canvas.ignoresSafeArea())
        .sheet(isPresented: $settings) {
            DotSettings(session: session) { draft = "" }
        }
        .sheet(isPresented: $profile) { TutuProfile(avatar: $avatar, state: session.connected ? .idle : .offline) }
        .task {
            avatar.load()
            #if targetEnvironment(simulator)
            if CommandLine.arguments.contains("--import-fixture") {
                do { try avatar.replace(with: URL.documentsDirectory.appendingPathComponent("probe.tutumesh")) }
                catch { fatalError("Invalid synthetic portrait") }
            }
            #endif
            do {
                #if targetEnvironment(simulator)
                // A simctl ad-hoc launch has no provisioned Keychain access group.
                // Exercise a clean first launch without touching any stored credentials.
                let saved = try CommandLine.arguments.contains("--empty-account") ? nil : Account.read()
                #else
                let saved = try Account.read()
                #endif
                session.configure(saved)
            } catch { locked = true }
        }
        .onChange(of: phase) { next in
            if next == .active && !session.busy && session.connected { session.reconnect() }
        }
        .alert("无法读取钥匙串，请检查签名后重试。", isPresented: $locked) { Button("好") {} }
    }
}

private struct DotSettings: View {
    @ObservedObject var session: DotSession
    let clearDraft: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $address).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("API Key", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("Dot 桥接地址与密钥") } footer: {
                    Text("仅使用已授权的 default 频道。地址和密钥保存在本机钥匙串。更改连接会清空当前聊天。")
                }
                Button("保存并连接") {
                    let value = DotCredentials(endpoint: address.trimmingCharacters(in: .whitespacesAndNewlines),
                                               token: token.trimmingCharacters(in: .whitespacesAndNewlines))
                    guard value.valid else { failed = true; return }
                    save(value)
                }.disabled(session.busy)
                if !session.endpoint.isEmpty {
                    Button("移除连接", role: .destructive) { save(nil) }.disabled(session.busy)
                }
            }
            .navigationTitle("Dot 连接")
            .onAppear { address = session.endpoint }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .alert("请检查 HTTPS 地址、密钥和钥匙串权限。", isPresented: $failed) { Button("好") {} }
        }
    }

    private func save(_ value: DotCredentials?) {
        do {
            try Account.save(value)
            token = ""
            clearDraft()
            session.configure(value)
            dismiss()
        } catch { failed = true }
    }
}
