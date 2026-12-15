#Requires -Version 5.1
# phpserver cekirdek modulu
# Tum is mantigi burada; CLI (bin\phpserver.ps1) ve panel bu fonksiyonlari cagirir.
# Windows PowerShell 5.1 ile uyumlu yazilmistir (?? , ?: , -AsHashtable KULLANMAYIN).

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding $false
$script:ApacheSvc = 'phpserver-apache'
$script:DbSvc = 'phpserver-mariadb'
$script:HostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$script:HostsMark = '# phpserver'

# ---------------------------------------------------------------- yardimcilar

function Get-PsRoot { $script:Root }

function Join-Root {
    $p = $script:Root
    foreach ($x in $args) { $p = Join-Path $p $x }
    $p
}

function ConvertTo-FwdPath([string]$Path) { $Path -replace '\\', '/' }

# $script:MsgLog doluysa (doctor -json) mesajlar ekrana yazilmaz, listeye eklenir
$script:MsgLog = $null
function Add-MsgLog([string]$Type, [string]$m) {
    if ($null -eq $script:MsgLog) { return $false }
    [void]$script:MsgLog.Add([pscustomobject]@{ type = $Type; text = $m }); $true
}
function Write-Step([string]$m) { if (-not (Add-MsgLog 'step' $m)) { Write-Host "==> $m" -ForegroundColor Cyan } }
function Write-Ok([string]$m) { if (-not (Add-MsgLog 'ok' $m)) { Write-Host "  [OK] $m" -ForegroundColor Green } }
function Write-Info([string]$m) { if (-not (Add-MsgLog 'info' $m)) { Write-Host "  $m" } }
function Write-Warn([string]$m) { if (-not (Add-MsgLog 'warn' $m)) { Write-Host "  [UYARI] $m" -ForegroundColor Yellow } }

function New-Dir([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Force -Path $Path | Out-Null }
}

function Write-TextFile([string]$Path, [string]$Text) {
    New-Dir (Split-Path $Path)
    [IO.File]::WriteAllText($Path, $Text, $script:Utf8NoBom)
}

function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    [IO.File]::ReadAllText($Path) | ConvertFrom-Json
}

function Write-JsonFile([string]$Path, $Object) {
    Write-TextFile $Path ($Object | ConvertTo-Json -Depth 10)
}

function Get-Template([string]$Name) { [IO.File]::ReadAllText((Join-Root 'templates' $Name)) }

function Expand-Template([string]$Text, [hashtable]$Vars) {
    foreach ($k in $Vars.Keys) { $Text = $Text.Replace('{{' + $k + '}}', [string]$Vars[$k]) }
    if ($Text -match '\{\{([A-Z0-9_]+)\}\}') { throw "Sablonda doldurulmamis alan: $($Matches[1])" }
    $Text
}

# Harici program calistirir; PS 5.1'de stderr'in hata sayilmasini engeller.
function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments = @())
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    [pscustomobject]@{ Code = $code; Output = (@($out) -join "`n").Trim() }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Admin {
    if (-not (Test-Admin)) { throw "Bu islem yonetici yetkisi gerektirir. Terminali 'Yonetici olarak calistir' ile acin." }
}

# Windows varsayilanini (SystemDefault: TLS 1.3 dahil) EZMEDEN eski .NET'lerde TLS 1.2/1.3'u acar.
function Set-TlsProtocols {
    $p = [Net.ServicePointManager]::SecurityProtocol
    if ($p -eq [Net.SecurityProtocolType]::SystemDefault) { return }
    $p = $p -bor [Net.SecurityProtocolType]::Tls12
    try { $p = $p -bor [Net.SecurityProtocolType]'Tls13' } catch { }
    [Net.ServicePointManager]::SecurityProtocol = $p
}

# Get-FileHash yerine .NET: PS 5.1, PowerShell 7 icinden baslatilinca Get-FileHash'i bulamayabiliyor.
function Get-FileSha256([string]$Path) {
    $s = [IO.File]::OpenRead($Path)
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        (($sha.ComputeHash($s) | ForEach-Object { $_.ToString('x2') }) -join '')
    } finally { $s.Dispose() }
}

# ---------------------------------------------------------------- yapilandirma

function Get-StackConfig {
    $c = Read-JsonFile (Join-Root 'config' 'stack.json')
    if (-not $c) { throw 'phpserver kurulu degil (config\stack.json yok). Once install.ps1 calistirin.' }
    $c
}

function Save-StackConfig($Config) { Write-JsonFile (Join-Root 'config' 'stack.json') $Config }

function Get-Manifest {
    $m = Read-JsonFile (Join-Root 'manifest' 'versions.json')
    if (-not $m) { throw 'manifest\versions.json bulunamadi' }
    $m
}

function Get-HttpsSuffix($Config) { if ([int]$Config.ports.https -eq 443) { '' } else { ':' + $Config.ports.https } }
function Get-HttpSuffix($Config) { if ([int]$Config.ports.http -eq 80) { '' } else { ':' + $Config.ports.http } }

# ---------------------------------------------------------------- indirme / arsiv / junction

function Invoke-Download {
    param([string[]]$Urls, [string]$Dest, [string]$Sha256)
    if (Test-Path -LiteralPath $Dest) {
        if (-not $Sha256 -or (Get-FileSha256 $Dest) -eq $Sha256.ToLower()) {
            Write-Info "Onbellekte: $(Split-Path $Dest -Leaf)"
            return
        }
        Remove-Item -LiteralPath $Dest -Force
    }
    New-Dir (Split-Path $Dest)
    Set-TlsProtocols
    $tmp = "$Dest.part"
    $lastErr = $null
    foreach ($u in $Urls) {
        if (-not $u) { continue }
        $oldPP = $ProgressPreference
        try {
            Write-Info "Indiriliyor: $u"
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $u -OutFile $tmp -UseBasicParsing -TimeoutSec 60 -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) phpserver'
            if ($Sha256) {
                $h = Get-FileSha256 $tmp
                if ($h -ne $Sha256.ToLower()) { throw "SHA256 uyusmuyor (beklenen $Sha256, gelen $h)" }
            }
            Move-Item -LiteralPath $tmp -Destination $Dest -Force
            return
        } catch {
            $lastErr = $_.Exception.Message
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Write-Warn "Basarisiz: $lastErr"
        } finally { $ProgressPreference = $oldPP }
    }
    throw "Indirilemedi: $(Split-Path $Dest -Leaf). Son hata: $lastErr"
}

# $SubDir: arsiv icindeki alt klasor; '*' = tek ust klasor varsa onu al; bos = arsivin koku
function Expand-ZipTo {
    param([string]$Zip, [string]$Dest, [string]$SubDir)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $tmp = Join-Root 'tmp' ('x_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Dir (Split-Path $tmp)
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $tmp)
    try {
        $src = $tmp
        if ($SubDir -eq '*') {
            $items = @(Get-ChildItem -LiteralPath $tmp)
            if ($items.Count -eq 1 -and $items[0].PSIsContainer) { $src = $items[0].FullName }
        } elseif ($SubDir) {
            $src = Join-Path $tmp $SubDir
            if (-not (Test-Path -LiteralPath $src)) { throw "Arsivde '$SubDir' klasoru yok: $Zip" }
        }
        if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Recurse -Force }
        New-Dir (Split-Path $Dest)
        Move-Item -LiteralPath $src -Destination $Dest
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    }
}

function Get-JunctionTarget([string]$Link) {
    $i = Get-Item -LiteralPath $Link -Force -ErrorAction SilentlyContinue
    if ($i -and $i.LinkType -eq 'Junction') { return @($i.Target)[0] }
    $null
}

# Junction'i guvenle kaldirir (hedef klasorun icerigine dokunmaz).
function Remove-Junction([string]$Link) {
    $i = Get-Item -LiteralPath $Link -Force -ErrorAction SilentlyContinue
    if (-not $i) { return }
    if ($i.LinkType -ne 'Junction') { throw "$Link bir junction degil, silinmedi." }
    [IO.Directory]::Delete($Link, $false)
}

function Set-Junction([string]$Link, [string]$Target) {
    if (-not (Test-Path -LiteralPath $Target)) { throw "Junction hedefi yok: $Target" }
    Remove-Junction $Link
    New-Dir (Split-Path $Link)
    New-Item -ItemType Junction -Path $Link -Target $Target | Out-Null
}

# ---------------------------------------------------------------- sistem kontrolleri

function Get-PortOwner([int]$Port) {
    $c = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $c) { return $null }
    $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
    if ($p) {
        $path = $null
        try { $path = $p.Path } catch { }
        return [pscustomobject]@{ Name = $p.ProcessName; Pid = $p.Id; Path = $path }
    }
    [pscustomobject]@{ Name = '?'; Pid = $c.OwningProcess; Path = $null }
}

# Port bos mu, ya da zaten phpserver'in kendi programi mi dinliyor?
function Test-PortAvailable([int]$Port) {
    $o = Get-PortOwner $Port
    if (-not $o) { return $true }
    if ($o.Path -and $o.Path.StartsWith($script:Root, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $false
}

function Get-VcRedistVersion {
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\X64',
                   'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\X64') {
        $p = Get-ItemProperty $k -ErrorAction SilentlyContinue
        if ($p -and $p.Installed -eq 1) { return [version]('{0}.{1}.{2}' -f $p.Major, $p.Minor, $p.Bld) }
    }
    $null
}

function Install-VcRedist($Manifest, [switch]$Force) {
    $min = [version]$Manifest.vcredist.minVersion
    $cur = Get-VcRedistVersion
    if (-not $Force -and $cur -and $cur -ge $min) { Write-Ok "Visual C++ runtime $cur"; return }
    Write-Info "Visual C++ runtime kuruluyor (mevcut: $cur, gereken: $min+)"
    $exe = Join-Root 'downloads' 'vc_redist.x64.exe'
    if (Test-Path $exe) { Remove-Item $exe -Force }
    Invoke-Download @($Manifest.vcredist.url) $exe $null
    $sig = Get-AuthenticodeSignature $exe
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft') {
        throw 'vc_redist.x64.exe imzasi gecersiz, kurulum durduruldu.'
    }
    $p = Start-Process -FilePath $exe -ArgumentList '/install', '/quiet', '/norestart' -Wait -PassThru
    if (@(0, 1638, 3010) -notcontains $p.ExitCode) { throw "VC++ runtime kurulamadi (cikis kodu $($p.ExitCode))" }
    if ($p.ExitCode -eq 3010) { Write-Warn 'VC++ runtime icin yeniden baslatma gerekebilir.' }
    Write-Ok 'Visual C++ runtime kuruldu'
}

# ---------------------------------------------------------------- SSL (mkcert)

function Get-MkcertExe { Join-Root 'tools' 'mkcert.exe' }

# mkcert -install, CA'yi kullanici deposuna ekler ve Windows bir onay penceresi gosterir.
# Bunun yerine CA'yi olusturup certutil ile MAKINE deposuna ekliyoruz: pencere cikmaz,
# Chrome/Edge/Firefox (kurumsal kokler) hepsi guvenir.
function Install-Mkcert($Manifest) {
    $exe = Get-MkcertExe
    Invoke-Download @($Manifest.mkcert.url) $exe $Manifest.mkcert.sha256
    $caRoot = Get-MkcertCaRoot
    New-Dir $caRoot
    if (Test-OwnCaRoot $caRoot) {
        # CA anahtariyla her siteye guvenilen sertifika uretilebilir: sadece Administrators ve SYSTEM okuyabilsin
        $null = Invoke-Native 'icacls.exe' @($caRoot, '/inheritance:r', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-18:(OI)(CI)F')
    }
    $rootPem = Join-Path $caRoot 'rootCA.pem'
    if (-not (Test-Path $rootPem)) {
        # herhangi bir sertifika uretimi CA yoksa olusturur (guven deposuna eklemeden)
        $tmp = Join-Root 'tmp'
        New-Dir $tmp
        $r = Invoke-Mkcert @('-cert-file', (Join-Path $tmp 'ca-init.pem'), '-key-file', (Join-Path $tmp 'ca-init-key.pem'), 'localhost')
        Remove-Item (Join-Path $tmp 'ca-init*.pem') -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path $rootPem)) { throw "Yerel sertifika otoritesi olusturulamadi: $($r.Output)" }
    }
    $r = Invoke-Native 'certutil.exe' @('-addstore', '-f', 'Root', $rootPem)
    if ($r.Code -ne 0) { throw "Sertifika otoritesi Windows guven deposuna eklenemedi: $($r.Output)" }
    Write-Ok 'Yerel sertifika otoritesi hazir (Windows guven deposuna eklendi)'
}

# CA phpserver klasorunde mi? (eski kurulumlar kullanicinin kendi mkcert klasorunu kullaniyordu)
function Test-OwnCaRoot([string]$CaRoot) {
    $CaRoot.TrimEnd('\').StartsWith((Join-Root 'ssl').TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
}

# Sadece phpserver'in kendi CA'si guven deposundan cikarilir; kullanicinin kisisel mkcert CA'sina
# baska araclar da guveniyor olabilir, ona dokunulmaz.
function Remove-MkcertTrust {
    $caRoot = Get-MkcertCaRoot
    if (-not (Test-OwnCaRoot $caRoot)) { Write-Info "Ortak mkcert CA'si ($caRoot) guven deposunda birakildi"; return }
    $rootPem = Join-Path $caRoot 'rootCA.pem'
    if (-not (Test-Path $rootPem)) { return }
    $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $rootPem
    $null = Invoke-Native 'certutil.exe' @('-delstore', 'Root', $cert.Thumbprint)
}

# CA klasoru kurulumda config'e yazilir; boylece panel (SYSTEM hesabi) da ayni CA ile sertifika uretir.
function Get-MkcertCaRoot {
    $c = Read-JsonFile (Join-Root 'config' 'stack.json')
    if ($c -and ($c.PSObject.Properties.Name -contains 'caRoot') -and $c.caRoot) { return $c.caRoot }
    Join-Root 'ssl' 'ca'
}

function Invoke-Mkcert([string[]]$Arguments) {
    $old = $env:CAROOT
    $env:CAROOT = Get-MkcertCaRoot
    try { Invoke-Native (Get-MkcertExe) $Arguments } finally { $env:CAROOT = $old }
}

function New-Cert([string]$Name, [string[]]$Names) {
    $cert = Join-Root 'ssl' "$Name.pem"
    $key = Join-Root 'ssl' "$Name-key.pem"
    New-Dir (Join-Root 'ssl')
    $r = Invoke-Mkcert (@('-cert-file', $cert, '-key-file', $key) + $Names)
    if ($r.Code -ne 0) { throw "Sertifika uretilemedi ($Name): $($r.Output)" }
}

# Mozilla CA paketi + mkcert kok sertifikasi -> PHP curl/openssl icin (yerel siteler de guvenilir olur)
function Update-CaBundle($Manifest) {
    $dl = Join-Root 'downloads' 'cacert.pem'
    Invoke-Download @($Manifest.cacert.url) $dl $Manifest.cacert.sha256
    $text = [IO.File]::ReadAllText($dl)
    $rootCa = Join-Path (Get-MkcertCaRoot) 'rootCA.pem'
    if (Test-Path $rootCa) {
        $text = $text.TrimEnd() + "`n`nphpserver yerel CA (mkcert)`n===========================`n" + [IO.File]::ReadAllText($rootCa)
    }
    Write-TextFile (Join-Root 'ssl' 'cacert.pem') $text
}

# ---------------------------------------------------------------- Apache

function Get-HttpdExe { Join-Root 'apache' 'current' 'bin' 'httpd.exe' }
function Get-HttpdConf { Join-Root 'generated' 'apache' 'httpd.conf' }

function Install-Apache($Manifest) {
    $a = $Manifest
    if ($Manifest.PSObject.Properties.Name -contains 'apache') { $a = $Manifest.apache }
    if (Test-NewerInstalled 'apache' '' $a.version) { return }
    $dir = Join-Root 'apache' $a.version
    if (-not (Test-Path (Join-Path $dir 'bin\httpd.exe'))) {
        $zip = Join-Root 'downloads' (Split-Path $a.url -Leaf)
        Invoke-Download @($a.url) $zip $a.sha256
        Expand-ZipTo $zip $dir 'Apache24'
    }
    $so = Join-Path $dir 'modules\mod_fcgid.so'
    if (-not (Test-Path $so)) {
        $zip = Join-Root 'downloads' (Split-Path $a.fcgid.url -Leaf)
        Invoke-Download @($a.fcgid.url) $zip $a.fcgid.sha256
        $tmp = Join-Root 'tmp' 'fcgid'
        Expand-ZipTo $zip $tmp ''
        $found = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'mod_fcgid.so' | Select-Object -First 1
        if (-not $found) { throw 'mod_fcgid.so arsivde bulunamadi' }
        Copy-Item -LiteralPath $found.FullName -Destination $so
        Remove-Item -LiteralPath $tmp -Recurse -Force
    }
    Set-Junction (Join-Root 'apache' 'current') $dir
    Write-Ok "Apache $($a.version) + mod_fcgid $($a.fcgid.version)"
}

function Get-ListenLines($Config) {
    $lines = @()
    foreach ($p in @($Config.ports.http, $Config.ports.https)) {
        if ($Config.listen -eq 'all') { $lines += "Listen $p" }
        else { $lines += "Listen 127.0.0.1:$p"; $lines += "Listen [::1]:$p" }
    }
    if (Test-LanEnabled $Config) {
        foreach ($p in Get-LanPorts $Config) { $lines += "Listen 0.0.0.0:$p" }
    }
    $lines -join "`r`n"
}

function Get-PhpCgiPath([string]$Branch) { (ConvertTo-FwdPath (Join-Root 'php' $Branch 'php-cgi.exe')) }

# Sitenin kullanacagi PHP dalini cozer ("default" -> genel varsayilan)
function Resolve-SitePhp($Site, $Config) {
    $b = $Config.phpDefault
    if ($Site -and $Site.php -and $Site.php -ne 'default') { $b = $Site.php }
    if (-not (Test-PhpInstalled $b)) {
        Write-Warn "PHP $b kurulu degil, varsayilan ($($Config.phpDefault)) kullaniliyor"
        $b = $Config.phpDefault
    }
    $b
}

function Build-ApacheConfig {
    $c = Get-StackConfig
    $root = ConvertTo-FwdPath $script:Root
    foreach ($d in 'logs\apache', 'logs\sites', 'tmp', 'www') { New-Dir (Join-Root $d) }
    Initialize-ApacheCustom

    $vars = @{
        ROOT       = $root
        LISTEN     = (Get-ListenLines $c)
        SYSTEMROOT = (ConvertTo-FwdPath $env:SystemRoot)
    }
    Write-TextFile (Get-HttpdConf) (Expand-Template (Get-Template 'httpd.conf.tpl') $vars)

    $sitesDir = Join-Root 'generated' 'apache' 'sites'
    New-Dir $sitesDir
    Get-ChildItem -LiteralPath $sitesDir -Filter '*.conf' | Remove-Item -Force

    $lanOn = Test-LanEnabled $c
    if ($lanOn) { Initialize-LanPorts $c }
    $vars.LISTEN = Get-ListenLines $c
    Write-TextFile (Get-HttpdConf) (Expand-Template (Get-Template 'httpd.conf.tpl') $vars)

    $common = @{ ROOT = $root; HTTP_PORT = $c.ports.http; HTTPS_PORT = $c.ports.https }

    $v = $common.Clone()
    $v.PHP_CGI = Get-PhpCgiPath (Resolve-SitePhp $null $c)
    $v.PHP = $c.phpDefault
    Write-TextFile (Join-Path $sitesDir '000-localhost.conf') (Expand-Template (Get-Template 'vhost-localhost.conf.tpl') $v)

    if (Test-PmaInstalled) {
        $pd = Get-PmaDomain $c
        if (-not (Test-PmaActive)) {
            Write-Warn "'phpmyadmin' adli bir site oldugu icin phpMyAdmin $pd adresinde acilamiyor. Siteyi yeniden adlandirin."
        } else {
            if (-not (Test-Path (Join-Root 'ssl' "$pd.pem"))) {
                try { New-PmaCert } catch { Write-Warn "phpMyAdmin sertifikasi uretilemedi: $($_.Exception.Message)" }
            }
            if (Test-Path (Join-Root 'ssl' "$pd.pem")) {
                $v = $common.Clone()
                $v.DOMAIN = $pd
                $v.PMADIR = ConvertTo-FwdPath (Get-PmaLink)
                $v.PHP = $c.phpDefault
                $v.PHP_CGI = Get-PhpCgiPath (Resolve-SitePhp $null $c)
                $v.HTTPS_SUFFIX = Get-HttpsSuffix $c
                Write-TextFile (Join-Path $sitesDir '001-phpmyadmin.conf') (Expand-Template (Get-Template 'vhost-phpmyadmin.conf.tpl') $v)
            }
        }
    }

    if (Test-MailpitInstalled) {
        $md = Get-MailDomain $c
        if (-not (Test-MailActive)) {
            Write-Warn "'mail' adli bir site oldugu icin Mailpit $md adresinde acilamiyor. Siteyi yeniden adlandirin."
        } else {
            if (-not (Test-Path (Join-Root 'ssl' "$md.pem"))) {
                try { New-MailCert } catch { Write-Warn "Mailpit sertifikasi uretilemedi: $($_.Exception.Message)" }
            }
            if (Test-Path (Join-Root 'ssl' "$md.pem")) {
                $v = $common.Clone()
                $v.DOMAIN = $md
                $v.UI_PORT = Get-MailUiPort $c
                $v.HTTPS_SUFFIX = Get-HttpsSuffix $c
                Write-TextFile (Join-Path $sitesDir '002-mail.conf') (Expand-Template (Get-Template 'vhost-mailpit.conf.tpl') $v)
            }
        }
    }


    foreach ($s in Get-Sites) {
        $branch = Resolve-SitePhp $s $c
        $v = $common.Clone()
        $v.NAME = $s.name
        $v.DOMAIN = $s.domain
        $v.DOCROOT = ConvertTo-FwdPath $s.docroot
        $v.PHP = $branch
        $v.PHP_CGI = Get-PhpCgiPath $branch
        $v.HTTPS_SUFFIX = Get-HttpsSuffix $c
        $conf = Expand-Template (Get-Template 'vhost.conf.tpl') $v
        if ($lanOn -and (Test-SiteLanShared $s)) {
            # Agda her zaman duz HTTP (HTTPS sadece bu bilgisayarda, https://site.local)
            $v.LAN_PORT = $s.lanPort
            $conf += "`r`n" + (Expand-Template (Get-Template 'vhost-lan.conf.tpl') $v)
        }
        Write-TextFile (Join-Path $sitesDir "$($s.name).conf") $conf
    }
}

function Test-ApacheConfig {
    $r = Invoke-Native (Get-HttpdExe) @('-t', '-f', (Get-HttpdConf))
    if ($r.Code -ne 0) { throw "Apache yapilandirmasi hatali:`n$($r.Output)" }
    $true
}

# ---------------------------------------------------------------- PHP

function Get-PhpBranches {
    $dir = Join-Root 'php'
    if (-not (Test-Path $dir)) { return @() }
    @(Get-ChildItem -LiteralPath $dir -Force | Where-Object { $_.Name -match '^\d+\.\d+$' -and $_.LinkType -eq 'Junction' } |
        Sort-Object { [version]$_.Name } -Descending | ForEach-Object { $_.Name })
}

function Test-PhpInstalled([string]$Branch) { Test-Path (Join-Root 'php' $Branch 'php-cgi.exe') }

function Get-PhpInfo([string]$Branch) {
    $t = Get-JunctionTarget (Join-Root 'php' $Branch)
    [pscustomobject]@{ Branch = $Branch; Version = (Split-Path $t -Leaf); Path = $t; Ini = (Join-Root 'php' $Branch 'php.ini') }
}

# Daha yeni bir surum zaten kuruluysa (update ile) manifest'teki eski surume DONULMEZ.
function Test-NewerInstalled([string]$Kind, [string]$Branch, [string]$Version) {
    $cur = Get-CurrentVersion $Kind $Branch
    if ($cur -and (ConvertTo-VersionKey $cur) -gt (ConvertTo-VersionKey $Version)) {
        Write-Ok "$Kind $cur kurulu (paketteki $Version daha eski, atlandi)"
        return $true
    }
    $false
}

function Install-Php($Entry) {
    if (Test-NewerInstalled 'php' $Entry.branch $Entry.version) { return }
    $dir = Join-Root 'php' $Entry.version
    $link = Join-Root 'php' $Entry.branch
    if (-not (Test-Path (Join-Path $dir 'php-cgi.exe'))) {
        $zip = Join-Root 'downloads' (Split-Path $Entry.url -Leaf)
        $archive = $Entry.url -replace '/downloads/releases/', '/downloads/releases/archives/'
        Invoke-Download @($Entry.url, $archive) $zip $Entry.sha256
        Expand-ZipTo $zip $dir ''
    }
    # Aktif surumun php.ini'si yeni surume tasinir (kullanici ayarlari korunur; geri al + tekrar guncelle'de de)
    $oldTarget = Get-JunctionTarget $link
    $ini = Join-Path $dir 'php.ini'
    if ($oldTarget -and $oldTarget -ne $dir -and (Test-Path (Join-Path $oldTarget 'php.ini'))) {
        Copy-Item (Join-Path $oldTarget 'php.ini') $ini -Force
        Write-Info "php.ini $(Split-Path $oldTarget -Leaf) surumunden tasindi"
    }
    Set-Junction $link $dir
    if (-not (Test-Path $ini)) { New-PhpIni $Entry.branch }
    Write-Ok "PHP $($Entry.version)"
}

function New-PhpIni([string]$Branch) {
    $phpDir = Join-Root 'php' $Branch
    $base = [IO.File]::ReadAllText((Join-Path $phpDir 'php.ini-development'))
    $wanted = 'bz2', 'curl', 'exif', 'fileinfo', 'ftp', 'gd', 'gettext', 'gmp', 'intl', 'mbstring', 'mysqli',
              'openssl', 'pdo_mysql', 'pdo_sqlite', 'soap', 'sockets', 'sodium', 'sqlite3', 'xsl', 'zip'
    $lines = @()
    foreach ($x in $wanted) { if (Test-Path (Join-Path $phpDir "ext\php_$x.dll")) { $lines += "extension=$x" } }
    if (Test-Path (Join-Path $phpDir 'ext\php_opcache.dll')) { $lines += 'zend_extension=opcache' }
    foreach ($d in 'logs\php', 'tmp\sessions') { New-Dir (Join-Root $d) }
    $vars = @{
        ROOT       = (ConvertTo-FwdPath $script:Root)
        PHPDIR     = (ConvertTo-FwdPath $phpDir)
        BRANCH     = $Branch
        EXTENSIONS = ($lines -join "`r`n")
    }
    $over = Expand-Template (Get-Template 'php.ini.tpl') $vars
    Write-TextFile (Join-Path $phpDir 'php.ini') ($base.TrimEnd() + "`r`n`r`n" + $over)
    if (Test-MailpitInstalled) { Write-MailIniBlock $Branch }
}

# Yeni bir PHP dalini (ornek 8.7) mevcutlarin yanina kurar. Siteler etkilenmez; istenen siteye atanir.
function Install-PhpBranch([string]$Branch) {
    Assert-Admin
    if ($Branch -notmatch '^\d+\.\d+$') { throw "Gecersiz PHP dali: $Branch (ornek: 8.7)" }
    if (Test-PhpInstalled $Branch) { throw "PHP $Branch zaten kurulu" }
    $feed = Get-PhpFeed
    $e = ConvertTo-PhpEntry $feed $Branch
    if (-not $e) {
        $avail = @($feed.PSObject.Properties.Name | Where-Object { $_ -match '^\d+\.\d+$' } | Sort-Object { [version]$_ } -Descending) -join ', '
        throw "PHP $Branch windows.php.net uzerinde yok. Kurulabilecek dallar: $avail"
    }
    Install-VcRedist (Get-Manifest)
    try {
        Install-Php $e
        # calistigini dogrula; eksik VC++ DLL'i ise en guncel runtime kurulup bir kez daha denenir
        $php = Join-Root 'php' $Branch 'php.exe'
        $r = Invoke-Native $php @('-n', '-v')
        if ($r.Code -ne 0) {
            Write-Info 'PHP calismadi; en guncel Visual C++ runtime kuruluyor'
            Install-VcRedist (Get-Manifest) -Force
            $r = Invoke-Native $php @('-n', '-v')
        }
        if ($r.Code -ne 0) { throw "PHP $Branch calistirilamadi: $($r.Output)" }
    } catch {
        # yarim kurulum kalmasin
        $link = Join-Root 'php' $Branch
        if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link, $false) }
        $dir = Join-Root 'php' $e.version
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }
    Write-Ok "PHP $($e.version) kuruldu. Bir siteye atamak icin: panelde Siteler sayfasi ya da 'phpserver site php <ad> $Branch'"
}

# Bir PHP dalini kaldirir. Varsayilan surum ya da bir sitenin kullandigi dal kaldirilamaz.
function Remove-PhpBranch([string]$Branch) {
    Assert-Admin
    $c = Get-StackConfig
    if ($Branch -notmatch '^\d+\.\d+$' -or -not (Test-PhpInstalled $Branch)) { throw "PHP $Branch kurulu degil. Kurulu olanlar: $((Get-PhpBranches) -join ', ')" }
    if ($Branch -eq $c.phpDefault) { throw "PHP $Branch varsayilan surum. Once baska bir surumu varsayilan yapin." }
    $users = @(Get-Sites | Where-Object { $_.php -eq $Branch } | ForEach-Object { $_.domain })
    if ($users.Count) { throw "PHP $Branch su siteler tarafindan kullaniliyor: $($users -join ', '). Once bu sitelerin PHP surumunu degistirin." }
    $link = Join-Root 'php' $Branch
    [IO.Directory]::Delete($link, $false)
    foreach ($v in Get-VersionDirs 'php' $Branch) {
        try { Remove-Item -LiteralPath (Join-Root 'php' $v) -Recurse -Force }
        catch { Write-Warn "PHP $v klasoru silinemedi (kullanimda olabilir): $($_.Exception.Message)" }
        Get-ChildItem (Join-Root 'downloads') -Filter "php-$v-*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    $x = Join-Root 'xdebug' $Branch
    if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue }
    Write-Ok "PHP $Branch kaldirildi"
}

# Komut satirindaki "php" komutu icin php\default junction'i
function Set-CliPhp([string]$Branch) {
    $t = Get-JunctionTarget (Join-Root 'php' $Branch)
    Set-Junction (Join-Root 'php' 'default') $t
}

function Set-DefaultPhp([string]$Branch) {
    if (-not (Test-PhpInstalled $Branch)) { throw "PHP $Branch kurulu degil. Kurulu olanlar: $((Get-PhpBranches) -join ', ')" }
    $c = Get-StackConfig
    $c.phpDefault = $Branch
    Save-StackConfig $c
    Set-CliPhp $Branch
    Update-Apache
    Write-Ok "Varsayilan PHP: $Branch"
}

# ---------------------------------------------------------------- MariaDB

function Get-MariaDbDataDir([string]$Branch) { Join-Root 'data' 'mariadb' $Branch }

function Get-MariaDbBranches {
    $dir = Join-Root 'mariadb'
    if (-not (Test-Path $dir)) { return @() }
    @(Get-ChildItem -LiteralPath $dir -Force | Where-Object { $_.Name -match '^\d+\.\d+$' -and $_.LinkType -eq 'Junction' } |
        Sort-Object { [version]$_.Name } -Descending | ForEach-Object { $_.Name })
}

function Install-MariaDb($Entry) {
    if (Test-NewerInstalled 'mariadb' $Entry.branch $Entry.version) { Initialize-MariaDbData $Entry.branch; return }
    $dir = Join-Root 'mariadb' $Entry.version
    if (-not (Test-Path (Join-Path $dir 'bin\mariadbd.exe'))) {
        $zip = Join-Root 'downloads' (Split-Path $Entry.url -Leaf)
        Invoke-Download @($Entry.url, $Entry.url2) $zip $Entry.sha256
        Expand-ZipTo $zip $dir '*'
    }
    Set-Junction (Join-Root 'mariadb' $Entry.branch) $dir
    Initialize-MariaDbData $Entry.branch
    Write-Ok "MariaDB $($Entry.version)"
}

function Write-MariaDbIni([string]$Branch) {
    $c = Get-StackConfig
    $data = Get-MariaDbDataDir $Branch
    $custom = Join-Path $data 'my.custom.ini'
    if (-not (Test-Path $custom)) {
        Write-TextFile $custom "# Kendi MariaDB ayarlarinizi buraya yazin; phpserver bu dosyaya dokunmaz.`r`n[mysqld]`r`n"
    }
    New-Dir (Join-Root 'logs' 'mariadb')
    $bind = '127.0.0.1'
    if ($c.listen -eq 'all') { $bind = '0.0.0.0' }
    $vars = @{
        ROOT    = (ConvertTo-FwdPath $script:Root)
        DATADIR = (ConvertTo-FwdPath $data)
        BASEDIR = (ConvertTo-FwdPath (Join-Root 'mariadb' $Branch))
        PORT    = $c.ports.db
        BIND    = $bind
        BRANCH  = $Branch
        CUSTOM  = (ConvertTo-FwdPath $custom)
    }
    Write-TextFile (Join-Path $data 'my.ini') (Expand-Template (Get-Template 'my.ini.tpl') $vars)
}

function Initialize-MariaDbData([string]$Branch) {
    $c = Get-StackConfig
    $data = Get-MariaDbDataDir $Branch
    if (-not (Test-Path (Join-Path $data 'mysql'))) {
        New-Dir (Split-Path $data)
        $exe = Join-Root 'mariadb' $Branch 'bin' 'mariadb-install-db.exe'
        if (-not (Test-Path $exe)) { $exe = Join-Root 'mariadb' $Branch 'bin' 'mysql_install_db.exe' }
        $a = @("--datadir=$data", "--port=$($c.ports.db)")
        if ($c.dbRootPassword) { $a += "--password=$($c.dbRootPassword)" }
        $r = Invoke-Native $exe $a
        if ($r.Code -ne 0) { throw "MariaDB $Branch veri klasoru olusturulamadi:`n$($r.Output)" }
    }
    Write-MariaDbIni $Branch
}

function Get-MariaDbImagePath([string]$Branch) {
    $exe = Join-Root 'mariadb' $Branch 'bin' 'mariadbd.exe'
    $ini = Join-Path (Get-MariaDbDataDir $Branch) 'my.ini'
    '"{0}" "--defaults-file={1}" "{2}"' -f $exe, $ini, $script:DbSvc
}

function Set-ActiveMariaDb([string]$Branch) {
    if ((Get-MariaDbBranches) -notcontains $Branch) { throw "MariaDB $Branch kurulu degil. Kurulu olanlar: $((Get-MariaDbBranches) -join ', ')" }
    $c = Get-StackConfig
    $wasRunning = (Get-ComponentState 'mariadb') -eq 'calisiyor'
    if ($wasRunning) { Stop-Component 'mariadb' }
    $c.mariadbActive = $Branch
    Save-StackConfig $c
    Write-MariaDbIni $Branch
    if ($c.mode -eq 'service') { Register-MariaDbService }
    if ($wasRunning) { Start-Component 'mariadb'; Invoke-MariaDbUpgrade }
    Write-Ok "Aktif MariaDB: $Branch"
}

# ---------------------------------------------------------------- servis / process yonetimi

function Register-ApacheService {
    Assert-Admin
    if (Get-Service -Name $script:ApacheSvc -ErrorAction SilentlyContinue) { return }
    $r = Invoke-Native (Get-HttpdExe) @('-k', 'install', '-n', $script:ApacheSvc, '-f', (Get-HttpdConf))
    if (-not (Get-Service -Name $script:ApacheSvc -ErrorAction SilentlyContinue)) { throw "Apache servisi kaydedilemedi:`n$($r.Output)" }
    Set-Service -Name $script:ApacheSvc -DisplayName 'phpserver Apache' -StartupType Automatic
}

function Register-MariaDbService {
    Assert-Admin
    $c = Get-StackConfig
    $img = Get-MariaDbImagePath $c.mariadbActive
    $svc = Get-Service -Name $script:DbSvc -ErrorAction SilentlyContinue
    if ($svc) {
        Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($script:DbSvc)" -Name ImagePath -Value $img
    } else {
        New-Service -Name $script:DbSvc -BinaryPathName $img -DisplayName 'phpserver MariaDB' -StartupType Automatic | Out-Null
    }
}

function Unregister-Services {
    Assert-Admin
    foreach ($n in $script:ApacheSvc, $script:DbSvc) {
        $s = Get-Service -Name $n -ErrorAction SilentlyContinue
        if ($s) {
            if ($s.Status -ne 'Stopped') { Stop-Service -Name $n -Force }
            $null = Invoke-Native 'sc.exe' @('delete', $n)
            Write-Ok "$n servisi kaldirildi"
        }
    }
}

function Get-PidFile([string]$Component) { Join-Root 'tmp' "$Component.pid" }

function Get-ComponentProcess([string]$Component) {
    $f = Get-PidFile $Component
    if (-not (Test-Path $f)) { return $null }
    $procId = [int]([IO.File]::ReadAllText($f).Trim())
    $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
    if ($p) { return $p }
    Remove-Item $f -Force
    $null
}

function Get-ComponentState([string]$Component) {
    if ($Component -eq 'mailpit') {
        if (-not (Test-MailpitInstalled)) { return 'kurulu degil' }
        if (Get-MailpitProcess) { return 'calisiyor' } else { return 'durdu' }
    }
    $c = Get-StackConfig
    if ($c.mode -eq 'service') {
        $name = if ($Component -eq 'apache') { $script:ApacheSvc } else { $script:DbSvc }
        $s = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $s) { return 'kayitli degil' }
        if ($s.Status -eq 'Running') { return 'calisiyor' }
        return 'durdu'
    }
    if (Get-ComponentProcess $Component) { 'calisiyor' } else { 'durdu' }
}

function Wait-Port([int]$Port, [int]$Seconds = 20) {
    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        if (Get-PortOwner $Port) { return $true }
        Start-Sleep -Milliseconds 300
    }
    $false
}

function Start-Component([string]$Component) {
    if ($Component -eq 'mailpit') { Start-Mailpit; return }
    $c = Get-StackConfig
    if ((Get-ComponentState $Component) -eq 'calisiyor') { Write-Info "$Component zaten calisiyor"; return }
    if ($Component -eq 'apache') {
        Test-ApacheConfig | Out-Null
        foreach ($p in $c.ports.http, $c.ports.https) {
            if (-not (Test-PortAvailable $p)) { $o = Get-PortOwner $p; throw "Port $p baska bir program tarafindan kullaniliyor: $($o.Name) (PID $($o.Pid))" }
        }
    } elseif (-not (Test-PortAvailable $c.ports.db)) {
        $o = Get-PortOwner $c.ports.db; throw "Port $($c.ports.db) baska bir program tarafindan kullaniliyor: $($o.Name) (PID $($o.Pid))"
    }

    if ($c.mode -eq 'service') {
        $name = if ($Component -eq 'apache') { $script:ApacheSvc } else { $script:DbSvc }
        Start-Service -Name $name
    } else {
        if ($Component -eq 'apache') {
            $p = Start-Process -FilePath (Get-HttpdExe) -ArgumentList @('-f', "`"$(Get-HttpdConf)`"") -WindowStyle Hidden -PassThru
        } else {
            $exe = Join-Root 'mariadb' $c.mariadbActive 'bin' 'mariadbd.exe'
            $ini = Join-Path (Get-MariaDbDataDir $c.mariadbActive) 'my.ini'
            $p = Start-Process -FilePath $exe -ArgumentList @("`"--defaults-file=$ini`"", '--console') -WindowStyle Hidden -PassThru
        }
        [IO.File]::WriteAllText((Get-PidFile $Component), [string]$p.Id)
    }
    $port = if ($Component -eq 'apache') { $c.ports.https } else { $c.ports.db }
    if (-not (Wait-Port $port 30)) { throw "$Component baslatildi ama port $port acilmadi. Loglara bakin: $(Join-Root 'logs')" }
    Write-Ok "$Component calisiyor"
}

function Stop-Component([string]$Component) {
    if ($Component -eq 'mailpit') { Stop-Mailpit; return }
    $c = Get-StackConfig
    if ($c.mode -eq 'service') {
        $name = if ($Component -eq 'apache') { $script:ApacheSvc } else { $script:DbSvc }
        $s = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($s -and $s.Status -ne 'Stopped') { Stop-Service -Name $name -Force }
    } else {
        $p = Get-ComponentProcess $Component
        if ($p) {
            if ($Component -eq 'mariadb') {
                # once duzgun kapatmayi dene
                $cli = Join-Root 'mariadb' $c.mariadbActive 'bin' 'mariadb-admin.exe'
                $a = @('-uroot', "--port=$($c.ports.db)", '--protocol=tcp', 'shutdown')
                if ($c.dbRootPassword) { $a = @("-p$($c.dbRootPassword)") + $a }
                $null = Invoke-Native $cli $a
                $p.WaitForExit(15000) | Out-Null
            }
            # httpd ana process'i alt process'leri de kapatir
            Get-Process -Id $p.Id -ErrorAction SilentlyContinue | ForEach-Object {
                Get-CimInstance Win32_Process -Filter "ParentProcessId=$($_.Id)" | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
                Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
            }
        }
        Remove-Item (Get-PidFile $Component) -Force -ErrorAction SilentlyContinue
    }
    Write-Ok "$Component durduruldu"
}

# Yapilandirmayi yeniden uretir, test eder ve calisiyorsa Apache'yi yeniden yukler.
function Update-Apache {
    Build-ApacheConfig
    Test-ApacheConfig | Out-Null
    Update-LanFirewall
    if ((Get-ComponentState 'apache') -ne 'calisiyor') { return }
    $c = Get-StackConfig
    if ($c.mode -eq 'service') {
        $r = Invoke-Native (Get-HttpdExe) @('-k', 'restart', '-n', $script:ApacheSvc)
        if ($r.Code -ne 0) { Restart-Service -Name $script:ApacheSvc -Force }
    } else {
        Stop-Component 'apache'
        Start-Component 'apache'
    }
    Write-Ok 'Apache yeniden yuklendi'
}

# Panel icin tum durum (CLI: phpserver json)
function Get-SitesWithHosts {
    $hl = @()
    try { $hl = @(Get-HostsLines) } catch { }   # hosts okunamazsa siteler "izin bekliyor" gorunur, panel calismaya devam eder
    foreach ($s in @(Get-Sites)) {
        $s | Add-Member -NotePropertyName hostsOk -NotePropertyValue ([bool](Test-HostsEntry $s.domain $hl)) -Force -PassThru
    }
}

# Kurulu phpserver surumu (VERSION dosyasi; eski kurulumlarda yoksa bos)
function Get-PhpserverVersion {
    $f = Join-Root 'VERSION'
    if (Test-Path $f) { (Get-Content $f -TotalCount 1).Trim() } else { '' }
}

function Get-StackState {
    $c = Get-StackConfig
    if (Test-LanEnabled $c) {
        # bilgisayarin ag IP'si degistiyse (DHCP) sertifikalar yeni IP ile yenilenir
        try { if (Sync-LanAddresses) { $c = Get-StackConfig } } catch { }
    }
    [pscustomobject]@{
        version = (Get-PhpserverVersion)
        root    = $script:Root
        config  = $c
        apache  = [pscustomobject]@{
            state    = (Get-ComponentState 'apache')
            version  = [string](Get-CurrentVersion 'apache' '')
            previous = [string](Get-PreviousVersion 'apache' '')
        }
        mariadb = [pscustomobject]@{
            state     = (Get-ComponentState 'mariadb')
            active    = $c.mariadbActive
            installed = @(Get-MariaDbBranches | ForEach-Object {
                    [pscustomobject]@{ branch = $_; version = [string](Get-CurrentVersion 'mariadb' $_); previous = [string](Get-PreviousVersion 'mariadb' $_) } })
        }
        php     = @(Get-PhpBranches | ForEach-Object {
                [pscustomobject]@{
                    branch        = $_
                    version       = [string](Get-CurrentVersion 'php' $_)
                    previous      = [string](Get-PreviousVersion 'php' $_)
                    default       = ($_ -eq $c.phpDefault)
                    xdebug        = (Test-XdebugEnabled $_)
                    xdebugVersion = [string](Get-XdebugVersion $_)
                } })
        # Not: [string] sart; PS 5.1 bos sonucu JSON'da null yerine [] yazar
        phpmyadmin = (Get-PmaState $c)
        mailpit = (Get-MailState $c)
        sites   = @(Get-SitesWithHosts)
        hostsPending = [bool](Test-HostsPending)
        lan     = (Get-LanState $c)
        updates = (Get-CachedUpdateInfo)
    }
}

# ---------------------------------------------------------------- yerel ag paylasimi
# Acikken secilen siteler kendi portlarinda (8001, 8002...) agdaki cihazlara duz HTTP ile acilir:
# diger cihazlarda sertifika uyarisi cikmaz, hicbir sey kurulmaz. HTTPS (https://site.local) sadece
# bu bilgisayarda kullanilir. MariaDB ve panel bu bilgisayarda kalir.
# Guvenlik duvari kurali sadece Ozel/Etki alani aglarinda ve sadece paylasilan portlar icin gecerlidir.

$script:LanFirewallGroup = 'phpserver'
$script:LanFirewallName = 'phpserver - yerel ag paylasimi'

# port: otomatik port onerisinin tabani (ilk site 8001 alir)
function Get-LanSettings($Config) {
    $l = $null
    if ($Config.PSObject.Properties.Name -contains 'lan') { $l = $Config.lan }
    $names = @()
    if ($l) { $names = @($l.PSObject.Properties.Name) }
    # Not: diziyi "if" ifadesiyle uretmeyin; PowerShell 0/1 elemanli diziyi $null/tek degere cevirir
    $ips = @()
    if ($names -contains 'ips' -and $l.ips) { $ips = @($l.ips) }
    $port = 8000
    if ($names -contains 'port' -and $l.port) { $port = [int]$l.port }
    [pscustomobject]@{
        enabled = [bool]($names -contains 'enabled' -and $l.enabled)
        port    = $port
        ips     = $ips
    }
}

function Test-LanEnabled($Config) { (Get-LanSettings $Config).enabled }

function Save-LanSettings($Config, $Lan) {
    $Config | Add-Member -NotePropertyName lan -NotePropertyValue ([pscustomobject]@{ enabled = $Lan.enabled; port = $Lan.port; ips = @($Lan.ips) }) -Force
    Save-StackConfig $Config
}

function Test-PrivateIPv4([string]$Ip) {
    $Ip -match '^10\.' -or $Ip -match '^192\.168\.' -or $Ip -match '^172\.(1[6-9]|2\d|3[01])\.'
}

# Bilgisayarin ozel ag IPv4 adresleri; varsayilan agi (gateway'i olan) en basta.
# Not: .NET kullanilir; Get-NetIPConfiguration panelin her yenilemesinde ~3 sn suruyordu (bu ~50 ms).
function Get-LanAddresses {
    $primary = @(); $other = @()
    foreach ($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($n.OperationalStatus -ne 'Up' -or $n.NetworkInterfaceType -eq 'Loopback') { continue }
        $p = $n.GetIPProperties()
        $hasGw = @($p.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' }).Count -gt 0
        foreach ($u in $p.UnicastAddresses) {
            if ($u.Address.AddressFamily -ne 'InterNetwork') { continue }
            $ip = $u.Address.ToString()
            if (-not (Test-PrivateIPv4 $ip)) { continue }
            if ($hasGw) { $primary += $ip } else { $other += $ip }
        }
    }
    @($primary + $other | Select-Object -Unique)
}

function Test-SiteLanShared($Site) {
    ($Site.PSObject.Properties.Name -contains 'lanShared') -and [bool]$Site.lanShared -and ($Site.PSObject.Properties.Name -contains 'lanPort')
}

function Get-SiteLanUrl($Site, [string]$Ip) { "http://${Ip}:$($Site.lanPort)" }

# Paylasilan sitelerin portlari
function Get-LanPorts($Config) {
    $ports = @()
    foreach ($s in @(Get-Sites)) { if (Test-SiteLanShared $s) { $ports += [int]$s.lanPort } }
    @($ports | Select-Object -Unique)
}

# Port kullanilabilir mi? Uygun degilse anlasilir bir hata firlatir.
# $ExceptSite: portu degistirilen sitenin kendisi
function Assert-LanPortFree($Config, [int]$Port, [string]$ExceptSite = '') {
    if ($Port -lt 1024 -or $Port -gt 65535) { throw "Port $Port gecersiz. 1024 ile 65535 arasinda bir sayi secin (ornek: 8001)." }
    $reserved = @{ ([int]$Config.ports.http) = 'phpserver HTTP'; ([int]$Config.ports.https) = 'phpserver HTTPS'; ([int]$Config.ports.db) = 'MariaDB'; ([int]$Config.ports.panel) = 'phpserver paneli' }
    if ($reserved.ContainsKey($Port)) { throw "Port $Port $($reserved[$Port]) tarafindan kullaniliyor, baska bir port secin." }
    foreach ($s in @(Get-Sites)) {
        if ($s.name -eq $ExceptSite) { continue }
        if (($s.PSObject.Properties.Name -contains 'lanPort') -and [int]$s.lanPort -eq $Port) { throw "Port $Port $($s.domain) sitesine ait, baska bir port secin." }
    }
    # Sitenin kendi portu zaten Apache'de dinleniyor olabilir; o durumda doluluk kontrolu yapilmaz
    $own = $null
    if ($ExceptSite) { $own = Get-Site $ExceptSite }
    if ($own -and ($own.PSObject.Properties.Name -contains 'lanPort') -and [int]$own.lanPort -eq $Port) { return }
    if (-not (Test-PortAvailable $Port)) {
        $o = Get-PortOwner $Port
        throw "Port $Port bu bilgisayarda baska bir program tarafindan kullaniliyor ($($o.Name)), baska bir port secin."
    }
}

# Bir siteyi agda paylasir / paylasimi kapatir; istenirse portunu degistirir
function Set-SiteLan([string]$Name, [bool]$Shared, [int]$Port = 0) {
    Assert-Admin
    $c = Get-StackConfig
    $s = Get-Site $Name
    if ($Port) {
        Assert-LanPortFree $c $Port $s.name
        $s | Add-Member -NotePropertyName lanPort -NotePropertyValue $Port -Force
    }
    $s | Add-Member -NotePropertyName lanShared -NotePropertyValue $Shared -Force
    if ($s.PSObject.Properties.Name -contains 'lanHttps') { $s.PSObject.Properties.Remove('lanHttps') }
    Write-JsonFile (Join-Root 'config' 'sites' "$($s.name).json") $s
    if (-not ($s.PSObject.Properties.Name -contains 'lanPort')) { Initialize-LanPorts $c; $s = Get-Site $Name }
    if (Test-LanEnabled $c) { Update-Apache }
    $ip = @((Get-LanSettings $c).ips)[0]
    if (-not $Shared) { Write-Ok "$($s.domain) yerel agda paylasilmiyor" }
    elseif (Test-LanEnabled $c) { Write-Ok "$($s.domain) yerel agda paylasiliyor: $(Get-SiteLanUrl $s $ip)" }
    else { Write-Ok "$($s.domain) paylasima eklendi (port $($s.lanPort)). Yerel ag paylasimi acilinca yayina girer." }
}

# Portu olmayan sitelere kalici bir port verir (8001'den baslayarak; dolu portlari atlar)
function Initialize-LanPorts($Config) {
    $lan = Get-LanSettings $Config
    $used = @([int]$Config.ports.http, [int]$Config.ports.https, [int]$Config.ports.db, [int]$Config.ports.panel, $lan.port)
    $sites = @(Get-Sites)
    foreach ($s in $sites) { if ($s.PSObject.Properties.Name -contains 'lanPort') { $used += [int]$s.lanPort } }
    $next = $lan.port + 1
    foreach ($s in $sites) {
        if ($s.PSObject.Properties.Name -contains 'lanPort') { continue }
        while ($used -contains $next -or -not (Test-PortAvailable $next)) { $next++ }
        $s | Add-Member -NotePropertyName lanPort -NotePropertyValue $next -Force
        Write-JsonFile (Join-Root 'config' 'sites' "$($s.name).json") $s
        $used += $next
    }
}

# Site sertifikasi sadece yerel alan adlarini kapsar (HTTPS sadece bu bilgisayarda)
function Get-SiteCertNames([string]$Domain) { @($Domain, "www.$Domain") }

# Agdaki IP'ler degistiyse kaydeder (panelde gosterilen adresler icin). Degisiklik olduysa $true
function Sync-LanAddresses([switch]$Force) {
    $c = Get-StackConfig
    $lan = Get-LanSettings $c
    $ips = @(Get-LanAddresses)
    if (-not $Force -and (($ips -join ',') -eq ($lan.ips -join ','))) { return $false }
    $lan.ips = $ips
    Save-LanSettings $c $lan
    $true
}

function Update-LanFirewall {
    $c = Get-StackConfig
    Get-NetFirewallRule -Group $script:LanFirewallGroup -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    if (-not (Test-LanEnabled $c)) { return }
    $ports = @(Get-LanPorts $c | ForEach-Object { [string]$_ })
    if (-not $ports.Count) { return }
    New-NetFirewallRule -DisplayName $script:LanFirewallName -Group $script:LanFirewallGroup -Direction Inbound -Action Allow -Protocol TCP `
        -LocalPort $ports -Profile Private, Domain | Out-Null
}

# Etkin ag baglantilari "Genel" olarak mi isaretli? (Genel aglarda kural gecerli olmaz)
function Get-PublicNetworks {
    @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.NetworkCategory -eq 'Public' -and $_.IPv4Connectivity -ne 'Disconnected' } |
        ForEach-Object { [pscustomobject]@{ name = [string]$_.Name; alias = [string]$_.InterfaceAlias; index = [int]$_.InterfaceIndex } })
}

function Set-NetworksPrivate {
    Assert-Admin
    foreach ($n in Get-PublicNetworks) {
        Set-NetConnectionProfile -InterfaceIndex $n.index -NetworkCategory Private
        Write-Ok "$($n.name) agi 'Ozel' olarak isaretlendi"
    }
}

function Enable-Lan {
    Assert-Admin
    $c = Get-StackConfig
    $lan = Get-LanSettings $c
    $lan.enabled = $true
    $lan.ips = @(Get-LanAddresses)
    if (-not $lan.ips.Count) { throw 'Bu bilgisayar bir yerel aga bagli gorunmuyor (ozel IPv4 adresi yok).' }
    Save-LanSettings $c $lan
    Initialize-LanPorts $c
    Update-Apache
    Write-Ok "Yerel ag paylasimi acik (bu bilgisayarin ag adresi: $($lan.ips[0]))"
    $shared = @(Get-Sites | Where-Object { Test-SiteLanShared $_ })
    foreach ($s in $shared) { Write-Info "$($s.domain)  ->  $(Get-SiteLanUrl $s $lan.ips[0])" }
    if (-not $shared.Count) { Write-Info "Henuz paylasilan site yok. Panelde siteler listesinden ya da 'phpserver site lan <ad> on' ile secin." }
    if (@(Get-PublicNetworks).Count) { Write-Warn "Ag baglantiniz 'Genel' olarak isaretli; diger cihazlar baglanamaz. Panelden 'Ozel ag yap' ile duzeltebilirsiniz." }
}

function Disable-Lan {
    Assert-Admin
    $c = Get-StackConfig
    $lan = Get-LanSettings $c
    $lan.enabled = $false
    Save-LanSettings $c $lan
    Update-Apache
    Write-Ok 'Yerel ag paylasimi kapali: siteler sadece bu bilgisayardan acilir'
}

function Get-LanState($Config) {
    $lan = Get-LanSettings $Config
    $ips = @($lan.ips)
    $ip = ''
    if ($ips.Count) { $ip = [string]$ips[0] }
    [pscustomobject]@{
        enabled        = $lan.enabled
        ip             = [string]$ip
        ips            = $ips
        publicNetworks = @(if ($lan.enabled) { Get-PublicNetworks })
    }
}

function Get-PanelPort {
    try {
        $c = Get-StackConfig
        if ($c.ports.PSObject.Properties.Name -contains 'panel') { return [int]$c.ports.panel }
    } catch { }
    7070
}

# Panele giris: sadece yonetici (UAC onayi) tek kullanimlik kod uretebilir. Kod dosyasi config\panel-login
# altindadir (sadece Administrators/SYSTEM erisir); panel kodu bir kez kabul edip 30 gunluk oturum cerezi verir.
function New-PanelLoginUrl {
    Assert-Admin
    $dir = Join-Root 'config' 'panel-login'
    New-Dir $dir
    Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddMinutes(-5) } |
        Remove-Item -Force -ErrorAction SilentlyContinue
    $bytes = New-Object byte[] 32
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $code = ($bytes | ForEach-Object { $_.ToString('x2') }) -join ''
    [IO.File]::WriteAllText((Join-Path $dir $code), '')
    "http://127.0.0.1:$(Get-PanelPort)/login?c=$code"
}

# Paneli tarayicida acar. Yonetici olarak calisiyorsa giris koduyla acar. explorer.exe uzerinden acilir:
# tarayici yonetici olarak degil, normal kullanici olarak calisir.
function Open-Panel {
    $url = if (Test-Admin) { New-PanelLoginUrl } else { "http://127.0.0.1:$(Get-PanelPort)/" }
    Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList "`"$url`""
}

# Kurulum klasoru izinleri: C:\ kokunden gelen "Authenticated Users: Degistir" izni kaldirilir.
# Panel ve servisler SYSTEM olarak calistigi icin bu klasore sadece yoneticiler yazabilmelidir.
# config (oturumlar, giris kodlari, veritabani sifresi), data (veritabanlari) ve ssl (anahtarlar) okunamaz.
function Protect-InstallAcl {
    Assert-Admin
    $adm = '*S-1-5-32-544:(OI)(CI)F'; $sys = '*S-1-5-18:(OI)(CI)F'; $usr = '*S-1-5-32-545:(OI)(CI)RX'
    $r = Invoke-Native 'icacls.exe' @($script:Root, '/inheritance:r', '/grant:r', $adm, $sys, $usr, '/Q')
    if ($r.Code -ne 0) { throw "Kurulum klasoru izinleri ayarlanamadi: $($r.Output)" }
    foreach ($d in 'config', 'data', 'ssl') {
        $p = Join-Root $d
        New-Dir $p
        $r = Invoke-Native 'icacls.exe' @($p, '/inheritance:r', '/grant:r', $adm, $sys, '/Q')
        if ($r.Code -ne 0) { throw "$p izinleri ayarlanamadi: $($r.Output)" }
    }
}

# Panel: Gorev Zamanlayici ile SYSTEM olarak, acilista baslar. php -n: bozuk php.ini paneli etkilemez.
function Register-Panel {
    Assert-Admin
    $c = Get-StackConfig
    $port = 7070
    if ($c.ports.PSObject.Properties.Name -contains 'panel') { $port = $c.ports.panel }
    # eski surumlerin sayfaya gomulen anahtari artik kullanilmiyor
    Remove-Item (Join-Root 'config' 'panel.token') -Force -ErrorAction SilentlyContinue
    New-Dir (Join-Root 'config' 'panel-login')
    New-Dir (Join-Root 'config' 'panel-sessions')
    $php = Join-Root 'php' 'default' 'php.exe'
    $panel = Join-Root 'panel'
    $action = New-ScheduledTaskAction -Execute $php -Argument "-n -S 127.0.0.1:$port -t `"$panel`" `"$panel\router.php`"" -WorkingDirectory $panel
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    Register-ScheduledTask -TaskName 'phpserver-panel' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Stop-ScheduledTask -TaskName 'phpserver-panel' -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='php.exe'" | Where-Object { $_.CommandLine -like "*127.0.0.1:$port*" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-ScheduledTask -TaskName 'phpserver-panel'

    Register-HostsProtocol

    $lnk = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\phpserver Panel.url'
    $ico = Join-Root 'phpserver.ico'
    $iconLines = if (Test-Path $ico) { "IconFile=$ico`r`nIconIndex=0`r`n" } else { '' }
    Write-TextFile $lnk "[InternetShortcut]`r`nURL=http://127.0.0.1:$port/`r`n$iconLines"
    if (-not (Wait-Port $port 15)) { throw "Panel baslatilamadi (port $port)" }
    Write-Ok "Panel: http://127.0.0.1:$port/  (Baslat menusu: phpserver Panel)"
}

# Baglanti protokolleri (kullanicinin oturumunda, UAC onayiyla calisir). Baglantidaki hicbir deger betige
# verilmez: her biri tek ve sabit bir is yapar.
#   phpserver://        -> bin\phpserver-hosts.ps1 : hosts kayitlarini esitler
#   phpserver-panel://  -> bin\phpserver-panel.ps1 : panele giris (tek kullanimlik kod)
function Register-HostsProtocol {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    foreach ($p in @(@('phpserver', 'phpserver-hosts.ps1'), @('phpserver-panel', 'phpserver-panel.ps1'))) {
        $k = "HKLM:\SOFTWARE\Classes\$($p[0])"
        $script = Join-Root 'bin' $p[1]
        New-Item -Path "$k\shell\open\command" -Force | Out-Null
        Set-Item -Path $k -Value "URL:$($p[0])"
        New-ItemProperty -Path $k -Name 'URL Protocol' -Value '' -PropertyType String -Force | Out-Null
        Set-Item -Path "$k\shell\open\command" -Value "`"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
    }
}

function Unregister-HostsProtocol {
    Remove-Item -Path 'HKLM:\SOFTWARE\Classes\phpserver-panel' -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path 'HKLM:\SOFTWARE\Classes\phpserver' -Recurse -Force -ErrorAction SilentlyContinue
}

function Get-StackStatus {
    $c = Get-StackConfig
    [pscustomobject]@{
        Version       = (Get-PhpserverVersion)
        Mode          = $c.mode
        Apache        = (Get-ComponentState 'apache')
        ApacheVersion = (Split-Path (Get-JunctionTarget (Join-Root 'apache' 'current')) -Leaf)
        MariaDb       = (Get-ComponentState 'mariadb')
        MariaDbActive = $c.mariadbActive
        PhpDefault    = $c.phpDefault
        PhpInstalled  = (Get-PhpBranches)
        Ports         = $c.ports
        Sites         = @(Get-Sites).Count
    }
}

# ---------------------------------------------------------------- surumler / guncel surum kaynaklari

# "2.4.71-261112" -> 2.4.71.261112 ; "8.5.13" -> 8.5.13
function ConvertTo-VersionKey([string]$Version) {
    $m = [regex]::Match($Version, '^(\d+(?:\.\d+){0,2})(?:-(\d+))?')
    if (-not $m.Success) { return [version]'0.0' }
    $s = $m.Groups[1].Value
    if ($s -notmatch '\.') { $s += '.0' }
    if ($m.Groups[2].Success) { if (($s.Split('.')).Count -eq 2) { $s += '.0' }; $s += '.' + $m.Groups[2].Value }
    [version]$s
}

$script:UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) phpserver'

function Get-WebText([string]$Url) {
    Set-TlsProtocols
    $old = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    try { $c = (Invoke-WebRequest -Uri $Url -UseBasicParsing -UserAgent $script:UA).Content } finally { $ProgressPreference = $old }
    if ($c -is [byte[]]) { $c = [Text.Encoding]::UTF8.GetString($c) }
    [string]$c
}

# windows.php.net'in desteklenen dallar listesi (desteği biten dallar listeden cikar)
function Get-PhpFeed { Get-WebText 'https://windows.php.net/downloads/releases/releases.json' | ConvertFrom-Json }

# Listedeki bir dalin NTS x64 paketi; dal listede yoksa ya da paketi yoksa $null
function ConvertTo-PhpEntry($Feed, [string]$Branch) {
    if (-not ($Feed.PSObject.Properties.Name -contains $Branch)) { return $null }
    $rel = $Feed.$Branch
    $nts = $rel.PSObject.Properties | Where-Object { $_.Name -match '^nts-.*-x64$' } | Select-Object -First 1
    if (-not $nts) { return $null }
    [pscustomobject][ordered]@{
        branch  = $Branch
        version = [string]$rel.version
        url     = "https://windows.php.net/downloads/releases/$($nts.Value.zip.path)"
        sha256  = ([string]$nts.Value.zip.sha256).ToLower()
    }
}

function Get-LatestPhp([string[]]$Branches, $Feed = $null) {
    if (-not $Feed) { $Feed = Get-PhpFeed }
    foreach ($b in $Branches) {
        $e = ConvertTo-PhpEntry $Feed $b
        if ($e) { $e }
    }
}

# php.net'in destekledigi (aktif) dallar; okunamazsa $null (destek durumu bilinmiyor)
function Get-PhpActiveBranches {
    try {
        $a = Get-WebText 'https://www.php.net/releases/active.php' | ConvertFrom-Json
        $list = @($a.PSObject.Properties | ForEach-Object { $_.Value.PSObject.Properties.Name } | Where-Object { $_ -match '^\d+\.\d+$' })
        if ($list.Count) { return , $list }
    } catch { Write-Warn "PHP destek durumu okunamadi: $($_.Exception.Message)" }
    $null
}

# Kurulabilecek ama kurulu olmayan PHP dallari (yeniden eskiye)
function Get-PhpNewBranches($Feed, $Active = $null) {
    $installed = @(Get-PhpBranches)
    $newest = if ($installed.Count) { [version]$installed[0] } else { [version]'0.0' }
    @($Feed.PSObject.Properties.Name | Where-Object { $_ -match '^\d+\.\d+$' -and $installed -notcontains $_ } |
        Sort-Object { [version]$_ } -Descending | ForEach-Object {
            $e = ConvertTo-PhpEntry $Feed $_
            if ($e) {
                $supported = if ($Active) { $Active -contains $e.branch } else { $true }
                [pscustomobject]@{ branch = $e.branch; version = $e.version; newer = ([version]$e.branch -gt $newest); supported = $supported }
            }
        })
}

# $Branches bos ise son $Count LTS serisi
function Get-LatestMariaDb([string[]]$Branches, [int]$Count = 3) {
    if (-not $Branches) {
        $all = Get-WebText 'https://downloads.mariadb.org/rest-api/mariadb/' | ConvertFrom-Json
        $Branches = @($all.major_releases |
                Where-Object { $_.release_status -eq 'Stable' -and $_.release_support_type -eq 'Long Term Support' } |
                Sort-Object { [version]$_.release_id } -Descending | Select-Object -First $Count | ForEach-Object { $_.release_id })
    }
    foreach ($b in $Branches) {
        $latest = Get-WebText "https://downloads.mariadb.org/rest-api/mariadb/$b/latest/" | ConvertFrom-Json
        $rel = $latest.releases.PSObject.Properties | Select-Object -First 1
        $file = $rel.Value.files | Where-Object { $_.file_name -match '-winx64\.zip$' } | Select-Object -First 1
        if (-not $file) { Write-Warn "MariaDB $b icin winx64 zip yok"; continue }
        $v = $rel.Name
        [pscustomobject][ordered]@{
            branch  = $b
            version = $v
            url     = "https://archive.mariadb.org/mariadb-$v/winx64-packages/$($file.file_name)"
            url2    = ($file.file_download_url -replace '^http:', 'https:')
            sha256  = $file.checksum.sha256sum.ToLower()
        }
    }
}

# Apache Lounge SHA256 yayinlamaz; $ComputeSha ile indirilip hesaplanir (manifest icin)
function Get-LatestApache([switch]$ComputeSha) {
    $page = Get-WebText 'https://www.apachelounge.com/download/'
    $m = [regex]::Match($page, 'href="(/download/(VS\d+)/binaries/httpd-([\d.]+-\d+)-Win64-VS\d+\.zip)"', 'IgnoreCase')
    if (-not $m.Success) { throw 'Apache Lounge sayfasinda Win64 httpd paketi bulunamadi' }
    $vs = $m.Groups[2].Value
    $f = [regex]::Match($page, "href=""(/download/$vs/modules/mod_fcgid-([\d.]+)-win64-$vs\.zip)""", 'IgnoreCase')
    if (-not $f.Success) { throw "mod_fcgid ($vs) bulunamadi" }
    $a = [pscustomobject][ordered]@{
        version = $m.Groups[3].Value
        vs      = $vs
        url     = 'https://www.apachelounge.com' + $m.Groups[1].Value
        sha256  = $null
        fcgid   = [pscustomobject][ordered]@{ version = $f.Groups[2].Value; url = 'https://www.apachelounge.com' + $f.Groups[1].Value; sha256 = $null }
    }
    if ($ComputeSha) {
        $a.sha256 = Get-RemoteSha256 $a.url
        $a.fcgid.sha256 = Get-RemoteSha256 $a.fcgid.url
    }
    $a
}

function Get-RemoteSha256([string]$Url) {
    Set-TlsProtocols
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('phpserver_' + [guid]::NewGuid().ToString('N'))
    $old = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -UserAgent $script:UA
        Get-FileSha256 $tmp
    } finally { $ProgressPreference = $old; Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
}

# Bir PHP dali icin en yeni KARARLI Xdebug (alpha/beta/RC alinmaz). Yoksa $null.
function Get-LatestXdebug([string]$Branch) {
    $page = Get-WebText 'https://xdebug.org/download'
    $best = $null
    foreach ($m in [regex]::Matches($page, "SHA256:&nbsp;([0-9a-f]{64})"" href='(/files/php_xdebug-([0-9.]+)-$([regex]::Escape($Branch))-nts-vs\d+-x86_64\.dll)'")) {
        $v = $m.Groups[3].Value
        if (-not $best -or (ConvertTo-VersionKey $v) -gt (ConvertTo-VersionKey $best.version)) {
            $best = [pscustomobject]@{ version = $v; url = 'https://xdebug.org' + $m.Groups[2].Value; sha256 = $m.Groups[1].Value }
        }
    }
    $best
}

# ---------------------------------------------------------------- guncelleme / geri alma

# Bir bilesenin kurulu surum klasorleri (yeniden eskiye). Kind: php | mariadb | apache
function Get-VersionDirs([string]$Kind, [string]$Branch) {
    $dir = Join-Root $Kind
    if (-not (Test-Path $dir)) { return @() }
    $pattern = switch ($Kind) {
        'apache' { '^\d+\.\d+\.\d+-\d+$' }
        { $_ -in 'phpmyadmin', 'mailpit' } { '^\d+\.\d+\.\d+$' }
        default { '^' + [regex]::Escape($Branch) + '\.\d+$' }
    }
    @(Get-ChildItem -LiteralPath $dir -Directory -Force | Where-Object { $_.LinkType -ne 'Junction' -and $_.Name -match $pattern } |
        Sort-Object { ConvertTo-VersionKey $_.Name } -Descending | ForEach-Object { $_.Name })
}

function Get-LinkPath([string]$Kind, [string]$Branch) {
    if (@('apache', 'phpmyadmin', 'mailpit') -contains $Kind) { Join-Root $Kind 'current' } else { Join-Root $Kind $Branch }
}

function Get-CurrentVersion([string]$Kind, [string]$Branch) {
    $t = Get-JunctionTarget (Get-LinkPath $Kind $Branch)
    if ($t) { Split-Path $t -Leaf } else { $null }
}

# Geri donulebilecek surum (mevcuttan eski en yeni klasor)
function Get-PreviousVersion([string]$Kind, [string]$Branch) {
    $cur = Get-CurrentVersion $Kind $Branch
    if (-not $cur) { return $null }
    $k = ConvertTo-VersionKey $cur
    Get-VersionDirs $Kind $Branch | Where-Object { (ConvertTo-VersionKey $_) -lt $k } | Select-Object -First 1
}

function Get-UpdateCachePath { Join-Root 'config' 'updates.json' }

# Internetten guncel surumleri kontrol eder; sonucu config\updates.json'a yazar.
function Get-UpdateInfo {
    $items = @()
    $feed = Get-PhpFeed
    foreach ($e in @(Get-LatestPhp (Get-PhpBranches) $feed)) {
        $cur = Get-CurrentVersion 'php' $e.branch
        if ((ConvertTo-VersionKey $e.version) -gt (ConvertTo-VersionKey $cur)) {
            $items += [pscustomobject]@{ kind = 'php'; branch = $e.branch; current = $cur; latest = $e.version; entry = $e }
        }
    }
    foreach ($e in @(Get-LatestMariaDb (Get-MariaDbBranches))) {
        $cur = Get-CurrentVersion 'mariadb' $e.branch
        if ((ConvertTo-VersionKey $e.version) -gt (ConvertTo-VersionKey $cur)) {
            $items += [pscustomobject]@{ kind = 'mariadb'; branch = $e.branch; current = $cur; latest = $e.version; entry = $e }
        }
    }
    $a = Get-LatestApache
    $cur = Get-CurrentVersion 'apache' ''
    if ((ConvertTo-VersionKey $a.version) -gt (ConvertTo-VersionKey $cur)) {
        $items += [pscustomobject]@{ kind = 'apache'; branch = ''; current = $cur; latest = $a.version; entry = $a }
    }
    foreach ($b in Get-PhpBranches) {
        $cur = Get-XdebugVersion $b
        if (-not $cur) { continue }
        $x = Get-LatestXdebug $b
        if ($x -and (ConvertTo-VersionKey $x.version) -gt (ConvertTo-VersionKey $cur)) {
            $items += [pscustomobject]@{ kind = 'xdebug'; branch = $b; current = $cur; latest = $x.version; entry = $x }
        }
    }
    # phpMyAdmin en sonda: sitesine ulasilamazsa diger guncellemeler yine listelenir
    $cur = Get-CurrentVersion 'phpmyadmin' ''
    if ($cur) {
        try {
            $p = Get-LatestPhpMyAdmin ($cur.Split('.')[0])
            if ((ConvertTo-VersionKey $p.version) -gt (ConvertTo-VersionKey $cur)) {
                $items += [pscustomobject]@{ kind = 'phpmyadmin'; branch = ''; current = $cur; latest = $p.version; entry = $p }
            }
        } catch { Write-Warn "phpMyAdmin surum bilgisi okunamadi: $($_.Exception.Message)" }
    }
    $cur = Get-CurrentVersion 'mailpit' ''
    if ($cur) {
        try {
            $m = Get-LatestMailpit ($cur.Split('.')[0])
            if ($m -and (ConvertTo-VersionKey $m.version) -gt (ConvertTo-VersionKey $cur)) {
                $items += [pscustomobject]@{ kind = 'mailpit'; branch = ''; current = $cur; latest = $m.version; entry = $m }
            }
        } catch { Write-Warn "Mailpit surum bilgisi okunamadi: $($_.Exception.Message)" }
    }
    # kurulu olmayan desteklenen dallar ve listeden cikmis (destegi bitmis) kurulu dallar
    $active = Get-PhpActiveBranches
    $phpNew = @(Get-PhpNewBranches $feed $active)
    $phpEol = @()
    if ($active) { $phpEol = @(Get-PhpBranches | Where-Object { $active -notcontains $_ }) }
    $info = [pscustomobject]@{ checked = (Get-Date).ToString('yyyy-MM-dd HH:mm'); items = @($items); phpNew = $phpNew; phpEol = $phpEol }
    Write-JsonFile (Get-UpdateCachePath) $info
    $info
}

function Get-CachedUpdateInfo {
    $i = Read-JsonFile (Get-UpdateCachePath)
    if (-not $i) { return [pscustomobject]@{ checked = $null; items = @(); phpNew = @(); phpEol = @() } }
    $names = @($i.PSObject.Properties.Name)
    # kontrolden sonra elle guncellenmis/geri alinmis olanlari ayikla
    $items = @(@($i.items) | Where-Object { $_ } | Where-Object {
            $cur = if ($_.kind -eq 'xdebug') { Get-XdebugVersion $_.branch } else { Get-CurrentVersion $_.kind $_.branch }
            $cur -and (ConvertTo-VersionKey $_.latest) -gt (ConvertTo-VersionKey $cur) })
    $installed = @(Get-PhpBranches)
    $phpNew = @()
    if ($names -contains 'phpNew') { $phpNew = @(@($i.phpNew) | Where-Object { $_ -and $installed -notcontains $_.branch }) }
    $phpEol = @()
    if ($names -contains 'phpEol') { $phpEol = @(@($i.phpEol) | Where-Object { $_ -and $installed -contains $_ }) }
    [pscustomobject]@{ checked = $i.checked; items = $items; phpNew = $phpNew; phpEol = $phpEol }
}

function Install-Updates {
    $info = Get-UpdateInfo
    if (-not $info.items.Count) { Write-Ok 'Her sey guncel'; return }
    $c = Get-StackConfig
    $restartApache = $false
    foreach ($it in $info.items) {
        $label = if ($it.branch) { "$($it.kind) $($it.branch)" } else { $it.kind }
        Write-Step "$label : $($it.current) -> $($it.latest)"
        switch ($it.kind) {
            'php' {
                Install-Php $it.entry
                if ($it.branch -eq $c.phpDefault) { Set-CliPhp $it.branch }
                $restartApache = $true
            }
            'xdebug' {
                Install-XdebugDll $it.branch $it.entry
                if (Test-XdebugEnabled $it.branch) { Write-XdebugBlock $it.branch }
                $restartApache = $true
            }
            'apache' {
                $was = (Get-ComponentState 'apache') -eq 'calisiyor'
                if ($was) { Stop-Component 'apache' }
                Install-Apache $it.entry
                if ($was) { Start-Component 'apache' }
            }
            'mariadb' {
                $active = $it.branch -eq $c.mariadbActive
                $was = $active -and (Get-ComponentState 'mariadb') -eq 'calisiyor'
                if ($was) { Stop-Component 'mariadb' }
                Install-MariaDb $it.entry
                if ($was) { Start-Component 'mariadb'; Invoke-MariaDbUpgrade }
            }
            'phpmyadmin' { Install-PhpMyAdmin $it.entry }
            'mailpit' { Install-Mailpit $it.entry }
        }
        Remove-OldVersions $it.kind $it.branch
    }
    if ($restartApache) { Update-Apache }
    $done = Get-CachedUpdateInfo
    Write-JsonFile (Get-UpdateCachePath) ([pscustomobject]@{ checked = (Get-Date).ToString('yyyy-MM-dd HH:mm'); items = @(); phpNew = @($done.phpNew); phpEol = @($done.phpEol) })
    Write-Ok 'Guncelleme tamamlandi. Sorun olursa: phpserver update rollback <php|mariadb|apache> [dal]'
}

# Mevcut + bir onceki surum kalir; daha eskileri (ve indirme onbellekleri) silinir.
function Remove-OldVersions([string]$Kind, [string]$Branch) {
    if ($Kind -eq 'xdebug') { return }
    $keep = @((Get-CurrentVersion $Kind $Branch), (Get-PreviousVersion $Kind $Branch)) | Where-Object { $_ }
    foreach ($v in Get-VersionDirs $Kind $Branch) {
        if ($keep -contains $v) { continue }
        try {
            Remove-Item -LiteralPath (Join-Root $Kind $v) -Recurse -Force
            Get-ChildItem (Join-Root 'downloads') -Filter "*$v*" -ErrorAction SilentlyContinue | Remove-Item -Force
            Write-Info "Eski surum silindi: $Kind $v"
        } catch { Write-Warn "$Kind $v silinemedi (kullanimda olabilir): $($_.Exception.Message)" }
    }
}

function Undo-Update([string]$Kind, [string]$Branch) {
    if (@('php', 'mariadb', 'apache', 'phpmyadmin', 'mailpit') -notcontains $Kind) { throw "Bilinmeyen bilesen: $Kind (php | mariadb | apache | phpmyadmin | mailpit)" }
    $c = Get-StackConfig
    if (@('apache', 'phpmyadmin', 'mailpit') -contains $Kind) { $Branch = '' }
    elseif (-not $Branch) { $Branch = if ($Kind -eq 'php') { $c.phpDefault } else { $c.mariadbActive } }
    $cur = Get-CurrentVersion $Kind $Branch
    $prev = Get-PreviousVersion $Kind $Branch
    if (-not $prev) { throw "$Kind $Branch icin geri donulecek eski surum yok (mevcut: $cur)" }
    $link = Get-LinkPath $Kind $Branch
    switch ($Kind) {
        'php' {
            # guncel php.ini'yi (kullanici ayarlari) eski surume tasi
            Copy-Item (Join-Root 'php' $cur 'php.ini') (Join-Root 'php' $prev 'php.ini') -Force
            Set-Junction $link (Join-Root 'php' $prev)
            if ($Branch -eq $c.phpDefault) { Set-CliPhp $Branch }
            Update-Apache
        }
        'apache' {
            $was = (Get-ComponentState 'apache') -eq 'calisiyor'
            if ($was) { Stop-Component 'apache' }
            Set-Junction $link (Join-Root 'apache' $prev)
            if ($was) { Start-Component 'apache' }
        }
        'mariadb' {
            $was = $Branch -eq $c.mariadbActive -and (Get-ComponentState 'mariadb') -eq 'calisiyor'
            if ($was) { Stop-Component 'mariadb' }
            Set-Junction $link (Join-Root 'mariadb' $prev)
            if ($was) { Start-Component 'mariadb' }
        }
        'phpmyadmin' {
            # ayar dosyasi surumden bagimsiz; eski surumun yol ayari kurulurken yapilmisti
            Set-PmaVendorConfig (Join-Root 'phpmyadmin' $prev)
            Set-Junction $link (Join-Root 'phpmyadmin' $prev)
        }
        'mailpit' {
            $was = [bool](Get-MailpitProcess)
            if ($was) { Stop-Mailpit }
            Set-Junction $link (Join-Root 'mailpit' $prev)
            if ($was) { Start-Mailpit }
        }
    }
    Write-Ok "$Kind $Branch : $cur -> $prev (geri alindi)"
}

function Invoke-MariaDbUpgrade {
    $c = Get-StackConfig
    $exe = Join-Root 'mariadb' $c.mariadbActive 'bin' 'mariadb-upgrade.exe'
    if (-not (Test-Path $exe)) { return }
    $a = @('-uroot', '--host=127.0.0.1', "--port=$($c.ports.db)")
    if ($c.dbRootPassword) { $a += "--password=$($c.dbRootPassword)" }
    $r = Invoke-Native $exe $a
    if ($r.Code -ne 0) { Write-Warn "mariadb-upgrade uyari verdi: $($r.Output)" } else { Write-Ok 'Sistem tablolari guncellendi (mariadb-upgrade)' }
}

# ---------------------------------------------------------------- phpMyAdmin
# phpmyadmin\<surum>\ klasorleri + phpmyadmin\current junction'i (apache ile ayni duzen: update/rollback calisir).
# Ayar dosyasi surum klasorunun DISINDADIR (config\phpmyadmin.inc.php): guncellemede/geri almada korunur ve
# veritabani sifresi icerdigi icin sadece yoneticiler/SYSTEM okuyabilir (Protect-InstallAcl).
# Adres https://phpmyadmin.<tld>; sanal sunucu "Require local" ile sadece bu bilgisayara acilir.

function Get-PmaLink { Join-Root 'phpmyadmin' 'current' }
function Test-PmaInstalled { Test-Path (Join-Path (Get-PmaLink) 'index.php') }
function Get-PmaDomain($Config) { "phpmyadmin.$($Config.tld)" }
function Get-PmaUrl($Config) { "https://$(Get-PmaDomain $Config)$(Get-HttpsSuffix $Config)/" }
function Get-PmaConfigPath { Join-Root 'config' 'phpmyadmin.inc.php' }

# Ayni adli bir site varsa (eski kurulumlardan) phpMyAdmin o adresi kullanmaz
function Test-PmaActive {
    (Test-PmaInstalled) -and -not (Test-Path (Join-Root 'config' 'sites' 'phpmyadmin.json'))
}

# PHP tek tirnakli metin: \ ve ' kacirilir
function ConvertTo-PhpString([string]$s) { "'" + (($s -replace '\\', '\\') -replace "'", "\'") + "'" }

# Ayar dosyasi yolunu phpMyAdmin'e bildirir (libraries\vendor_config.php: paketleyiciler icin ayrilmis dosya)
function Set-PmaVendorConfig([string]$Dir) {
    $f = Join-Path $Dir 'libraries\vendor_config.php'
    if (-not (Test-Path -LiteralPath $f)) { throw "phpMyAdmin dosyasi bulunamadi: $f" }
    $text = [IO.File]::ReadAllText($f)
    $want = "'configFile' => " + (ConvertTo-PhpString (ConvertTo-FwdPath (Get-PmaConfigPath))) + ','
    if ($text.Contains($want)) { return }
    $new = [regex]::Replace($text, "'configFile'\s*=>[^\r\n]*,", $want.Replace('$', '$$'))
    if ($new -eq $text) { throw "phpMyAdmin ayar dosyasi yolu ayarlanamadi (beklenmeyen surum yapisi): $f" }
    Write-TextFile $f $new
}

# config\phpmyadmin.inc.php: veritabani portu/sifresi degisince de cagrilir
function Write-PmaConfig {
    $c = Get-StackConfig
    $tmp = Join-Root 'tmp' 'phpmyadmin'
    New-Dir $tmp
    $bytes = New-Object byte[] 16
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $vars = @{
        SECRET   = (ConvertTo-PhpString (($bytes | ForEach-Object { $_.ToString('x2') }) -join ''))   # 32 karakter
        PORT     = (ConvertTo-PhpString ([string]$c.ports.db))
        PASSWORD = (ConvertTo-PhpString ([string]$c.dbRootPassword))
        TEMPDIR  = (ConvertTo-PhpString (ConvertTo-FwdPath $tmp))
    }
    Write-TextFile (Get-PmaConfigPath) (Expand-Template (Get-Template 'phpmyadmin.config.inc.php.tpl') $vars)
}

function New-PmaCert {
    $d = Get-PmaDomain (Get-StackConfig)
    New-Cert $d @($d)
}

# Dosyalar + ayar + sertifika. Apache yapilandirmasi ve hosts kaydi cagirana kalir (Install-PhpMyAdminFull).
function Install-PhpMyAdmin($Entry) {
    if (-not $Entry) { throw 'manifest dosyasinda phpmyadmin bilgisi yok' }
    if (-not (Test-NewerInstalled 'phpmyadmin' '' $Entry.version)) {
        $dir = Join-Root 'phpmyadmin' $Entry.version
        if (-not (Test-Path (Join-Path $dir 'index.php'))) {
            $zip = Join-Root 'downloads' (Split-Path $Entry.url -Leaf)
            Invoke-Download @($Entry.url) $zip $Entry.sha256
            Expand-ZipTo $zip $dir '*'
        }
        # once yol ayari: yapisi beklenmeyen bir surume gecilmez, eskisi calismaya devam eder
        Set-PmaVendorConfig $dir
        Set-Junction (Get-PmaLink) $dir
        Write-Ok "phpMyAdmin $($Entry.version)"
    }
    # yeniden kurulumda da: port/sifre degismis olabilir, sertifika silinmis olabilir
    Write-PmaConfig
    $c = Get-StackConfig
    if (-not (Test-Path (Join-Root 'ssl' "$(Get-PmaDomain $c).pem"))) { New-PmaCert }
}

# Komut satiri/panel: kurar, Apache'yi yeniler, hosts kaydini ekler
function Install-PhpMyAdminFull {
    Assert-Admin
    Install-PhpMyAdmin (Get-Manifest).phpmyadmin
    Update-Apache
    $c = Get-StackConfig
    try { Set-HostsEntry (Get-PmaDomain $c) } catch { Write-HostsPending }
    Write-Ok "phpMyAdmin: $(Get-PmaUrl $c)"
}

# Kurulabilecek en yeni phpMyAdmin. $Major verilirse sadece o ana surum (ornek '5'): guncelleme ana surum atlamaz.
function Get-LatestPhpMyAdmin([string]$Major) {
    $j = Get-WebText 'https://www.phpmyadmin.net/home_page/version.json' | ConvertFrom-Json
    $list = @(@($j.releases) | ForEach-Object { [string]$_.version } | Where-Object { $_ -match '^\d+\.\d+\.\d+$' })
    if ($Major) { $list = @($list | Where-Object { $_.Split('.')[0] -eq $Major }) }
    $v = $list | Sort-Object { ConvertTo-VersionKey $_ } -Descending | Select-Object -First 1
    if (-not $v) { throw 'phpMyAdmin surum bilgisi okunamadi' }
    $url = "https://files.phpmyadmin.net/phpMyAdmin/$v/phpMyAdmin-$v-all-languages.zip"
    $sha = ((Get-WebText "$url.sha256").Trim() -split '\s+')[0].ToLower()
    if ($sha -notmatch '^[0-9a-f]{64}$') { throw "phpMyAdmin $v SHA256 okunamadi" }
    [pscustomobject][ordered]@{ version = $v; url = $url; sha256 = $sha }
}

function Get-PmaState($Config) {
    if (-not (Test-PmaInstalled)) { return $null }
    [pscustomobject]@{
        version  = [string](Get-CurrentVersion 'phpmyadmin' '')
        previous = [string](Get-PreviousVersion 'phpmyadmin' '')
        url      = (Get-PmaUrl $Config)
        active   = [bool](Test-PmaActive)
    }
}

# ---------------------------------------------------------------- Mailpit (e-posta yakalayici)
# Projelerin gonderdigi e-postalar gercek alicilara gitmez, Mailpit'te toplanir: https://mail.<tld>
# mailpit\<surum>\mailpit.exe + mailpit\current junction'i. Windows servisi olamadigi icin panel gibi
# Gorev Zamanlayici ile SYSTEM olarak acilista baslar. SMTP ve arayuz sadece 127.0.0.1'i dinler; arayuze
# Apache uzerinden (Require local) ulasilir. Mesajlar data\mailpit\mailpit.db dosyasinda saklanir.
# PHP mail() her dalin php.ini'sindeki isaretli blokla Mailpit'e yonlenir (Write-MailIniBlock).

$script:MailTask = 'phpserver-mailpit'
$script:MailBegin = '; >>> phpserver mailpit'
$script:MailEnd = '; <<< phpserver mailpit'

function Get-MailLink { Join-Root 'mailpit' 'current' }
function Get-MailpitExe { Join-Root 'mailpit' 'current' 'mailpit.exe' }
function Test-MailpitInstalled { Test-Path (Get-MailpitExe) }
function Get-MailDomain($Config) { "mail.$($Config.tld)" }
function Get-MailUrl($Config) { "https://$(Get-MailDomain $Config)$(Get-HttpsSuffix $Config)/" }
function Get-SmtpPort($Config) { if ($Config.ports.PSObject.Properties.Name -contains 'smtp') { [int]$Config.ports.smtp } else { 1025 } }
function Get-MailUiPort($Config) { if ($Config.ports.PSObject.Properties.Name -contains 'mailui') { [int]$Config.ports.mailui } else { 8025 } }

# Ayni adli bir site varsa (eski kurulumlardan) Mailpit o adresi kullanmaz
function Test-MailActive {
    (Test-MailpitInstalled) -and -not (Test-Path (Join-Root 'config' 'sites' 'mail.json'))
}

function Initialize-MailPorts {
    $c = Get-StackConfig
    $changed = $false
    if (-not ($c.ports.PSObject.Properties.Name -contains 'smtp')) { $c.ports | Add-Member -NotePropertyName smtp -NotePropertyValue 1025 -Force; $changed = $true }
    if (-not ($c.ports.PSObject.Properties.Name -contains 'mailui')) { $c.ports | Add-Member -NotePropertyName mailui -NotePropertyValue 8025 -Force; $changed = $true }
    if ($changed) { Save-StackConfig $c }
}

function Get-MailpitProcess {
    $dir = Join-Root 'mailpit'
    @(Get-CimInstance Win32_Process -Filter "Name='mailpit.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase) })
}

function Register-MailpitTask {
    Assert-Admin
    $c = Get-StackConfig
    $data = Join-Root 'data' 'mailpit'
    New-Dir $data
    New-Dir (Join-Root 'logs' 'mailpit')
    $a = @(
        '--smtp', "127.0.0.1:$(Get-SmtpPort $c)",
        '--listen', "127.0.0.1:$(Get-MailUiPort $c)",
        '--database', "`"$(Join-Path $data 'mailpit.db')`"",
        '--log-file', "`"$(Join-Root 'logs' 'mailpit' 'mailpit.log')`"",
        '--quiet',
        # uygulamalar kullanici adi/sifre gonderse de kabul edilir (Laravel, WordPress SMTP eklentileri)
        '--smtp-auth-accept-any', '--smtp-auth-allow-insecure',
        # yeni surumler "phpserver update" ile kurulur
        '--disable-version-check'
    ) -join ' '
    $action = New-ScheduledTaskAction -Execute (Get-MailpitExe) -Argument $a -WorkingDirectory $data
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    Register-ScheduledTask -TaskName $script:MailTask -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
}

function Start-Mailpit {
    if (-not (Test-MailpitInstalled)) { throw 'Mailpit kurulu degil. Kurmak icin: phpserver mail install' }
    if (Get-MailpitProcess) { Write-Info 'mailpit zaten calisiyor'; return }
    $c = Get-StackConfig
    foreach ($p in (Get-SmtpPort $c), (Get-MailUiPort $c)) {
        if (-not (Test-PortAvailable $p)) { $o = Get-PortOwner $p; throw "Port $p baska bir program tarafindan kullaniliyor: $($o.Name) (PID $($o.Pid)). Mailpit baslatilamadi." }
    }
    Start-ScheduledTask -TaskName $script:MailTask
    if (-not (Wait-Port (Get-SmtpPort $c) 20)) { throw "mailpit baslatildi ama port $(Get-SmtpPort $c) acilmadi. Log: $(Join-Root 'logs' 'mailpit' 'mailpit.log')" }
    Write-Ok 'mailpit calisiyor'
}

function Stop-Mailpit {
    Stop-ScheduledTask -TaskName $script:MailTask -ErrorAction SilentlyContinue
    foreach ($p in Get-MailpitProcess) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
    for ($i = 0; $i -lt 20 -and (Get-MailpitProcess); $i++) { Start-Sleep -Milliseconds 250 }
    Write-Ok 'mailpit durduruldu'
}

function Remove-IniBlock([string]$Text, [string]$Begin, [string]$End) {
    $pattern = '(?s)(\r?\n)*' + [regex]::Escape($Begin) + '.*?' + [regex]::Escape($End) + '[^\n]*\n?'
    [regex]::Replace($Text, $pattern, "`r`n")
}

# PHP mail() -> Mailpit (Windows'ta mail() dogrudan SMTP kullanir; sendmail gerekmez)
function Write-MailIniBlock([string]$Branch) {
    $ini = Join-Root 'php' $Branch 'php.ini'
    if (-not (Test-Path $ini)) { return }
    $c = Get-StackConfig
    $block = @(
        "$($script:MailBegin)  (PHP mail() e-postalari Mailpit'e gider: $(Get-MailUrl $c))",
        '[mail function]',
        'SMTP = 127.0.0.1',
        "smtp_port = $(Get-SmtpPort $c)",
        'sendmail_from = phpserver@localhost',
        $script:MailEnd
    ) -join "`r`n"
    $text = (Remove-IniBlock ([IO.File]::ReadAllText($ini)) $script:MailBegin $script:MailEnd).TrimEnd()
    Write-TextFile $ini ($text + "`r`n`r`n" + $block + "`r`n")
}

function New-MailCert {
    $d = Get-MailDomain (Get-StackConfig)
    New-Cert $d @($d)
}

# Dosyalar + gorev + php.ini + sertifika. Baslatma, Apache ve hosts cagirana kalir (Install-MailpitFull).
# Calisirken guncellenirse yeni surumle yeniden baslatilir.
function Install-Mailpit($Entry) {
    if (-not $Entry) { throw 'manifest dosyasinda mailpit bilgisi yok' }
    Initialize-MailPorts
    $restart = $false
    if (-not (Test-NewerInstalled 'mailpit' '' $Entry.version)) {
        $dir = Join-Root 'mailpit' $Entry.version
        if (-not (Test-Path (Join-Path $dir 'mailpit.exe'))) {
            $zip = Join-Root 'downloads' (Split-Path $Entry.url -Leaf)
            Invoke-Download @($Entry.url) $zip $Entry.sha256
            Expand-ZipTo $zip $dir ''
            if (-not (Test-Path (Join-Path $dir 'mailpit.exe'))) { throw "mailpit.exe arsivde bulunamadi: $zip" }
        }
        if ((Get-JunctionTarget (Get-MailLink)) -ne $dir) {
            if (Get-MailpitProcess) { Stop-Mailpit; $restart = $true }
            Set-Junction (Get-MailLink) $dir
        }
        Write-Ok "Mailpit $($Entry.version)"
    }
    # yeniden kurulumda da: portlar degismis, sertifika silinmis olabilir
    Register-MailpitTask
    foreach ($b in Get-PhpBranches) { Write-MailIniBlock $b }
    $c = Get-StackConfig
    if (-not (Test-Path (Join-Root 'ssl' "$(Get-MailDomain $c).pem"))) { New-MailCert }
    if ($restart) { Start-Mailpit }
}

# Komut satiri/panel: kurar, baslatir, Apache'yi yeniler (php.ini degisti), hosts kaydini ekler
function Install-MailpitFull {
    Assert-Admin
    Install-Mailpit (Get-Manifest).mailpit
    Update-Apache
    Start-Mailpit
    $c = Get-StackConfig
    try { Set-HostsEntry (Get-MailDomain $c) } catch { Write-HostsPending }
    Write-Ok "Mailpit: $(Get-MailUrl $c)  (SMTP 127.0.0.1:$(Get-SmtpPort $c))"
}

# GitHub'daki son surum; $Major verilirse sadece o ana surum (guncelleme ana surum atlamaz)
function Get-LatestMailpit([string]$Major) {
    $rel = Get-WebText 'https://api.github.com/repos/axllent/mailpit/releases/latest' | ConvertFrom-Json
    $v = ([string]$rel.tag_name).TrimStart('v')
    if ($v -notmatch '^\d+\.\d+\.\d+$') { throw "Mailpit surum bilgisi okunamadi: $($rel.tag_name)" }
    if ($Major -and $v.Split('.')[0] -ne $Major) { return $null }
    $asset = @($rel.assets) | Where-Object { $_.name -eq 'mailpit-windows-amd64.zip' } | Select-Object -First 1
    if (-not $asset) { throw "Mailpit $v icin Windows paketi yok" }
    $sha = ''
    if ($asset.PSObject.Properties.Name -contains 'digest' -and [string]$asset.digest -match '^sha256:([0-9a-f]{64})$') { $sha = $Matches[1] }
    else { $sha = Get-RemoteSha256 $asset.browser_download_url }
    [pscustomobject][ordered]@{ version = $v; url = [string]$asset.browser_download_url; sha256 = $sha }
}

function Get-MailState($Config) {
    if (-not (Test-MailpitInstalled)) { return $null }
    [pscustomobject]@{
        version  = [string](Get-CurrentVersion 'mailpit' '')
        previous = [string](Get-PreviousVersion 'mailpit' '')
        url      = (Get-MailUrl $Config)
        active   = [bool](Test-MailActive)
        state    = (Get-ComponentState 'mailpit')
        smtpPort = (Get-SmtpPort $Config)
    }
}

# ---------------------------------------------------------------- Xdebug
# DLL'ler php klasorunun DISINDA durur (xdebug\<dal>\<surum>\): PHP yama guncellemelerinden etkilenmez.

$script:XdebugBegin = '; phpserver-xdebug-begin'
$script:XdebugEnd = '; phpserver-xdebug-end'

function Get-XdebugVersion([string]$Branch) {
    $d = Join-Root 'xdebug' $Branch
    if (-not (Test-Path $d)) { return $null }
    Get-ChildItem -LiteralPath $d -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'php_xdebug.dll') } |
        Sort-Object { ConvertTo-VersionKey $_.Name } -Descending | Select-Object -First 1 -ExpandProperty Name
}

function Install-XdebugDll([string]$Branch, $Entry) {
    $dll = Join-Root 'xdebug' $Branch $Entry.version 'php_xdebug.dll'
    Invoke-Download @($Entry.url) $dll $Entry.sha256
}

function Test-XdebugEnabled([string]$Branch) {
    $ini = Join-Root 'php' $Branch 'php.ini'
    (Test-Path $ini) -and ([IO.File]::ReadAllText($ini).Contains($script:XdebugBegin))
}

function Remove-XdebugBlock([string]$Text) {
    $pattern = '(?s)(\r?\n)*' + [regex]::Escape($script:XdebugBegin) + '.*?' + [regex]::Escape($script:XdebugEnd) + '[^\n]*\n?'
    [regex]::Replace($Text, $pattern, "`r`n")
}

function Write-XdebugBlock([string]$Branch) {
    $ini = Join-Root 'php' $Branch 'php.ini'
    $v = Get-XdebugVersion $Branch
    $dll = ConvertTo-FwdPath (Join-Root 'xdebug' $Branch $v 'php_xdebug.dll')
    $block = @(
        "$($script:XdebugBegin)  (panelden ya da 'phpserver xdebug off $Branch' ile kapatin)",
        '[xdebug]',
        "zend_extension=`"$dll`"",
        'xdebug.mode = debug,develop',
        'xdebug.start_with_request = yes',
        'xdebug.client_host = 127.0.0.1',
        'xdebug.client_port = 9003',
        '; IDE dinlemiyorken "baglanamadim" uyarilarini gosterme',
        'xdebug.log_level = 0',
        $script:XdebugEnd
    ) -join "`r`n"
    $text = (Remove-XdebugBlock ([IO.File]::ReadAllText($ini))).TrimEnd()
    Write-TextFile $ini ($text + "`r`n`r`n" + $block + "`r`n")
}

function Enable-Xdebug([string]$Branch) {
    if (-not (Test-PhpInstalled $Branch)) { throw "PHP $Branch kurulu degil" }
    if (-not (Get-XdebugVersion $Branch)) {
        $x = Get-LatestXdebug $Branch
        if (-not $x) { throw "PHP $Branch icin henuz kararli bir Xdebug surumu yayinlanmadi. Yayinlaninca 'phpserver xdebug on $Branch' ile tekrar deneyin." }
        Install-XdebugDll $Branch $x
    }
    $ini = Join-Root 'php' $Branch 'php.ini'
    $backup = [IO.File]::ReadAllText($ini)
    Write-XdebugBlock $Branch
    $r = Invoke-Native (Join-Root 'php' $Branch 'php.exe') @('-c', $ini, '-v')
    if ($r.Output -notmatch 'with Xdebug') {
        Write-TextFile $ini $backup
        throw "Xdebug PHP $Branch ile yuklenemedi, geri alindi:`n$($r.Output)"
    }
    Update-Apache
    Write-Ok "Xdebug acik: PHP $Branch (Xdebug $(Get-XdebugVersion $Branch), port 9003). Kullanmadiginizda kapatin; siteleri yavaslatir."
}

function Disable-Xdebug([string]$Branch) {
    $ini = Join-Root 'php' $Branch 'php.ini'
    if (-not (Test-XdebugEnabled $Branch)) { Write-Info "Xdebug zaten kapali: PHP $Branch"; return }
    Write-TextFile $ini ((Remove-XdebugBlock ([IO.File]::ReadAllText($ini))).TrimEnd() + "`r`n")
    Update-Apache
    Write-Ok "Xdebug kapali: PHP $Branch"
}

# ---------------------------------------------------------------- hosts

function Get-HostsLines { @([IO.File]::ReadAllLines($script:HostsPath)) }

$script:HostsHelp = 'Antivirus programiniz (Kaspersky, ESET, Avast, McAfee vb.) hosts dosyasini koruyor olabilir: ayarlarindaki "hosts dosyasi korumasi"ni kapatin ya da C:\phpserver icin izin verin, sonra tekrar deneyin.'

function Save-HostsLines([string[]]$Lines) {
    $text = ($Lines -join "`r`n").TrimEnd() + "`r`n"
    $fi = New-Object IO.FileInfo $script:HostsPath
    # "Salt okunur" isaretli hosts dosyasina yonetici/SYSTEM da yazamaz: gecici olarak kaldir, sonra geri koy
    $wasReadOnly = $fi.Exists -and $fi.IsReadOnly
    try {
        if ($wasReadOnly) { $fi.IsReadOnly = $false }
        for ($i = 0; $i -lt 5; $i++) {
            try { [IO.File]::WriteAllText($script:HostsPath, $text, [Text.Encoding]::ASCII); break }
            catch {
                if ($i -eq 4) {
                    $e = if ($_.Exception.InnerException) { $_.Exception.InnerException } else { $_.Exception }
                    throw "hosts dosyasi yazilamadi ($($e.Message)). $script:HostsHelp"
                }
                Start-Sleep -Milliseconds 400
            }
        }
    } finally {
        if ($wasReadOnly) { try { $fi.Refresh(); $fi.IsReadOnly = $true } catch { } }
    }
    try { Clear-DnsClientCache } catch { }
}

# hosts dosyasi yazilabilir mi? Bos donerse sorun yok, yoksa aciklama doner (icerik degistirilmez)
function Test-HostsWritable {
    $fi = New-Object IO.FileInfo $script:HostsPath
    $wasReadOnly = $fi.Exists -and $fi.IsReadOnly
    try {
        if ($wasReadOnly) { $fi.IsReadOnly = $false }
        $s = [IO.File]::Open($script:HostsPath, 'Open', 'ReadWrite', 'ReadWrite'); $s.Close()
        return ''
    } catch {
        return "hosts dosyasina yazilamiyor. $script:HostsHelp"
    } finally {
        if ($wasReadOnly) { try { $fi.Refresh(); $fi.IsReadOnly = $true } catch { } }
    }
}

function Set-HostsEntry([string]$Domain) {
    Assert-Admin
    $lines = @(Get-HostsLines | Where-Object { -not ($_ -match [regex]::Escape($script:HostsMark) -and $_ -match "\s$([regex]::Escape($Domain))(\s|$)") })
    $lines += "127.0.0.1`t$Domain www.$Domain`t$($script:HostsMark)"
    Save-HostsLines $lines
}

function Remove-HostsEntry([string]$Domain) {
    Assert-Admin
    $lines = @(Get-HostsLines | Where-Object { -not ($_ -match [regex]::Escape($script:HostsMark) -and $_ -match "\s$([regex]::Escape($Domain))(\s|$)") })
    Save-HostsLines $lines
}

function Test-HostsEntry([string]$Domain, [string[]]$Lines) {
    if ($null -eq $Lines) { $Lines = Get-HostsLines }
    [bool]($Lines | Where-Object { $_ -notmatch '^\s*#' -and $_ -match "^\s*127\.0\.0\.1(\s+\S+)*?\s+$([regex]::Escape($Domain))(\s|#|$)" })
}

# hosts yazilamadiginda (antivirus vb.) cikan isaret. Panel bu satiri gorunce kullanicidan
# yonetici izni ister: phpserver:// -> bin\phpserver-hosts.ps1 (UAC) -> Sync-Hosts
$script:HostsPendingMark = 'HOSTS_IZIN_GEREKLI'
function Write-HostsPending {
    Write-Warn "hosts dosyasina yazilamadi; site adresinin acilmasi icin yonetici izni gerekiyor. Panelde 'Yonetici izni ver' dugmesine basin."
    Write-Host $script:HostsPendingMark
}

# hosts'ta olmasi gereken alan adlari: siteler + phpMyAdmin
function Get-HostsDomains {
    $d = @(Get-Sites | ForEach-Object { $_.domain })
    if (Test-PmaActive) { $d += Get-PmaDomain (Get-StackConfig) }
    if (Test-MailActive) { $d += Get-MailDomain (Get-StackConfig) }
    $d
}

# hosts'taki phpserver kayitlarini site listesiyle birebir esitler (eksikleri ekler, eskileri siler)
function Sync-Hosts {
    Assert-Admin
    $lines = @(Get-HostsLines | Where-Object { $_ -notmatch [regex]::Escape($script:HostsMark) })
    $domains = @(Get-HostsDomains)
    foreach ($d in $domains) { $lines += "127.0.0.1`t$d www.$d`t$($script:HostsMark)" }
    Save-HostsLines $lines
    Write-Ok "hosts guncellendi ($($domains.Count) adres)"
}

# Esitleme gerekiyor mu? (eksik site kaydi ya da silinmis bir sitenin kaydi kalmis)
function Test-HostsPending {
    try { $lines = @(Get-HostsLines) } catch { return $true }
    $domains = @(Get-HostsDomains)
    foreach ($d in $domains) { if (-not (Test-HostsEntry $d $lines)) { return $true } }
    foreach ($l in ($lines | Where-Object { $_ -match [regex]::Escape($script:HostsMark) })) {
        $d = ($l.Trim() -split '\s+')[1]
        if ($domains -notcontains $d) { return $true }
    }
    $false
}

# ---------------------------------------------------------------- siteler

function Get-Sites {
    $dir = Join-Root 'config' 'sites'
    if (-not (Test-Path $dir)) { return @() }
    @(Get-ChildItem -LiteralPath $dir -Filter '*.json' | Sort-Object Name | ForEach-Object { Read-JsonFile $_.FullName })
}

function Get-Site([string]$Name) {
    $f = Join-Root 'config' 'sites' "$Name.json"
    $s = Read-JsonFile $f
    if (-not $s) { throw "Site bulunamadi: $Name" }
    $s
}

# Gercek DNS'te karsiligi olan alan adlari icin uyari (hosts dosyasini atlar)
function Test-PublicDomain([string]$Domain) {
    try {
        $r = Resolve-DnsName -Name $Domain -Type A -Server 1.1.1.1 -DnsOnly -QuickTimeout -ErrorAction Stop
        return [bool]($r | Where-Object { $_.Type -eq 'A' })
    } catch { return $false }
}

# Proje klasoru olarak kullanilamayacak yerler: surucu koku, phpserver'in kendisi, Windows ve Program Files
function Assert-SitePath([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path)
    # Apache <Directory> yolunda * ? [ ] joker sayilir: site 403 verir
    if ($full -match '[\[\]*?"]') { throw "Klasor yolunda [ ] * ? karakterleri kullanilamaz (Apache desteklemiyor): $full. Klasoru yeniden adlandirin." }
    if ($full.TrimEnd('\') -eq ([IO.Path]::GetPathRoot($full)).TrimEnd('\')) { throw "Surucu koku ($full) proje klasoru olamaz. Ornek: C:\public_html\projem" }
    $deny = @($script:Root, $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData) | Where-Object { $_ }
    foreach ($d in $deny) {
        $d = $d.TrimEnd('\')
        if ($full.TrimEnd('\') -eq $d -or $full.StartsWith($d + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "$full proje klasoru olamaz (sistem klasoru: $d). Ornek: C:\public_html\projem" }
    }
}

function Add-Site {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$Path,
        [string]$Php = 'default',
        [string]$DocRoot,
        [switch]$NoHosts
    )
    Assert-Admin
    $c = Get-StackConfig
    $Name = $Name.ToLower()
    if ($Name -notmatch '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$') { throw "Gecersiz site adi '$Name'. Kucuk harf, rakam ve tire kullanin." }
    if ($Name -eq 'phpmyadmin') { throw "'$Name' adi phpMyAdmin icin ayrilmistir (https://$(Get-PmaDomain $c)). Baska bir ad secin." }
    if ($Name -eq 'mail') { throw "'$Name' adi Mailpit icin ayrilmistir (https://$(Get-MailDomain $c)). Baska bir ad secin." }
    if (Test-Path (Join-Root 'config' 'sites' "$Name.json")) { throw "$Name zaten var. Degistirmek icin: phpserver site php $Name <surum>" }
    if ($Php -ne 'default' -and -not (Test-PhpInstalled $Php)) { throw "PHP $Php kurulu degil. Kurulu olanlar: $((Get-PhpBranches) -join ', ')" }

    $domain = "$Name.$($c.tld)"
    if (-not $Path) { $Path = Join-Path $c.sitesRoot $Name }
    # Not: once kontrol, sonra sondaki \ silinir ('C:\' -> 'C:' surucunun gecerli klasoru demektir)
    $Path = [IO.Path]::GetFullPath($Path)
    Assert-SitePath $Path
    $Path = $Path.TrimEnd('\')
    if ($DocRoot) {
        # "/public" ya da "\public" (Linux/Laravel rehberlerindeki yazim) proje klasorune goredir
        $rel = $DocRoot.Trim().TrimStart('\', '/')
        $docroot = if ($DocRoot -match '^[A-Za-z]:') { $DocRoot } elseif ($rel) { Join-Path $Path $rel } else { $Path }
    } elseif (Test-Path -LiteralPath (Join-Path $Path 'public\index.php')) {
        $docroot = Join-Path $Path 'public'
        Write-Info 'public\ klasoru bulundu, belge koku olarak kullaniliyor'
    } else { $docroot = $Path }
    $docroot = [IO.Path]::GetFullPath($docroot).TrimEnd('\')
    if ($docroot -match '[\[\]*?"]') { throw "Belge koku yolunda [ ] * ? karakterleri kullanilamaz (Apache desteklemiyor): $docroot" }
    if (-not ($docroot -eq $Path -or $docroot.StartsWith($Path + '\', [StringComparison]::OrdinalIgnoreCase))) {
        throw "Belge koku proje klasorunun icinde olmali: $docroot (proje klasoru: $Path)"
    }
    if (-not (Test-Path -LiteralPath $Path)) { New-Dir $Path; Write-Info "Klasor olusturuldu: $Path" }
    # Belge koku yoksa olusturulur; bossa icine ornek bir index.php konur (mevcut dosyalara dokunulmaz)
    if (-not (Test-Path -LiteralPath $docroot)) { New-Dir $docroot; Write-Info "Belge koku olusturuldu: $docroot" }
    $sample = Join-Path $docroot 'index.php'
    if (-not (Get-ChildItem -LiteralPath $docroot -Force -ErrorAction SilentlyContinue | Select-Object -First 1) -and -not (Test-Path -LiteralPath $sample)) {
        Write-TextFile $sample "<?php`r`necho '<h1>$domain calisiyor</h1><p>PHP ' . PHP_VERSION . '</p>';`r`n"
    }

    if (Test-PublicDomain $domain) {
        Write-Warn "$domain internette gercek bir site olarak kayitli. Bu bilgisayarda gercek siteye erisemezsiniz."
    }


    New-Cert $domain (Get-SiteCertNames $domain)
    $site = [ordered]@{
        name    = $Name
        domain  = $domain
        path    = $Path
        docroot = [IO.Path]::GetFullPath($docroot)
        php     = $Php
        created = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    }
    # yarida kalirsa her seyi geri al: tekrar "site add" denenebilsin
    try {
        Write-JsonFile (Join-Root 'config' 'sites' "$Name.json") $site
        Update-Apache
    } catch {
        $err = $_
        Remove-Item (Join-Root 'config' 'sites' "$Name.json") -Force -ErrorAction SilentlyContinue
        foreach ($f in "$domain.pem", "$domain-key.pem") { Remove-Item (Join-Root 'ssl' $f) -Force -ErrorAction SilentlyContinue }
        try { Build-ApacheConfig } catch { }
        throw $err
    }
    Write-Ok "https://$domain$(Get-HttpsSuffix $c)  ->  $($site.docroot)"
    # hosts en sonda: yazilamazsa (antivirus vb.) site yine hazir, sadece yonetici izni beklenir
    if (-not $NoHosts) {
        try { Set-HostsEntry $domain } catch { Write-HostsPending }
    }
}

function Remove-Site([string]$Name) {
    Assert-Admin
    $s = Get-Site $Name
    Remove-Item (Join-Root 'config' 'sites' "$Name.json") -Force
    foreach ($f in "$($s.domain).pem", "$($s.domain)-key.pem") { Remove-Item (Join-Root 'ssl' $f) -Force -ErrorAction SilentlyContinue }
    Update-Apache
    Write-Ok "$($s.domain) kaldirildi (proje dosyalarina dokunulmadi: $($s.path))"
    try { Remove-HostsEntry $s.domain } catch { Write-HostsPending }
}

# Alan adi uzantisini degistirir (ornek dev -> local): tum siteler yeni adla, yeni sertifika ve hosts kaydiyla
function Set-Tld([string]$Tld) {
    Assert-Admin
    $Tld = $Tld.ToLower().TrimStart('.')
    if ($Tld -notmatch '^[a-z][a-z0-9-]{1,30}$') { throw "Gecersiz uzanti '$Tld'. Ornek: local, test" }
    $c = Get-StackConfig
    $oldPma = Get-PmaDomain $c
    $oldMail = Get-MailDomain $c
    $c.tld = $Tld
    Save-StackConfig $c
    if ((Test-PmaInstalled) -and $oldPma -ne (Get-PmaDomain $c)) {
        New-PmaCert
        foreach ($f in "$oldPma.pem", "$oldPma-key.pem") { Remove-Item (Join-Root 'ssl' $f) -Force -ErrorAction SilentlyContinue }
        Write-Ok "$oldPma -> $(Get-PmaDomain $c)"
    }
    if ((Test-MailpitInstalled) -and $oldMail -ne (Get-MailDomain $c)) {
        New-MailCert
        foreach ($f in "$oldMail.pem", "$oldMail-key.pem") { Remove-Item (Join-Root 'ssl' $f) -Force -ErrorAction SilentlyContinue }
        foreach ($b in Get-PhpBranches) { Write-MailIniBlock $b }   # bloktaki adres aciklamasi
        Write-Ok "$oldMail -> $(Get-MailDomain $c)"
    }
    foreach ($s in @(Get-Sites)) {
        $old = $s.domain
        $new = "$($s.name).$Tld"
        if ($old -eq $new) { continue }
        New-Cert $new (Get-SiteCertNames $new)
        foreach ($f in "$old.pem", "$old-key.pem") { Remove-Item (Join-Root 'ssl' $f) -Force -ErrorAction SilentlyContinue }
        $s.domain = $new
        Write-JsonFile (Join-Root 'config' 'sites' "$($s.name).json") $s
        Write-Ok "$old -> $new"
    }
    Update-Apache
    try { Sync-Hosts } catch { Write-HostsPending }
    Write-Ok "Alan adi uzantisi: .$Tld"
}

function Set-SitePhp([string]$Name, [string]$Branch) {
    if ($Branch -ne 'default' -and -not (Test-PhpInstalled $Branch)) { throw "PHP $Branch kurulu degil. Kurulu olanlar: $((Get-PhpBranches) -join ', ')" }
    $s = Get-Site $Name
    $s.php = $Branch
    Write-JsonFile (Join-Root 'config' 'sites' "$Name.json") $s
    Update-Apache
    Write-Ok "$($s.domain) -> PHP $Branch"
}

# ---------------------------------------------------------------- doktor

function Invoke-Doctor {
    $c = Get-StackConfig
    $problems = 0
    Write-Step 'Sistem'
    $vc = Get-VcRedistVersion
    if ($vc -and $vc -ge [version]'14.50') { Write-Ok "VC++ runtime $vc" } else { Write-Warn "VC++ runtime eski/eksik ($vc)"; $problems++ }
    if (Test-Admin) { Write-Ok 'Yonetici yetkisi var' } else { Write-Warn 'Yonetici yetkisi yok (site ekleme/hosts icin gerekli)' }

    $h = Test-HostsWritable
    if ($h) { Write-Warn $h; $problems++ } else { Write-Ok 'hosts dosyasi yazilabilir' }

    Write-Step 'Portlar'
    foreach ($p in $c.ports.http, $c.ports.https, $c.ports.db) {
        $o = Get-PortOwner $p
        if (-not $o) { Write-Info "$p bos" }
        elseif (Test-PortAvailable $p) { Write-Ok "$p phpserver ($($o.Name))" }
        else { Write-Warn "$p baska program kullaniyor: $($o.Name) PID $($o.Pid) $($o.Path)"; $problems++ }
    }

    Write-Step 'Apache'
    try { Test-ApacheConfig | Out-Null; Write-Ok 'Yapilandirma gecerli (httpd -t)' } catch { Write-Warn $_.Exception.Message; $problems++ }

    Write-Step 'PHP'
    foreach ($b in Get-PhpBranches) {
        $r = Invoke-Native (Join-Root 'php' $b 'php.exe') @('-c', (Join-Root 'php' $b 'php.ini'), '-r', 'echo PHP_VERSION;')
        if ($r.Code -eq 0 -and $r.Output -notmatch 'Warning|Unable') { Write-Ok "PHP $b -> $($r.Output)" }
        else { Write-Warn "PHP $b sorunlu:`n$($r.Output)"; $problems++ }
    }

    Write-Step 'Siteler'
    foreach ($s in Get-Sites) {
        $issues = @()
        if (-not (Test-Path $s.docroot)) { $issues += 'belge koku yok' }
        if (-not (Test-HostsEntry $s.domain)) { $issues += 'hosts kaydi yok' }
        $pem = Join-Root 'ssl' "$($s.domain).pem"
        if (-not (Test-Path $pem)) { $issues += 'sertifika yok' }
        else {
            $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $pem
            if ($cert.NotAfter -lt (Get-Date).AddDays(30)) { $issues += "sertifika $($cert.NotAfter.ToString('yyyy-MM-dd')) tarihinde bitiyor" }
        }
        $ht = Join-Path $s.docroot '.htaccess'
        if ((Test-Path $ht) -and (Select-String -LiteralPath $ht -Pattern '^\s*php_(value|flag|admin_value|admin_flag)\b' -Quiet)) {
            $issues += '.htaccess icinde php_value/php_flag var (mod_php olmadan 500 hatasi verir; .user.ini dosyasina tasiyin)'
        }
        if ($issues.Count) { Write-Warn "$($s.domain): $($issues -join '; ')"; $problems++ } else { Write-Ok $s.domain }
    }

    Write-Step 'phpMyAdmin'
    if (-not (Test-PmaInstalled)) { Write-Info 'Kurulu degil (kurmak icin: phpserver pma install)' }
    else {
        $pd = Get-PmaDomain $c
        $issues = @()
        if (-not (Test-PmaActive)) { $issues += "'phpmyadmin' adli bir site ayni adresi kullaniyor" }
        if (-not (Test-Path (Get-PmaConfigPath))) { $issues += 'ayar dosyasi yok (phpserver pma install)' }
        if (-not (Test-Path (Join-Root 'ssl' "$pd.pem"))) { $issues += 'sertifika yok' }
        if (-not (Test-HostsEntry $pd)) { $issues += 'hosts kaydi yok (phpserver hosts sync)' }
        if ($issues.Count) { Write-Warn "$pd`: $($issues -join '; ')"; $problems++ }
        else { Write-Ok "$pd (phpMyAdmin $(Get-CurrentVersion 'phpmyadmin' ''))" }
    }

    Write-Step 'Mailpit'
    if (-not (Test-MailpitInstalled)) { Write-Info 'Kurulu degil (kurmak icin: phpserver mail install)' }
    else {
        $md = Get-MailDomain $c
        $issues = @()
        if (-not (Test-MailActive)) { $issues += "'mail' adli bir site ayni adresi kullaniyor" }
        if (-not (Get-MailpitProcess)) {
            $issues += 'calismiyor (phpserver start mailpit)'
            foreach ($p in (Get-SmtpPort $c), (Get-MailUiPort $c)) {
                if (-not (Test-PortAvailable $p)) { $o = Get-PortOwner $p; $issues += "port $p baska program kullaniyor: $($o.Name) PID $($o.Pid)" }
            }
        }
        if (-not (Get-ScheduledTask -TaskName $script:MailTask -ErrorAction SilentlyContinue)) { $issues += 'zamanlanmis gorev yok (phpserver mail install)' }
        if (-not (Test-Path (Join-Root 'ssl' "$md.pem"))) { $issues += 'sertifika yok' }
        if (-not (Test-HostsEntry $md)) { $issues += 'hosts kaydi yok (phpserver hosts sync)' }
        $noIni = @(Get-PhpBranches | Where-Object { -not (Select-String -LiteralPath (Join-Root 'php' $_ 'php.ini') -SimpleMatch $script:MailBegin -Quiet) })
        if ($noIni.Count) { $issues += "PHP $($noIni -join ', ') mail() ayari yok (phpserver mail install)" }
        if ($issues.Count) { Write-Warn "$md`: $($issues -join '; ')"; $problems++ }
        else { Write-Ok "$md (Mailpit $(Get-CurrentVersion 'mailpit' ''), SMTP 127.0.0.1:$(Get-SmtpPort $c))" }
    }
    if ($null -ne $script:MsgLog) { return $problems }
    Write-Host ''
    if ($problems) { Write-Host "$problems sorun bulundu." -ForegroundColor Yellow } else { Write-Host 'Her sey yolunda.' -ForegroundColor Green }
}

# Panel icin: kontrol sonuclari JSON olarak ({ problems, items: [{ type: step|ok|warn|info, text }] })
function Invoke-DoctorJson {
    $script:MsgLog = New-Object Collections.ArrayList
    try { $n = Invoke-Doctor } finally { $items = @($script:MsgLog); $script:MsgLog = $null }
    [pscustomobject]@{ problems = [int]$n; items = $items } | ConvertTo-Json -Depth 4 -Compress
}

# ---------------------------------------------------------------- kullanici ayar dosyalari
# Panel ve "phpserver config" ayni yolu kullanir: yedekle -> yaz -> dogrula -> uygula.
# Dogrulama ya da uygulama basarisiz olursa onceki dosya geri konur.
#   apache              config\apache\custom.conf         (tum Apache icin; rebuild dokunmaz)
#   apache-site:<ad>    config\apache\sites\<ad>.conf     (sitenin <VirtualHost> blogu icinde)
#   mariadb:<dal>       data\mariadb\<dal>\my.custom.ini
#   php:<dal>           php\<dal>\php.ini

$script:ConfigBackupKeep = 10

function Get-ApacheCustomPath { Join-Root 'config' 'apache' 'custom.conf' }
function Get-SiteApacheCustomPath([string]$Name) { Join-Root 'config' 'apache' 'sites' "$Name.conf" }

function Get-ApacheCustomDefault {
    @(
        '# Kendi Apache ayarlariniz (tum siteler icin). phpserver bu dosyaya dokunmaz.'
        '# phpserver ayarlarindan sonra yuklenir; ayni ayari burada yazarsaniz sizinki gecerli olur.'
        '# Kaydederken "httpd -t" ile kontrol edilir; hata varsa eski hali korunur.'
        '#'
        '# Ornekler:'
        '#   Timeout 900'
        '#   LoadModule brotli_module modules/mod_brotli.so'
        '#   Define PHPSERVER_NO_ACCESS_LOG      (erisim loglarini kapatir, disk tasarrufu)'
        ''
    ) -join "`r`n"
}

function Get-SiteApacheCustomDefault([string]$Name) {
    $d = $Name
    try { $d = (Get-Site $Name).domain } catch { }
    @(
        "# $d icin ek Apache ayarlari. phpserver bu dosyaya dokunmaz."
        '# Sitenin <VirtualHost> blogunun icine eklenir (HTTPS ve yerel ag adresi).'
        '#'
        '# Ornekler:'
        '#   Header always set X-Frame-Options "SAMEORIGIN"'
        '#   Alias /dosyalar "D:/paylasim"'
        '#   <Directory "D:/paylasim">'
        '#       Require all granted'
        '#   </Directory>'
        '#   ProxyPass /api http://127.0.0.1:3000/api'
        ''
    ) -join "`r`n"
}

function Initialize-ApacheCustom {
    New-Dir (Join-Root 'config' 'apache' 'sites')
    $f = Get-ApacheCustomPath
    if (-not (Test-Path -LiteralPath $f)) { Write-TextFile $f (Get-ApacheCustomDefault) }
}

# Kimligi dosyaya cevirir; bilinmeyen/olmayan kimlik hata verir (panel yol degil kimlik gonderir)
function Resolve-ConfigFile([string]$Id) {
    if ($Id -eq 'apache') {
        return [pscustomobject]@{ Id = $Id; Kind = 'apache'; Path = (Get-ApacheCustomPath); Label = 'Apache ayarlari'; Branch = ''; Site = '' }
    }
    if ($Id -match '^apache-site:([a-z0-9]([a-z0-9-]*[a-z0-9])?)$') {
        $n = $Matches[1]
        $s = Get-Site $n
        return [pscustomobject]@{ Id = $Id; Kind = 'apache'; Path = (Get-SiteApacheCustomPath $n); Label = "$($s.domain) Apache ayarlari"; Branch = ''; Site = $n }
    }
    if ($Id -match '^mariadb:(\d+\.\d+)$') {
        $b = $Matches[1]
        if ((Get-MariaDbBranches) -notcontains $b) { throw "MariaDB $b kurulu degil" }
        return [pscustomobject]@{ Id = $Id; Kind = 'mariadb'; Path = (Join-Path (Get-MariaDbDataDir $b) 'my.custom.ini'); Label = "MariaDB $b ayarlari (my.custom.ini)"; Branch = $b; Site = '' }
    }
    if ($Id -match '^php:(\d+\.\d+)$') {
        $b = $Matches[1]
        if (-not (Test-PhpInstalled $b)) { throw "PHP $b kurulu degil" }
        return [pscustomobject]@{ Id = $Id; Kind = 'php'; Path = (Join-Root 'php' $b 'php.ini'); Label = "PHP $b php.ini"; Branch = $b; Site = '' }
    }
    throw "Bilinmeyen ayar dosyasi: $Id (ornek: apache, apache-site:projem, mariadb:11.8, php:8.5)"
}

function Get-ConfigBackupDir($Cfg) { Join-Root 'config' 'backups' ($Cfg.Id -replace ':', '-') }

function Get-ConfigText($Cfg) {
    if (Test-Path -LiteralPath $Cfg.Path) { return [IO.File]::ReadAllText($Cfg.Path) }
    if ($Cfg.Id -eq 'apache') { return Get-ApacheCustomDefault }
    if ($Cfg.Site) { return Get-SiteApacheCustomDefault $Cfg.Site }
    if ($Cfg.Kind -eq 'mariadb') { return "# Kendi MariaDB ayarlarinizi buraya yazin; phpserver bu dosyaya dokunmaz.`r`n[mysqld]`r`n" }
    ''
}

function Backup-ConfigFile($Cfg) {
    if (-not (Test-Path -LiteralPath $Cfg.Path)) { return $null }
    $dir = Get-ConfigBackupDir $Cfg
    New-Dir $dir
    $f = Join-Path $dir ((Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.bak')
    Copy-Item -LiteralPath $Cfg.Path $f -Force
    Get-ChildItem -LiteralPath $dir -Filter '*.bak' | Sort-Object Name -Descending | Select-Object -Skip $script:ConfigBackupKeep | Remove-Item -Force
    $f
}

function Get-ConfigHistory([string]$Id) {
    $dir = Get-ConfigBackupDir (Resolve-ConfigFile $Id)
    if (-not (Test-Path $dir)) { return @() }
    @(Get-ChildItem -LiteralPath $dir -Filter '*.bak' | Sort-Object Name -Descending)
}

# Dosya yerindeyken kontrol eder. Sorun yoksa '' doner, varsa hata metni.
function Test-ConfigFile($Cfg) {
    switch ($Cfg.Kind) {
        'apache' {
            $r = Invoke-Native (Get-HttpdExe) @('-t', '-f', (Get-HttpdConf))
            if ($r.Code -ne 0) { return $r.Output }
        }
        'php' {
            # kullanicinin display_errors/log_errors ayarindan bagimsiz: uyarilar her zaman ciktiya gelir, loga yazilmaz
            $r = Invoke-Native (Join-Root 'php' $Cfg.Branch 'php.exe') @('-c', $Cfg.Path, '-d', 'display_startup_errors=1', '-d', 'display_errors=stderr', '-d', 'log_errors=0', '-r', 'echo 1;')
            if ($r.Code -ne 0 -or $r.Output -match '(?i)warning|unable|fatal|parse error|syntax error') { return $r.Output }
        }
        'mariadb' {
            $ini = Join-Path (Get-MariaDbDataDir $Cfg.Branch) 'my.ini'
            $r = Invoke-Native (Join-Root 'mariadb' $Cfg.Branch 'bin' 'mariadbd.exe') @("--defaults-file=$ini", '--help', '--verbose')
            $errs = @($r.Output -split "`n" | Where-Object { $_ -match '\[ERROR\]' } | ForEach-Object { $_ -replace '^.*?\[ERROR\]\s*(Buffered error:\s*)?', '' })
            if ($errs.Count) { return ($errs -join "`n") }
        }
    }
    ''
}

# Degisikligi calisan servise uygular
function Invoke-ConfigApply($Cfg) {
    switch ($Cfg.Kind) {
        { $_ -in 'apache', 'php' } { Update-Apache }
        'mariadb' {
            $c = Get-StackConfig
            if ($Cfg.Branch -eq $c.mariadbActive -and (Get-ComponentState 'mariadb') -eq 'calisiyor') {
                Stop-Component 'mariadb'
                Start-Component 'mariadb'
            } elseif ($Cfg.Branch -ne $c.mariadbActive) {
                Write-Info "MariaDB $($Cfg.Branch) aktif degil; ayarlar bu surume gecildiginde kullanilir"
            }
        }
    }
}

function Save-ConfigFile([string]$Id, [string]$Content) {
    Assert-Admin
    $cfg = Resolve-ConfigFile $Id
    $Content = ($Content -replace "`r`n", "`n" -replace "`r", "`n") -replace "`n", "`r`n"
    if ($Content.Length -gt 1MB) { throw 'Dosya cok buyuk (en fazla 1 MB)' }
    if ($cfg.Kind -eq 'php' -and $Content.Trim().Length -lt 10) { throw 'php.ini bos birakilamaz' }
    $existed = Test-Path -LiteralPath $cfg.Path
    if ($existed -and ([IO.File]::ReadAllText($cfg.Path) -ceq $Content)) { Write-Ok 'Degisiklik yok'; return }
    if ($cfg.Kind -eq 'apache') {
        # eski surumden gelen httpd.conf kullanici dosyalarini henuz yuklemiyor olabilir
        Initialize-ApacheCustom
        if (-not (Select-String -LiteralPath (Get-HttpdConf) -SimpleMatch 'config/apache/custom.conf' -Quiet)) { Build-ApacheConfig }
    }
    $bak = Backup-ConfigFile $cfg
    $undo = {
        if ($bak) { Copy-Item -LiteralPath $bak $cfg.Path -Force } else { Remove-Item -LiteralPath $cfg.Path -Force -ErrorAction SilentlyContinue }
    }
    Write-TextFile $cfg.Path $Content
    $err = Test-ConfigFile $cfg
    if ($err) {
        & $undo
        if ($bak) { Remove-Item -LiteralPath $bak -Force }
        throw "Ayar dosyasinda hata var; degisiklik kaydedilmedi, eski hali korundu.`n$err"
    }
    try { Invoke-ConfigApply $cfg }
    catch {
        $msg = $_.Exception.Message
        & $undo
        try { Invoke-ConfigApply $cfg; if ($cfg.Kind -eq 'mariadb' -and (Get-ComponentState 'mariadb') -ne 'calisiyor') { Start-Component 'mariadb' } } catch { }
        throw "Ayarlar uygulanamadi; onceki dosyaya donuldu.`n$msg"
    }
    $note = if ($bak) { " (yedek: $(Split-Path $bak -Leaf))" } else { '' }
    Write-Ok "$($cfg.Label) kaydedildi ve uygulandi$note"
}

function Restore-ConfigBackup([string]$Id, [string]$Name) {
    if ($Name -notmatch '^\d{8}-\d{6}-\d{3}\.bak$') { throw "Gecersiz yedek adi: $Name" }
    $cfg = Resolve-ConfigFile $Id
    $f = Join-Path (Get-ConfigBackupDir $cfg) $Name
    if (-not (Test-Path -LiteralPath $f)) { throw "Yedek bulunamadi: $Name" }
    Save-ConfigFile $Id ([IO.File]::ReadAllText($f))
    Write-Ok "$Name yedegi geri yuklendi"
}

# Komut satiri: dosyanin kopyasini Not Defteri'nde acar; kapatinca dogrulayip kaydeder
function Edit-ConfigFile([string]$Id) {
    $cfg = Resolve-ConfigFile $Id
    $tmp = Join-Root 'tmp' ("edit-" + ($Id -replace '[:.]', '-') + '.txt')
    Write-TextFile $tmp (Get-ConfigText $cfg)
    $before = [IO.File]::ReadAllText($tmp)
    Write-Info "$($cfg.Label) Not Defteri'nde acildi. Kaydedip kapatinca kontrol edilip uygulanacak."
    Start-Process notepad.exe -ArgumentList "`"$tmp`"" -Wait
    $after = [IO.File]::ReadAllText($tmp)
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    if ($after -ceq $before) { Write-Info 'Degisiklik yapilmadi'; return }
    Save-ConfigFile $Id $after
}

# Site icin sertifikayi yeniden uretir (sure doldu / dosya silindi)
function Update-SiteCert([string]$Name) {
    Assert-Admin
    $s = Get-Site $Name
    New-Cert $s.domain (Get-SiteCertNames $s.domain)
    Update-Apache
    Write-Ok "$($s.domain) sertifikasi yenilendi"
}

# Servis ayrintilari (panel Araclar > Servisler): PID, baslama zamani, bellek, portlar
function Get-ServiceDetails {
    $c = Get-StackConfig
    $root = $script:Root
    $info = {
        param($procs, $ports, $state)
        $procs = @($procs | Where-Object { $_ })
        $first = $procs | Sort-Object StartTime | Select-Object -First 1
        [pscustomobject]@{
            state    = $state
            pid      = if ($first) { $first.Id } else { $null }
            started  = if ($first -and $first.StartTime) { $first.StartTime.ToString('yyyy-MM-ddTHH:mm:ss') } else { $null }
            memoryMB = if ($procs.Count) { [math]::Round((($procs | Measure-Object WorkingSet64 -Sum).Sum) / 1MB) } else { 0 }
            procs    = $procs.Count
            ports    = @($ports)
        }
    }
    $byPath = { param($name, $dir) @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase) }) }
    $apachePorts = @($c.ports.http, $c.ports.https)
    if (Test-LanEnabled $c) { $apachePorts += @(Get-Sites | Where-Object { Test-SiteLanShared $_ } | ForEach-Object { [int]$_.lanPort }) }
    $r = [ordered]@{
        apache  = & $info (& $byPath 'httpd' (Join-Path $root 'apache')) $apachePorts (Get-ComponentState 'apache')
        mariadb = & $info (& $byPath 'mariadbd' (Join-Path $root 'mariadb')) @($c.ports.db) (Get-ComponentState 'mariadb')
    }
    if (Test-MailpitInstalled) {
        $r.mailpit = & $info (& $byPath 'mailpit' (Join-Path $root 'mailpit')) @((Get-SmtpPort $c), (Get-MailUiPort $c)) (Get-ComponentState 'mailpit')
    }
    [pscustomobject]$r
}

# Bilgi sekmesi: PHP (php -i), Apache (moduller + derleme bilgisi), MariaDB (degiskenler)
function Get-ComponentInfo([string]$Kind, [string]$Branch) {
    $c = Get-StackConfig
    switch ($Kind) {
        'php' {
            if (-not (Test-PhpInstalled $Branch)) { throw "PHP $Branch kurulu degil" }
            (Invoke-Native (Join-Root 'php' $Branch 'php.exe') @('-c', (Join-Root 'php' $Branch 'php.ini'), '-i')).Output
        }
        'apache' {
            $v = (Invoke-Native (Get-HttpdExe) @('-V', '-f', (Get-HttpdConf))).Output
            $m = (Invoke-Native (Get-HttpdExe) @('-M', '-f', (Get-HttpdConf))).Output
            "$v`n`n$m"
        }
        'mariadb' {
            if ((Get-ComponentState 'mariadb') -ne 'calisiyor') { throw 'MariaDB calismiyor; degiskenleri gormek icin baslatin' }
            $a = @('-uroot', '-h127.0.0.1', "-P$($c.ports.db)", '--batch', '--skip-column-names', '-e', 'SHOW GLOBAL VARIABLES')
            if ($c.dbRootPassword) { $a = @("-p$($c.dbRootPassword)") + $a }
            $r = Invoke-Native (Join-Root 'mariadb' $c.mariadbActive 'bin' 'mariadb.exe') $a
            if ($r.Code -ne 0) { throw $r.Output }
            ($r.Output -split "`n" | ForEach-Object { $_ -replace "`t", ' = ' }) -join "`n"
        }
        default { throw "Bilinmeyen bilgi: $Kind (php | apache | mariadb)" }
    }
}

Export-ModuleMember -Function *
