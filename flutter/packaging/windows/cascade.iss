; The Flutter app's Windows installer (Inno Setup 6). flutter.yml runs it:
;
;   iscc /DAppVersion=2.5.0 /DNumericVersion=2.5.0.123 /DSourceDir=<Release folder> /O<out> cascade.iss
;
; Per user, no admin prompt, so a future updater can run it silently
; (/VERYSILENT). It installs beside the Electron app, never over it: its own
; AppId, folder and Start menu name. The output name carries no version on
; purpose: see PLATFORM_FILES.flutter in desktop/src/core/release-plan.ts.

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef NumericVersion
  #define NumericVersion "0.1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
; Never change this: it is how Windows knows an update is the same app.
AppId={{E5138FAB-B9E6-43D8-B4FB-6A3CF2FB7623}
AppName=Cascade Flutter
AppVersion={#AppVersion}
AppVerName=Cascade Flutter {#AppVersion}
AppPublisher=cha0s_1nc
AppPublisherURL=https://cascade.chaosinc.xyz
VersionInfoVersion={#NumericVersion}
; Not "Cascade ...": electron-builder's installer and uninstaller stop every
; process whose path starts with the Electron app's folder (Programs\Cascade),
; which would take this app down mid-switch. The Linux app id instead.
DefaultDirName={localappdata}\Programs\xyz.chaosinc.cascade
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
LicenseFile=..\..\..\shared\assets\installer-license.txt
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\cascade.exe
UninstallDisplayName=Cascade Flutter
OutputBaseFilename=Cascade-Flutter-Setup-x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[InstallDelete]
; The bundle's assets from an older version: what a new one dropped must not linger.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Cascade Flutter"; Filename: "{app}\cascade.exe"
Name: "{autodesktop}\Cascade Flutter"; Filename: "{app}\cascade.exe"; Tasks: desktopicon

[Registry]
; Links like fallwater-cascade://next (lib/core/url_actions.dart): Windows starts
; cascade.exe with the link, which hands it to the running Cascade if there is
; one (windows/runner/main.cpp). Per user, as the install is; gone on uninstall.
Root: HKA; Subkey: "Software\Classes\fallwater-cascade"; ValueType: string; ValueName: ""; ValueData: "URL:Cascade actions"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\fallwater-cascade"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\fallwater-cascade\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\cascade.exe,0"
Root: HKA; Subkey: "Software\Classes\fallwater-cascade\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cascade.exe"" ""%1"""

[Run]
Filename: "{app}\cascade.exe"; Description: "{cm:LaunchProgram,Cascade Flutter}"; Flags: nowait postinstall skipifsilent
; The app's own updater runs this silently with /relaunch=1 and has already
; quit: start the new version (lib/core/updater.dart).
Filename: "{app}\cascade.exe"; Flags: nowait; Check: Relaunch

[Code]
function Relaunch: Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;
