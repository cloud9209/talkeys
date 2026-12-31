# CLAUDE.md

설명과 용어는 `README.md`에 있다.

## 앱 다시 실행

- 시몬은 이 앱으로 평소에 받아적기를 한다. 다시 빌드한 앱을 재시작할 때는 `~/Library/Logs/Talkeys.log`의 마지막 상태가 idle이고 최근 30초 동안 단축키 입력 기록이 없을 때만 종료한다. 2026-12-01 idle을 확인하고 0.5초 뒤 종료했는데 그 사이 시몬이 받아적기를 다시 시작해서 재시작이 받아적기를 끊었다.
- 종료는 `osascript -e 'tell application id "app.talkeys" to quit'`로 한다. `pkill`로 죽이면 앱이 띄운 speech-server가 남는다.
- 합성 esc 키 입력을 보내지 않는다. 앞에 떠 있는 Claude Code 작업이 중단된다.

## 마이크

- 마이크 장치는 `AVCaptureSession`으로 연다. `AVAudioEngine.inputNode`의 오디오 유닛에 `kAudioOutputUnitProperty_CurrentDevice`를 바꾸는 방식은 쓰지 않는다. 2026-12-03 받아적기마다 엔진을 새로 만들고 장치를 바꾸자 장치 지정이 `nope`로 실패하고, 이어서 `inputNode`가 메인 스레드에서 끝나지 않아 앱 전체(메뉴, 단축키)가 멈췄다.
- 마이크 동작은 `open -n build/Talkeys.app --args --miccheck`로 확인한다. 앱 권한으로 마이크마다 1.5초씩 열고 결과를 로그에 남긴다. 터미널에서 실행 파일을 직접 돌리면 마이크 권한이 터미널 쪽으로 붙는다.
