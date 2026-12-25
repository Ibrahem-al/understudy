import Foundation
import Synchronization

/// The sound of one call as the ears got it (16 kHz mono, about 2 MB a minute), beside its transcript and under the same name. Off unless
/// the user switches it on, never sent anywhere, and only the user can read it. `--simulate … call NAME` runs a saved call again.
final class CallSound: Sendable {
    let file: URL
    private let wanted: @Sendable () -> Bool, trouble: @Sendable (String) -> Void
    private struct State { var handle: FileHandle?, bytes = 0, noted = 0, over = false }
    private let state = Mutex(State())

    init(beside transcript: URL, wanted: @escaping @Sendable () -> Bool = { Settings.saveSound }, trouble: @escaping @Sendable (String) -> Void) {
        file = transcript.deletingPathExtension().appendingPathExtension("wav"); self.wanted = wanted; self.trouble = trouble
    }

    /// Switching it off stops it at once, also in a call. Switched on, it starts with the next call: half a call would only confuse.
    func add(_ samples: [Float]) {
        let failure: String? = state.withLock { s in
            guard !s.over else { return nil }
            guard wanted() else { Self.close(&s); return nil }
            do {
                if s.handle == nil {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    guard FileManager.default.createFile(atPath: file.path, contents: Self.head(0), attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
                    s.handle = try FileHandle(forWritingTo: file); try s.handle!.seekToEnd()
                }
                let data = samples.map { Int16(max(-1, min(1, $0)) * 32767) }.withUnsafeBytes { Data($0) }
                try s.handle!.write(contentsOf: data); s.bytes += data.count
                // The length stands at the front of the file. Kept right all along, so the file is good after a crash too.
                if s.bytes - s.noted >= 64_000 { try Self.note(&s) }
                return nil
            } catch { Self.close(&s); return error.localizedDescription }
        }
        if let failure { trouble("The sound can't be saved: " + failure) }
    }
    func end() { state.withLock { Self.close(&$0) } }

    private static func note(_ s: inout State) throws { try s.handle?.seek(toOffset: 0); try s.handle?.write(contentsOf: head(s.bytes)); try s.handle?.seekToEnd(); s.noted = s.bytes }
    private static func close(_ s: inout State) { try? note(&s); try? s.handle?.close(); s.handle = nil; s.over = true }
    private static func head(_ bytes: Int) -> Data {
        var d = Data()
        func add<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d += Data("RIFF".utf8); add(UInt32(36 + bytes)); d += Data("WAVEfmt ".utf8); add(UInt32(16))
        add(UInt16(1)); add(UInt16(1)); add(UInt32(16_000)); add(UInt32(32_000)); add(UInt16(2)); add(UInt16(16))       // whole numbers, one channel
        d += Data("data".utf8); add(UInt32(bytes)); return d
    }

    /// The sound of all calls that is still there.
    static func saved(in folder: URL = CallTranscript.standardFolder) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "wav" }
    }
}
