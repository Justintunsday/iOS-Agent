import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
import ImageIO
import CoreTransferable

// Only small previews survive selection. Never retain provider URLs or original data.
struct LocalPreview: Sendable, Transferable {
    let name: String
    let size: Int
    let thumbnail: CGImage?
    let excerpt: String?
    static let limit = 10 * 1024 * 1024

    enum Issue: LocalizedError {
        case access, size, type
        var errorDescription: String? {
            switch self {
            case .access: return "无法读取文件。请确认文件已下载、文件提供方可用，并检查侧载签名与系统权限。图片也可从「照片」选择。"
            case .size: return "仅支持非空、最大 10 MB 的附件。"
            case .type: return "格式不支持或内容损坏。请选择 JPEG、PNG、HEIC、PDF 或 UTF-8 TXT。"
            }
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            try read(file.file, imageOnly: true)
        }
    }

    static func read(_ url: URL, imageOnly: Bool = false) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw Issue.access }
        guard let length = info.fileSize, (1...limit).contains(length) else { throw Issue.size }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let bytes = try file.read(upToCount: limit + 1), bytes.count == length else { throw Issue.size }
        return try decode(bytes, name: imageOnly ? "照片" : url.lastPathComponent, imageOnly: imageOnly)
    }

    static func decode(_ bytes: Data, name: String, imageOnly: Bool) throws -> Self {
        guard (1...limit).contains(bytes.count) else { throw Issue.size }
        let suffix = (name as NSString).pathExtension.lowercased()
        if !imageOnly && suffix == "txt" {
            guard !bytes.contains(0), let string = String(data: bytes, encoding: .utf8) else { throw Issue.type }
            return Self(name: name, size: bytes.count, thumbnail: nil, excerpt: String(string.prefix(160)))
        }
        if !imageOnly && suffix == "pdf" {
            guard bytes.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: bytes as CFData),
                  let pdf = CGPDFDocument(provider), !pdf.isEncrypted, pdf.numberOfPages > 0,
                  let page = pdf.page(at: 1) else { throw Issue.type }
            let box = CGRect(x: 0, y: 0, width: 224, height: 288)
            guard let ctx = CGContext(data: nil, width: 224, height: 288, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Issue.type }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(box)
            ctx.concatenate(page.getDrawingTransform(.mediaBox, rect: box, rotate: 0, preserveAspectRatio: true))
            ctx.drawPDFPage(page)
            return Self(name: name, size: bytes.count, thumbnail: ctx.makeImage(), excerpt: "PDF · \(pdf.numberOfPages) 页")
        }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), [UTType.jpeg, .png, .heic].contains(type),
              imageOnly || UTType(filenameExtension: suffix) == type,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16384).contains(width), (1...16384).contains(height), width * height <= 64_000_000,
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512
              ] as CFDictionary) else { throw Issue.type }
        return Self(name: name, size: bytes.count, thumbnail: thumb, excerpt: nil)
    }
}

struct CameraSheet: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(_ finish: @escaping (UIImage?) -> Void) { self.finish = finish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}

@MainActor
final class LocalAttachments: ObservableObject {
    @Published var menu = false
    @Published var camera = false
    @Published var photos = false
    @Published var files = false
    @Published var photo: PhotosPickerItem?
    @Published var pending: LocalPreview?
    @Published var loading = false
    @Published var error = ""
    private var worker: Task<Void, Never>?
    var blocksSend: Bool { pending != nil || loading }

    func clear() {
        worker?.cancel()
        worker = nil
        loading = false
        pending = nil
        photo = nil
        menu = false
    }

    func openCamera() {
        menu = false
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            error = "当前设备没有可用相机。"
            return
        }
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                error = "相机访问未获允许，请在系统设置中检查权限。"
                return
            }
            camera = true
        }
    }

    func load(_ operation: @escaping @Sendable () async throws -> LocalPreview) {
        worker?.cancel()
        loading = true
        worker = Task {
            do {
                let result = try await operation()
                guard !Task.isCancelled else { return }
                pending = result
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? LocalPreview.Issue ?? .access).localizedDescription
            }
            loading = false
        }
    }

    func select(_ result: Result<URL, Error>) {
        files = false
        switch result {
        case .success(let url): load { try LocalPreview.read(url) }
        case .failure(let failure):
            if (failure as? CocoaError)?.code != .userCancelled { error = LocalPreview.Issue.access.localizedDescription }
        }
    }
}

struct AttachmentControls: ViewModifier {
    @ObservedObject var state: LocalAttachments

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $state.photos, selection: $state.photo, matching: .images, preferredItemEncoding: .automatic)
            .onChange(of: state.photo) { item in
                guard let item else { return }
                state.photo = nil
                state.load {
                    guard let preview = try await item.loadTransferable(type: LocalPreview.self) else {
                        throw LocalPreview.Issue.type
                    }
                    return preview
                }
            }
            .fileImporter(isPresented: $state.files, allowedContentTypes: [.jpeg, .png, .heic, .pdf, .plainText]) {
                state.select($0)
            }
            .fullScreenCover(isPresented: $state.camera) {
                CameraSheet { image in
                    state.camera = false
                    guard let image else { return }
                    guard let bytes = image.jpegData(compressionQuality: 0.82) else {
                        state.error = LocalPreview.Issue.type.localizedDescription
                        return
                    }
                    state.load { try LocalPreview.decode(bytes, name: "拍摄照片", imageOnly: true) }
                }.ignoresSafeArea()
            }
            .alert("无法添加附件", isPresented: Binding(get: { !state.error.isEmpty },
                set: { if !$0 { state.error = "" } })) { Button("好") {} } message: { Text(state.error) }
    }
}

struct ImportMenu: View {
    @ObservedObject var state: LocalAttachments
    @ScaledMetric private var width: CGFloat = 198

    private func row(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                    .frame(width: 40, height: 40)
                    .background(Color(uiColor: .secondarySystemBackground).opacity(0.84), in: Circle())
                    .overlay(Circle().strokeBorder(.primary.opacity(0.055)))
                    .accessibilityHidden(true)
                Text(name).font(.body)
                Spacer()
            }.padding(.horizontal, 10).frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var body: some View {
        VStack(spacing: 0) {
            row("相机", "camera") { state.openCamera() }
            row("照片", "photo") { state.menu = false; state.photos = true }
            row("文件", "folder") { state.menu = false; state.files = true }
        }.padding(.vertical, 7).frame(width: min(width, 286))
            .floatingGlassPopover(cornerRadius: 32)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { state.menu = false }
    }
}

struct LocalPreviewBar: View {
    @ObservedObject var state: LocalAttachments
    var body: some View {
        HStack(spacing: 10) {
            if state.loading {
                ProgressView()
                Text("正在读取本地文件…")
            } else if let item = state.pending {
                if let thumb = item.thumbnail {
                    Image(decorative: thumb, scale: 1).resizable().scaledToFit()
                        .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.subheadline.bold()).lineLimit(1)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)).font(.caption)
                    if let text = item.excerpt { Text(verbatim: text).font(.caption).lineLimit(2) }
                    Text("仅本机预览。桥接只支持文字，请移除附件后发送。").font(.footnote)
                }
            }
            Spacer(minLength: 0)
            Button { state.clear() } label: {
                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
            }.accessibilityLabel("移除附件")
        }.padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
            .padding(.horizontal, 12)
    }
}
