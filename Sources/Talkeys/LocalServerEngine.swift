import AVFoundation
import Foundation

/// 이 맥 안에서 음성 인식 모델을 돌려 글자를 받는 엔진. 모델은 `Backend`로 고른다.
/// - Qwen3-ASR: Homebrew의 `speech-server`를 띄워 두고 소리를 보낸다
/// - Cohere Transcribe 2: 앱 안에서 바로 돌린다 (`InProcessCohere`, 서버 없음)
///
/// 두 모델 모두 말하는 도중 결과를 내는 기능이 없어서, 아직 확정하지 않은 구간의 소리를 짧은 주기로
/// 통째로 다시 전사한다. 말이 잠깐 끊기면 그 구간을 확정하고 다음 구간을 새로 시작한다.
final class LocalServerEngine: TranscriptionEngine {
    /// 띄울 서버와 보낼 모델 이름.
    struct Backend {
        let executablePath: String
        let arguments: (_ port: Int) -> [String]
        let port: Int
        /// 요청의 model 필드. speech-server는 이 이름으로 모델을 고르고, cohere-server는 무시한다.
        let modelName: String
        /// 실행 파일이 없을 때 보여 줄 설치 안내.
        let installHint: String
        /// 앱 안에서 돌리는 모델. 있으면 서버를 띄우지 않는다.
        var inProcess: InProcessCohere? = nil

        /// speech-server는 모델 여러 개를 한 서버에서 고르므로 Qwen 두 크기가 같은 포트를 쓴다.
        static func qwen3(modelName: String) -> Backend {
            Backend(executablePath: "/opt/homebrew/bin/speech-server",
                    arguments: { ["--port", String($0)] },
                    port: 18923, modelName: modelName,
                    installHint: L("brew install speech로 설치합니다"))
        }

        /// 앱 안에서 돌리므로 서버, 포트, 실행 파일이 없다.
        static func cohere(modelId: String) -> Backend {
            Backend(executablePath: "", arguments: { _ in [] }, port: 0, modelName: modelId,
                    installHint: "", inProcess: InProcessCohere(modelId: modelId))
        }
    }

    let displayName: String
    private let backend: Backend
    /// 자체 점검은 실행 중인 앱의 서버를 건드리지 않도록 포트를 이만큼 옮긴다.
    static var portOffset = 0
    private var serverExecutablePath: String { backend.executablePath }
    private var serverPort: Int { backend.port + LocalServerEngine.portOffset }
    private var serverModelName: String { backend.modelName }
    private let language = "Korean"

    private let sampleRate = 16_000
    private let audioFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    /// 새 소리가 이만큼 쌓이면 다시 전사한다. 2026-12-21 0.25초에서 늘렸다. 전사 한 번이 0.25초보다 오래 걸려
    /// 말하는 동안 모델이 쉬지 않고 돌았고, Screedit 라이브 송출이 받아적는 동안 초당 30장에서 15장으로 밀렸다.
    private let minNewAudioSeconds = 0.7
    /// 목소리가 이만큼 끊기면 지금까지의 구간을 확정한다. 짧으면 문장 중간에 마침표가 찍힌다.
    private let pauseSeconds = 1.0
    /// 끊김 없이 이보다 길어지면 가장 조용한 지점에서 잘라 확정한다. 길수록 한 번 전사하는 시간이 늘어난다.
    /// 2026-12-21 10초에서 줄였다 (도중 전사 한 번을 가볍게). 말이 끊길 때만 전사하는 세션은 구간마다 한 번만 전사하므로 `commitOnlyMaxSegmentSeconds`를 쓴다.
    private let maxSegmentSeconds = 6.0
    /// 짧게 자르면 문장 중간에서 끊겨 정확도가 떨어지므로, 다시 전사하지 않는 세션에서는 길게 둔다.
    private let commitOnlyMaxSegmentSeconds = 10.0
    /// 이 크기(RMS)보다 작으면 조용한 것으로 본다. 긴 구간을 자를 자리를 고를 때 쓴다.
    private let silenceLevel: Float = 0.01
    /// 구간 안의 목소리가 이보다 짧으면 보내지 않는다. 혼자 말한 '네'가 약 0.2초다.
    private let minVoicedSeconds = 0.12
    /// 목소리 앞으로 함께 보내는 여유. 목소리가 아닌 첫소리(ㅅ, ㅎ, ㅊ 등)가 잘리지 않게 한다.
    private let paddingBeforeSeconds = 0.3
    /// 마지막 목소리 뒤로 소리가 이어지면 이만큼까지 함께 보낸다.
    /// 문장 끝('~니다', '~요')은 작게 또는 갈라진 소리로 끝나서 목소리로 잡히지 않는 경우가 많다.
    private let maxTailAfterVoiceSeconds = 0.8
    /// 끝소리를 이어진 소리로 보는 크기(RMS). 조용한 방의 바탕 소음보다 조금 크게 잡는다.
    private let tailLevel: Float = 0.003
    /// 소리가 끝난 지점 뒤로 덧붙이는 여유.
    private let paddingAfterSeconds = 0.15
    /// 마지막 받아적기 소리를 남기는 곳. 인식이 이상할 때 원인을 찾는 데 쓴다. 매번 덮어쓴다.
    static let lastSessionAudioURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/Talkeys/last-session.wav")
    /// 이 글자들로만 된 결과는 숨소리나 군말로 보고 버린다.
    private static let fillerCharacters: Set<Character> = ["아", "어", "오", "응", "음", "으", "에", "흠", "엄", "우", "읍", "윽"]

    private var serverProcess: Process?
    /// 앱이 띄우지 않았지만 같은 포트에서 돌고 있던 서버의 프로세스 번호. 끌 때 함께 끈다.
    private var adoptedServerProcessID: pid_t?
    /// 서버를 켜고 모델을 올리는 작업. 받아적기를 시작할 때 만들고, 서버를 끄면 비운다.
    private var readinessTask: Task<Void, Error>?
    /// 받아적기가 끝난 뒤 정해진 시간이 지나면 서버를 끄는 작업.
    private var shutdownTask: Task<Void, Never>?
    private let serverLock = NSLock()

    init(backend: Backend, displayName: String) {
        self.backend = backend
        self.displayName = displayName
    }
    private let sessionLock = NSLock()
    private var sessionSamples: [Float] = []
    private var isInputFinished = false
    private var decodeTask: Task<Void, Never>?

    private lazy var urlSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration)
    }()

    deinit {
        stopServerIfStartedByApp()
    }

    // MARK: - TranscriptionEngine

    /// 앱을 켤 때는 서버를 띄우지 않는다. 받아적기를 시작할 때 띄우고, 끝나면 정해진 시간 뒤에 끈다.
    func prepare() async throws {
        if backend.inProcess != nil { return }
        guard FileManager.default.isExecutableFile(atPath: serverExecutablePath) else {
            throw LocalServerEngineError.serverNotInstalled(serverExecutablePath, backend.installHint)
        }
    }

    /// 서버를 켜고 모델을 올리는 작업을 돌려준다. 이미 진행 중이거나 끝났으면 그 작업을 그대로 쓴다.
    private func readiness() -> Task<Void, Error> {
        serverLock.withLock {
            if let readinessTask { return readinessTask }
            let task = Task { [self] in
                let startTime = Date()
                try await ensureServerRunning()
                // 첫 요청에서 모델을 메모리에 올린다. 이 결과 글자는 쓰지 않는다.
                _ = try await transcribeWithRetry(samples: [Float](repeating: 0, count: sampleRate / 2))
                AppLog.write(String(format: "\(displayName) 서버 준비 %@ %.2f초", serverModelName, Date().timeIntervalSince(startTime)))
            }
            readinessTask = task
            return task
        }
    }

    /// 서버가 도중에 꺼졌으면 준비 작업을 새로 만든다.
    private func recoverServerIfNeeded() async {
        guard !(await isServerHealthy()) else { return }
        serverLock.withLock { readinessTask = nil }
        AppLog.write("\(displayName) 서버가 꺼져 있어 다시 켬")
        try? await readiness().value
    }

    private func scheduleShutdown() {
        let delay = ServerShutdownDelay.saved
        serverLock.withLock {
            shutdownTask?.cancel()
            shutdownTask = Task { [weak self] in
                if delay.seconds > 0 { try? await Task.sleep(for: .seconds(delay.seconds)) }
                guard !Task.isCancelled else { return }
                self?.stopServer(reason: "받아적기 끝나고 \(Int(delay.seconds))초 지남")
            }
        }
    }

    /// 앱이 띄운 서버, 또는 같은 포트에서 이어받은 서버를 끈다. 모델이 쓰던 메모리가 비워진다.
    private func stopServer(reason: String) {
        if let model = backend.inProcess {
            serverLock.withLock { readinessTask = nil }
            guard model.isLoaded else { return }
            model.unload()
            AppLog.write("\(displayName) 모델 내려놓음 (\(reason))")
            return
        }
        let (process, adoptedID) = serverLock.withLock { () -> (Process?, pid_t?) in
            let result = (serverProcess, adoptedServerProcessID)
            serverProcess = nil
            adoptedServerProcessID = nil
            readinessTask = nil
            return result
        }
        guard process != nil || adoptedID != nil else { return }
        process?.terminate()
        if let adoptedID { kill(adoptedID, SIGTERM) }
        AppLog.write("\(displayName) 서버 끔 (\(reason))")
    }

    /// 같은 포트에서 듣고 있는 프로세스 번호. 앱이 띄우지 않은 서버를 이어받을 때 쓴다.
    private func listeningProcessID() -> pid_t? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-t", "-nP", "-iTCP:\(serverPort)", "-sTCP:LISTEN"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return output.split(separator: "\n").first.flatMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
    }

    private func ensureServerRunning() async throws {
        if let model = backend.inProcess {
            try await model.load()
            return
        }
        if await isServerHealthy() {
            let isOurs = serverLock.withLock { serverProcess?.isRunning == true }
            if !isOurs, let processID = listeningProcessID() {
                serverLock.withLock { adoptedServerProcessID = processID }
            }
            return
        }
        guard FileManager.default.isExecutableFile(atPath: serverExecutablePath) else {
            throw LocalServerEngineError.serverNotInstalled(serverExecutablePath, backend.installHint)
        }
        serverLock.withLock { serverProcess?.terminate() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: serverExecutablePath)
        process.arguments = backend.arguments(serverPort)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        serverLock.withLock { serverProcess = process }

        for _ in 0..<150 {
            try await Task.sleep(for: .milliseconds(200))
            if await isServerHealthy() { return }
        }
        throw LocalServerEngineError.serverDidNotStart
    }

    /// 서버가 꺼져 있어도 기다리지 않고 바로 시작한다. 마이크 소리는 쌓아 두고, 서버가 준비되면 이어서 전사한다.
    func startSession() async throws -> (audioFormat: AVAudioFormat, updates: AsyncStream<TranscriptUpdate>) {
        serverLock.withLock {
            shutdownTask?.cancel()
            shutdownTask = nil
        }
        let serverReadiness = readiness()
        sessionLock.withLock {
            sessionSamples = []
            isInputFinished = false
        }
        let (updates, continuation) = AsyncStream<TranscriptUpdate>.makeStream()
        decodeTask = Task { [weak self] in
            do {
                try await serverReadiness.value
            } catch {
                AppLog.write("\(self?.displayName ?? "") 서버 준비 실패 \(error)")
                self?.serverLock.withLock { self?.readinessTask = nil }
                continuation.yield(TranscriptUpdate(text: "", isFinal: true))
                continuation.finish()
                return
            }
            await self?.runDecodeLoop(continuation: continuation)
            continuation.finish()
        }
        return (audioFormat, updates)
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let incoming = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        sessionLock.withLock { sessionSamples.append(contentsOf: incoming) }
    }

    func finishSession() async {
        sessionLock.withLock { isInputFinished = true }
        await decodeTask?.value
        decodeTask = nil
        saveLastSessionAudio()
        scheduleShutdown()
    }

    private func saveLastSessionAudio() {
        let samples = sessionLock.withLock { sessionSamples }
        let data = wavData(from: samples)
        let url = Self.lastSessionAudioURL
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
        AppLog.write(String(format: "\(displayName) 세션 끝 소리 %.2f초", Double(samples.count) / Double(sampleRate)))
    }

    /// 앱 안에서 돌리는 모델인데 아직 내려받지 않았는지.
    var needsModelDownload: Bool {
        guard let model = backend.inProcess else { return false }
        return !model.isDownloaded
    }

    /// 받아적기 전에 모델을 미리 내려받는다. 다 받으면 메모리에서는 내려놓는다.
    func downloadModel(progress: @escaping (Double) -> Void) async throws {
        guard let model = backend.inProcess else { return }
        try await model.load(progress: progress)
        let inUse = serverLock.withLock { readinessTask != nil }
        if !inUse { model.unload() }
    }

    /// 앱을 끄거나 엔진을 바꿀 때 부른다.
    func stopServerIfStartedByApp() {
        serverLock.withLock {
            shutdownTask?.cancel()
            shutdownTask = nil
        }
        stopServer(reason: "앱 종료 또는 엔진 변경")
    }

    // MARK: - 반복 전사

    private func runDecodeLoop(continuation: AsyncStream<TranscriptUpdate>.Continuation) async {
        let frameLength = VoicedSpeechDetector.frameLength
        let paddingBefore = Int(paddingBeforeSeconds * Double(sampleRate))
        let paddingAfter = Int(paddingAfterSeconds * Double(sampleRate))

        // 가볍게 받아적는 세션인지는 시작할 때 한 번 정한다.
        let commitOnly = InterimTranscription.saved.skipsInterim()
        if commitOnly { AppLog.write("\(displayName) 가볍게 받아적기 (말이 끊길 때만 전사)") }
        let maxSegmentSeconds = commitOnly ? commitOnlyMaxSegmentSeconds : self.maxSegmentSeconds

        var committedText = ""
        /// 아직 확정하지 않은 구간이 시작되는 위치.
        var segmentStart = 0
        /// 마지막으로 살펴본 소리의 끝 위치.
        var decodedEnd = 0
        /// 세션 처음부터 40ms마다 목소리가 있었는지와 소리 크기. 한 번 계산한 구간은 다시 계산하지 않는다.
        var voicedFrames: [Bool] = []
        var frameRMS: [Float] = []
        let maxTailFrames = Int(maxTailAfterVoiceSeconds / VoicedSpeechDetector.frameSeconds)
        func seconds(_ sampleIndex: Int) -> Double { Double(sampleIndex) / Double(sampleRate) }
        /// 마지막으로 내보낸 문장. 끝에서 전사가 실패해도 이미 보여준 글자를 지우지 않으려고 기억한다.
        var lastEmittedText = ""
        var didEmitFinal = false
        func emit(_ text: String, isFinal: Bool) {
            guard text != lastEmittedText || isFinal else { return }
            lastEmittedText = text
            didEmitFinal = isFinal
            continuation.yield(TranscriptUpdate(text: text, isFinal: isFinal))
        }
        defer {
            if !didEmitFinal {
                continuation.yield(TranscriptUpdate(text: lastEmittedText, isFinal: true))
            }
        }

        while true {
            let (totalCount, inputFinished) = sessionLock.withLock { (sessionSamples.count, isInputFinished) }
            let newAudioSeconds = Double(totalCount - decodedEnd) / Double(sampleRate)
            if !inputFinished && newAudioSeconds < minNewAudioSeconds {
                try? await Task.sleep(for: .milliseconds(40))
                continue
            }
            decodedEnd = totalCount

            // 새로 들어온 소리만 목소리 여부를 계산한다.
            let analyzedFrameCount = totalCount / frameLength
            if analyzedFrameCount > voicedFrames.count {
                let firstNewFrame = voicedFrames.count
                let newSamples = sessionLock.withLock {
                    Array(sessionSamples[(firstNewFrame * frameLength)..<(analyzedFrameCount * frameLength)])
                }
                for frame in 0..<(analyzedFrameCount - firstNewFrame) {
                    let frameSamples = newSamples[(frame * frameLength)..<((frame + 1) * frameLength)]
                    voicedFrames.append(VoicedSpeechDetector.isVoiced(frameSamples))
                    var sumOfSquares: Float = 0
                    for sample in frameSamples { sumOfSquares += sample * sample }
                    frameRMS.append((sumOfSquares / Float(frameLength)).squareRoot())
                }
            }

            // 목소리가 아직 없으면 전사하지 않는다. 숨소리나 잡음만 보내면 모델이 글자를 지어낸다.
            let segmentStartFrame = min(segmentStart / frameLength, analyzedFrameCount)
            guard let firstVoicedFrame = (segmentStartFrame..<analyzedFrameCount).first(where: { voicedFrames[$0] }),
                  let lastVoicedFrame = (firstVoicedFrame..<analyzedFrameCount).last(where: { voicedFrames[$0] }) else {
                segmentStart = max(segmentStart, totalCount - paddingBefore)
                if inputFinished { break }
                continue
            }
            segmentStart = max(segmentStart, firstVoicedFrame * frameLength - paddingBefore)

            // 마지막 목소리 뒤로 소리가 이어지는 동안(최대 0.8초)은 문장 끝으로 보고 함께 보낸다.
            var lastSoundFrame = lastVoicedFrame
            while lastSoundFrame + 1 < analyzedFrameCount,
                  lastSoundFrame + 1 <= lastVoicedFrame + maxTailFrames,
                  frameRMS[lastSoundFrame + 1] >= tailLevel {
                lastSoundFrame += 1
            }
            let speechEnd = min(totalCount, (lastSoundFrame + 1) * frameLength + paddingAfter)
            let silenceAfterVoice = Double(totalCount - (lastVoicedFrame + 1) * frameLength) / Double(sampleRate)
            let endsWithPause = silenceAfterVoice >= pauseSeconds

            var cutEnd = speechEnd
            if !inputFinished && !endsWithPause && Double(speechEnd - segmentStart) / Double(sampleRate) > maxSegmentSeconds {
                let longSegment = sessionLock.withLock { Array(sessionSamples[segmentStart..<speechEnd]) }
                cutEnd = segmentStart + quietestCutIndex(in: longSegment)
            }
            let shouldCommit = inputFinished || endsWithPause || cutEnd < speechEnd

            let cutEndFrame = min(analyzedFrameCount, (cutEnd + frameLength - 1) / frameLength)
            let voicedSeconds = Double(voicedFrames[(segmentStart / frameLength)..<max(segmentStart / frameLength, cutEndFrame)]
                .filter { $0 }.count) * VoicedSpeechDetector.frameSeconds
            if voicedSeconds < minVoicedSeconds {
                if shouldCommit {
                    AppLog.write(String(format: "\(displayName) 목소리가 짧은 구간 건너뜀 %.2f~%.2f초 목소리 %.2f초",
                                        seconds(segmentStart), seconds(cutEnd), voicedSeconds))
                    segmentStart = cutEnd
                    if inputFinished { break }
                }
                continue
            }

            // 가볍게 받아적을 때는 확정할 구간만 전사한다. 말하는 도중의 글자는 보이지 않는다.
            if commitOnly && !shouldCommit { continue }

            let segment = sessionLock.withLock { Array(sessionSamples[segmentStart..<cutEnd]) }
            let text: String
            do {
                text = try await transcribeWithRetry(samples: segment)
            } catch {
                AppLog.write("\(displayName) 전사 오류 \(error)")
                await recoverServerIfNeeded()
                if inputFinished { break }
                continue
            }

            if isFillerOnly(text) {
                if shouldCommit {
                    AppLog.write("\(displayName) 군말만 있는 구간 버림 \(text)")
                    segmentStart = cutEnd
                    if inputFinished { break }
                }
                continue
            }

            if shouldCommit {
                AppLog.write(String(format: "\(displayName) 확정 %.2f~%.2f초 목소리 %.2f초 끝소리 %.2f초 글자 %d개",
                                    seconds(segmentStart), seconds(cutEnd), voicedSeconds,
                                    Double(lastSoundFrame - lastVoicedFrame) * VoicedSpeechDetector.frameSeconds, text.count))
                // 길어서 자른 구간은 문장이 끝난 것이 아니라서, 모델이 붙인 맨 끝 마침표를 뺀다 ("다음 주 금요일. 까지"가 됐다).
                let cutMidSpeech = cutEnd < speechEnd && !endsWithPause && !inputFinished
                committedText = join(committedText, cutMidSpeech ? strippingTrailingPunctuation(text) : text)
                segmentStart = cutEnd
                emit(committedText, isFinal: inputFinished)
                if inputFinished { break }
            } else {
                // 말이 끝나지 않은 구간의 맨 끝 마침표는 모델이 임의로 붙인 것이라 뺀다.
                emit(join(committedText, strippingTrailingPunctuation(text)), isFinal: false)
            }
        }
    }

    /// 글자가 없거나 '아', '음' 같은 군말로만 된 결과인지.
    private func isFillerOnly(_ text: String) -> Bool {
        let letters = text.filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty || (letters.count <= 4 && letters.allSatisfy { Self.fillerCharacters.contains($0) })
    }

    private func join(_ committedText: String, _ segmentText: String) -> String {
        let trimmed = segmentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return committedText }
        if committedText.isEmpty { return trimmed }
        return committedText + " " + trimmed
    }

    private func strippingTrailingPunctuation(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = result.last, ".。!?,".contains(last) {
            result.removeLast()
        }
        return result
    }

    // MARK: - 소리 크기 판단 (20ms 단위)

    private var frameLength: Int { sampleRate / 50 }

    private func frameLevels(of samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: frameLength).map { start in
            let end = min(start + frameLength, samples.count)
            var sumOfSquares: Float = 0
            for index in start..<end { sumOfSquares += samples[index] * samples[index] }
            return (sumOfSquares / Float(end - start)).squareRoot()
        }
    }

    /// 너무 길어진 구간을 자를 때, 마지막 3초 안에서 가장 조용한 지점을 고른다.
    private func quietestCutIndex(in samples: [Float]) -> Int {
        let levels = frameLevels(of: samples)
        let searchStart = max(0, levels.count - 150)
        let searchEnd = max(searchStart, levels.count - 10)
        guard searchStart < searchEnd,
              let quietestFrame = (searchStart..<searchEnd).min(by: { levels[$0] < levels[$1] }) else {
            return samples.count
        }
        return quietestFrame * frameLength
    }

    // MARK: - 로컬 서버 통신

    private func isServerHealthy() async -> Bool {
        if let model = backend.inProcess { return model.isLoaded }
        guard let url = URL(string: "http://127.0.0.1:\(serverPort)/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        guard let (_, response) = try? await urlSession.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// 로컬 서버 연결이 한 번 끊겨도 글자를 잃지 않도록 한 번 더 시도한다.
    private func transcribeWithRetry(samples: [Float]) async throws -> String {
        do {
            return try await transcribe(samples: samples)
        } catch {
            FileHandle.standardError.write("Talkeys: \(displayName) 전사 재시도 \(error)\n".data(using: .utf8)!)
            try? await Task.sleep(for: .milliseconds(100))
            return try await transcribe(samples: samples)
        }
    }

    private func transcribe(samples: [Float]) async throws -> String {
        if let model = backend.inProcess { return try await model.transcribe(samples, language: "ko") }
        let boundary = "talkeys-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        appendField("model", serverModelName)
        appendField("language", language)
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"segment.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wavData(from: samples))
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(serverPort)/v1/audio/transcriptions")!)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await urlSession.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String else {
            throw LocalServerEngineError.unexpectedResponse(String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
        return text
    }

    /// 16kHz 모노 16비트 WAV.
    private func wavData(from samples: [Float]) -> Data {
        let dataSize = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + samples.count * 2)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append("RIFF".data(using: .ascii)!)
        append(UInt32(36) + dataSize)
        data.append("WAVEfmt ".data(using: .ascii)!)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append("data".data(using: .ascii)!)
        append(dataSize)
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * 32767))
        }
        return data
    }
}

enum LocalServerEngineError: Error, CustomStringConvertible {
    case serverNotInstalled(String, String)
    case serverDidNotStart
    case unexpectedResponse(String)

    var description: String {
        switch self {
        case .serverNotInstalled(let path, let hint): return L("음성 서버 실행 파일이 없습니다 (%@). %@", path, hint)
        case .serverDidNotStart: return L("음성 서버가 시작되지 않았습니다")
        case .unexpectedResponse(let body): return L("음성 서버 응답을 읽을 수 없습니다. %@", body)
        }
    }
}

/// 받아적기가 끝난 뒤 음성 서버를 끄기까지 기다리는 시간. 메뉴에서 고르고 다음 실행 때도 유지한다.
/// 서버를 끄면 모델이 쓰던 메모리가 비워지고, 다시 켤 때 첫 글자가 2~4초 늦게 나온다.
enum ServerShutdownDelay: String, CaseIterable {
    case immediately
    case oneMinute
    case fiveMinutes

    static let userDefaultsKey = "serverShutdownDelay"

    /// 2026-12-02 시몬이 "안 쓸 때 서버 당연히 꺼야지. 실행 시켰을 때만 하면 되잖아"라고 해서 바로 끄는 것을 기본으로 한다.
    static var saved: ServerShutdownDelay {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(ServerShutdownDelay.init(rawValue:)) ?? .immediately
    }

    var seconds: Double {
        switch self {
        case .immediately: return 0
        case .oneMinute: return 60
        case .fiveMinutes: return 300
        }
    }

    var menuTitle: String {
        switch self {
        case .immediately: return L("받아적기 끝나면 바로")
        case .oneMinute: return L("1분 뒤")
        case .fiveMinutes: return L("5분 뒤")
        }
    }
}

/// 말하는 도중에 글자를 보여 줄지. 메뉴에서 고르고 다음 실행 때도 유지한다.
/// 도중 글자를 보여 주려면 확정하지 않은 구간을 계속 다시 전사해야 해서 GPU와 CPU를 많이 쓴다.
enum InterimTranscription: String, CaseIterable {
    case always
    case whileRecordingOff
    case never

    static let userDefaultsKey = "interimTranscription"

    /// 2026-12-21 Screedit 라이브 송출이 받아적는 동안 밀려서, 촬영 중에는 말이 끊길 때만 전사하는 것을 기본으로 한다.
    static var saved: InterimTranscription {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(InterimTranscription.init(rawValue:)) ?? .whileRecordingOff
    }

    var menuTitle: String {
        switch self {
        case .always: return L("항상 보기")
        case .whileRecordingOff: return L("Screedit 촬영 중에는 말이 끊길 때만")
        case .never: return L("항상 말이 끊길 때만 (가장 가볍다)")
        }
    }

    /// 이번 받아적기에서 도중 전사를 건너뛸지.
    func skipsInterim() -> Bool {
        switch self {
        case .always: return false
        case .never: return true
        case .whileRecordingOff: return Self.isScreeditRecording()
        }
    }

    /// Screedit 녹화기가 촬영 폴더에 쓰고 있는지 (촬영 전 카메라 미리보기는 `--out`이 없어 해당하지 않는다).
    static func isScreeditRecording() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-f", "reel-recorder.* --out "]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}
