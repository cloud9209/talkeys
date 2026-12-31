import AudioCommon
import CohereTranscribeASR
import Foundation
import MLX

/// Cohere Transcribe 2를 앱 안에서 MLX로 돌린다. 따로 띄우는 서버나 파이썬이 없다.
/// 모델은 처음 쓸 때 Hugging Face에서 내려받아 `~/Library/Caches/qwen3-speech`에 두고, 다음부터는 그것을 쓴다.
final class InProcessCohere: @unchecked Sendable {
    let modelId: String
    private var model: CohereTranscribeV2Model?
    /// 내려받기와 올리기가 진행 중이면 그 작업을 같이 기다린다 (첫 실행 내려받기와 받아적기 시작이 겹칠 때).
    private var loadTask: Task<CohereTranscribeV2Model, Error>?
    private var progressObservers: [(Double) -> Void] = []
    private let lock = NSLock()
    /// MLX 계산은 한 번에 하나씩 이 줄에서 한다.
    private let queue = DispatchQueue(label: "talkeys.cohere", qos: .userInitiated)

    init(modelId: String) {
        self.modelId = modelId
    }

    var isLoaded: Bool { lock.withLock { model != nil } }

    /// 모델 파일을 이미 내려받았는지.
    var isDownloaded: Bool {
        guard let directory = try? HuggingFaceDownloader.getCacheDirectory(for: modelId),
              let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return false }
        return files.contains { $0.hasSuffix(".safetensors") } && files.contains("tokenizer.json")
    }

    func load(progress: ((Double) -> Void)? = nil) async throws {
        let task: Task<CohereTranscribeV2Model, Error> = lock.withLock {
            if let progress { progressObservers.append(progress) }
            if let loadTask { return loadTask }
            let task = Task { [self] in
                var lastLogged = -10
                return try await CohereTranscribeV2Model.load(modelId, progressHandler: { [self] value in
                    let observers = lock.withLock { progressObservers }
                    observers.forEach { $0(value) }
                    let percent = Int(value * 100)
                    if percent >= lastLogged + 10 {
                        lastLogged = percent
                        AppLog.write("모델 내려받는 중 \(percent)% \(modelId)")
                    }
                })
            }
            loadTask = task
            return task
        }
        do {
            let loaded = try await task.value
            lock.withLock {
                if model == nil, loadTask != nil { model = loaded }
                loadTask = nil
                progressObservers = []
            }
        } catch {
            lock.withLock {
                loadTask = nil
                progressObservers = []
            }
            throw error
        }
    }

    /// 모델을 내려놓아 메모리를 비운다. 다음 받아적기 때 저장된 모델을 다시 올린다.
    func unload() {
        lock.withLock { model = nil }
        queue.async { MLX.GPU.clearCache() }
    }

    func transcribe(_ samples: [Float], language: String) async throws -> String {
        guard let model = lock.withLock({ model }) else { throw InProcessCohereError.notLoaded }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: model.transcribe(
                    audio: samples, sampleRate: 16_000, language: language, mode: .verbatim))
            }
        }
    }
}

enum InProcessCohereError: Error {
    case notLoaded
}
