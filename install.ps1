#Requires -Version 5.1
<#
.SYNOPSIS
  phpserver kurulumu: Apache + PHP (8.6/8.5/8.4) + MariaDB (son 3 LTS) + mkcert.
.DESCRIPTION
  Paketi -Root klasorune kopyalar, manifest\versions.json'daki surumleri indirir
  (SHA256 dogrulamali; downloads\ klasorunde varsa tekrar indirmez), yapilandirir
  ve servisleri baslatir. Tekrar calistirmak guvenlidir: var olan veri ve ayarlar korunur.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File install.ps1
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File install.ps1 -HttpPort 8080 -HttpsPort 8443 -DbPort 3307 -Mode process
#>
param(
    [string]$Root = 'C:\phpserver',
    [int]$HttpPort = 80,
    [int]$HttpsPort = 443,
    [int]$DbPort = 3306,
    [string]$SitesRoot = 'C:\public_html',
    [ValidateSet('service', 'process')][string]$Mode = 'service',
    [ValidateSet('local', 'all')][string]$Listen = 'local',
    [string]$Tld = 'local',
    [switch]$NoPath,
    [switch]$NoStart
)

$ErrorActionPreference = 'Stop'
$pkg = $PSScriptRoot
$started = Get-Date

# Hata olursa tek satir "HATA: ..." yaz ve 1 ile cik (Setup.exe bu satiri kullaniciya gosterir)
trap {
    Write-Host "HATA: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

function Say([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }

$isAdmin = (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "Kurulum yonetici yetkisi gerektirir. PowerShell'i 'Yonetici olarak calistir' ile acip tekrar deneyin." -ForegroundColor Red
    exit 1
}

# 1) Paket dosyalarini kopyala
$Root = [IO.Path]::GetFullPath($Root)
Say "Paket dosyalari: $Root"
New-Item -ItemType Directory -Force $Root | Out-Null
if ($pkg.TrimEnd('\') -ne $Root.TrimEnd('\')) {
    foreach ($d in 'bin', 'core', 'templates', 'manifest', 'tools', 'www', 'panel') {
        $src = Join-Path $pkg $d
        if (Test-Path $src) {
            New-Item -ItemType Directory -Force (Join-Path $Root $d) | Out-Null
            Copy-Item -Path (Join-Path $src '*') -Destination (Join-Path $Root $d) -Recurse -Force
        }
    }
    # cevrimdisi paket: hazir indirmeler varsa kullan
    $pkgDl = Join-Path $pkg 'downloads'
    if (Test-Path $pkgDl) {
        New-Item -ItemType Directory -Force (Join-Path $Root 'downloads') | Out-Null
        Copy-Item -Path (Join-Path $pkgDl '*') -Destination (Join-Path $Root 'downloads') -Force
    }
    foreach ($f in 'install.ps1', 'uninstall.ps1', 'README.md', 'phpserver.ico', 'VERSION', 'LICENSE') {
        if (Test-Path (Join-Path $pkg $f)) { Copy-Item (Join-Path $pkg $f) $Root -Force }
    }
}

Import-Module (Join-Path $Root 'core\PhpServer.psm1') -Force -DisableNameChecking
$manifest = Get-Manifest

# 2) Yapilandirma (varsa korunur, parametreler uygulanir)
Say 'Yapilandirma'
foreach ($d in 'config\sites', 'downloads', 'generated', 'logs', 'ssl', 'tmp', 'data\mariadb') { New-Dir (Join-Root $d) }
$cfgPath = Join-Root 'config' 'stack.json'
$cfg = Read-JsonFile $cfgPath
if (-not $cfg) {
    $cfg = [pscustomobject]@{
        version        = 1
        mode           = $Mode
        listen         = $Listen
        tld            = $Tld
        sitesRoot      = $SitesRoot
        ports          = [pscustomobject]@{ http = $HttpPort; https = $HttpsPort; db = $DbPort }
        phpDefault     = $manifest.phpDefault
        mariadbActive  = $manifest.mariadbDefault
        dbRootPassword = ''
    }
} else {
    Write-Info 'Mevcut config\stack.json bulundu, korunuyor'
    if ($PSBoundParameters.ContainsKey('Mode')) { $cfg.mode = $Mode }
    if ($PSBoundParameters.ContainsKey('Listen')) { $cfg.listen = $Listen }
    if ($PSBoundParameters.ContainsKey('Tld')) { $cfg.tld = $Tld }
    if ($PSBoundParameters.ContainsKey('SitesRoot')) { $cfg.sitesRoot = $SitesRoot }
    if ($PSBoundParameters.ContainsKey('HttpPort')) { $cfg.ports.http = $HttpPort }
    if ($PSBoundParameters.ContainsKey('HttpsPort')) { $cfg.ports.https = $HttpsPort }
    if ($PSBoundParameters.ContainsKey('DbPort')) { $cfg.ports.db = $DbPort }
}
Save-StackConfig $cfg
New-Dir $cfg.sitesRoot
# Panel ve servisler SYSTEM olarak calisir: kurulum klasorune sadece yoneticiler yazabilsin
Protect-InstallAcl
Write-Ok 'Klasor izinleri ayarlandi (sadece yoneticiler degistirebilir)'

# 3) Port kontrolu (erken uyar)
foreach ($p in $cfg.ports.http, $cfg.ports.https, $cfg.ports.db) {
    if (-not (Test-PortAvailable ([int]$p))) {
        $o = Get-PortOwner ([int]$p)
        throw "Port $p kullanimda: $($o.Name) (PID $($o.Pid)). O programi kapatin ya da farkli port verin (ornek: -HttpPort 8080 -HttpsPort 8443 -DbPort 3307)."
    }
}

# hosts yazilamazsa kurulum devam eder ama site eklerken sorun cikar: simdiden uyar
$hostsProblem = Test-HostsWritable
if ($hostsProblem) { Write-Warn $hostsProblem }

# 4) Bilesenler
Say 'Visual C++ runtime'
Install-VcRedist $manifest

Say 'SSL (mkcert)'
# phpserver'in kendi CA'si: kullanicinin kisisel mkcert'inden bagimsiz, kaldirinca temizce silinir
if (-not ($cfg.PSObject.Properties.Name -contains 'caRoot') -or -not $cfg.caRoot) {
    $cfg | Add-Member -NotePropertyName caRoot -NotePropertyValue (Join-Root 'ssl' 'ca') -Force
    Save-StackConfig $cfg
}
Install-Mkcert $manifest
if (-not ($cfg.ports.PSObject.Properties.Name -contains 'panel')) {
    $cfg.ports | Add-Member -NotePropertyName panel -NotePropertyValue 7070 -Force
    Save-StackConfig $cfg
}
Update-CaBundle $manifest
New-Cert 'localhost' @('localhost', '127.0.0.1', '::1')

Say 'Apache'
Install-Apache $manifest

Say 'PHP'
foreach ($e in $manifest.php) { Install-Php $e }
Set-CliPhp $cfg.phpDefault

Say 'MariaDB'
foreach ($e in $manifest.mariadb) { Install-MariaDb $e }

Say 'phpMyAdmin'
Install-PhpMyAdmin $manifest.phpmyadmin

Say 'Mailpit'
Install-Mailpit $manifest.mailpit

# 5) Apache yapilandirmasi
Say 'Apache yapilandirmasi'
Build-ApacheConfig
Test-ApacheConfig | Out-Null
if (Test-LanEnabled $cfg) { Update-LanFirewall }
Write-Ok 'httpd -t basarili'

# phpMyAdmin ve (yeniden kurulumda) mevcut sitelerin hosts kayitlari
try { Sync-Hosts } catch { Write-Warn "hosts guncellenemedi; paneldeki 'Yonetici izni ver' dugmesiyle tamamlayabilirsiniz. ($($_.Exception.Message))" }

# 6) Servisler
if ($cfg.mode -eq 'service') {
    Say 'Windows servisleri'
    Register-ApacheService
    Register-MariaDbService
    Write-Ok 'phpserver-apache, phpserver-mariadb kaydedildi (otomatik baslar)'
}

# 7) PATH
if (-not $NoPath) {
    Say 'PATH'
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $add = @((Join-Root 'bin'), (Join-Root 'php' 'default'))
    $parts = @($machinePath -split ';' | Where-Object { $_ })
    $changed = $false
    foreach ($a in $add) { if ($parts -notcontains $a) { $parts += $a; $changed = $true } }
    if ($changed) {
        [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'Machine')
        Write-Ok "PATH'e eklendi: $($add -join ', ') (yeni terminallerde gecerli)"
    } else { Write-Ok 'PATH zaten guncel' }
    $other = Get-Command php.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike "$Root*" } | Select-Object -First 1
    if ($other) { Write-Warn "PATH'te baska bir php once geliyor: $($other.Source). 'php' komutu onu calistirir." }
}

# 8) Baslat
if (-not $NoStart) {
    Say 'Baslatiliyor'
    # Guncellemede calisan servisler eski program/ayarla calisiyor olabilir: yeniden baslat
    foreach ($comp in 'mariadb', 'apache') {
        if ((Get-ComponentState $comp) -eq 'calisiyor') { Stop-Component $comp }
        Start-Component $comp
    }
    # Mailpit istege bagli: portu doluysa (baska bir mail araci) kurulum durmaz, uyarilir
    try {
        if ((Get-ComponentState 'mailpit') -eq 'calisiyor') { Stop-Component 'mailpit' }
        Start-Component 'mailpit'
    } catch { Write-Warn "Mailpit baslatilamadi: $($_.Exception.Message) Sorunu giderince: phpserver start mailpit" }
}

Say 'Panel'
Register-Panel

$c = Get-StackConfig
$dur =[int]((Get-Date) - $started).TotalSeconds
Write-Host ''
Write-Host "phpserver kuruldu ($dur sn)." -ForegroundColor Green
Write-Host "  Panel       : http://127.0.0.1:$($c.ports.panel)/   (Baslat menusu > phpserver Panel)"
Write-Host "  Karsilama   : https://localhost$(Get-HttpsSuffix $c)/"
Write-Host "  Varsayilan PHP : $($c.phpDefault)   (kurulu: $((Get-PhpBranches) -join ', '))"
Write-Host "  MariaDB     : $($c.mariadbActive) -> 127.0.0.1:$($c.ports.db), kullanici root, sifre bos"
Write-Host "  phpMyAdmin  : $(Get-PmaUrl $c)"
Write-Host "  E-posta     : $(Get-MailUrl $c)   (Mailpit, SMTP 127.0.0.1:$(Get-SmtpPort $c))"
Write-Host "  Yeni site   : phpserver site add projem   ->  https://projem.$($c.tld)$(Get-HttpsSuffix $c)/"
Write-Host "  Yardim      : phpserver help"
