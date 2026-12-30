import UIKit

/// Projects the bounded local interchange on import. Persist only the resulting portrait.
enum OrbitPortrait {
    static func read(_ url: URL) throws -> UIImage {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 1_000_001), data.count <= 1_000_000 else { throw invalid }
        let side = 384
        var rgba = Data(count: side * side * 4)
        let ok = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            rgba.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                tutu_project(src.bindMemory(to: UInt8.self).baseAddress, src.count,
                             dst.bindMemory(to: UInt8.self).baseAddress, dst.count)
            }
        }
        guard ok == 1, let provider = CGDataProvider(data: rgba as CFData),
              let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: side*4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw invalid }
        return UIImage(cgImage: cg)
    }
}
