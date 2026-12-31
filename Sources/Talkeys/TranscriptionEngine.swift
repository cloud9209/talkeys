import AVFoundation

/// 받아적기 세션 하나에서 지금까지 인식된 문장 전체.
/// 엔진은 글자가 바뀔 때마다 조각이 아니라 "세션 시작부터 지금까지의 전체 문장"을 보낸다.
struct TranscriptUpdate {
    let text: String
    /// true면 이 문장은 더 바뀌지 않는다.
    let isFinal: Bool
}

/// 음성을 글자로 바꾸는 엔진. Apple 내장 엔진이든 외부 모델이든 이 규약만 맞추면 갈아 끼울 수 있다.
protocol TranscriptionEngine: AnyObject {
    /// 메뉴와 로그에 보여줄 엔진 이름.
    var displayName: String { get }

    /// 모델을 미리 준비한다. 앱을 켤 때 한 번 부른다.
    func prepare() async throws

    /// 받아적기 세션을 시작한다. 마이크 소리를 어떤 형식으로 넣어야 하는지와 결과 스트림을 돌려준다.
    func startSession() async throws -> (audioFormat: AVAudioFormat, updates: AsyncStream<TranscriptUpdate>)

    /// 마이크에서 온 소리 조각을 넣는다. startSession이 알려준 형식이어야 한다.
    func feed(_ buffer: AVAudioPCMBuffer)

    /// 남은 소리를 끝까지 인식하고 결과 스트림을 닫는다.
    func finishSession() async
}

enum TranscriptionEngineError: Error, CustomStringConvertible {
    case languageNotSupported(String)
    case noCompatibleAudioFormat
    case notPrepared

    var description: String {
        switch self {
        case .languageNotSupported(let language): return L("이 맥에서 지원하지 않는 언어입니다 (%@)", language)
        case .noCompatibleAudioFormat: return L("엔진이 받을 수 있는 오디오 형식을 찾지 못했습니다")
        case .notPrepared: return L("엔진이 아직 준비되지 않았습니다")
        }
    }
}
