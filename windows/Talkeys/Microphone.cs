using NAudio.Wave;

namespace Talkeys;

/// 기본 마이크에서 16kHz 모노 소리를 받는다. 윈도우가 마이크의 원래 형식에서 바꿔 준다.
sealed class Microphone : IDisposable
{
    WaveInEvent? waveIn;
    public event Action<float[]>? Samples;

    public void Start()
    {
        waveIn = new WaveInEvent { WaveFormat = new WaveFormat(16_000, 16, 1), BufferMilliseconds = 50, NumberOfBuffers = 4 };
        waveIn.DataAvailable += (_, e) =>
        {
            var chunk = new float[e.BytesRecorded / 2];
            for (int i = 0; i < chunk.Length; i++) chunk[i] = BitConverter.ToInt16(e.Buffer, i * 2) / 32768f;
            Samples?.Invoke(chunk);
        };
        waveIn.RecordingStopped += (_, e) => { if (e.Exception != null) Log.Write($"마이크 멈춤 {e.Exception.Message}"); };
        waveIn.StartRecording();
        Log.Write($"마이크 시작 장치 {WaveInEvent.DeviceCount}개 중 기본 장치");
    }

    public void Stop()
    {
        try { waveIn?.StopRecording(); } catch { }
        waveIn?.Dispose();
        waveIn = null;
    }

    public void Dispose() => Stop();
}

static class Sounds
{
    static System.Media.SoundPlayer Load(string name) =>
        new(typeof(Sounds).Assembly.GetManifestResourceStream($"Talkeys.Assets.{name}.wav"));
    static readonly Lazy<System.Media.SoundPlayer> StartPlayer = new(() => Load("start"));
    static readonly Lazy<System.Media.SoundPlayer> StopPlayer = new(() => Load("stop"));
    static readonly Lazy<System.Media.SoundPlayer> ErrorPlayer = new(() => Load("error"));
    public static void Start() => Play(StartPlayer);
    public static void Stop() => Play(StopPlayer);
    public static void Error() => Play(ErrorPlayer);
    static void Play(Lazy<System.Media.SoundPlayer> player) { try { player.Value.Play(); } catch { } }
}
