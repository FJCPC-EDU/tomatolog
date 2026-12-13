#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{6C4BC553-2F96-4C2E-B7A4-446FE5C9EE20}
AppName=Tomatolog - 番茄日志
AppVersion={#AppVersion}
AppPublisher=WJMA-GIT
DefaultDirName={localappdata}\Programs\Tomatolog
DefaultGroupName=Tomatolog
PrivilegesRequired=lowest
ArchitecturesInstallIn64BitMode=x64
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\tomatolog.exe
OutputDir=..\..\build\windows\installer
OutputBaseFilename=tomatolog-v{#AppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Tomatolog"; Filename: "{app}\tomatolog.exe"
Name: "{autodesktop}\Tomatolog"; Filename: "{app}\tomatolog.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Run]
Filename: "{app}\tomatolog.exe"; Description: "Launch Tomatolog"; Flags: postinstall nowait skipifsilent
