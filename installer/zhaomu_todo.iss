; 朝暮Todo —— Windows 安装包脚本（Inno Setup 6）
;
; 编译（在 todo/ 目录下）：
;   ISCC.exe /DAppVersion=0.16.2 installer\zhaomu_todo.iss
; 一般不用手动跑，直接用 tool\build_windows_installer.ps1，它会先构建再打包。
;
; 安装路径默认是 Program Files\朝暮Todo；用户数据不在安装目录里
; （桌面端数据库和备份都在「文档」目录），所以覆盖升级、卸载都不会碰数据。

#ifndef AppVersion
  #define AppVersion "0.16.2"
#endif

#define AppName "朝暮Todo"
#define AppExeName "todo.exe"
#define AppPublisher "kun957"
#define AppURL "https://github.com/kun957/ZhaoMu-Todo"
#define ReleaseDir "..\build\windows\x64\runner\Release"

[Setup]
; AppId 一旦发布就不能改，否则新版本会被当成另一个应用、无法覆盖升级。
AppId={{6E2F7C4A-1B93-4D58-9A2E-3F7B1C0D9E41}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
LicenseFile=..\LICENSE
OutputDir=..\dist
OutputBaseFilename=zhaomu-todo-{#AppVersion}-windows-setup
SetupIconFile=..\assets\icon\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=no
PrivilegesRequired=admin
MinVersion=10.0
ShowLanguageDialog=no
VersionInfoVersion={#AppVersion}
VersionInfoDescription={#AppName} 安装程序
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#AppVersion}

[Languages]
Name: "chinesesimplified"; MessagesFile: "{#SourcePath}\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Flutter 的 Release 目录：todo.exe + data/ + 各个插件 dll，整份拷进去。
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; 只清安装目录本身；数据库在「文档」目录，不在 {app} 下。
Type: filesandordirs; Name: "{app}"
