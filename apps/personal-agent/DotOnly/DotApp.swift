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
    @StateObject private var attachments = LocalAttachments()
    @StateObject private var session = DotSession()
    @State private var avatar = AvatarDescriptor()
    @State private var profile = false
    @State private var settings = false
    @State private var draft = ""
    @State private var locked = false
    @Environment(\.scenePhase) private var phase

    @State private var fixtureStatic = false
    @FocusState private var focused: Bool
    @State private var notice = ""

    @State private var headerHeight: CGFloat = 104
    @State private var inputHeight: CGFloat = 68
    @State private var readingHistory = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct EdgePosition: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    private enum Design17 {
        static let blue = Color(red: 0, green: 0.66, blue: 0.97)
        static let margin: CGFloat = 20
        static let radius: CGFloat = 24
        static let control: CGFloat = 46
    }

    private var matchStatus: String {
        guard let pack = avatar.mesh?.pack else { return "本地头像未关联资源版本，可导入新版形象包" }
        let detail = "SDK \(pack.sdk) · \(pack.revision.prefix(8))"
        guard let profile = session.profile else { return "本地资源 \(detail) · 待核对" }
        return pack.matches(profile) ? "本地形象匹配 · \(detail)" : "配置不匹配，暂用本地头像，请导入对应资源包"
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 0) {
            Button { focused = false; attachments.menu = false; settings = true } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(Color(uiColor: .label)).frame(width: 18, height: 2)
                    Capsule().fill(Color(uiColor: .label)).frame(width: 12, height: 2)
                }.foregroundStyle(Color.primary).frame(width: Design17.control, height: Design17.control).contentShape(Circle())
            }.floatingGlassCircle().accessibilityLabel("连接与形象同步")
            Spacer(minLength: 0)
            TutuHeader(avatar: avatar, avatarState: .resolve(connected: session.connected,
                sending: session.busy, processing: session.pendingID != nil, speaking: false),
                visible: !settings && !profile && !fixtureStatic && !attachments.camera && !attachments.photos && !attachments.files) { focused = false; attachments.menu = false; profile = true }
            Spacer(minLength: 0)
            Button { notice = "当前 Dot 桥接不支持通话" } label: {
                Image(systemName: "phone").font(.title2).frame(width: Design17.control, height: Design17.control)
            }.floatingGlassCircle().accessibilityLabel("通话不可用")
        }.buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 4)
    }

    private func message(_ line: DotLine) -> some View {
        let markdown = try? AttributedString(markdown: line.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(line.user ? AttributedString(line.text) : markdown ?? AttributedString(line.text))
            .textSelection(.enabled).foregroundStyle(line.user ? Color.white : Color.primary)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(line.user ? Design17.blue : AgentPalette.agentBubble,
                        in: RoundedRectangle(cornerRadius: Design17.radius, style: .continuous))
            .frame(maxWidth: 520, alignment: line.user ? .trailing : .leading)
            .padding(line.user ? .leading : .trailing, 54)
            .frame(maxWidth: .infinity, alignment: line.user ? .trailing : .leading)
    }

    private func transcript(height: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(session.lines) { line in message(line) }
                    if !session.connected || session.busy || session.status != "已回复" {
                        Text(session.status).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if let warning = session.recoveryWarning {
                        Text(warning).font(.footnote).foregroundStyle(.secondary)
                    }
                    if session.recoveryAvailable {
                        Button("恢复等待（不重发）") { session.restore() }.buttonStyle(.borderedProminent)
                        Button("清除本机回执", role: .destructive) { session.discardRecovery() }
                    } else if !session.connected && !session.busy {
                        Button(session.endpoint.isEmpty ? "配置 Dot" : "重新连接") {
                            if session.endpoint.isEmpty { settings = true } else { session.reconnect() }
                        }.buttonStyle(.bordered)
                    }

                }
                .padding(.horizontal, Design17.margin)
                .frame(minHeight: max(0, height - headerHeight - inputHeight - 16), alignment: .bottom)
                .padding(.top, headerHeight + 6)
                .padding(.bottom, inputHeight + 10)
                .background {
                    GeometryReader { bounds in
                        Color.clear.preference(key: EdgePosition.self,
                            value: bounds.frame(in: .named("messages")).maxY)
                    }
                }
                .id("end")
            }
            .coordinateSpace(name: "messages")
            .onPreferenceChange(EdgePosition.self) { edge in
                Task { @MainActor in readingHistory = edge > height + 64 }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: session.lines.count) { _ in
                if !readingHistory || session.lines.last?.user == true {
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
            .onChange(of: height) { _ in
                if !readingHistory || focused { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: inputHeight) { _ in
                if !readingHistory { proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if readingHistory && !attachments.menu {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo("end", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down").frame(width: 44, height: 44)
                    }.floatingGlassCircle().accessibilityLabel("回到最新消息")
                        .padding(.bottom, inputHeight + 8)
                }
            }
        }
    }

    private func measure(_ height: Binding<CGFloat>) -> some View {
        GeometryReader { bounds in
            Color.clear.onAppear { height.wrappedValue = bounds.size.height }
                .onChange(of: bounds.size.height) { height.wrappedValue = $0 }
        }
    }

    private func toggleImports() {
        if !attachments.menu { focused = false }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { attachments.menu.toggle() }
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if attachments.blocksSend { LocalPreviewBar(state: attachments) }
            inputRow
        }
        .modifier(AttachmentControls(state: attachments))
    }

    private var inputRow: some View {
        HStack(spacing: 2) {
            Button(action: toggleImports) {
                Image(systemName: attachments.menu ? "xmark" : "plus").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel(attachments.menu ? "关闭附件菜单" : "添加附件")
            TextField("发消息", text: $draft, axis: .vertical)
                .focused($focused).lineLimit(1...5).accessibilityLabel("消息内容")
            Button { notice = "当前版本不支持语音输入，可使用系统键盘听写" } label: {
                Image(systemName: "mic").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("语音输入不可用")
            if session.busy || session.hasPending {
                Button { session.stop() } label: {
                    Image(systemName: "stop.circle.fill").font(.largeTitle).frame(width: 44, height: 44)
                }.accessibilityLabel("停止本机等待")
            } else {
                Button {
                    guard !attachments.blocksSend else { return }
                    attachments.menu = false
                    session.send(draft)
                    draft = ""
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.largeTitle)
                        .foregroundStyle(Design17.blue).frame(width: 44, height: 44)
                }.opacity(attachments.blocksSend ? 0.35 : 1)
                    .disabled(attachments.blocksSend || !session.canSend || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送")
            }
        }.buttonStyle(.plain).padding(4).floatingComposerSurface()
            .padding(.horizontal, 12).padding(.vertical, 8)
    }

    var body: some View {
        GeometryReader { viewport in
            ZStack(alignment: .bottomLeading) {
                transcript(height: viewport.size.height)
                    .accessibilityHidden(attachments.menu)
                VStack(spacing: 0) {
                    header.background { measure($headerHeight) }
                        .background {
                            LinearGradient(colors: [Color(uiColor: .systemBackground).opacity(0.88),
                                Color(uiColor: .systemBackground).opacity(0.45), .clear],
                                startPoint: .top, endPoint: .bottom)
                                .ignoresSafeArea(edges: .top).allowsHitTesting(false)
                        }
                    Spacer(minLength: 0)
                }
                if attachments.menu {
                    Color.clear.contentShape(Rectangle()).onTapGesture { attachments.menu = false }
                        .accessibilityLabel("关闭附件菜单")
                    ImportMenu(state: attachments)
                        .padding(.leading, 12)
                        .padding(.bottom, inputHeight + 2)
                        .transition(.scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity))
                }
                composer.background { measure($inputHeight) }
                    .background {
                        LinearGradient(colors: [.clear, Color(uiColor: .systemBackground).opacity(0.83)],
                            startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea(.container, edges: .bottom).allowsHitTesting(false)
                    }
            }
        }
        .onChange(of: focused) { if $0 { attachments.menu = false } }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .alert(notice, isPresented: Binding(get: { !notice.isEmpty }, set: { if !$0 { notice = "" } })) { Button("好") {} }
        .onChange(of: session.profile) { avatar.name = $0?.name ?? "TUTU" }
        .sheet(isPresented: $settings) {
            DotSettings(session: session, matchStatus: matchStatus) { draft = ""; attachments.clear() }
        }
        .sheet(isPresented: $profile) { TutuProfile(avatar: $avatar, state: session.connected ? .idle : .offline) }
        .task {
            avatar.load()
            #if targetEnvironment(simulator)
            if CommandLine.arguments.contains("--import-fixture") {
                guard avatar.mesh != nil else { fatalError("Bundled portrait did not load") }
                do {
                    try avatar.replace(with: nil)
                    avatar.load()
                    guard avatar.mesh == nil, avatar.portrait == nil else { fatalError("Portrait opt-out failed") }
                    try avatar.restoreBundled()
                    guard avatar.mesh != nil else { fatalError("Bundled portrait restore failed") }
                    try avatar.replace(with: URL.documentsDirectory.appendingPathComponent("probe.tutumesh"))
                }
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
                #if DOT_FIXTURE
                if CommandLine.arguments.contains("--import-fixture") {
                    let dir = URL.documentsDirectory
                    func signal(_ name: String) throws {
                        try Data([1]).write(to: dir.appendingPathComponent(name), options: .atomic)
                    }
                    func receive(_ name: String) async throws -> String {
                        for _ in 0..<1200 {
                            if let data = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) {
                                return data.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            try await Task.sleep(for: .milliseconds(250))
                        }
                        throw CocoaError(.fileReadUnknown)
                    }
                    _ = try await receive("freeze")
                    fixtureStatic = true
                    avatar = AvatarDescriptor()
                    avatar.load()
                    guard avatar.mesh != nil else { fatalError("Portrait reload failed") }
                    try signal("frozen")
                    let endpoint = try await receive("endpoint")
                    fixtureStatic = false
                    session.clearProfile()
                    session.configure(DotCredentials(endpoint: endpoint, token: "fixture"))
                    for _ in 0..<300 {
                        if session.canSend { break }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    session.send("normal")
                    draft = "s"
                    focused = true
                    for _ in 0..<600 {
                        if session.lines.count == 2 && session.profile?.name == "Nova" && focused {
                            try signal("replied")
                            _ = try await receive("show-menu")
                            draft = "Local draft\nSecond line\nThird line"
                            toggleImports()
                            try signal("menu-ready")
                            _ = try await receive("show-preview")
                            attachments.menu = false
                            draft = "s"
                            let path = dir.appendingPathComponent("Fixture.txt")
                            try Data("Local preview only".utf8).write(to: path)
                            attachments.select(.success(path))
                            for _ in 0..<100 where attachments.loading {
                                try await Task.sleep(for: .milliseconds(100))
                            }
                            guard attachments.pending?.excerpt == "Local preview only", attachments.blocksSend else {
                                fatalError("Preview or send guard missing")
                            }
                            try signal("preview-ready")
                            _ = try await receive("remove-preview")
                            attachments.clear()
                            guard !attachments.blocksSend, session.lines.count == 2, draft == "s" else {
                                fatalError("Removal changed chat")
                            }
                            attachments.select(.failure(LocalPreview.Issue.access))
                            guard !attachments.error.isEmpty else { fatalError("Missing provider error") }
                            attachments.error = ""
                            for data in [Data(), Data([0,1]), Data(count: LocalPreview.limit+1)] {
                                guard (try? LocalPreview.decode(data, name: "bad.txt", imageOnly: false)) == nil else {
                                    fatalError("Invalid document accepted")
                                }
                            }
                            guard let png = avatar.portrait?.pngData(),
                                  try LocalPreview.decode(png, name: "test.png", imageOnly: false).thumbnail != nil else {
                                fatalError("Image preview failed")
                            }
                            try signal("removed")
                            return
                        }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    throw CocoaError(.fileReadUnknown)
                }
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
    let matchStatus: String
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
                Section("官方形象") {
                    Button("同步官方形象") { session.sync(manual: true) }.disabled(!session.connected)
                    Text(session.syncStatus)
                    Text(matchStatus).font(.footnote)
                    Text("仅同步名称与外观配置。点头像使用内置资源或导入本地文件，连接时每 15 分钟至多自动刷新一次。").font(.footnote)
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
