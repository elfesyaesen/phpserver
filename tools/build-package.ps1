#Requires -Version 5.1
<#
.SYNOPSIS
  Ekibe dagitilacak phpserver paketini uretir: zip ya da (-Installer) tek dosya Setup.exe.
.DESCRIPTION
  -Offline: manifest'teki tum indirmeleri (Apache, PHP, MariaDB, mkcert, CA) pakete koyar.
            Kurulum internetsiz ve hizli olur; ekipte herkes birebir ayni dosyalari kullanir.
  Paket dosyalari: bin, core, panel, templates, manifest, tools, www, install.ps1, uninstall.ps1, README.md
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\build-package.ps1 -Installer   # dist\phpserver-setup-<tarih>.exe
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\build-package.ps1 -Offline
#>
param(
    [switch]$Offline,
    [switch]$Installer,
    [string]$Version,   # varsayilan: bugunun tarihi (ayni gun ikinci surum icin ornek: 2026.12.06.2)
    [string]$OutDir = (Join-Path $PSScriptRoot '..\dist')
)
$ErrorActionPreference = 'Stop'
if ($Installer) { $Offline = $true }   # Setup.exe her zaman indirmeleri icerir
Import-Module (Join-Path $PSScriptRoot '..\core\PhpServer.psm1') -Force -DisableNameChecking
$src = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$manifest = Get-Content (Join-Path $src 'manifest\versions.json') -Raw | ConvertFrom-Json
$stamp = if ($Version) { $Version } else { Get-Date -Format 'yyyy.MM.dd' }
if ($stamp -notmatch '^\d{4}\.\d{2}\.\d{2}(\.\d+)?$') { throw "Gecersiz surum: $stamp (ornek: 2026.12.06 ya da 2026.12.06.2)" }
$name = "phpserver-$stamp" + $(if ($Offline) { '-offline' } else { '' })
$stage = Join-Path $env:TEMP $name
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force $stage | Out-Null

foreach ($d in 'bin', 'core', 'panel', 'templates', 'manifest', 'tools', 'www', 'www-lan') {
    Copy-Item (Join-Path $src $d) $stage -Recurse
}
Remove-Item (Join-Path $stage 'tools\mkcert.exe') -Force -ErrorAction SilentlyContinue
foreach ($f in 'install.ps1', 'uninstall.ps1', 'README.md', 'phpserver.ico') { Copy-Item (Join-Path $src $f) $stage }

if ($Offline) {
    Write-Host '==> Indirmeler pakete ekleniyor' -ForegroundColor Cyan
    $dl = Join-Path $stage 'downloads'
    New-Item -ItemType Directory -Force $dl | Out-Null
    $items = @()
    $items += [pscustomobject]@{ urls = @($manifest.apache.url); sha = $manifest.apache.sha256 }
    $items += [pscustomobject]@{ urls = @($manifest.apache.fcgid.url); sha = $manifest.apache.fcgid.sha256 }
    foreach ($p in $manifest.php) { $items += [pscustomobject]@{ urls = @($p.url, $p.url2); sha = $p.sha256 } }
    foreach ($m in $manifest.mariadb) { $items += [pscustomobject]@{ urls = @($m.url, $m.url2); sha = $m.sha256 } }
    $items += [pscustomobject]@{ urls = @($manifest.cacert.url); sha = $manifest.cacert.sha256 }
    $items += [pscustomobject]@{ urls = @($manifest.mkcert.url); sha = $manifest.mkcert.sha256; dest = 'tools\mkcert.exe'; name = 'mkcert.exe' }
    # Paketleyicinin kendi onbellegi (cache\). Bossa kurulu bir phpserver'in downloads\ klasorunden doldurulur.
    $cache = Join-Path $src 'cache'
    New-Item -ItemType Directory -Force $cache | Out-Null
    $seeds = @(Get-ChildItem 'C:\phpserver*' -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'downloads'; Join-Path $_.FullName 'tools' })
    foreach ($i in $items) {
        $file = if ($i.PSObject.Properties.Name -contains 'name') { $i.name } else { Split-Path $i.urls[0] -Leaf }
        $cached = Join-Path $cache $file
        if (-not (Test-Path $cached)) {
            foreach ($s in $seeds) {
                $c = Join-Path $s $file
                if ((Test-Path $c) -and (Get-FileSha256 $c) -eq $i.sha) { Copy-Item $c $cached; break }
            }
        }
        Invoke-Download @($i.urls | Where-Object { $_ }) $cached $i.sha
        $rel = if ($i.PSObject.Properties.Name -contains 'dest') { $i.dest } else { "downloads\$file" }
        Copy-Item $cached (Join-Path $stage $rel)
    }
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = [IO.Path]::GetFullPath($OutDir)

if ($Installer) {
    $iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $iscc) { throw 'Inno Setup 6 bulunamadi. Kurmak icin: winget install JRSoftware.InnoSetup' }
    Write-Host '==> Setup.exe derleniyor (Inno Setup)' -ForegroundColor Cyan
    $iss = Join-Path $src 'installer\phpserver.iss'
    & $iscc /Q "/DSourceDir=$stage" "/DAppVersion=$stamp" "/O$OutDir" $iss
    if ($LASTEXITCODE -ne 0) { throw "Inno Setup derlemesi basarisiz (kod $LASTEXITCODE)" }
    Remove-Item $stage -Recurse -Force
    $exe = Join-Path $OutDir "phpserver-setup-$stamp.exe"
    $mb = [math]::Round((Get-Item $exe).Length / 1MB, 1)
    Write-Host "==> $exe ($mb MB)" -ForegroundColor Green
    return
}

$zip = Join-Path ([IO.Path]::GetFullPath($OutDir)) "$name.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
# Not: PS 5.1'deki CreateFromDirectory girdi adlarinda '\' kullanir (7-Zip vb. bozuk acar); '/' ile elle yaziyoruz.
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($f in Get-ChildItem $stage -Recurse -File) {
        $rel = $name + '/' + $f.FullName.Substring($stage.Length + 1).Replace('\', '/')
        $level = if ($f.Extension -eq '.zip') { [IO.Compression.CompressionLevel]::NoCompression } else { [IO.Compression.CompressionLevel]::Optimal }
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $f.FullName, $rel, $level) | Out-Null
    }
} finally { $archive.Dispose() }
Remove-Item $stage -Recurse -Force
$mb = [math]::Round((Get-Item $zip).Length / 1MB, 1)
Write-Host "==> $zip ($mb MB)" -ForegroundColor Green
