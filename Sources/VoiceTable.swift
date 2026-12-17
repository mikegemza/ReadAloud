import Foundation
import CryptoKit

/// Layout of the pinned Kokoro v1.0 voices.bin and matching ONNX id2speaker.
/// The model has a fixed 54-speaker dimension. Slot 27 (normally bm_lewis)
/// is unused by Read Aloud and is repurposed ONLY in a disposable table.
enum VoiceTable {
    static let count = 54
    static let values = 510 * 256
    static let bytes = values * MemoryLayout<Float32>.size
    static let fable = 25
    static let george = 26
    static let mix = 27
    enum Failure: Error { case incompatible, incorrectBlend }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func prepare(_ original: Data, blend: VoiceBlend = VoiceBlend()) throws -> Data {
        guard blend.valid, original.count == count * bytes,
              digest(original) == "1c5a5b983d3d50d8586d437a51f3faa2da7919ce76a013c081e65671a3447c29"
        else { throw Failure.incompatible }

        // Every style vector, including every sequence length, is blended
        // before inference. Each Float32 is stored little-endian.
        var result = original
        let first = Int(blend.first.rawValue), second = Int(blend.second.rawValue)
        let weight = Float32(blend.percent) / 100
        result.withUnsafeMutableBytes { raw in
            for i in 0..<values {
                let a = raw.loadUnaligned(fromByteOffset: (first * values + i) * 4, as: UInt32.self)
                let b = raw.loadUnaligned(fromByteOffset: (second * values + i) * 4, as: UInt32.self)
                let x = Float32(bitPattern: UInt32(littleEndian: a))
                let y = Float32(bitPattern: UInt32(littleEndian: b))
                let average = x * weight + y * (1 - weight)
                raw.storeBytes(of: average.bitPattern.littleEndian,
                               toByteOffset: (mix * values + i) * 4, as: UInt32.self)
            }
        }
        // Independent reference digest covers all 54 slots, not just the mix.
        guard blend != VoiceBlend() || digest(result) == "04474d02fe8d4331d4c66104faa2c609fda25fac739d68c2e7dabc01474fd771"
        else { throw Failure.incorrectBlend }
        return result
    }

    /// sherpa-onnx takes a filename and reads the table during engine creation.
    /// Only model data is staged here. The folder never holds replies or audio.
    static func withPreparedFile<T>(source: URL, blend: VoiceBlend = VoiceBlend(), load: (URL) throws -> T) throws -> T {
        let table = try prepare(Data(contentsOf: source), blend: blend)
        try Task.checkCancellation()
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("ReadAloud-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        let file = temp.appendingPathComponent("voices.bin")
        try table.write(to: file, options: .withoutOverwriting)
        guard try Data(contentsOf: file) == table else { throw Failure.incorrectBlend }
        try Task.checkCancellation()
        return try load(file)
    }
}
