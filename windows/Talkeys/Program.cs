using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Talkeys;

static class Program
{
    [DllImport("kernel32.dll")] static extern bool AttachConsole(int processId);

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length >= 2 && args[0] == "--selftest")
        {
            AttachConsole(-1);
            Log.EchoToConsole = true;
            return SelfTest(args[1]).GetAwaiter().GetResult();
        }

        using var single = new Mutex(true, @"Local\app.talkeys", out bool first);
        if (!first) return 0;
        ApplicationConfiguration.Initialize();
        Application.Run(new TrayApp());
        return 0;
    }

    /// 마이크 대신 wav 파일을 실제 속도로 흘려 넣어 받아적기 전체를 돌려 본다. 첫 글자와 끝 글자까지 걸린 시간을 적는다.
    static async Task<int> SelfTest(string wavPath)
    {
        try
        {
            using var server = new SpeechServer();
            if (!SpeechServer.IsModelDownloaded)
            {
                var download = Stopwatch.StartNew();
                int last = -10;
                await server.DownloadModelAsync(p => { if (p >= last + 10) { last = p; Console.WriteLine($"download {p}%"); } });
                Console.WriteLine($"SELFTEST download {download.Elapsed.TotalSeconds:F1}s");
            }
            var start = Stopwatch.StartNew();
            await server.EnsureStartedAsync();
            Console.WriteLine($"SELFTEST server_ready {start.Elapsed.TotalSeconds:F2}s");
            var warm = Stopwatch.StartNew();
            await server.TranscribeAsync(new float[8000]);
            Console.WriteLine($"SELFTEST warmup {warm.Elapsed.TotalSeconds:F2}s");

            var samples = Wav.Read16kMono(wavPath);
            var whole = Stopwatch.StartNew();
            var wholeText = await server.TranscribeAsync(samples);
            Console.WriteLine($"SELFTEST whole_file {samples.Length / 16000.0:F1}s audio -> {whole.Elapsed.TotalSeconds:F2}s: {wholeText}");

            foreach (var light in new[] { false, true })
            {
                var session = new DictationSession(server, light);
                var clock = Stopwatch.StartNew();
                double? firstText = null;
                string finalText = "";
                var done = new TaskCompletionSource();
                session.Updated += (text, isFinal) =>
                {
                    if (firstText == null && text.Length > 0) firstText = clock.Elapsed.TotalSeconds;
                    Console.WriteLine($"  [{clock.Elapsed.TotalSeconds:F2}s]{(isFinal ? " final" : "")} {text}");
                    if (isFinal) { finalText = text; done.TrySetResult(); }
                };
                var run = Task.Run(session.RunAsync);
                const int chunk = 800; // 50ms
                for (int i = 0; i < samples.Length; i += chunk)
                {
                    session.Append(new ReadOnlySpan<float>(samples, i, Math.Min(chunk, samples.Length - i)));
                    await Task.Delay(50);
                }
                double audioEnd = clock.Elapsed.TotalSeconds;
                session.FinishInput();
                await done.Task.WaitAsync(TimeSpan.FromSeconds(60));
                await run;
                Console.WriteLine($"SELFTEST {(light ? "light" : "live")} first_text {firstText:F2}s final_after_stop {clock.Elapsed.TotalSeconds - audioEnd:F2}s chars {finalText.Length}");
                if (finalText.Length == 0) { Console.WriteLine("SELFTEST FAIL empty"); return 1; }
            }
            using var self = Process.GetCurrentProcess();
            Console.WriteLine("SELFTEST OK");
            return 0;
        }
        catch (Exception error)
        {
            Console.WriteLine($"SELFTEST FAIL {error}");
            return 1;
        }
    }
}
