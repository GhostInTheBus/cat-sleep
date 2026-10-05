import CoreAudio
import AudioToolbox
import Foundation

/// Thin Core Audio helpers: default devices, built-in checks, volume, listeners.
enum Audio {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               _ scope: AudioObjectPropertyScope, _ initial: T) -> T? {
        var addr = address(selector, scope)
        guard id != 0, AudioObjectHasProperty(id, &addr) else { return nil }
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    static var defaultOutput: AudioDeviceID {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
            kAudioObjectPropertyScopeGlobal, AudioDeviceID(0)) ?? 0
    }

    static var defaultInput: AudioDeviceID {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice,
            kAudioObjectPropertyScopeGlobal, AudioDeviceID(0)) ?? 0
    }

    static func isBuiltIn(_ id: AudioDeviceID) -> Bool {
        read(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0))
            == kAudioDeviceTransportTypeBuiltIn
    }

    static func dataSource(_ id: AudioDeviceID) -> UInt32? {
        read(id, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput, UInt32(0))
    }

    static func terminalType(_ id: AudioDeviceID) -> UInt32? {
        var addr = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard id != 0, AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return nil }
        var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &streams) == noErr,
              let first = streams.first else { return nil }
        return read(first, kAudioStreamPropertyTerminalType, kAudioObjectPropertyScopeGlobal, UInt32(0))
    }

    /// Built-in transport alone also matches the headphone jack, so check
    /// what is on the end of it.
    static func isBuiltInSpeakers(_ id: AudioDeviceID) -> Bool {
        guard isBuiltIn(id) else { return false }
        if let source = dataSource(id) { return source == fourCC("ispk") }
        if let terminal = terminalType(id) { return terminal == kAudioStreamTerminalTypeSpeaker }
        return true
    }

    static func volume(_ id: AudioDeviceID) -> Double? {
        read(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput, Float32(0))
            .map(Double.init)
    }

    @discardableResult
    static func setVolume(_ id: AudioDeviceID, _ volume: Double) -> Bool {
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        var value = Float32(min(1, max(0, volume)))
        return AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    static func isMuted(_ id: AudioDeviceID) -> Bool {
        read(id, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, UInt32(0)) == 1
    }

    static func name(_ id: AudioDeviceID) -> String {
        var addr = address(kAudioObjectPropertyName)
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0)
        }
        return status == noErr ? name as String : "?"
    }

    static func fourCC(_ s: String) -> UInt32 {
        s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    static func fourCCString(_ v: UInt32?) -> String {
        guard let v else { return "none" }
        let bytes = [24, 16, 8, 0].map { UInt8((v >> $0) & 0xff) }
        return bytes.allSatisfy({ $0 >= 32 && $0 < 127 })
            ? String(bytes: bytes, encoding: .ascii) ?? "\(v)" : "0x" + String(v, radix: 16)
    }

    static func probe() {
        let out = defaultOutput, input = defaultInput
        print("output: \(name(out)) builtIn=\(isBuiltIn(out)) dataSource=\(fourCCString(dataSource(out)))",
              "terminal=\(fourCCString(terminalType(out))) speakers=\(isBuiltInSpeakers(out))",
              "volume=\(volume(out).map { String(format: "%.4f", $0) } ?? "none") muted=\(isMuted(out))")
        print("input:  \(name(input)) builtIn=\(isBuiltIn(input))")
    }
}

/// Keeps a Core Audio property listener alive until removed.
final class PropertyListener {
    private let id: AudioObjectID
    private var addr: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
         handler: @escaping () -> Void) {
        self.id = id
        addr = Audio.address(selector, scope)
        block = { _, _ in handler() }
        AudioObjectAddPropertyListenerBlock(id, &addr, .main, block)
    }

    func remove() {
        AudioObjectRemovePropertyListenerBlock(id, &addr, .main, block)
    }
}
