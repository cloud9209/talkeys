import AVFoundation
import CoreMedia

enum MicrophoneCaptureError: Error, CustomStringConvertible {
    case permissionDenied
    case noMicrophone
    case cannotUseMicrophone(String, String)

    var description: String {
        switch self {
        case .permissionDenied: return L("마이크 권한이 없습니다")
        case .noMicrophone: return L("쓸 수 있는 마이크가 없습니다")
        case .cannotUseMicrophone(let name, let reason): return L("마이크 %@를 쓸 수 없습니다 (%@)", name, reason)
        }
    }
}

/// 고른 마이크의 소리를 받아 엔진이 원하는 형식으로 바꿔서 넘겨준다.
///
/// AVCaptureSession으로 장치를 직접 연다. 2026-12-03까지는 AVAudioEngine의 입력 장치를 바꿔 썼는데,
/// 받아적기마다 엔진을 새로 만들고 장치를 바꾸자 장치 지정이 실패하거나(`nope`)
/// `AVAudioEngine.inputNode`가 메인 스레드에서 끝나지 않아 앱 전체가 멈췄다.
final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private var session: AVCaptureSession?
    private let captureQueue = DispatchQueue(label: "talkeys.microphone")
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    private var onLevel: ((Float) -> Void)?
    /// 이번 받아적기에서 연 마이크. 로그용.
    private(set) var lastInputDescription = ""

    static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// 말소리 크기를 0에서 1 사이로 바꾼다. -55dB 이하는 0, -15dB 이상은 1.
    static func normalizedLevel(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sumOfSquares: Float = 0
        for index in 0..<Int(buffer.frameLength) { sumOfSquares += channel[index] * channel[index] }
        let rms = (sumOfSquares / Float(buffer.frameLength)).squareRoot()
        let decibels = 20 * log10(max(rms, 1e-7))
        return min(1, max(0, (decibels + 55) / 40))
    }

    /// device가 nil이면 시스템 기본 마이크를 쓴다. onLevel은 마이크 소리 크기(0에서 1)를 알려준다.
    /// 두 콜백 모두 마이크 전용 대기열에서 불린다.
    func start(
        targetFormat: AVAudioFormat,
        device: AudioInputDevice? = nil,
        onBuffer: @escaping (AVAudioPCMBuffer) -> Void,
        onLevel: ((Float) -> Void)? = nil
    ) throws {
        stop()
        let captureDevice: AVCaptureDevice
        if let device, let chosen = AVCaptureDevice(uniqueID: device.uid) {
            captureDevice = chosen
        } else if let systemDefault = AVCaptureDevice.default(for: .audio) {
            captureDevice = systemDefault
        } else {
            throw MicrophoneCaptureError.noMicrophone
        }

        let session = AVCaptureSession()
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: captureDevice)
        } catch {
            throw MicrophoneCaptureError.cannotUseMicrophone(captureDevice.localizedName, error.localizedDescription)
        }
        guard session.canAddInput(input) else {
            throw MicrophoneCaptureError.cannotUseMicrophone(captureDevice.localizedName, L("입력으로 추가할 수 없음"))
        }
        session.addInput(input)

        let output = AVCaptureAudioDataOutput()
        // 한 채널 32비트 실수로 받는다. 오디오 인터페이스처럼 입력이 여러 개면 macOS가 한 채널로 합쳐 준다.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: true,
            AVLinearPCMIsBigEndianKey: false,
            AVNumberOfChannelsKey: 1,
        ]
        output.setSampleBufferDelegate(self, queue: captureQueue)
        guard session.canAddOutput(output) else {
            throw MicrophoneCaptureError.cannotUseMicrophone(captureDevice.localizedName, L("소리를 받을 수 없음"))
        }
        session.addOutput(output)

        captureQueue.sync {
            self.targetFormat = targetFormat
            self.converter = nil
            self.converterInputFormat = nil
            self.onBuffer = onBuffer
            self.onLevel = onLevel
        }
        self.session = session
        lastInputDescription = captureDevice.localizedName
        // startRunning은 장치를 여는 동안 멈춰 있으므로 메인 스레드 밖에서 부른다.
        captureQueue.async { session.startRunning() }
    }

    func stop() {
        guard let session else { return }
        self.session = nil
        captureQueue.sync {
            session.stopRunning()
            self.onBuffer = nil
            self.onLevel = nil
        }
    }

    // MARK: - AVCaptureAudioDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let onBuffer, let targetFormat,
              let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        let inputFormat = AVAudioFormat(cmAudioFormatDescription: formatDescription)
        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0, let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frameCount) else { return }
        inputBuffer.frameLength = frameCount
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sampleBuffer, at: 0, frameCount: Int32(frameCount), into: inputBuffer.mutableAudioBufferList) == noErr else { return }

        onLevel?(Self.normalizedLevel(of: inputBuffer))

        if converter == nil || converterInputFormat != inputFormat {
            converter = AVAudioConverter(from: inputFormat, to: targetFormat)
            converter?.downmix = true
            converterInputFormat = inputFormat
        }
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(frameCount) * targetFormat.sampleRate / inputFormat.sampleRate) + 32
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        var inputConsumed = false
        var conversionError: NSError?
        converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
            if inputConsumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputConsumed = true
            inputStatus.pointee = .haveData
            return inputBuffer
        }
        if conversionError == nil, outputBuffer.frameLength > 0 {
            onBuffer(outputBuffer)
        }
    }
}
