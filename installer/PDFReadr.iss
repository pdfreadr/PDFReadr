#define MyAppName "PDFReadr"
#define MyAppExeName "PDFReadr.exe"
#define MyAppPublisher "PDFReadr Company Inc."
#define MyAppURL "https://github.com/yisraelgoldman13-design/pdfviewer"
#define MyAppUpdatesURL "https://github.com/yisraelgoldman13-design/pdfviewer/releases/latest"
#define MyAppId "{{8F8A0E44-5E5C-4A54-A329-5A2B4F00D701}}"

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif

#ifndef InstallerVersion
  #define InstallerVersion "0.1.0.0"
#endif

#ifndef SourceDir
  #error SourceDir must be provided to the installer build.
#endif

#ifndef OutputDir
  #define OutputDir "..\build\release\installer"
#endif

#ifndef OutputBaseFilename
  #define OutputBaseFilename "PDFReadr-Setup"
#endif

[Setup]
AppId={#MyAppId}
AppName={#MyAppName}
AppVersion={#AppVersion}
AppVerName={#MyAppName} {#AppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppUpdatesURL}
DefaultDirName={code:GetInstallDir}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
UsePreviousAppDir=yes
UsePreviousPrivileges=yes
DirExistsWarning=no
CloseApplications=yes
RestartApplications=no
ChangesAssociations=yes
VersionInfoVersion={#InstallerVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Installer
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#InstallerVersion}
VersionInfoTextVersion={#AppVersion}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
Root: HKA; Subkey: "Software\Microsoft\Windows\CurrentVersion\App Paths\{#MyAppExeName}"; ValueType: string; ValueData: "{app}\{#MyAppExeName}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Microsoft\Windows\CurrentVersion\App Paths\{#MyAppExeName}"; ValueName: "Path"; ValueType: string; ValueData: "{app}"
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}"; ValueName: "FriendlyAppName"; ValueType: string; ValueData: "{#MyAppName}"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}"; ValueName: "NoOpenWith"; Flags: deletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\DefaultIcon"; ValueType: string; ValueData: "{app}\{#MyAppExeName},0"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueName: ".pdf"; ValueType: string; ValueData: ""; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueName: ".txt"; ValueType: string; ValueData: ""; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\PDFReadr.pdf"; ValueType: string; ValueData: "PDFReadr PDF Document"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\PDFReadr.pdf\DefaultIcon"; ValueType: string; ValueData: "{app}\{#MyAppExeName},0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\PDFReadr.pdf\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\PDFReadr.txt"; ValueType: string; ValueData: "PDFReadr Text Document"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\PDFReadr.txt\DefaultIcon"; ValueType: string; ValueData: "{app}\{#MyAppExeName},0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\PDFReadr.txt\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\.pdf\OpenWithProgids"; ValueName: "PDFReadr.pdf"; ValueType: string; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.txt\OpenWithProgids"; ValueName: "PDFReadr.txt"; ValueType: string; ValueData: ""
Root: HKA; Subkey: "Software\PDFReadr\Capabilities"; ValueName: "ApplicationName"; ValueType: string; ValueData: "{#MyAppName}"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\PDFReadr\Capabilities"; ValueName: "ApplicationDescription"; ValueType: string; ValueData: "Open PDF and TXT documents in {#MyAppName}."; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\PDFReadr\Capabilities\FileAssociations"; ValueName: ".pdf"; ValueType: string; ValueData: "PDFReadr.pdf"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\PDFReadr\Capabilities\FileAssociations"; ValueName: ".txt"; ValueType: string; ValueData: "PDFReadr.txt"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\RegisteredApplications"; ValueName: "{#MyAppName}"; ValueType: string; ValueData: "Software\PDFReadr\Capabilities"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent

[Code]
function GetInstallDir(Param: string): string;
begin
  if IsAdminInstallMode then
    Result := ExpandConstant('{autopf}\PDFReadr')
  else
    Result := ExpandConstant('{localappdata}\Programs\PDFReadr');
end;
