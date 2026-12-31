"""Talkeys 효과음을 만든다. 표준 라이브러리만 쓴다.

python3 scripts/make-sounds.py 로 Resources/Sounds/ 아래에 효과음 묶음마다 시작음과 끝음을 만든다.

- talkeys-{묶음}-start.wav  받아적기 시작
- talkeys-{묶음}-stop.wav   받아적기 끝
- talkeys-error.wav         실패(모든 묶음이 같이 쓴다)

시작음은 마이크가 켜지기 직전에 울리고, 앱은 시작음 길이만큼 마이크 소리를 버린다.
그래서 시작음은 0.35초 안에 끝내고, 끝음은 여운을 길게 둔다.
"""

import math
import random
import struct
import wave
from pathlib import Path

SAMPLE_RATE = 44_100
OUTPUT_DIR = Path(__file__).resolve().parent.parent / "Resources" / "Sounds"
TARGET_PEAK_DB = -4.0

random.seed(7)


def silence(seconds):
    return [0.0] * int(seconds * SAMPLE_RATE)


def add(mix, samples, start):
    first = int(start * SAMPLE_RATE)
    for index, value in enumerate(samples):
        position = first + index
        if position < len(mix):
            mix[position] += value


def envelope(t, attack, decay):
    return min(1.0, t / attack) * math.exp(-t / decay)


def mallet(frequency, length, decay):
    """마림바처럼 나무를 두드린 소리. 기본음에 4배, 10배 배음이 빨리 사라진다."""
    samples = []
    for index in range(int(length * SAMPLE_RATE)):
        t = index / SAMPLE_RATE
        value = (envelope(t, 0.002, decay) * math.sin(2 * math.pi * frequency * t)
                 + 0.30 * envelope(t, 0.001, decay / 4) * math.sin(2 * math.pi * frequency * 3.99 * t)
                 + 0.10 * envelope(t, 0.001, decay / 9) * math.sin(2 * math.pi * frequency * 9.9 * t))
        samples.append(value)
    return samples


def bell(frequency, length, decay, brightness=1.6):
    """유리 종 같은 소리(FM 합성). 처음에는 반짝이고 점점 둥글어진다."""
    samples = []
    for index in range(int(length * SAMPLE_RATE)):
        t = index / SAMPLE_RATE
        modulation_index = brightness * math.exp(-t / (decay * 0.35))
        value = envelope(t, 0.003, decay) * math.sin(
            2 * math.pi * frequency * t + modulation_index * math.sin(2 * math.pi * frequency * 1.41 * t))
        samples.append(value)
    return samples


def bubble(start_frequency, end_frequency, length, decay):
    """물방울처럼 음높이가 빠르게 미끄러지는 소리."""
    samples = []
    phase = 0.0
    glide = 0.06
    for index in range(int(length * SAMPLE_RATE)):
        t = index / SAMPLE_RATE
        progress = min(1.0, t / glide)
        frequency = start_frequency * (end_frequency / start_frequency) ** progress
        phase += 2 * math.pi * frequency / SAMPLE_RATE
        value = envelope(t, 0.004, decay) * (math.sin(phase) + 0.15 * math.sin(2 * phase))
        samples.append(value)
    return samples


def soft_key(frequency, length, decay):
    """전자 피아노처럼 둥근 건반 소리. 처음에 살짝 금속성 울림이 있다."""
    samples = []
    for index in range(int(length * SAMPLE_RATE)):
        t = index / SAMPLE_RATE
        body = (math.sin(2 * math.pi * frequency * t)
                + 0.45 * math.sin(2 * math.pi * frequency * 2 * t)
                + 0.15 * math.sin(2 * math.pi * frequency * 3 * t))
        tine = 0.25 * math.exp(-t / 0.03) * math.sin(2 * math.pi * frequency * 7.1 * t)
        samples.append(envelope(t, 0.004, decay) * (body + tine))
    return samples


def wood_tap(frequency, length):
    """낮고 짧은 나무 두드림. 음높이가 살짝 떨어지는 몸통과 짧은 마찰음."""
    samples = []
    phase = 0.0
    previous_noise = 0.0
    for index in range(int(length * SAMPLE_RATE)):
        t = index / SAMPLE_RATE
        current = frequency * (1 + 0.6 * math.exp(-t / 0.008))
        phase += 2 * math.pi * current / SAMPLE_RATE
        body = envelope(t, 0.0015, 0.045) * math.sin(phase)
        noise = random.uniform(-1, 1)
        previous_noise = 0.7 * previous_noise + 0.3 * noise   # 거친 소리를 조금 누그러뜨린다
        click = 0.35 * math.exp(-t / 0.004) * previous_noise
        samples.append(body + click)
    return samples


def room(mix, mix_level=0.18):
    """작은 방의 울림. 콤 필터 네 개와 올패스 필터 두 개를 쓰는 간단한 리버브."""
    def comb(signal, delay_seconds, feedback):
        delay = int(delay_seconds * SAMPLE_RATE)
        output = [0.0] * len(signal)
        for index in range(len(signal)):
            output[index] = signal[index] + (feedback * output[index - delay] if index >= delay else 0.0)
        return output

    def allpass(signal, delay_seconds, gain):
        delay = int(delay_seconds * SAMPLE_RATE)
        output = [0.0] * len(signal)
        for index in range(len(signal)):
            delayed_input = signal[index - delay] if index >= delay else 0.0
            delayed_output = output[index - delay] if index >= delay else 0.0
            output[index] = -gain * signal[index] + delayed_input + gain * delayed_output
        return output

    combs = [comb(mix, seconds, 0.72) for seconds in (0.0297, 0.0371, 0.0411, 0.0437)]
    wet = [sum(values) / 4 for values in zip(*combs)]
    wet = allpass(allpass(wet, 0.005, 0.7), 0.0017, 0.7)
    return [dry + mix_level * value for dry, value in zip(mix, wet)]


def finish(name, mix):
    # 끝에서 딸깍 소리가 나지 않도록 마지막 15ms를 줄인다.
    fade = int(0.015 * SAMPLE_RATE)
    for index in range(min(fade, len(mix))):
        mix[len(mix) - 1 - index] *= index / fade
    peak = max(abs(value) for value in mix) or 1.0
    gain = 10 ** (TARGET_PEAK_DB / 20) / peak
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    path = OUTPUT_DIR / name
    with wave.open(str(path), "wb") as output:
        output.setnchannels(1)
        output.setsampwidth(2)
        output.setframerate(SAMPLE_RATE)
        output.writeframes(b"".join(
            struct.pack("<h", int(max(-1.0, min(1.0, value * gain)) * 32767)) for value in mix))
    print(f"{path.name:36s} {len(mix) / SAMPLE_RATE * 1000:4.0f}ms")


def render(name, parts, length, reverb=0.18):
    mix = silence(length)
    for samples, start in parts:
        add(mix, samples, start)
    if reverb:
        mix = room(mix, reverb)
    finish(name, mix)


# 음 높이(Hz)
C4, E4, G4, A4 = 261.63, 329.63, 392.00, 440.00
C5, D5, E5, G5, A5 = 523.25, 587.33, 659.25, 783.99, 880.00
D6 = 1174.66

# 1. 기본: 지금까지 쓰던 맑은 두 음(비교용). 사인파에 배음을 조금 섞는다.
def classic_tone(frequency, length, decay):
    return [envelope(i / SAMPLE_RATE, 0.006, decay)
            * (math.sin(2 * math.pi * frequency * i / SAMPLE_RATE)
               + 0.18 * math.sin(4 * math.pi * frequency * i / SAMPLE_RATE)) for i in range(int(length * SAMPLE_RATE))]

render("talkeys-classic-start.wav", [(classic_tone(G5, 0.12, 0.045), 0.0), (classic_tone(D6, 0.14, 0.055), 0.055)], 0.19, reverb=0)
render("talkeys-classic-stop.wav", [(classic_tone(D6, 0.12, 0.045), 0.0), (classic_tone(G5, 0.16, 0.065), 0.055)], 0.21, reverb=0)

# 2. 마림바: 낮은 나무 소리 두 번. 시작은 올라가고 끝은 내려간다.
render("talkeys-marimba-start.wav", [(mallet(G4, 0.30, 0.12), 0.0), (mallet(D5, 0.26, 0.10), 0.07)], 0.32)
render("talkeys-marimba-stop.wav", [(mallet(D5, 0.35, 0.12), 0.0), (mallet(G4, 0.50, 0.16), 0.08)], 0.60, reverb=0.25)

# 3. 유리 종: 맑고 둥근 종소리 하나에 5도 위를 살짝 겹친다.
render("talkeys-glass-start.wav", [(bell(E5, 0.32, 0.16), 0.0), ([0.35 * v for v in bell(E5 * 1.5, 0.30, 0.12)], 0.02)], 0.33)
render("talkeys-glass-stop.wav", [(bell(A4, 0.70, 0.28, brightness=1.2), 0.0)], 0.75, reverb=0.25)

# 4. 물방울: 위로 튀는 물방울 두 개, 끝은 아래로 떨어지는 물방울.
render("talkeys-bubble-start.wav", [(bubble(380, 760, 0.16, 0.06), 0.0), (bubble(560, 1120, 0.16, 0.06), 0.09)], 0.27)
render("talkeys-bubble-stop.wav", [(bubble(900, 340, 0.30, 0.09), 0.0)], 0.40, reverb=0.22)

# 5. 화음: 둥근 건반으로 도, 미, 솔을 빠르게 올리고 끝은 내린다.
render("talkeys-chord-start.wav", [(soft_key(C5, 0.30, 0.14), 0.0), (soft_key(E5, 0.26, 0.12), 0.04),
                                       (soft_key(G5, 0.24, 0.11), 0.08)], 0.34)
render("talkeys-chord-stop.wav", [(soft_key(G4, 0.45, 0.18), 0.0), (soft_key(E4, 0.45, 0.18), 0.05),
                                      (soft_key(C4, 0.60, 0.24), 0.10)], 0.75, reverb=0.25)

# 6. 톡: 화면을 손끝으로 두드린 듯한 낮고 짧은 소리. 가장 조용하다.
render("talkeys-tap-start.wav", [(wood_tap(220, 0.09), 0.0), (wood_tap(300, 0.09), 0.075)], 0.18, reverb=0.12)
render("talkeys-tap-stop.wav", [(wood_tap(180, 0.12), 0.0)], 0.20, reverb=0.12)

# 실패: 모든 묶음이 같이 쓴다. 낮게 내려가는 둥근 두 음.
render("talkeys-error.wav", [(soft_key(D5, 0.20, 0.08), 0.0), (soft_key(G4, 0.32, 0.12), 0.13)], 0.45, reverb=0.15)
