import CoreAudio
import Foundation
enum AudioOutputEntry {
    static func snapshot() -> [String: Any] {
        func read<T>(_ selector: AudioObjectPropertySelector, object: AudioObjectID, value: inout T) -> Bool {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var count = UInt32(MemoryLayout<T>.size)
            let ok = withUnsafeMutablePointer(to: &value) { ptr in
                AudioObjectGetPropertyData(object, &address, 0, nil, &count, ptr) == noErr
            }
            return ok && count == MemoryLayout<T>.size
        }
        var device = AudioObjectID(kAudioObjectUnknown)
        var transport: UInt32 = 0
        let available = read(kAudioHardwarePropertyDefaultOutputDevice, object: AudioObjectID(kAudioObjectSystemObject), value: &device) &&
            device != kAudioObjectUnknown
        let known = available && read(kAudioDevicePropertyTransportType, object: device, value: &transport)
        let deviceClass: String
        if !known { deviceClass = "unknown" }
        else {
            switch transport {
            case kAudioDeviceTransportTypeBuiltIn: deviceClass = "built_in"
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: deviceClass = "bluetooth"
            case kAudioDeviceTransportTypeUSB: deviceClass = "usb"
            case kAudioDeviceTransportTypeAirPlay: deviceClass = "airplay"
            case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: deviceClass = "display"
            case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: deviceClass = "virtual_or_aggregate"
            default: deviceClass = "other"
            }
        }
        return ["outputAvailable": available, "deviceClass": deviceClass]
    }

    static func run() throws {
        let json = try JSONSerialization.data(withJSONObject: snapshot())
        FileHandle.standardOutput.write(json)
    }
}
