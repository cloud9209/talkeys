; Talkeys Windows 설치 파일. 관리자 권한 없이 사용자 폴더에 설치한다.
#ifndef AppVersion
  #define AppVersion "0.1.1"
#endif

[Setup]
AppId={{6B1C2E7A-6F7D-4E2B-9C0E-7A1D5B3F2A10}
AppName=Talkeys
AppVersion={#AppVersion}
AppPublisher=cloud9209
AppPublisherURL=https://github.com/cloud9209/talkeys
DefaultDirName={localappdata}\Programs\Talkeys
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir=..\..\dist
OutputBaseFilename=Talkeys-Setup-{#AppVersion}
SetupIconFile=..\Talkeys\Assets\Talkeys.ico
UninstallDisplayIcon={app}\Talkeys.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "korean"; MessagesFile: "compiler:Languages\Korean.isl"

[Tasks]
Name: "startup"; Description: "{cm:AutoStartProgram,Talkeys}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\out\Talkeys\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Talkeys"; Filename: "{app}\Talkeys.exe"

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Talkeys"; ValueData: """{app}\Talkeys.exe"""; Flags: uninsdeletevalue; Tasks: startup

[Run]
Filename: "{app}\Talkeys.exe"; Description: "{cm:LaunchProgram,Talkeys}"; Flags: nowait postinstall skipifsilent
; 앱이 스스로 업데이트할 때(/RELAUNCH=1) 조용히 설치한 뒤 다시 켠다.
Filename: "{app}\Talkeys.exe"; Flags: nowait; Check: IsRelaunch

[UninstallRun]
Filename: "taskkill.exe"; Parameters: "/F /IM Talkeys.exe"; Flags: runhidden; RunOnceId: "KillTalkeys"
Filename: "taskkill.exe"; Parameters: "/F /IM llama-server.exe"; Flags: runhidden; RunOnceId: "KillServer"

[Code]
function IsRelaunch: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;
