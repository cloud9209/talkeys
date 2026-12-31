namespace Talkeys;

/// 40ms 구간에 사람 목소리(성대가 울리는 소리)가 있는지 본다. 맥 앱 VoicedSpeechDetector.swift를 그대로 옮겼다.
/// 목소리가 없는 구간(숨소리, 잡음)을 모델에 보내면 글자를 지어내므로 보내지 않는다.
static class VoicedSpeechDetector
{
    public const int SampleRate = 16_000;
    public const int FrameLength = 640;
    public const double FrameSeconds = (double)FrameLength / SampleRate;
    const float MinLevel = 0.005f;
    const float MinPeriodicity = 0.5f;
    const int MinLag = SampleRate / 400;
    const int MaxLag = SampleRate / 70;

    public static bool IsVoiced(ReadOnlySpan<float> frame)
    {
        int count = frame.Length;
        if (count <= MaxLag + 32) return false;

        float sumOfSquares = 0;
        foreach (var sample in frame) sumOfSquares += sample * sample;
        if (MathF.Sqrt(sumOfSquares / count) < MinLevel) return false;

        Span<float> emphasized = count <= 2048 ? stackalloc float[count] : new float[count];
        float previous = frame[0];
        for (int i = 0; i < count; i++)
        {
            emphasized[i] = frame[i] - 0.97f * previous;
            previous = frame[i];
        }

        float best = 0;
        for (int lag = MinLag; lag <= MaxLag; lag++)
        {
            float product = 0, left = 0, right = 0;
            for (int p = 0; p < count - lag; p++)
            {
                float a = emphasized[p], b = emphasized[p + lag];
                product += a * b; left += a * a; right += b * b;
            }
            float correlation = product / MathF.Max(1e-9f, MathF.Sqrt(left * right));
            if (correlation > best) best = correlation;
        }
        return best >= MinPeriodicity;
    }

    public static float Rms(ReadOnlySpan<float> frame)
    {
        float sum = 0;
        foreach (var s in frame) sum += s * s;
        return frame.Length == 0 ? 0 : MathF.Sqrt(sum / frame.Length);
    }
}
