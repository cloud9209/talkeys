import AVFoundation
import Speech

/// macOS 26 내장 SpeechAnalyzer의 새 모델(SpeechTranscriber)을 쓰는 엔진.
/// fastResults 옵션이 없으면 첫 글자가 10초 넘게 걸리므로 반드시 켠다(2026-12-01 실측).
final class AppleSpeechEngine: TranscriptionEngine {
    let displayName = "Apple 내장 (SpeechTranscriber, fastResults)"

    private let locale: Locale
    private var audioFormat: AVAudioFormat?
    private var analyzer: SpeechAnalyzer?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    init(localeIdentifier: String = "ko-KR") {
        self.locale = Locale(identifier: localeIdentifier)
    }

    private func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [])
    }

    func prepare() async throws {
        let transcriber = makeTranscriber()
        let status = await AssetInventory.status(forModules: [transcriber])
        if status == .unsupported {
            throw TranscriptionEngineError.languageNotSupported(locale.identifier)
        }
        if status != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionEngineError.noCompatibleAudioFormat
        }
        audioFormat = format
    }

    func startSession() async throws -> (audioFormat: AVAudioFormat, updates: AsyncStream<TranscriptUpdate>) {
        guard let audioFormat else { throw TranscriptionEngineError.notPrepared }

        // 끝난 analyzer는 다시 쓸 수 없어서 세션마다 새로 만든다.
        let transcriber = makeTranscriber()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: audioFormat)

        let (inputSequence, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
        let (updates, updatesContinuation) = AsyncStream<TranscriptUpdate>.makeStream()

        resultsTask = Task {
            // 확정된 구간은 쌓고, 아직 바뀔 수 있는 구간은 최신 것으로 갈아 끼운다.
            var finalizedText = ""
            do {
                for try await result in transcriber.results {
                    let piece = String(result.text.characters)
                    if result.isFinal {
                        finalizedText += piece
                        updatesContinuation.yield(TranscriptUpdate(text: finalizedText, isFinal: true))
                    } else {
                        updatesContinuation.yield(TranscriptUpdate(text: finalizedText + piece, isFinal: false))
                    }
                }
            } catch {
                NSLog("Talkeys: 인식 결과 스트림 오류 \(error)")
            }
            updatesContinuation.finish()
        }

        try await analyzer.start(inputSequence: inputSequence)
        self.analyzer = analyzer
        self.inputContinuation = inputContinuation
        return (audioFormat, updates)
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        inputContinuation?.yield(AnalyzerInput(buffer: buffer))
    }

    func finishSession() async {
        inputContinuation?.finish()
        inputContinuation = nil
        do {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
        } catch {
            NSLog("Talkeys: 세션 마무리 오류 \(error)")
        }
        await resultsTask?.value
        resultsTask = nil
        analyzer = nil
    }
}
