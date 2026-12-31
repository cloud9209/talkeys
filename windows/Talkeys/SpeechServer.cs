using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Text.Json;

namespace Talkeys;

/// Cohere Transcribe 2 Nano를 llama.cpp의 llama-server로 내 PC 안에서 돌린다.
/// 앱 폴더의 llama\llama-server.exe를 127.0.0.1에만 열어 쓰고, 앱이 끝나면 함께 끈다.
sealed class SpeechServer : IDisposable
{
    const string Repo = "https://huggingface.co/ggml-org/cohere-transcribe-2.0-nano-GGUF/resolve/main/";
    static readonly (string Name, long ApproxBytes)[] ModelFiles =
    {
        ("cohere-transcribe-2.0-nano-Q8_0.gguf", 95_000_000),
        ("mmproj-cohere-transcribe-2.0-nano-Q8_0.gguf", 400_000_000),
    };

    readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(60) };
    readonly SemaphoreSlim startGate = new(1, 1);
    Process? process;
    int port;
    public string Language { get; set; } = "ko";

    static string ModelPath(string name) => Path.Combine(AppPaths.ModelDir, name);
    public static string ServerExe => Path.Combine(AppPaths.AppDir, "llama", "llama-server.exe");

    public static bool IsModelDownloaded => ModelFiles.All(f => File.Exists(ModelPath(f.Name)));

    public bool IsRunning => process is { HasExited: false };

    /// 모델 파일을 내려받는다. progress는 0~100.
    public async Task DownloadModelAsync(Action<int> progress, CancellationToken token = default)
    {
        long total = ModelFiles.Sum(f => f.ApproxBytes);
        long doneBefore = 0;
        using var client = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("Talkeys-Windows");
        foreach (var (name, approx) in ModelFiles)
        {
            var target = ModelPath(name);
            if (File.Exists(target)) { doneBefore += approx; continue; }
            Log.Write($"모델 내려받기 시작 {name}");
            var partial = target + ".part";
            using var response = await client.GetAsync(Repo + name + "?download=true", HttpCompletionOption.ResponseHeadersRead, token);
            response.EnsureSuccessStatusCode();
            long fileTotal = response.Content.Headers.ContentLength ?? approx;
            await using (var source = await response.Content.ReadAsStreamAsync(token))
            await using (var file = File.Create(partial))
            {
                var buffer = new byte[1 << 20];
                long read = 0; int lastPercent = -1; int n;
                while ((n = await source.ReadAsync(buffer, token)) > 0)
                {
                    await file.WriteAsync(buffer.AsMemory(0, n), token);
                    read += n;
                    int percent = (int)Math.Min(99, (doneBefore + read * approx / Math.Max(1, fileTotal)) * 100 / total);
                    if (percent != lastPercent) { lastPercent = percent; progress(percent); }
                }
            }
            File.Move(partial, target, overwrite: true);
            doneBefore += approx;
            Log.Write($"모델 내려받기 끝 {name}");
        }
        progress(100);
    }

    /// 서버가 떠 있지 않으면 띄우고, 요청을 받을 수 있을 때까지 기다린다.
    public async Task EnsureStartedAsync()
    {
        await startGate.WaitAsync();
        try
        {
            if (IsRunning && await IsHealthyAsync()) return;
            StopProcess();
            if (!File.Exists(ServerExe)) throw new FileNotFoundException("llama-server.exe not found", ServerExe);
            port = FreePort();
            var threads = Math.Max(2, Math.Min(8, Environment.ProcessorCount / 2));
            var args = $"-m \"{ModelPath(ModelFiles[0].Name)}\" --mmproj \"{ModelPath(ModelFiles[1].Name)}\" " +
                       $"--host 127.0.0.1 --port {port} -np 1 -t {threads} --no-webui";
            var info = new ProcessStartInfo(ServerExe, args)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                WorkingDirectory = Path.GetDirectoryName(ServerExe)!,
            };
            var started = Stopwatch.StartNew();
            process = Process.Start(info) ?? throw new InvalidOperationException("llama-server did not start");
            ChildProcessJob.Attach(process);
            process.ErrorDataReceived += (_, e) => { if (e.Data is { } line && IsWorthLogging(line)) Log.Write("server " + line); };
            process.OutputDataReceived += (_, e) => { if (e.Data is { } line && IsWorthLogging(line)) Log.Write("server " + line); };
            process.BeginErrorReadLine();
            process.BeginOutputReadLine();
            Log.Write($"음성 인식 서버 시작 port={port} threads={threads}");

            while (started.Elapsed < TimeSpan.FromSeconds(120))
            {
                if (process.HasExited) throw new InvalidOperationException($"llama-server exited ({process.ExitCode})");
                if (await IsHealthyAsync()) { Log.Write($"음성 인식 서버 준비 {started.Elapsed.TotalSeconds:F1}초"); return; }
                await Task.Delay(250);
            }
            throw new TimeoutException("llama-server did not become ready");
        }
        finally { startGate.Release(); }
    }

    static bool IsWorthLogging(string line) =>
        line.Contains("error", StringComparison.OrdinalIgnoreCase) || line.Contains("failed", StringComparison.OrdinalIgnoreCase)
        || line.Contains("listening", StringComparison.OrdinalIgnoreCase) || line.Contains("system_info");

    async Task<bool> IsHealthyAsync()
    {
        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(2));
            using var response = await http.GetAsync($"http://127.0.0.1:{port}/health", cts.Token);
            return response.StatusCode == HttpStatusCode.OK;
        }
        catch { return false; }
    }

    /// 16kHz 모노 float 소리를 글자로 바꾼다.
    public async Task<string> TranscribeAsync(float[] samples)
    {
        using var form = new MultipartFormDataContent();
        var wav = new ByteArrayContent(Wav.Encode(samples));
        wav.Headers.ContentType = new MediaTypeHeaderValue("audio/wav");
        form.Add(wav, "file", "audio.wav");
        form.Add(new StringContent(Language), "language");
        form.Add(new StringContent("json"), "response_format");
        using var response = await http.PostAsync($"http://127.0.0.1:{port}/v1/audio/transcriptions", form);
        var body = await response.Content.ReadAsStringAsync();
        if (!response.IsSuccessStatusCode) throw new HttpRequestException($"{(int)response.StatusCode} {body}");
        using var json = JsonDocument.Parse(body);
        return json.RootElement.TryGetProperty("text", out var text) ? (text.GetString() ?? "").Trim() : "";
    }

    static int FreePort()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        int free = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return free;
    }

    void StopProcess()
    {
        try { if (process is { HasExited: false }) { process.Kill(entireProcessTree: true); process.WaitForExit(3000); } }
        catch { }
        process?.Dispose();
        process = null;
    }

    public void Dispose() { StopProcess(); http.Dispose(); }
}

static class Wav
{
    public static byte[] Encode(float[] samples, int sampleRate = 16_000)
    {
        int dataSize = samples.Length * 2;
        var bytes = new byte[44 + dataSize];
        using var w = new BinaryWriter(new MemoryStream(bytes));
        w.Write("RIFF"u8.ToArray()); w.Write(36 + dataSize); w.Write("WAVEfmt "u8.ToArray());
        w.Write(16); w.Write((short)1); w.Write((short)1); w.Write(sampleRate); w.Write(sampleRate * 2);
        w.Write((short)2); w.Write((short)16); w.Write("data"u8.ToArray()); w.Write(dataSize);
        foreach (var s in samples) w.Write((short)Math.Clamp(s * 32767f, -32768f, 32767f));
        return bytes;
    }

    /// 16비트 PCM WAV를 16kHz 모노 float로 읽는다 (셀프 테스트용).
    public static float[] Read16kMono(string path)
    {
        using var reader = new NAudio.Wave.WaveFileReader(path);
        if (reader.WaveFormat.SampleRate != 16_000 || reader.WaveFormat.Channels != 1 || reader.WaveFormat.BitsPerSample != 16)
            throw new InvalidDataException($"expected 16kHz mono 16-bit wav, got {reader.WaveFormat}");
        var bytes = new byte[reader.Length];
        int read = reader.Read(bytes, 0, bytes.Length);
        var samples = new float[read / 2];
        for (int i = 0; i < samples.Length; i++) samples[i] = BitConverter.ToInt16(bytes, i * 2) / 32768f;
        return samples;
    }
}
