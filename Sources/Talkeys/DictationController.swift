import AVFoundation
import Foundation
import QuartzCore

/// 받아적기 모드의 상태.
enum DictationState: Equatable {
    /// 엔진이 모델을 올리는 중. 이 동안에는 받아적기를 시작하지 않는다.
    case preparing
    case idle
    case starting
    case listening
    case finishing
    case failed(String)
}

/// 받아적기 모드를 켜고 끈다. 켜져 있는 동안 마이크 소리를 엔진에 넣고, 나온 글자를 포커스된 입력창에 적는다.
@MainActor
final class DictationController {
    private let engine: TranscriptionEngine
    private let microphone = MicrophoneCapture()
    private let inserter = FocusedTextInserter()
    private var updatesTask: Task<Void, Never>?
    private var isEnginePrepared = false
    /// 시작 효과음이 마이크로 들어가 '아.' 같은 글자로 적히지 않도록, 시작 직후 이만큼의 소리는 버린다.
    /// 고른 효과음의 시작음 길이에 맞춰 앱이 정한다.
    var startSoundGuardSeconds: CFTimeInterval = 0.25

    private(set) var state: DictationState = .idle {
        didSet { onStateChange?(state) }
    }
    var onStateChange: ((DictationState) -> Void)?
    /// 받아적는 동안 마이크 소리 크기(0에서 1)를 알려준다. 메뉴 막대 아이콘을 움직이는 데 쓴다.
    var onInputLevel: ((Float) -> Void)?

    var engineName: String { engine.displayName }

    init(engine: TranscriptionEngine) {
        self.engine = engine
    }

    /// 앱을 켤 때 모델을 미리 준비해서 첫 받아적기가 바로 시작되게 한다.
    func prepareEngine() async {
        state = .preparing
        do {
            try await engine.prepare()
            isEnginePrepared = true
            state = .idle
        } catch {
            state = .failed(L("엔진 준비 실패. %@", "\(error)"))
        }
    }

    func toggle() {
        switch state {
        case .idle, .failed:
            Task { await start() }
        case .listening:
            beginFinishing()
        case .preparing, .starting, .finishing:
            break
        }
    }

    /// 받아적는 중에 사용자가 Return을 눌렀다. 그때까지 적은 글자는 고치지 않는다.
    func markFieldSubmitted() {
        guard state == .listening || state == .finishing else { return }
        inserter.markSubmitted()
    }

    /// 받아적는 중일 때만 끝낸다. esc 키에 쓴다.
    func finishIfListening() {
        guard state == .listening else { return }
        beginFinishing()
    }

    /// 상태를 바로 바꿔 두어서, 키를 연달아 눌러도 마무리가 한 번만 돈다.
    private func beginFinishing() {
        state = .finishing
        Task { await finish() }
    }

    private func start() async {
        state = .starting
        // 상태가 starting으로 바뀌는 순간 시작 효과음이 울린다.
        let acceptAudioAfter = CACurrentMediaTime() + startSoundGuardSeconds

        guard FocusedTextInserter.hasAccessibilityPermission(promptIfMissing: true) else {
            state = .failed(L("손쉬운 사용 권한이 필요합니다. 시스템 설정에서 허용한 뒤 다시 눌러 주세요."))
            return
        }
        guard await MicrophoneCapture.requestPermission() else {
            state = .failed(L("마이크 권한이 필요합니다. 시스템 설정에서 허용한 뒤 다시 눌러 주세요."))
            return
        }

        do {
            // 앱을 켤 때 준비에 실패했으면 여기서 다시 준비한다.
            if !isEnginePrepared {
                try await engine.prepare()
                isEnginePrepared = true
            }
            let session = try await engine.startSession()
            inserter.beginSession()

            updatesTask = Task { [inserter] in
                for await update in session.updates {
                    if let blockedRole = inserter.update(to: update.text) {
                        AppLog.write("입력칸이 아니라 글자를 넣지 않고 기다림 역할=\(blockedRole) 최종=\(update.isFinal)")
                    }
                }
            }

            let engine = self.engine
            let microphoneChoice = MicrophoneSetting.resolve()
            try microphone.start(
                targetFormat: session.audioFormat,
                device: microphoneChoice.device,
                onBuffer: { buffer in
                    guard CACurrentMediaTime() >= acceptAudioAfter else { return }
                    engine.feed(buffer)
                },
                onLevel: { [weak self] level in
                    Task { @MainActor in self?.onInputLevel?(level) }
                })
            AppLog.write("마이크 \(microphoneChoice.note) 입력 \(microphone.lastInputDescription)")
            state = .listening
        } catch {
            microphone.stop()
            await engine.finishSession()
            state = .failed(L("받아적기를 시작하지 못했습니다. %@", "\(error)"))
        }
    }

    private func finish() async {
        microphone.stop()
        await engine.finishSession()
        await updatesTask?.value
        updatesTask = nil
        state = .idle
    }
}
