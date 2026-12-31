#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct AvatarDescriptor {
    var name = "TUTU"
    private(set) var portrait: UIImage?

    #if DOT_ONLY
    private(set) var mesh: OrbitPortrait?
    private static let bundledOptOutKey = "TutuDot.bundledPortraitHidden"
    static var bundledPortrait: URL? {
        Bundle.main.url(forResource: "TutuLocalPortrait", withExtension: "tutumesh")
    }
    #endif

    private var legacyFile: URL {
        URL.applicationSupportDirectory.appendingPathComponent("tutu-portrait.png")
    }

    private var file: URL {
        #if DOT_ONLY
        URL.applicationSupportDirectory.appendingPathComponent("tutu-portrait.data")
        #else
        legacyFile
        #endif
    }

    mutating func load() {
        #if DOT_ONLY
        mesh = nil
        if FileManager.default.fileExists(atPath: file.path) {
            guard let bytes = try? OrbitPortrait.read(file) else { return }
            guard let model = try? OrbitPortrait(data: bytes) else { return }
            if model.live {
                portrait = model.image(model.pixels(time: 0, activity: 0, tap: -1))
                if portrait != nil { mesh = model }
            } else {
                portrait = UIImage(data: bytes)
            }
            return
        }
        #endif
        portrait = UIImage(contentsOfFile: legacyFile.path)
        #if DOT_ONLY
        // An optional, locally packaged resource is read inside the signed app bundle.
        // Do not overwrite an imported image or restore an explicitly removed portrait.
        if portrait == nil, !UserDefaults.standard.bool(forKey: Self.bundledOptOutKey),
           let url = Self.bundledPortrait, let bytes = try? OrbitPortrait.read(url),
           let model = try? OrbitPortrait(data: bytes),
           let image = model.image(model.pixels(time: 0, activity: 0, tap: -1)) {
            portrait = image
            mesh = model.live ? model : nil
        }
        #endif
    }

    private func save(_ bytes: Data) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        #if DOT_ONLY
        if FileManager.default.fileExists(atPath: legacyFile.path) {
            try? FileManager.default.removeItem(at: legacyFile)
        }
        #endif
    }

    #if DOT_ONLY
    mutating func restoreBundled() throws {
        guard let url = Self.bundledPortrait else { throw CocoaError(.fileNoSuchFile) }
        try replace(with: url)
        UserDefaults.standard.removeObject(forKey: Self.bundledOptOutKey)
    }
    #endif

    mutating func replace(with url: URL?) throws {
        guard let url else {
            for url in Set([file, legacyFile]) where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            #if DOT_ONLY
            mesh = nil
            UserDefaults.standard.set(true, forKey: Self.bundledOptOutKey)
            #endif
            portrait = nil
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if DOT_ONLY
        if url.pathExtension.lowercased() == "tutumesh" {
            let bytes = try OrbitPortrait.read(url)
            let model = try OrbitPortrait(data: bytes)
            guard let image = model.image(model.pixels(time: 0, activity: 0, tap: -1)),
                  let data = (model.live ? Optional(bytes) : image.pngData()) else { throw CocoaError(.fileReadCorruptFile) }
            try save(data)
            mesh = model.live ? model : nil
            portrait = image
            return
        }
        #endif
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let data = UIImage(cgImage: pixels).pngData() else { throw CocoaError(.fileReadCorruptFile) }
        try save(data)
        #if DOT_ONLY
        mesh = nil
        #endif
        portrait = UIImage(cgImage: pixels)
    }
}

struct AvatarPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.76 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.94 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

@MainActor
protocol AvatarSurface: View {
    init(avatar: AvatarDescriptor, state: AvatarState, visible: Bool)
}

struct TutuAvatar: AvatarSurface {
    let avatar: AvatarDescriptor
    let state: AvatarState
    let visible: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    var body: some View {
        #if DOT_ONLY && targetEnvironment(simulator)
        let staticMode = reduced || CommandLine.arguments.contains("--static-avatar")
        #else
        let staticMode = reduced
        #endif
        let live = state.animates(visible: visible && appeared && phase == .active, reduceMotion: staticMode)
        // Keep a stable parent across static/live transitions. A Group forwards
        // appearance callbacks to the changing child, feeding back into appeared.
        ZStack {
            #if DOT_ONLY
            if let mesh = avatar.mesh, let portrait = avatar.portrait {
                if live {
                    LivePortrait(mesh: mesh, fallback: portrait, state: state).id(mesh.id)
                } else {
                    Image(uiImage: portrait).resizable().scaledToFit()
                }
            } else if avatar.portrait == nil {
                artwork(0)
            } else {
                scheduledArtwork(live)
            }
            #else
            scheduledArtwork(live)
            #endif
        }
        #if DOT_ONLY
        .mask { if avatar.mesh == nil { Circle() } else { Rectangle() } }
        #else
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
        #endif
        .overlay(alignment: .bottomTrailing) {
            if state != .idle {
                Image(systemName: statusIcon)
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 17, height: 17)
                    .background(.regularMaterial, in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(avatar.name)
        .accessibilityValue(state.rawValue)
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
    }

    @ViewBuilder
    private func scheduledArtwork(_ live: Bool) -> some View {
        if live {
            TimelineView(.animation(minimumInterval: 1.0 / 15)) { tick in
                artwork(tick.date.timeIntervalSinceReferenceDate)
            }
        } else {
            artwork(0)
        }
    }

    @ViewBuilder
    private func artwork(_ time: Double) -> some View {
        if let portrait = avatar.portrait {
            GeometryReader { proxy in
                Image(uiImage: portrait).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(1.045 + 0.04 * sin(time * 2.4))
            }
        } else {
            #if DOT_ONLY
            Text("导入").font(.caption.bold()).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.thinMaterial)
            #else
            face(time)
            #endif
        }
    }

    private var statusIcon: String {
        switch state {
        case .offline: return "bolt.slash"
        case .sending: return "arrow.up"
        case .thinking: return "ellipsis"
        case .speaking: return "waveform"
        case .idle: return "checkmark"
        }
    }

    // A mint night sky and a small cream rabbit. Coordinates use a 100-point square.
    private func face(_ time: Double) -> some View {
        let blink = time > 0 && time.truncatingRemainder(dividingBy: 3.4) < 0.20
        let lift = sin(time * (state == .sending ? 6 : 2.4)) * 4.2
        let look = state == .thinking ? sin(time * 2) * 4 : 0
        let cream = Color(red: 1, green: 0.96, blue: 0.84)
        let ink = Color(red: 0.15, green: 0.14, blue: 0.23)
        return Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            context.fill(Path(CGRect(x: 0, y: 0, width: 100, height: 100)),
                         with: .linearGradient(Gradient(colors: [.mint, .indigo]),
                                               startPoint: .zero, endPoint: CGPoint(x: 90, y: 95)))
            context.translateBy(x: 0, y: lift)
            for x in [CGFloat(27), 54] {
                let twitch: Double = x == 54 && time > 0 ? 9 * pow(max(0, sin(time * 3)), 6) : 0
                context.fill(Path(ellipseIn: CGRect(x: x, y: 9 + twitch, width: 19, height: 49 - twitch)), with: .color(cream))
                context.fill(Path(ellipseIn: CGRect(x: x + 5, y: 16 + twitch, width: 9, height: 28 - twitch)), with: .color(.pink.opacity(0.34)))
            }
            context.fill(Path(ellipseIn: CGRect(x: 12, y: 34, width: 76, height: 59)), with: .color(cream))
            for x in [CGFloat(32), 60] {
                context.fill(Path(ellipseIn: CGRect(x: x + look, y: blink ? 60 : 54, width: 8, height: blink ? 2 : 12)), with: .color(ink))
                context.fill(Path(ellipseIn: CGRect(x: x * 1.4 - 21, y: 67, width: 12, height: 6)), with: .color(.pink.opacity(0.35)))
            }
            let mouth = state == .speaking ? 7 + 3 * sin(time * 12) : 4
            context.fill(Path(ellipseIn: CGRect(x: 46, y: 68, width: 8, height: mouth)), with: .color(ink))
        }
    }
}

struct TutuProfile: View {
    @Binding var avatar: AvatarDescriptor
    let state: AvatarState
    @Environment(\.dismiss) private var dismiss
    #if DOT_ONLY
    private let importTypes: [UTType] = [.data]
    private let importLabel = "导入图片或 .tutumesh 网格"
    private let clearLabel = "移除本机头像"
    #else
    private let importTypes: [UTType] = [.image]
    private let importLabel = "从文件导入头像"
    private let clearLabel = "恢复默认头像"
    #endif
    @State private var importing = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        TutuAvatar(avatar: avatar, state: state, visible: !importing)
                            .frame(width: 112, height: 112)
                            .accessibilityHidden(true)
                        Text(avatar.name).font(.title2.bold())
                        Text(state.rawValue).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                Section {
                    #if DOT_ONLY
                    if AvatarDescriptor.bundledPortrait != nil {
                        Button("使用内置头像") {
                            do { try avatar.restoreBundled() } catch { failed = true }
                        }
                    }
                    #endif
                    Button(importLabel) { importing = true }
                    if avatar.portrait != nil {
                        Button(clearLabel, role: .destructive) { replace(nil) }
                    }
                } footer: {
                    #if DOT_ONLY
                    Text("动态网格或图片仅存于本机，不随对话同步。轻点上方头像查看反应。")
                    #else
                    Text("仅在本机保存缩略图，不随对话同步。")
                    #endif
                }
            }
            .navigationTitle("TUTU 资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: importTypes) { result in
                switch result {
                case .success(let url): replace(url)
                case .failure: failed = true
                }
            }
            .alert("无法更新头像，请检查文件格式、版本、完整性或存储空间。", isPresented: $failed) {
                Button("好", role: .cancel) {}
            }
        }
    }

    private func replace(_ url: URL?) {
        do { try avatar.replace(with: url) } catch { failed = true }
    }
}
#endif
