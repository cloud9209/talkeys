import Foundation

/// 40ms 구간에 사람 목소리(성대가 울리는 소리)가 있는지 본다.
/// 목소리는 일정한 주기로 반복되고, 숨소리나 잡음은 그렇지 않다는 점을 쓴다.
/// Qwen3-ASR은 숨소리나 잡음만 들어와도 '네.', '그렇죠.' 같은 글자를 지어내므로, 목소리가 없는 구간은 보내지 않는다.
enum VoicedSpeechDetector {
    static let sampleRate = 16_000
    /// 40ms. 가장 낮은 목소리(70Hz)의 주기가 두 번 이상 들어가는 길이.
    static let frameLength = 640
    static var frameSeconds: Double { Double(frameLength) / Double(sampleRate) }

    /// 이보다 작은 소리는 목소리로 보지 않는다(RMS). 작게 말해도 잡히도록 낮게 둔다.
    static let minLevel: Float = 0.005
    /// 주기성 점수(0에서 1)가 이 값 이상이면 목소리로 본다.
    static let minPeriodicity: Float = 0.5

    private static let minLag = sampleRate / 400   // 400Hz
    private static let maxLag = sampleRate / 70    // 70Hz

    static func isVoiced(_ frame: ArraySlice<Float>) -> Bool {
        let count = frame.count
        guard count > maxLag + 32 else { return false }

        var sumOfSquares: Float = 0
        for sample in frame { sumOfSquares += sample * sample }
        guard (sumOfSquares / Float(count)).squareRoot() >= minLevel else { return false }

        // 낮은 소리가 많은 숨소리와 웅웅거림이 주기적으로 보이지 않도록 먼저 고르게 만든다(pre-emphasis).
        var emphasized = [Float](repeating: 0, count: count)
        var previous = frame[frame.startIndex]
        var index = 0
        for sample in frame {
            emphasized[index] = sample - 0.97 * previous
            previous = sample
            index += 1
        }

        var bestCorrelation: Float = 0
        emphasized.withUnsafeBufferPointer { samples in
            for lag in minLag...maxLag {
                var product: Float = 0
                var leftEnergy: Float = 0
                var rightEnergy: Float = 0
                for position in 0..<(count - lag) {
                    let left = samples[position]
                    let right = samples[position + lag]
                    product += left * right
                    leftEnergy += left * left
                    rightEnergy += right * right
                }
                let correlation = product / max(1e-9, (leftEnergy * rightEnergy).squareRoot())
                if correlation > bestCorrelation { bestCorrelation = correlation }
            }
        }
        return bestCorrelation >= minPeriodicity
    }
}
