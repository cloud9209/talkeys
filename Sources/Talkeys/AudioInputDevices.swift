import CoreAudio
import Foundation

/// 소리를 받을 수 있는 장치(마이크) 하나.
struct AudioInputDevice: Equatable {
    let id: AudioObjectID
    /// 다시 연결해도 바뀌지 않는 장치 식별자. 설정에 저장할 때 쓴다.
    let uid: String
    let name: String
}

/// 이 맥에 연결된 마이크 목록과 시스템 기본 마이크.
enum AudioInputDevices {
    static func all() -> [AudioInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter(hasInput).compactMap(device)
    }

    static func systemDefault() -> AudioInputDevice? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return device(id)
    }

    static func find(uid: String) -> AudioInputDevice? {
        all().first { $0.uid == uid }
    }

    private static func hasInput(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func device(_ id: AudioObjectID) -> AudioInputDevice? {
        guard let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
              let name = stringProperty(id, kAudioObjectPropertyName) else { return nil }
        return AudioInputDevice(id: id, uid: uid, name: name)
    }

    private static func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// 받아적기에 쓸 마이크 설정. 비어 있으면 시스템 기본 마이크를 쓴다. 다음 실행 때도 유지한다.
enum MicrophoneSetting {
    private static let uidKey = "microphoneUID"
    private static let nameKey = "microphoneName"

    /// 고른 마이크의 식별자와 이름. 이름은 마이크가 빠져 있을 때 메뉴에 보여주려고 함께 저장한다.
    static var saved: (uid: String, name: String)? {
        guard let uid = UserDefaults.standard.string(forKey: uidKey) else { return nil }
        return (uid, UserDefaults.standard.string(forKey: nameKey) ?? uid)
    }

    static func save(_ device: AudioInputDevice?) {
        if let device {
            UserDefaults.standard.set(device.uid, forKey: uidKey)
            UserDefaults.standard.set(device.name, forKey: nameKey)
        } else {
            UserDefaults.standard.removeObject(forKey: uidKey)
            UserDefaults.standard.removeObject(forKey: nameKey)
        }
    }

    /// 이번 받아적기에 실제로 쓸 마이크. 고른 마이크가 연결돼 있지 않으면 시스템 기본으로 돌아간다.
    static func resolve() -> (device: AudioInputDevice?, note: String) {
        guard let saved else {
            return (nil, "시스템 기본(\(AudioInputDevices.systemDefault()?.name ?? "알 수 없음"))")
        }
        if let device = AudioInputDevices.find(uid: saved.uid) {
            return (device, device.name)
        }
        return (nil, "\(saved.name) 연결 안 됨, 시스템 기본(\(AudioInputDevices.systemDefault()?.name ?? "알 수 없음"))으로 대신함")
    }
}
