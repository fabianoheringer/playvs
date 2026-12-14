; Instalador do playvs para Windows (spec 0005, ADR-007). Compilar com o Inno Setup 6:
;   iscc /DAppVersion=0.3.1 /DSourceDir=<pasta Release do app> /O<saída> app\installer\playvs.iss
; Instala por usuário, sem administrador, em %LOCALAPPDATA%\Programs\playvs. Setlists, músicas e
; mix ficam em %APPDATA%\playvs e nunca são tocados aqui (nem na desinstalação).
; Atualização pelo app: /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /DIR=<pasta>.

#ifndef AppVersion
  #error Passe /DAppVersion=X.Y.Z
#endif
#ifndef SourceDir
  #error Passe /DSourceDir=<pasta com o playvs.exe>
#endif

[Setup]
; Nunca mude o AppId: é por ele que o Windows reconhece a instalação para atualizar e desinstalar.
AppId={{6F1B2C9E-4D7A-4E61-9C3B-8A5F0D2E7B14}
AppName=PlayTracks
AppVersion={#AppVersion}
AppVerName=PlayTracks {#AppVersion}
AppPublisher=Fabiano Heringer
AppPublisherURL=https://github.com/fabianoheringer/playvs-releases
AppUpdatesURL=https://github.com/fabianoheringer/playvs-releases/releases/latest
VersionInfoVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\playvs
DisableDirPage=auto
DisableProgramGroupPage=yes
DefaultGroupName=PlayTracks
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=playvs-setup-{#AppVersion}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
RestartApplications=no
UninstallDisplayIcon={app}\playvs.exe
UninstallDisplayName=PlayTracks
SetupLogging=yes

[Languages]
Name: "ptbr"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

; Nome novo (PlayTracks): tira os atalhos antigos "playvs" na atualização. A pasta de instalação,
; o playvs.exe, o AppId e %APPDATA%\playvs continuam como eram, para a atualização não quebrar.
[InstallDelete]
Type: files; Name: "{autoprograms}\playvs.lnk"
Type: files; Name: "{autodesktop}\playvs.lnk"

[Icons]
Name: "{autoprograms}\PlayTracks"; Filename: "{app}\playvs.exe"
Name: "{autodesktop}\PlayTracks"; Filename: "{app}\playvs.exe"; Tasks: desktopicon

[Run]
; Também roda no modo silencioso (sem skipifsilent): é o que reabre o app depois da atualização.
Filename: "{app}\playvs.exe"; Description: "{cm:LaunchProgram,PlayTracks}"; Flags: nowait postinstall
