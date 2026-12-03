; WCalendar Windows installer (Inno Setup 6).
; Built by .github/workflows/release.yml:
;   ISCC /DAppVersion=1.2.3 /DSourceDir=<flutter Release dir> /DOutputDir=<dir> wcalendar.iss
;
; Installs per user (no administrator rights), so in-app updates run the next
; installer silently over the existing installation without a UAC prompt.

#ifndef AppVersion
  #error AppVersion must be defined
#endif
#ifndef SourceDir
  #error SourceDir must be defined
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

[Setup]
; Never change AppId: it identifies the installation that updates replace.
AppId={{38D3C535-C5FE-417F-BA43-AFF8D706C605}
AppName=WCalendar
AppVersion={#AppVersion}
AppVerName=WCalendar {#AppVersion}
AppPublisher=Wikaar
AppPublisherURL=https://github.com/Wikaar/wcalendar
DefaultDirName={localappdata}\Programs\WCalendar
DefaultGroupName=WCalendar
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=wcalendar-{#AppVersion}-windows-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
UninstallDisplayIcon={app}\wcalendar.exe
SetupIconFile=..\runner\resources\app_icon.ico

[Languages]
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; Remove files of the previous version that the new one no longer ships.
Type: filesandordirs; Name: "{app}\data"

[Icons]
Name: "{autoprograms}\WCalendar"; Filename: "{app}\wcalendar.exe"
Name: "{autodesktop}\WCalendar"; Filename: "{app}\wcalendar.exe"; Tasks: desktopicon

[Run]
; Interactive install: checkbox "Launch WCalendar".
Filename: "{app}\wcalendar.exe"; Description: "{cm:LaunchProgram,WCalendar}"; Flags: nowait postinstall skipifsilent
; Silent in-app update: start the new version automatically.
Filename: "{app}\wcalendar.exe"; Flags: nowait skipifnotsilent
