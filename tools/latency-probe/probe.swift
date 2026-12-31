import AVFoundation
import CoreMedia
import Foundation
import Speech

// 사용법: probe <audio.wav> <speech|speech-fast|dictation>
// 오디오 파일을 실제 말하는 속도(100ms 단위)로 흘려 넣고 결과가 도착하는 시각을 잰다.

struct Event {
    let wall: Double      // 스트리밍 시작 후 경과 시간(초)
    let isFinal: Bool
    let rangeEnd: Double  // 결과가 덮는 오디오의 끝 시각(초)
    let text: String
}

func slice(_ buf: AVAudioPCMBuffer, start: Int, count: Int) -> AVAudioPCMBuffer {
    let out = AVAudioPCMBuffer(pcmFormat: buf.format, frameCapacity: AVAudioFrameCount(count))!
    out.frameLength = AVAudioFrameCount(count)
    let bytesPerFrame = Int(buf.format.streamDescription.pointee.mBytesPerFrame)
    let src = UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList)
    let dst = UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList)
    for i in 0..<src.count {
        memcpy(dst[i].mData!, src[i].mData!.advanced(by: start * bytesPerFrame), count * bytesPerFrame)
    }
    return out
}

func median(_ xs: [Double]) -> Double {
    guard !xs.isEmpty else { return .nan }
    let s = xs.sorted()
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

@main
struct Probe {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("usage: probe <audio> <speech|speech-fast|dictation>")
            return
        }
        let path = args[1]
        let engine = args[2]
        let locale = Locale(identifier: "ko-KR")

        var speechTranscriber: SpeechTranscriber?
        var dictationTranscriber: DictationTranscriber?
        let module: any SpeechModule
        switch engine {
        case "dictation":
            let t = DictationTranscriber(
                locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
            dictationTranscriber = t
            module = t
        case "speech-fast":
            let t = SpeechTranscriber(
                locale: locale, transcriptionOptions: [],
                reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
            speechTranscriber = t
            module = t
        default:
            let t = SpeechTranscriber(
                locale: locale, transcriptionOptions: [],
                reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])
            speechTranscriber = t
            module = t
        }

        let status = await AssetInventory.status(forModules: [module])
        print("engine=\(engine) asset_status=\(status)")
        if status == .unsupported {
            print("RESULT unsupported")
            return
        }
        if status != .installed {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                print("asset_download=start")
                try await request.downloadAndInstall()
                print("asset_download=done")
            }
        }

        // 오디오 읽기와 엔진이 원하는 형식으로 변환
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let srcFormat = file.processingFormat
        let srcBuf = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: srcBuf)

        var onset = 0.0
        if let ch = srcBuf.floatChannelData?[0] {
            for i in 0..<Int(srcBuf.frameLength) where abs(ch[i]) > 0.02 {
                onset = Double(i) / srcFormat.sampleRate
                break
            }
        }

        guard let dstFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            print("RESULT no_audio_format")
            return
        }
        let converter = AVAudioConverter(from: srcFormat, to: dstFormat)!
        let capacity = AVAudioFrameCount(Double(srcBuf.frameLength) * dstFormat.sampleRate / srcFormat.sampleRate) + 4096
        let dstBuf = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: capacity)!
        var fed = false
        var convError: NSError?
        converter.convert(to: dstBuf, error: &convError) { _, outStatus in
            if fed {
                outStatus.pointee = .endOfStream
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return srcBuf
        }
        if let convError { throw convError }

        let totalFrames = Int(dstBuf.frameLength)
        let duration = Double(totalFrames) / dstFormat.sampleRate
        let chunkFrames = Int(dstFormat.sampleRate * 0.1)
        print("audio_duration=\(String(format: "%.2f", duration))s speech_onset=\(String(format: "%.2f", onset))s format=\(dstFormat.sampleRate)Hz")

        let clock = ContinuousClock()
        func seconds(_ d: Duration) -> Double {
            Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        }

        // 모델 준비 시간(콜드 스타트)
        let analyzer = SpeechAnalyzer(modules: [module])
        let prepStart = clock.now
        try await analyzer.prepareToAnalyze(in: dstFormat)
        let prepTime = seconds(clock.now - prepStart)

        let (inputSequence, inputBuilder) = AsyncStream<AnalyzerInput>.makeStream()
        let t0 = clock.now

        let resultsTask = Task { () -> [Event] in
            var events: [Event] = []
            if let t = speechTranscriber {
                for try await r in t.results {
                    events.append(Event(
                        wall: seconds(clock.now - t0), isFinal: r.isFinal,
                        rangeEnd: CMTimeGetSeconds(r.range.end), text: String(r.text.characters)))
                }
            } else if let t = dictationTranscriber {
                for try await r in t.results {
                    events.append(Event(
                        wall: seconds(clock.now - t0), isFinal: r.isFinal,
                        rangeEnd: CMTimeGetSeconds(r.range.end), text: String(r.text.characters)))
                }
            }
            return events
        }

        try await analyzer.start(inputSequence: inputSequence)

        // 마이크처럼 100ms 분량이 다 모인 시점에 한 덩어리씩 넣는다
        var offset = 0
        var index = 0
        while offset < totalFrames {
            let count = min(chunkFrames, totalFrames - offset)
            let due = t0 + .milliseconds(100 * (index + 1))
            try await clock.sleep(until: due)
            inputBuilder.yield(AnalyzerInput(buffer: slice(dstBuf, start: offset, count: count)))
            offset += count
            index += 1
        }
        inputBuilder.finish()
        let inputEnd = seconds(clock.now - t0)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        let finishDone = seconds(clock.now - t0)
        let events = try await resultsTask.value

        // 결과가 몰려서 도착하는 묶음(150ms 이상 간격으로 구분)을 시간순으로 보여준다
        var bursts: [(start: Double, last: Event, count: Int)] = []
        for e in events {
            if let b = bursts.last, e.wall - b.last.wall < 0.15 {
                bursts[bursts.count - 1] = (b.start, e, b.count + 1)
            } else {
                bursts.append((e.wall, e, 1))
            }
        }
        for b in bursts {
            print(String(format: "burst at %5.2fs  n=%3d  %@  covers audio<=%5.2fs  chars=%d  tail=\"%@\"",
                         b.start, b.count, b.last.isFinal ? "FINAL" : "vol", b.last.rangeEnd,
                         b.last.text.count, String(b.last.text.suffix(14))))
        }
        let gaps = zip(bursts.dropFirst(), bursts).map { $0.0.start - $0.1.start }
        print(String(format: "burst_count=%d max_gap_between_bursts=%.2fs median_gap=%.2fs",
                     bursts.count, gaps.max() ?? .nan, median(gaps)))

        let volatile = events.filter { !$0.isFinal }
        let finals = events.filter { $0.isFinal }
        // 말을 계속하는 동안(입력이 끝나기 전)에 도착한 결과만 지연 통계에 쓴다
        let liveVolatileLag = volatile.filter { $0.wall <= inputEnd }.map { $0.wall - $0.rangeEnd }
        let liveFinalLag = finals.filter { $0.wall <= inputEnd }.map { $0.wall - $0.rangeEnd }
        print("SUMMARY engine=\(engine)")
        print(String(format: "  prepare_cold=%.2fs", prepTime))
        if let first = events.first {
            print(String(format: "  first_result_after_speech_onset=%.2fs", first.wall - onset))
        }
        print(String(format: "  volatile_count=%d median_lag_while_speaking=%.2fs", volatile.count, median(liveVolatileLag)))
        print(String(format: "  final_count=%d median_final_lag_while_speaking=%.2fs", finals.count, median(liveFinalLag)))
        if let last = events.last {
            print(String(format: "  input_end=%.2fs last_result=%.2fs tail_after_input_end=%.2fs finish_call_done=%.2fs",
                         inputEnd, last.wall, last.wall - inputEnd, finishDone))
        }
        // 이미 나온 글자가 뒤집힌 횟수(새 결과가 직전 결과의 연장이 아닌 경우)와 한 번에 지워야 하는 최대 글자 수
        var revisions = 0
        var maxRemoved = 0
        for (prev, cur) in zip(events, events.dropFirst()) where !cur.text.hasPrefix(prev.text) {
            revisions += 1
            let common = zip(prev.text, cur.text).prefix { $0.0 == $0.1 }.count
            maxRemoved = max(maxRemoved, prev.text.count - common)
        }
        print("  revisions=\(revisions) of \(max(events.count - 1, 0)) updates, max_chars_to_delete=\(maxRemoved)")
        print("  final_text=" + finals.map(\.text).joined())
    }
}
