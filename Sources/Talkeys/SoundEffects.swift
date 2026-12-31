import AppKit

/// 받아적기를 켜고 끌 때 나는 소리 묶음. 메뉴에서 골라 들어 보고 다음 실행 때도 유지한다.
/// 소리 파일은 scripts/make-sounds.py로 만든다.
enum SoundTheme: String, CaseIterable {
    case marimba
    case glass
    case bubble
    case chord
    case tap
    /// 2026-12-01에 처음 넣은 맑은 두 음. 얇다는 평을 받아 비교용으로 남긴다.
    case classic
    case none

    static let userDefaultsKey = "soundTheme"

    static var saved: SoundTheme {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(SoundTheme.init(rawValue:)) ?? .marimba
    }

    var menuTitle: String {
        switch self {
        case .marimba: return L("마림바")
        case .glass: return L("유리 종")
        case .bubble: return L("물방울")
        case .chord: return L("화음")
        case .tap: return L("톡")
        case .classic: return L("이전 소리")
        case .none: return L("소리 없음")
        }
    }

    /// 소리 파일 이름 앞부분. 소리 없음이면 nil.
    var fileBaseName: String? {
        self == .none ? nil : "talkeys-\(rawValue)"
    }
}

/// 효과음 크기.
enum SoundVolume: String, CaseIterable {
    case quiet
    case normal
    case loud

    static let userDefaultsKey = "soundVolume"

    static var saved: SoundVolume {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(SoundVolume.init(rawValue:)) ?? .normal
    }

    var menuTitle: String {
        switch self {
        case .quiet: return L("작게")
        case .normal: return L("보통")
        case .loud: return L("크게")
        }
    }

    var level: Float {
        switch self {
        case .quiet: return 0.35
        case .normal: return 0.65
        case .loud: return 1.0
        }
    }
}

/// 고른 효과음 묶음을 불러와 상황에 맞게 낸다.
@MainActor
final class SoundEffectPlayer {
    enum Cue {
        case start
        case stop
        case error
    }

    private(set) var theme = SoundTheme.saved
    private(set) var volume = SoundVolume.saved
    private var startSound: NSSound?
    private var stopSound: NSSound?
    private let errorSound = SoundEffectPlayer.loadSound("talkeys-error")
    private var previewWorkItem: DispatchWorkItem?

    init() {
        reloadThemeSounds()
    }

    /// 시작음 길이(초). 시작음이 마이크로 들어가 글자로 적히지 않도록 이 시간 동안의 마이크 소리는 버린다.
    var startSoundDuration: TimeInterval {
        startSound?.duration ?? 0
    }

    /// 불러온 소리 파일 수와 있어야 할 수. 로그용.
    var loadedDescription: String {
        let expected = theme == .none ? 1 : 3
        let loaded = [startSound, stopSound, errorSound].compactMap { $0 }.count
        return "\(loaded)/\(expected)"
    }

    func setTheme(_ newTheme: SoundTheme) {
        theme = newTheme
        UserDefaults.standard.set(newTheme.rawValue, forKey: SoundTheme.userDefaultsKey)
        reloadThemeSounds()
    }

    func setVolume(_ newVolume: SoundVolume) {
        volume = newVolume
        UserDefaults.standard.set(newVolume.rawValue, forKey: SoundVolume.userDefaultsKey)
    }

    func play(_ cue: Cue) {
        let sound: NSSound?
        switch cue {
        case .start: sound = startSound
        case .stop: sound = stopSound
        case .error: sound = errorSound
        }
        guard let sound else { return }
        // 연달아 눌러도 처음부터 다시 울리게 한다.
        sound.stop()
        sound.volume = volume.level
        sound.play()
    }

    /// 메뉴에서 고를 때 들어 볼 수 있게 시작음과 끝음을 이어서 낸다.
    func preview() {
        previewWorkItem?.cancel()
        play(.start)
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.play(.stop) }
        }
        previewWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.6, startSoundDuration + 0.35), execute: workItem)
    }

    private func reloadThemeSounds() {
        guard let baseName = theme.fileBaseName else {
            startSound = nil
            stopSound = nil
            return
        }
        startSound = Self.loadSound("\(baseName)-start")
        stopSound = Self.loadSound("\(baseName)-stop")
    }

    private static func loadSound(_ name: String) -> NSSound? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let sound = NSSound(contentsOf: url, byReference: false) else {
            AppLog.write("효과음 \(name) 을 찾지 못했습니다")
            return nil
        }
        return sound
    }
}
