import CoreAudio
import Foundation

public struct InputDevice: Equatable, Hashable, Identifiable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let transport: UInt32

    public init(id: AudioDeviceID, uid: String, name: String, transport: UInt32) {
        self.id = id
        self.uid = uid
        self.name = name
        self.transport = transport
    }

    public var isBluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    public var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }

    public var isWired: Bool {
        [kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypePCI,
         kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypeDisplayPort].contains(transport)
    }
}

/// Picks the microphone a dictation actually records from.
public enum MicrophoneRouting {
    /// Returns the device to open, or nil for "the system default input".
    ///
    /// An explicitly chosen device always wins. With `avoidHeadsetMic`, a Bluetooth system-default input
    /// (AirPods etc.) is swapped for the built-in microphone, or a wired one, because opening a Bluetooth headset's
    /// microphone switches its audio into call (HFP) mode: whatever is playing turns loud and low-quality.
    /// `builtInUsable` is false when the lid is closed (the built-in mic is disconnected then).
    public static func resolve(
        selectedUID: String?,
        defaultID: AudioDeviceID?,
        devices: [InputDevice],
        avoidHeadsetMic: Bool,
        builtInUsable: Bool = true
    ) -> InputDevice? {
        if let selectedUID, let chosen = devices.first(where: { $0.uid == selectedUID }) { return chosen }
        guard avoidHeadsetMic, let defaultID,
              let current = devices.first(where: { $0.id == defaultID }), current.isBluetooth else { return nil }
        if builtInUsable, let builtIn = devices.first(where: \.isBuiltIn) { return builtIn }
        return devices.first(where: \.isWired)
    }

    /// The microphones to try, best first. A headset microphone that `resolve` avoids comes last, so it is used only
    /// when nothing else opens. With the lid closed the built-in one is left out: it still opens, but only delivers
    /// silence.
    public static func candidates(
        selectedUID: String?,
        defaultID: AudioDeviceID?,
        devices: [InputDevice],
        avoidHeadsetMic: Bool,
        builtInUsable: Bool = true
    ) -> [InputDevice] {
        var out: [InputDevice] = []
        func add(_ device: InputDevice?) {
            if let device, builtInUsable || !device.isBuiltIn, !out.contains(device) { out.append(device) }
        }
        let current = devices.first { $0.id == defaultID }
        let avoidsCurrent = avoidHeadsetMic && current?.isBluetooth == true
        add(devices.first { $0.uid == selectedUID })
        if !avoidsCurrent { add(current) }
        if avoidsCurrent || out.isEmpty {
            add(devices.first(where: \.isBuiltIn))
            devices.filter(\.isWired).forEach(add)
        }
        add(current)
        if !builtInUsable || out.isEmpty { devices.filter(\.isBluetooth).forEach(add) }
        return out
    }
}

/// CoreAudio input-device enumeration. Read-only property queries: never opens a device or starts IO.
public enum InputDevices {
    public static func all() -> [InputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }

        let devices = ids.compactMap { id -> InputDevice? in
            guard hasInputStreams(id), let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            // Skip private aggregate / tap devices other apps create.
            if uid.hasPrefix("CADefaultDeviceAggregate") { return nil }
            let name = string(id, kAudioObjectPropertyName) ?? "Microphone"
            let transport = uint32(id, kAudioDevicePropertyTransportType) ?? 0
            if transport == kAudioDeviceTransportTypeAggregate && uid.hasPrefix("~:") { return nil }
            return InputDevice(id: id, uid: uid, name: name, transport: transport)
        }
        return ordered(devices)
    }

    /// Built-in first, then by name (localized standard order); stable, so equal keys keep CoreAudio's order.
    /// A plain insertion (a handful of devices) instead of `sorted`, whose generic sort code was large.
    public static func ordered(_ devices: [InputDevice]) -> [InputDevice] {
        var out: [InputDevice] = []
        for device in devices {
            var j = out.count
            while j > 0, precedes(device, out[j - 1]) { j -= 1 }
            out.insert(device, at: j)
        }
        return out
    }

    private static func precedes(_ lhs: InputDevice, _ rhs: InputDevice) -> Bool {
        if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    public static func defaultInputID() -> AudioDeviceID? { defaultDevice(kAudioHardwarePropertyDefaultInputDevice) }
    public static func defaultOutputID() -> AudioDeviceID? { defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) }

    public static func isBluetooth(_ id: AudioDeviceID) -> Bool {
        let transport = uint32(id, kAudioDevicePropertyTransportType)
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    public static func sampleRate(_ id: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var value = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    // MARK: - Property helpers

    private static func hasInputStreams(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    /// Global-scope CoreAudio property readers (shared with the app's MediaPauser).
    public static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    public static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}

/// Which other programs are using a microphone. Only macOS's own list of that is read: nothing is opened, and it needs no permission.
enum OtherMicrophones {
    /// Of macOS itself only what people talk into: pages in Safari and FaceTime. Its other programs listen for "Siri" all the time.
    private static let apple: Set<String> = ["com.apple.WebKit.GPU", "com.apple.avconferenced", "com.apple.FaceTime"]

    static func inUse() -> Set<AudioObjectID> {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), n = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(n) / 4)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &n, &all) == noErr else { return [] }
        return Set(all.prefix(Int(n) / 4).filter { p in
            guard InputDevices.uint32(p, kAudioProcessPropertyIsRunningInput) == 1, InputDevices.uint32(p, kAudioProcessPropertyPID) != UInt32(getpid()) else { return false }
            let id = name(p); return !id.isEmpty && (!id.hasPrefix("com.apple.") || apple.contains(id))
        })
    }
    private static func name(_ p: AudioObjectID) -> String {
        var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
        return AudioObjectGetPropertyData(p, &a, 0, nil, &n, &v) == noErr ? v?.takeRetainedValue() as String? ?? "" : ""
    }
}
