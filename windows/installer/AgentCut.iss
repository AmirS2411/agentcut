; AgentCut for Windows installer (Inno Setup 6). Built by .github/workflows/windows.yml.
; iscc /DAppVersion=0.1.2 /DSourceDir=..\dist\AgentCut /DOutputDir=..\dist installer\AgentCut.iss

#ifndef AppVersion
  #define AppVersion "0.1.2"
#endif
#ifndef SourceDir
  #define SourceDir "..\dist\AgentCut"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
AppId={{6C1E0F7B-9B7E-4D3A-9A61-4A7E2B0C5D11}
AppName=AgentCut
AppVersion={#AppVersion}
AppVerName=AgentCut {#AppVersion}
AppPublisher=Amir Shneider
AppPublisherURL=https://github.com/AmirS2411/agentcut
AppSupportURL=https://github.com/AmirS2411/agentcut/issues
DefaultDirName={localappdata}\Programs\AgentCut
DefaultGroupName=AgentCut
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
OutputDir={#OutputDir}
OutputBaseFilename=AgentCut-Setup-{#AppVersion}
SetupIconFile=..\src\AgentCut.App\AgentCut.ico
UninstallDisplayIcon={app}\AgentCut.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"; Flags: unchecked
Name: "startup"; Description: "Start AgentCut when I sign in (runs in the tray so AI agents can reach it)"; GroupDescription: "Startup:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\AgentCut"; Filename: "{app}\AgentCut.exe"
Name: "{autodesktop}\AgentCut"; Filename: "{app}\AgentCut.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "AgentCut"; ValueData: """{app}\AgentCut.exe"" --background"; Flags: uninsdeletevalue; Tasks: startup

[Run]
Filename: "{app}\AgentCut.exe"; Description: "Launch AgentCut"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{cmd}"; Parameters: "/C taskkill /IM AgentCut.exe /F"; Flags: runhidden; RunOnceId: "KillAgentCut"
