import AVFoundation
import CoreAudio
import IOKit
import os
import Synchronization

/// Records from exactly one input device, talking to CoreAudio directly (touched only on the audio queue).
///
/// Deliberately not `AVAudioEngine`: creating its input node connects to the system-default input first, even when
/// another device is chosen right after. With AirPods as the default that alone flips their volume to the (louder)
/// call level for about two seconds, and it delays the first audio by over a second. An IOProc on the chosen device
/// touches nothing else and starts in ~50 ms.
final class MicrophoneCapture: @unchecked Sendable {
    /// Mono Float32 microphone audio at the device's sample rate, on a serial background queue. The buffer is yours.
    typealias Handler = (AVAudioPCMBuffer) -> Void

    private var deviceID = AudioDeviceID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var framer: Framer?
    private var lost: (() -> Void)?
    private var listenerToken = 0
    private let queue: DispatchQueue

    private static let log = Logger(subsystem: "dev.understudy.voice", category: "microphone")

    /// `queue` is where `start` and `stop` are called; device changes are handled there too.
    init(queue: DispatchQueue) { self.queue = queue }

    /// Opens the microphone.
    /// - Parameters:
    ///   - beforeCallMode: called if the only microphone left is on the headset that also plays the sound, which puts
    ///     it in call mode until the microphone is released: the moment to pause playback. False: don't open it.
    ///   - lost: the device went away while recording (unplugged, disconnected). It is closed already.
    func start(deviceUID: String?, beforeCallMode: () -> Bool, lost: @escaping () -> Void, handler: @escaping Handler) throws {
        stop()
        let candidates = MicrophoneRouting.candidates(
            selectedUID: deviceUID, defaultID: InputDevices.defaultInputID(), devices: InputDevices.all(),
            avoidHeadsetMic: true, builtInUsable: !Clamshell.isClosed
        )
        var failure: Error?
        for device in candidates {
            if device.isBluetooth, let output = InputDevices.defaultOutputID(), InputDevices.isBluetooth(output) {
                guard beforeCallMode() else { return }
            }
            do {
                try open(device.id, handler: handler)
                self.lost = lost
                return
            } catch {
                failure = error
                Self.log.error("Couldn't open \(device.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        throw failure ?? TalkError("No microphone is available.")
    }

    private func open(_ id: AudioDeviceID, handler: @escaping Handler) throws {
        guard let rate = Self.sampleRate(of: id), let framer = Framer(sampleRate: rate, handler: handler) else {
            throw TalkError("No microphone is available.")
        }
        var proc: AudioDeviceIOProcID?
        var status = AudioDeviceCreateIOProcIDWithBlock(&proc, id, nil, Self.makeIOBlock(framer))
        guard status == noErr, let proc else { throw Self.error(status) }

        deviceID = id
        procID = proc
        self.framer = framer
        // A headset can renegotiate its rate right after it opens, and another app can change a device's rate.
        listenerToken = Self.listeners.withLock { $0.add(self) }
        for selector in Self.watched {
            var address = Self.address(selector)
            AudioObjectAddPropertyListener(id, &address, Self.listener, UnsafeMutableRawPointer(bitPattern: listenerToken))
        }

        // Small portions, because every millisecond here delays the reply. Only this app's portions change.
        var frames = UInt32(rate / 48_000 * 512)
        var size = Self.address(kAudioDevicePropertyBufferFrameSize)
        AudioObjectSetPropertyData(id, &size, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)

        status = AudioDeviceStart(id, proc)
        guard status == noErr else {
            stop()
            throw Self.error(status)
        }
        // Catches a change from before the listeners were in place.
        deviceChanged()
        if procID == nil { throw TalkError("The microphone was disconnected.") }
    }

    /// Hands over everything recorded so far; the microphone stays open.
    func drain() { framer?.finish() }

    /// Releases the device right away, then hands over the last few milliseconds.
    func stop() {
        guard let procID else { return }
        AudioDeviceStop(deviceID, procID)
        AudioDeviceDestroyIOProcID(deviceID, procID)
        for selector in Self.watched {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListener(deviceID, &address, Self.listener, UnsafeMutableRawPointer(bitPattern: listenerToken))
        }
        Self.listeners.withLock { $0.remove(listenerToken) }
        framer?.finish()
        self.procID = nil
        framer = nil
        lost = nil
        deviceID = AudioDeviceID(kAudioObjectUnknown)
    }

    /// The device's sample rate changed, or it went away.
    private func deviceChanged() {
        guard procID != nil else { return }
        if InputDevices.uint32(deviceID, kAudioDevicePropertyDeviceIsAlive) != 1 {
            Self.log.error("The microphone went away while recording")
            let lost = lost
            stop()
            lost?()
        } else if let rate = Self.sampleRate(of: deviceID) {
            framer?.update(sampleRate: rate)
        }
    }

    // MARK: - Device changes

    /// Who listens, by token. CoreAudio only ever gets the number: a notification can still be under way when its
    /// listener is removed, so it must not hold a pointer to an object. (Its block-based calls can't be used: Swift
    /// wraps a closure in a new block each time, so removing one never finds it.)
    private struct Listeners {
        private struct Entry { weak var capture: MicrophoneCapture? }
        private var entries: [Int: Entry] = [:]
        private var last = 0

        mutating func add(_ capture: MicrophoneCapture) -> Int {
            last += 1
            entries[last] = Entry(capture: capture)
            return last
        }

        mutating func remove(_ token: Int) { entries[token] = nil }
        func capture(_ token: Int) -> MicrophoneCapture? { entries[token]?.capture }
    }

    private static let listeners = OSAllocatedUnfairLock(uncheckedState: Listeners())
    private static let watched = [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive]
    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, context in
        let token = Int(bitPattern: context)
        guard let capture = listeners.withLockUnchecked({ $0.capture(token) }) else { return noErr }
        // By the time this runs the capture may have moved on to another device.
        capture.queue.async { if capture.listenerToken == token { capture.deviceChanged() } }
        return noErr
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    // MARK: - CoreAudio

    private static func error(_ status: OSStatus) -> TalkError {
        TalkError("Couldn’t start the microphone (error \(status)).")
    }

    /// The rate of the audio the device hands to apps, which CoreAudio always converts to native Float32.
    private static func sampleRate(of id: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain
        )
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mSampleRate > 0, format.mChannelsPerFrame > 0 else { return nil }
        return format.mSampleRate
    }

    /// Built outside any actor: it runs on CoreAudio's real-time thread.
    private static func makeIOBlock(_ framer: Framer) -> AudioDeviceIOBlock {
        return { _, input, _, _, _ in framer.push(input) }
    }
}

/// Takes audio from CoreAudio's real-time thread to its own queue, in mono buffers of ~10 ms. The real-time thread only
/// copies samples into a ring: it never waits for a lock, allocates or runs recognizer work.
final class Framer: @unchecked Sendable {
    private static let chunk = 512
    /// 2.7 s at 48 kHz, in case the queue is held up. A power of two.
    private static let capacity = 1 << 17

    private let ring: UnsafeMutablePointer<Float>
    /// Samples ever written (by the real-time thread) and taken out (on `delivery`).
    private let written = Atomic<Int>(0)
    private let taken = Atomic<Int>(0)
    private let delivery = DispatchQueue(label: "dev.understudy.voice.microphone", qos: .userInteractive)
    private let ready: DispatchSourceUserDataAdd
    private let handler: MicrophoneCapture.Handler
    /// Only touched on `delivery`.
    private var format: AVAudioFormat

    init?(sampleRate: Double, handler: @escaping MicrophoneCapture.Handler) {
        guard let format = Self.makeFormat(sampleRate) else { return nil }
        self.format = format
        self.handler = handler
        ring = .allocate(capacity: Self.capacity)
        ready = DispatchSource.makeUserDataAddSource(queue: delivery)
        ready.setEventHandler { [weak self] in self?.deliver(all: false) }
        ready.activate()
    }

    deinit {
        ready.cancel()
        ring.deallocate()
    }

    private static func makeFormat(_ sampleRate: Double) -> AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
    }

    /// Real-time thread. Takes the first channel, like the recognizers did with multi-channel input before.
    func push(_ input: UnsafePointer<AudioBufferList>) {
        // The list can be empty while a device is being reconfigured.
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            let channels = Int(buffer.mNumberChannels)
            guard channels > 0, let data = buffer.mData else { continue }
            let samples = data.assumingMemoryBound(to: Float.self)
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            let start = written.load(ordering: .relaxed)
            let end = start + min(frames, Self.capacity - (start - taken.load(ordering: .acquiring)))
            for i in start..<end { ring[i & (Self.capacity - 1)] = samples[(i - start) * channels] }
            written.store(end, ordering: .releasing)
            if end / Self.chunk > start / Self.chunk { ready.add(data: 1) }
            return
        }
    }

    func update(sampleRate: Double) {
        delivery.async { [self] in
            guard sampleRate != format.sampleRate, let next = Self.makeFormat(sampleRate) else { return }
            deliver(all: true)
            format = next
        }
    }

    /// Hands over what is left; returns once the handler has seen everything.
    func finish() {
        delivery.sync { deliver(all: true) }
    }

    private func deliver(all: Bool) {
        var start = taken.load(ordering: .relaxed)
        let end = written.load(ordering: .acquiring)
        while end - start >= Self.chunk || (all && end > start) {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.chunk)),
                  let out = buffer.floatChannelData?[0] else { return }
            let count = min(end - start, Self.chunk)
            for i in 0..<count { out[i] = ring[(start + i) & (Self.capacity - 1)] }
            buffer.frameLength = AVAudioFrameCount(count)
            start += count
            taken.store(start, ordering: .releasing)
            handler(buffer)
        }
    }
}

enum Clamshell {
    /// True when a MacBook's lid is closed (its built-in microphone is disconnected then). One registry read.
    static var isClosed: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        return (value as? Bool) ?? false
    }
}
