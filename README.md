<p align="center"><img src="docs/brand/talkeys-app-icon.png" width="128" alt="Talkeys"></p>

<p align="center"><a href="README.en.md">English</a> | <b>한국어</b></p>

# Talkeys

**말하면, 커서 자리에 바로 적힙니다.** 타이핑 대신 말로 입력하는 무료 앱입니다. 맥과 윈도우에서 씁니다.

<p align="center">
  <a href="https://github.com/cloud9209/talkeys/releases/latest/download/Talkeys.dmg"><img src="docs/brand/download-mac-ko.svg" alt="macOS 다운로드" height="52"></a>
  &nbsp;
  <a href="https://github.com/cloud9209/talkeys/releases/download/win-v0.1.2/Talkeys-Setup-0.1.2.exe"><img src="docs/brand/download-windows-ko.svg" alt="Windows 다운로드" height="52"></a>
  <br>
  <sub>맥: Apple Silicon, macOS 26 이상 · 윈도우: 64비트 Windows 10/11</sub>
</p>

- **⌘ 두 번**(윈도우는 **Ctrl 두 번**)을 톡톡 누르고 말하면, 지금 커서가 있는 입력창에 글자가 바로 적힙니다. 한 번 더 두 번 누르거나 esc를 누르면 끝납니다.
- 메모장, 메신저, 브라우저, 터미널, AI 채팅창 등 글자를 입력할 수 있는 곳이면 어디서든 됩니다.
- **음성 인식은 내 컴퓨터 안에서만** 일어납니다. 소리와 글자는 밖으로 나가지 않고, 인터넷은 처음 모델을 받을 때만 씁니다.
- 한국어에 맞춰 만들었고, 영어 등 Cohere Transcribe 2가 지원하는 14개 언어도 받아적습니다.

## 맥에서 설치

1. 위의 **macOS 다운로드**를 눌러 [Talkeys.dmg](https://github.com/cloud9209/talkeys/releases/latest/download/Talkeys.dmg)를 받아 열고, Talkeys를 응용 프로그램 폴더로 끌어 넣습니다.
2. Talkeys를 실행하면 메뉴 막대에 Talkeys 아이콘(비스듬한 줄 네 개)이 생깁니다.
3. **손쉬운 사용** 허용: 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 Talkeys를 켭니다. 다른 앱의 입력창에 글자를 넣고 단축키를 받는 데 필요합니다.
4. **마이크** 허용: 처음 받아적을 때 묻습니다.
5. 처음 한 번 음성 모델(약 570MB)을 내려받습니다. 진행 상황은 메뉴 막대 아이콘을 누르면 맨 위에 보입니다.

**필요한 것**: Apple Silicon(M1 이상) 맥, macOS 26 이상.

## 윈도우에서 설치

1. [Talkeys-Setup-0.1.2.exe](https://github.com/cloud9209/talkeys/releases/download/win-v0.1.2/Talkeys-Setup-0.1.2.exe)를 받아 실행합니다. 관리자 권한 없이 설치됩니다.
   - 아직 코드 서명이 없어서 "Windows의 PC 보호" 창이 뜰 수 있습니다. **추가 정보 > 실행**을 누르세요.
2. 작업 표시줄 오른쪽 아래 알림 영역에 Talkeys 아이콘이 생깁니다. 안 보이면 **^** 안을 보세요.
3. 처음 한 번 음성 모델(약 470MB)을 내려받습니다. 아이콘에 마우스를 올리면 진행 상황이 보입니다.
4. 글을 쓸 칸을 누르고 **Ctrl 두 번**을 톡톡 누른 뒤 말합니다. 다시 Ctrl 두 번이나 Esc를 누르면 끝납니다.

아이콘을 오른쪽 클릭하면 단축키(Ctrl, Alt, Shift 두 번), 가볍게 받아적기, Windows 시작 시 실행을 바꿀 수 있습니다. 새 버전이 나오면 받아적기를 쉬는 동안 알아서 바꿉니다(0.1.0을 설치했다면 0.1.1은 한 번 직접 받아 설치해 주세요). 관리자 권한으로 실행한 앱에는 글자를 넣을 수 없습니다.

**필요한 것**: 64비트 Windows 10 또는 11. 그래픽 카드 없이 CPU만으로 돕니다.

## 설정

메뉴 막대 아이콘에서 바꿉니다.

- **단축키**: ⌘ 두 번(기본), ⌥ 두 번, ⌃ 두 번, ⌥V, ⌃⌥V 중에서 고르거나, **직접 지정…**으로 원하는 키 조합을 눌러 정합니다.
- **가볍게 받아적기**: 켜면 말이 끊길 때만 글자를 적어서 맥을 덜 씁니다. 화면 녹화나 방송처럼 무거운 작업과 함께 쓸 때 켜 두세요. 기본은 꺼짐이고, 말하는 도중에도 바로바로 적습니다.
- **효과음**, **받아적는 중 표시 색**, 쓰지 않을 때 모델을 메모리에서 내려놓는 시간.

## 업데이트

하루에 한 번 새 버전을 확인합니다. 새 버전이 있으면 뒤에서 받아 두었다가, 다음에 Talkeys를 켤 때 바뀝니다. 메뉴 막대 아이콘의 **업데이트 확인…**으로 바로 확인할 수도 있습니다. 0.1.x를 쓰고 있다면 0.2.0은 한 번 직접 받아 설치해 주세요(자동 업데이트가 0.2.0부터 들어갔습니다).

## 개인정보

- 소리는 내 컴퓨터 안의 모델로만 글자로 바꿉니다. 서버로 보내지 않습니다.
- 문제를 찾을 수 있도록 마지막 받아적기 소리 한 개를 `~/Library/Caches/Talkeys/last-session.wav`에, 동작 기록을 `~/Library/Logs/Talkeys.log`에 남깁니다. 다음 받아적기 때 덮어씁니다.

## 라이선스

[MIT](LICENSE). 음성 모델과 라이브러리의 라이선스는 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)에 있습니다.

---

## 개발 문서

### 용어

| 용어 | 뜻 | 코드 |
|---|---|---|
| 받아적기 모드 | Command 두 번(또는 Option+V)으로 켜고 끄는 상태. 켜져 있는 동안 마이크 소리를 글자로 바꿔 입력한다 | `DictationController`, `DictationState` |
| 받아적기 세션 | 모드를 한 번 켰다가 끌 때까지의 구간 | `startSession`, `finishSession` |
| 엔진 | 음성을 글자로 바꾸는 부분. 규약만 맞추면 갈아 끼울 수 있다 | `TranscriptionEngine` |
| 입력창 갱신 | 이미 넣은 글자와 새 문장을 비교해 달라진 뒤쪽만 지우고 다시 쓰는 것 | `FocusedTextInserter`, `textEdit` |

### 빌드와 실행

Xcode(Metal Toolchain 포함, 없으면 `xcodebuild -downloadComponent MetalToolchain`)가 필요하다.

```sh
./scripts/build-app.sh        # build/Talkeys.app을 만들고 /Applications에 설치한다
./scripts/release.sh          # 서명, 공증까지 마친 dist/Talkeys-<버전>.dmg를 만든다
```

빌드 스크립트는 Developer ID 인증서가 있으면 그걸로, 없으면 Apple Development, 그것도 없으면 임시(ad-hoc)로 서명한다. 임시 서명은 다시 빌드할 때마다 손쉬운 사용 권한을 다시 허용해야 한다. MLX가 쓰는 GPU 셰이더 묶음(`mlx.metallib`)은 실행 파일 옆에 둔다.

### 자체 점검

마이크와 입력창 없이 엔진과 입력창 갱신 로직만 확인한다.

```sh
say -v Yuna -o /tmp/ko.wav --data-format=LEI16@16000 "오늘 회의에서 정리한 내용을 공유드립니다."
./build/Talkeys.app/Contents/MacOS/Talkeys --selftest /tmp/ko.wav
```

### 엔진

Cohere Transcribe 2 Nano 하나만 쓴다(2026-12-31 고정). `CohereEngine`이 [speech-swift](https://github.com/soniqo/speech-swift) v0.0.31의 `CohereTranscribeASR`로 앱 안에서 MLX로 돌린다(`InProcessCohere`). 서버와 파이썬이 없다. 8-bit 모델(`aufklarer/Cohere-Transcribe-2-Nano-MLX-8bit`, 약 570MB)을 처음 한 번 `~/Library/Caches/qwen3-speech`에 내려받는다.

모델이 말하는 도중 결과를 내는 기능이 없어서, 확정하지 않은 구간(최대 6초)을 0.7초마다 통째로 다시 전사하고 말이 1초 끊기면 확정한다. 메뉴의 "가볍게 받아적기"를 켜면 말이 끊길 때만 전사해 가장 가볍다(`LightDictation`). 받아적기가 끝나면 모델을 바로 내려놓는다.

2026-12-31 실측(9초 한국어 문장): 첫 글자 1.15초, 앱 전체 메모리 최대 약 0.95GB.

이전에는 Qwen3-ASR(Homebrew `speech-server`), Cohere 2B, Apple 내장(SpeechTranscriber) 엔진도 골랐다. 비교 끝에 Nano 하나로 정하고 코드를 뺐다. 다른 모델을 다시 넣으려면 `TranscriptionEngine` 규약을 구현한다.

### 효과음

받아적기를 켜고 끌 때 나는 소리 묶음은 메뉴의 효과음에서 고른다. 기본값은 마림바다(2026-12-02 만든 사람이 여섯 가지를 들어 보고 정함). 소리 파일은 `scripts/make-sounds.py`로 만든다. 시작음은 마이크가 켜지기 직전에 울리므로 0.35초 안에 끝내고, 앱은 시작음 길이만큼 마이크 소리를 버린다.

`tools/latency-probe/probe.swift`는 엔진 설정별 반응 속도를 재는 측정 프로그램이다.

### 화면 문구와 영어

화면에 보이는 문구는 코드에 한국어로 쓰고 `L("…")`로 감싼다(`Sources/Talkeys/Localization.swift`). 한국어 문장이 그대로 키이고, 영어는 `Resources/en.lproj/Localizable.strings`에 있다. 값이 들어가는 문구는 `L("%@ 모델 내려받는 중 %ld%%", name, percent)`처럼 서식 문자열로 쓴다. 맥의 첫 번째 선호 언어가 한국어면 한국어, 아니면 영어가 보인다(`CFBundleDevelopmentRegion`이 `en`). 로그와 UserDefaults 값은 옮기지 않는다. 문구를 새로 넣으면 영어 번역도 같이 넣는다.
