; =====================================================================
;  phpserver kurulum sihirbazi (Inno Setup 6.3+)
;  Derleme: tools\build-package.ps1 -Installer
;  (SourceDir ve AppVersion komut satirindan /D ile verilir)
; =====================================================================

#ifndef SourceDir
  #error SourceDir tanimli degil. tools\build-package.ps1 -Installer ile derleyin.
#endif
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef FileVersion
  #define FileVersion AppVersion + ".0"
#endif

; Gelistirici bilgileri (kod imzalama sertifikasi alininca adla uyumlu tutulmali)
#define Publisher "elfesyaesen"
#define RepoURL "https://github.com/elfesyaesen/phpserver"

[Setup]
AppId={{7F794B03-A23E-4584-923C-CD3F41E11722}
AppName=phpserver
AppVersion={#AppVersion}
AppVerName=phpserver {#AppVersion}
AppPublisher={#Publisher}
AppPublisherURL={#RepoURL}
AppSupportURL={#RepoURL}/issues
AppUpdatesURL={#RepoURL}/releases/latest
AppCopyright=Copyright (c) 2026 {#Publisher}
VersionInfoCompany={#Publisher}
VersionInfoCopyright=Copyright (c) 2026 {#Publisher}
VersionInfoProductName=phpserver
VersionInfoVersion={#FileVersion}
VersionInfoProductVersion={#FileVersion}
VersionInfoProductTextVersion={#AppVersion}
VersionInfoDescription=phpserver kurulum
DefaultDirName=C:\phpserver
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableWelcomePage=no
DisableReadyPage=no
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputBaseFilename=phpserver-setup-{#AppVersion}
SetupIconFile={#SourceDir}\phpserver.ico
UninstallDisplayIcon={app}\phpserver.ico
UninstallDisplayName=phpserver
WizardStyle=modern
Compression=lzma2/fast
SolidCompression=no
CloseApplications=no
RestartApplications=no
ShowLanguageDialog=no
; arsivler kurulumda acilinca yaklasik 1.3 GB daha yer kaplar
ExtraDiskSpaceRequired=1400000000

[Languages]
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"

[Messages]
WelcomeLabel1=phpserver Kurulumuna Hoş Geldiniz
WelcomeLabel2=Bu sihirbaz bilgisayarınıza PHP geliştirme ortamını kuracak:%n%n    •  Apache web sunucusu%n    •  PHP 8.6, 8.5 ve 8.4%n    •  MariaDB veritabanı%n    •  phpMyAdmin%n    •  Mailpit (e-posta test aracı)%n    •  Yönetim paneli%n%nBaşlamadan önce XAMPP, WAMP veya Laragon açıksa kapatın.%n%nDevam etmek için İleri düğmesine tıklayın.
FinishedHeadingLabel=phpserver kuruldu
FinishedLabel=Kurulum tamamlandı.%n%nMasaüstündeki "phpserver Panel" kısayolundan paneli açıp ilk sitenizi oluşturabilirsiniz. Siteleriniz https://siteadi.local adresinde açılır.

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Excludes: "downloads\*"; Flags: recursesubdirs createallsubdirs ignoreversion
; arsivler zaten sikistirilmis: tekrar sikistirma (hiz)
Source: "{#SourceDir}\downloads\*"; DestDir: "{app}\downloads"; Flags: ignoreversion nocompression
Source: "precheck.ps1"; Flags: dontcopy

; Guncellemede paketten kaldirilmis dosyalar kalmasin: program klasorleri bastan kopyalanir
; (veriler, ayarlar, sertifikalar ve indirilen surumler bu klasorlerde degildir)
[InstallDelete]
Type: filesandordirs; Name: "{app}\panel"
Type: filesandordirs; Name: "{app}\core"
Type: filesandordirs; Name: "{app}\templates"
Type: filesandordirs; Name: "{app}\bin"
Type: filesandordirs; Name: "{app}\manifest"

[INI]
Filename: "{commondesktop}\phpserver Panel.url"; Section: "InternetShortcut"; Key: "URL"; String: "http://127.0.0.1:7070/"
Filename: "{commondesktop}\phpserver Panel.url"; Section: "InternetShortcut"; Key: "IconFile"; String: "{app}\phpserver.ico"
Filename: "{commondesktop}\phpserver Panel.url"; Section: "InternetShortcut"; Key: "IconIndex"; String: "0"

[UninstallDelete]
Type: files; Name: "{commondesktop}\phpserver Panel.url"

[Run]
; Panel acici yonetici olarak calisir (kurulum zaten yonetici): tek kullanimlik giris koduyla paneli acar
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\bin\phpserver-panel.ps1"""; Description: "phpserver Panelini aç"; Flags: postinstall nowait skipifsilent runhidden runascurrentuser

[Code]
const
  TotalSteps = 14;   { install.ps1 icindeki "==>" adim sayisi }

var
  ProgressPage: TOutputProgressWizardPage;
  InstallLog: TStringList;
  StepNo: Integer;
  ErrorLine: String;
  InstallOk: Boolean;

function PowerShellExe: String;
begin
  Result := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
end;

function InitializeSetup: Boolean;
begin
  InstallLog := TStringList.Create;
  InstallOk := True;
  Result := True;
end;

{ ---------------------------------------------------------- port kontrolu }

function CheckPorts(var Msg: String): Boolean;
var
  Output: TExecOutput;
  RC, I, P: Integer;
  Line, Port, Prog, Hint: String;
begin
  Result := True;
  Msg := '';
  ExtractTemporaryFile('precheck.ps1');
  if not ExecAndCaptureOutput(PowerShellExe,
      '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{tmp}\precheck.ps1') + '" -Root "' + ExpandConstant('{app}') + '"',
      '', SW_HIDE, ewWaitUntilTerminated, RC, Output) then
    exit;   { kontrol calismazsa kurulumu engelleme; install.ps1 de kontrol eder }
  { 0: portlar bos, 1: dolu, diger: kontrol yapilamadi (engelleme) }
  if RC <> 1 then
    exit;
  for I := 0 to GetArrayLength(Output.StdOut) - 1 do
  begin
    Line := Trim(Output.StdOut[I]);
    P := Pos('|', Line);
    if P = 0 then
      continue;
    Port := Copy(Line, 1, P - 1);
    Line := Copy(Line, P + 1, MaxInt);
    P := Pos('|', Line);
    Prog := Copy(Line, 1, P - 1);
    Hint := Copy(Line, P + 1, MaxInt);
    Msg := Msg + '•  Port ' + Port + ':  ' + Prog + #13#10 + '    ' + Hint + #13#10#13#10;
  end;
  { dolu port satiri yoksa kontrol saglikli calismamistir: engelleme }
  Result := Msg = '';
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  Msg: String;
begin
  Result := True;
  if CurPageID = wpReady then
  begin
    while not CheckPorts(Msg) do
    begin
      if MsgBox('Kurulum için gereken bazı portları başka bir program kullanıyor:' + #13#10#13#10 + Msg +
                'Bu programları kapatıp "Yeniden Dene" düğmesine tıklayın.', mbError, MB_RETRYCANCEL) = IDCANCEL then
      begin
        Result := False;
        exit;
      end;
    end;
  end;
end;

{ ---------------------------------------------------------- kurulum betigi }

function FriendlyStep(const S: String): String;
begin
  if Pos('Paket', S) = 1 then Result := 'Hazırlanıyor...'
  else if Pos('Yapilandirma', S) = 1 then Result := 'Ayarlar oluşturuluyor...'
  else if Pos('Visual C++', S) = 1 then Result := 'Visual C++ çalışma zamanı kontrol ediliyor...'
  else if Pos('SSL', S) = 1 then Result := 'Güvenli bağlantı (HTTPS) sertifikaları hazırlanıyor...'
  else if S = 'Apache' then Result := 'Apache web sunucusu kuruluyor...'
  else if S = 'PHP' then Result := 'PHP 8.6, 8.5 ve 8.4 kuruluyor...'
  else if S = 'MariaDB' then Result := 'MariaDB veritabanı kuruluyor (en uzun adım)...'
  else if S = 'phpMyAdmin' then Result := 'phpMyAdmin kuruluyor...'
  else if S = 'Mailpit' then Result := 'E-posta test aracı (Mailpit) kuruluyor...'
  else if Pos('Apache yapilandirmasi', S) = 1 then Result := 'Web sunucusu ayarlanıyor...'
  else if Pos('Windows servisleri', S) = 1 then Result := 'Windows servisleri kaydediliyor...'
  else if S = 'PATH' then Result := 'Komut satırı ayarlanıyor...'
  else if Pos('Baslatiliyor', S) = 1 then Result := 'Apache, MariaDB ve Mailpit başlatılıyor...'
  else if S = 'Panel' then Result := 'Yönetim paneli hazırlanıyor...'
  else Result := S;
end;

procedure OnInstallOutput(const S: String; const Error, FirstLine: Boolean);
var
  T: String;
begin
  InstallLog.Add(S);
  T := Trim(S);
  if Pos('==>', T) = 1 then
  begin
    StepNo := StepNo + 1;
    if not WizardSilent then
    begin
      ProgressPage.SetText(FriendlyStep(Trim(Copy(T, 4, MaxInt))), 'Lütfen bekleyin, bu işlem birkaç dakika sürebilir.');
      ProgressPage.SetProgress(StepNo, TotalSteps);
    end;
  end
  else if Pos('HATA:', T) = 1 then
    ErrorLine := Trim(Copy(T, 6, MaxInt))
  else if (Pos('[OK]', T) = 1) and not WizardSilent then
    ProgressPage.SetText(ProgressPage.Msg1Label.Caption, Trim(Copy(T, 5, MaxInt)));
end;

procedure RunInstallScript;
var
  RC: Integer;
  Params, LogFile: String;
begin
  StepNo := 0;
  ErrorLine := '';
  if not WizardSilent then
  begin
    ProgressPage := CreateOutputProgressPage('phpserver kuruluyor', 'Apache, PHP ve MariaDB kuruluyor ve ayarlanıyor.');
    ProgressPage.SetText('Hazırlanıyor...', '');
    ProgressPage.SetProgress(0, TotalSteps);
    ProgressPage.Show;
  end;
  try
    Params := '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{app}\install.ps1') + '" -Root "' + ExpandConstant('{app}') + '"';
    if not ExecAndLogOutput(PowerShellExe, Params, ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, RC, @OnInstallOutput) then
      RC := -1;
  finally
    if not WizardSilent then
      ProgressPage.Hide;
  end;

  LogFile := ExpandConstant('{app}\logs\install.log');
  ForceDirectories(ExtractFileDir(LogFile));
  InstallLog.SaveToFile(LogFile);

  if RC <> 0 then
  begin
    InstallOk := False;
    if ErrorLine = '' then
      ErrorLine := 'Beklenmeyen bir hata oluştu (çıkış kodu ' + IntToStr(RC) + ').';
    SuppressibleMsgBox('Kurulum tamamlanamadı:' + #13#10#13#10 + ErrorLine + #13#10#13#10 +
      'Sorunu giderip kurulumu tekrar çalıştırabilirsiniz; kaldığı yerden devam eder.' + #13#10#13#10 +
      'Ayrıntılar: ' + LogFile, mbCriticalError, MB_OK, IDOK);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    RunInstallScript;
end;

{ sessiz kurulumda (BT dagitimi) hatayi cikis koduyla bildir }
function GetCustomSetupExitCode: Integer;
begin
  if InstallOk then
    Result := 0
  else
    Result := 1;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID = wpFinished) and not InstallOk then
  begin
    WizardForm.FinishedHeadingLabel.Caption := 'Kurulum tamamlanamadı';
    WizardForm.FinishedLabel.Caption := 'Kurulum sırasında bir sorun oluştu.' + #13#10#13#10 +
      'Ayrıntılar: ' + ExpandConstant('{app}\logs\install.log') + #13#10#13#10 +
      'Bu dosyayı sorumlu kişiye gönderebilir ya da sorunu giderip kurulumu tekrar çalıştırabilirsiniz.';
    WizardForm.RunList.Visible := False;
  end;
end;

{ ---------------------------------------------------------- kaldirma }

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  RC: Integer;
  Mode: String;
begin
  if CurUninstallStep = usUninstall then
  begin
    if SuppressibleMsgBox('Veritabanlarınız ve site ayarlarınız da silinsin mi?' + #13#10#13#10 +
        'Evet:  Her şey silinir (veritabanları dahil).' + #13#10#13#10 +
        'Hayır:  Programlar silinir; veritabanları ve ayarlar C:\phpserver klasöründe kalır. Tekrar kurarsanız geri gelir.' + #13#10#13#10 +
        'Proje dosyalarınıza (C:\public_html) hiçbir durumda dokunulmaz.',
        mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES then
      Mode := '-RemoveData'
    else
      Mode := '-RemoveBinaries';
    if not Exec(PowerShellExe, '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{app}\uninstall.ps1') + '" -Root "' + ExpandConstant('{app}') + '" ' + Mode,
      '', SW_HIDE, ewWaitUntilTerminated, RC) then
      RC := -1;
    if RC <> 0 then
      SuppressibleMsgBox('Kaldırma sırasında bazı adımlar tamamlanamadı.' + #13#10#13#10 +
        'Ayrıntılar: ' + ExpandConstant('{%TEMP}\phpserver-uninstall.log') + #13#10#13#10 +
        'Kalan dosyaları C:\phpserver klasöründen elle silebilirsiniz.', mbError, MB_OK, IDOK);
  end;
end;
