import SwiftUI
import UIKit

struct OrbitPortrait: Sendable {
    let id = UUID()
    let data: Data
    let pack: PortraitPack?

    init(data: Data) throws {
        (pack, self.data) = try PortraitPack.unwrap(data)
    }

    static func read(_ url: URL) throws -> Data {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 1_200_001), data.count <= 1_200_000 else { throw invalid }
        return data
    }

    var live: Bool { data.starts(with: "TUTUM02\0".utf8) }

    func pixels(time: Double, activity: Int32, tap: Double) -> Data? {
        let side = live ? 256 : 384
        var rgba = Data(count: side * side * 4)
        let ok = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            rgba.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                let p = src.bindMemory(to: UInt8.self).baseAddress
                let out = dst.bindMemory(to: UInt8.self).baseAddress
                return live ? tutu_frame(p, src.count, out, dst.count, time, activity, tap)
                            : tutu_project(p, src.count, out, dst.count)
            }
        }
        return ok == 1 ? rgba : nil
    }

    func image(_ rgba: Data?) -> UIImage? {
        let side = live ? 256 : 384
        guard let rgba, let provider = CGDataProvider(data: rgba as CFData),
              let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: side*4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}

private actor FrameWorker {
    static let shared = FrameWorker()
    func render(_ mesh: OrbitPortrait, time: Double, activity: Int32, tap: Double) -> Data? {
        guard !Task.isCancelled else { return nil }
        return mesh.pixels(time: time, activity: activity, tap: tap)
    }
}

struct LivePortrait: View {
    let mesh: OrbitPortrait
    let fallback: UIImage
    let state: AvatarState
    @State private var frame: UIImage?
    @State private var lastTap = -1.0

    var body: some View {
        Image(uiImage: frame ?? fallback).resizable().scaledToFit()
            .simultaneousGesture(TapGesture().onEnded { lastTap = ProcessInfo.processInfo.systemUptime })
            .task(id: state.rawValue) {
                // Serial, back-pressured and cancelled when this surface disappears.
                let activity: Int32 = state == .thinking ? 2 : state == .sending ? 1 : 0
                while !Task.isCancelled {
                    let now = ProcessInfo.processInfo.systemUptime
                    let pixels = await FrameWorker.shared.render(mesh, time: now, activity: activity,
                        tap: lastTap < 0 ? -1 : now-lastTap)
                    guard !Task.isCancelled else { return }
                    frame = mesh.image(pixels)
                    do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                }
            }
    }
}
