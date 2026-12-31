namespace Talkeys;

/// 한 번의 받아적기. 맥 앱 CohereEngine.runDecodeLoop를 옮겼다.
/// 모델이 실시간 전사를 못 해서, 확정하지 않은 구간(최대 6초)을 0.7초마다 다시 전사하고 1초 쉬면 확정한다.
/// 가볍게 받아적기는 확정할 때만 전사하고 구간을 10초까지 늘린다.
sealed class DictationSession
{
    const int SampleRate = 16_000;
    const double MinNewAudioSeconds = 0.7;
    const double PauseSeconds = 1.0;
    const double MaxSegmentSeconds = 6.0;
    const double LightMaxSegmentSeconds = 10.0;
    const double MinVoicedSeconds = 0.12;
    const double PaddingBeforeSeconds = 0.3;
    const double MaxTailAfterVoiceSeconds = 0.8;
    const float TailLevel = 0.003f;
    const double PaddingAfterSeconds = 0.15;
    static readonly HashSet<char> FillerCharacters = new("아어오응음으에흠엄우읍윽");

    readonly SpeechServer server;
    readonly bool commitOnly;
    readonly object gate = new();
    readonly List<float> samples = new();
    bool inputFinished;

    /// 지금까지 적을 글 전체와, 마지막인지.
    public event Action<string, bool>? Updated;

    public DictationSession(SpeechServer server, bool lightMode)
    {
        this.server = server;
        commitOnly = lightMode;
    }

    public void Append(ReadOnlySpan<float> chunk) { lock (gate) samples.AddRange(chunk.ToArray()); }
    public void FinishInput() { lock (gate) inputFinished = true; }

    float[] Slice(int start, int end) { lock (gate) return samples.GetRange(start, end - start).ToArray(); }

    public async Task RunAsync()
    {
        const int frameLength = VoicedSpeechDetector.FrameLength;
        int paddingBefore = (int)(PaddingBeforeSeconds * SampleRate);
        int paddingAfter = (int)(PaddingAfterSeconds * SampleRate);
        double maxSegmentSeconds = commitOnly ? LightMaxSegmentSeconds : MaxSegmentSeconds;
        if (commitOnly) Log.Write("가볍게 받아적기 (말이 끊길 때만 전사)");

        string committedText = "";
        int segmentStart = 0, decodedEnd = 0;
        var voicedFrames = new List<bool>();
        var frameRms = new List<float>();
        int maxTailFrames = (int)(MaxTailAfterVoiceSeconds / VoicedSpeechDetector.FrameSeconds);
        string lastEmitted = "";
        bool didEmitFinal = false;
        static double Sec(int i) => (double)i / SampleRate;

        void Emit(string text, bool isFinal)
        {
            if (text == lastEmitted && !isFinal) return;
            lastEmitted = text;
            didEmitFinal = isFinal;
            Updated?.Invoke(text, isFinal);
        }

        try
        {
            while (true)
            {
                int totalCount; bool finished;
                lock (gate) { totalCount = samples.Count; finished = inputFinished; }
                if (!finished && (double)(totalCount - decodedEnd) / SampleRate < MinNewAudioSeconds)
                {
                    await Task.Delay(40);
                    continue;
                }
                decodedEnd = totalCount;

                int analyzed = totalCount / frameLength;
                if (analyzed > voicedFrames.Count)
                {
                    int first = voicedFrames.Count;
                    var fresh = Slice(first * frameLength, analyzed * frameLength);
                    AnalyzeFrames(fresh, analyzed - first, voicedFrames, frameRms);
                }

                int segmentStartFrame = Math.Min(segmentStart / frameLength, analyzed);
                int firstVoiced = -1, lastVoiced = -1;
                for (int f = segmentStartFrame; f < analyzed; f++)
                    if (voicedFrames[f]) { if (firstVoiced < 0) firstVoiced = f; lastVoiced = f; }
                if (firstVoiced < 0)
                {
                    segmentStart = Math.Max(segmentStart, totalCount - paddingBefore);
                    if (finished) break;
                    continue;
                }
                segmentStart = Math.Max(segmentStart, firstVoiced * frameLength - paddingBefore);

                int lastSound = lastVoiced;
                while (lastSound + 1 < analyzed && lastSound + 1 <= lastVoiced + maxTailFrames && frameRms[lastSound + 1] >= TailLevel)
                    lastSound++;
                int speechEnd = Math.Min(totalCount, (lastSound + 1) * frameLength + paddingAfter);
                double silenceAfterVoice = (double)(totalCount - (lastVoiced + 1) * frameLength) / SampleRate;
                bool endsWithPause = silenceAfterVoice >= PauseSeconds;

                int cutEnd = speechEnd;
                if (!finished && !endsWithPause && (double)(speechEnd - segmentStart) / SampleRate > maxSegmentSeconds)
                    cutEnd = segmentStart + QuietestCutIndex(Slice(segmentStart, speechEnd));
                bool shouldCommit = finished || endsWithPause || cutEnd < speechEnd;

                int cutEndFrame = Math.Min(analyzed, (cutEnd + frameLength - 1) / frameLength);
                int voicedCount = 0;
                for (int f = segmentStart / frameLength; f < Math.Max(segmentStart / frameLength, cutEndFrame); f++)
                    if (voicedFrames[f]) voicedCount++;
                double voicedSeconds = voicedCount * VoicedSpeechDetector.FrameSeconds;
                if (voicedSeconds < MinVoicedSeconds)
                {
                    if (shouldCommit)
                    {
                        Log.Write($"목소리가 짧은 구간 건너뜀 {Sec(segmentStart):F2}~{Sec(cutEnd):F2}초");
                        segmentStart = cutEnd;
                        if (finished) break;
                    }
                    continue;
                }

                if (commitOnly && !shouldCommit) continue;

                string text;
                try
                {
                    text = await server.TranscribeAsync(Slice(segmentStart, cutEnd));
                }
                catch (Exception error)
                {
                    Log.Write($"전사 오류 {error.Message}");
                    try { await server.EnsureStartedAsync(); } catch (Exception restart) { Log.Write($"서버 재시작 실패 {restart.Message}"); }
                    if (finished) break;
                    continue;
                }

                if (IsFillerOnly(text))
                {
                    if (shouldCommit)
                    {
                        Log.Write($"군말만 있는 구간 버림 {text}");
                        segmentStart = cutEnd;
                        if (finished) break;
                    }
                    continue;
                }

                if (shouldCommit)
                {
                    Log.Write($"확정 {Sec(segmentStart):F2}~{Sec(cutEnd):F2}초 목소리 {voicedSeconds:F2}초 글자 {text.Length}개");
                    bool cutMidSpeech = cutEnd < speechEnd && !endsWithPause && !finished;
                    committedText = Join(committedText, cutMidSpeech ? StripTrailingPunctuation(text) : text);
                    segmentStart = cutEnd;
                    Emit(committedText, finished);
                    if (finished) break;
                }
                else
                {
                    Emit(Join(committedText, StripTrailingPunctuation(text)), false);
                }
            }
        }
        finally
        {
            if (!didEmitFinal) Updated?.Invoke(lastEmitted, true);
        }
    }

    static void AnalyzeFrames(float[] fresh, int frameCount, List<bool> voiced, List<float> rms)
    {
        const int frameLength = VoicedSpeechDetector.FrameLength;
        for (int f = 0; f < frameCount; f++)
        {
            var frame = new ReadOnlySpan<float>(fresh, f * frameLength, frameLength);
            voiced.Add(VoicedSpeechDetector.IsVoiced(frame));
            rms.Add(VoicedSpeechDetector.Rms(frame));
        }
    }

    static bool IsFillerOnly(string text)
    {
        var letters = text.Where(char.IsLetterOrDigit).ToArray();
        return letters.Length == 0 || (letters.Length <= 4 && letters.All(FillerCharacters.Contains));
    }

    static string Join(string committed, string segment)
    {
        var trimmed = segment.Trim();
        if (trimmed.Length == 0) return committed;
        if (committed.Length == 0) return trimmed;
        return committed + " " + trimmed;
    }

    static string StripTrailingPunctuation(string text)
    {
        var result = text.Trim();
        while (result.Length > 0 && ".。!?,".Contains(result[^1])) result = result[..^1];
        return result;
    }

    /// 너무 길어진 구간을 자를 때, 마지막 3초 안에서 가장 조용한 지점(20ms 단위)을 고른다.
    static int QuietestCutIndex(float[] segment)
    {
        const int frame = SampleRate / 50;
        int levels = (segment.Length + frame - 1) / frame;
        int searchStart = Math.Max(0, levels - 150);
        int searchEnd = Math.Max(searchStart, levels - 10);
        if (searchStart >= searchEnd) return segment.Length;
        int quietest = searchStart; float quietestLevel = float.MaxValue;
        for (int i = searchStart; i < searchEnd; i++)
        {
            int start = i * frame, end = Math.Min(start + frame, segment.Length);
            float level = VoicedSpeechDetector.Rms(new ReadOnlySpan<float>(segment, start, end - start));
            if (level < quietestLevel) { quietestLevel = level; quietest = i; }
        }
        return quietest * frame;
    }
}
