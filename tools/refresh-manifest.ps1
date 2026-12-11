#Requires -Version 5.1
<#
.SYNOPSIS
  manifest\versions.json dosyasini resmi kaynaklardan gunceller (paket hazirlayan icin).
.DESCRIPTION
  Surum bulma mantigi core\PhpServer.psm1 icindedir (phpserver update de ayni fonksiyonlari kullanir).
  - PHP     : windows.php.net releases.json (NTS x64, SHA256 kaynaktan)
  - MariaDB : downloads.mariadb.org REST API (son 3 LTS seri, SHA256 kaynaktan)
  - Apache  : apachelounge.com + mod_fcgid (SHA256 indirilip hesaplanir)
  - phpMyAdmin : phpmyadmin.net version.json (SHA256 kaynaktan)
  - Mailpit : GitHub son surum (SHA256 GitHub'dan)
  - mkcert  : GitHub son surum (SHA256 indirilip hesaplanir)
  - cacert  : curl.se Mozilla CA paketi (SHA256 kaynaktan)
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\refresh-manifest.ps1
#>
param(
    [string[]]$PhpBranches = @('8.6', '8.5', '8.4'),
    [string]$PhpDefault = '8.5',
    [int]$MariaDbCount = 3,
    [string]$MariaDbDefault = '11.8',
    [string]$Out = (Join-Path $PSScriptRoot '..\manifest\versions.json')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\core\PhpServer.psm1') -Force -DisableNameChecking

Write-Step 'PHP'
$php = @(Get-LatestPhp $PhpBranches)
if ($php.Count -ne $PhpBranches.Count) { throw 'Bazi PHP dallari bulunamadi' }
$php | ForEach-Object { Write-Info "$($_.branch) -> $($_.version)" }

Write-Step 'MariaDB'
$mariadb = @(Get-LatestMariaDb -Count $MariaDbCount)
$mariadb | ForEach-Object { Write-Info "$($_.branch) -> $($_.version)" }
if (-not ($mariadb | Where-Object { $_.branch -eq $MariaDbDefault })) {
    $MariaDbDefault = $mariadb[0].branch
    Write-Warn "Varsayilan MariaDB listede yok, $MariaDbDefault secildi"
}

Write-Step 'Apache (Apache Lounge)'
$apache = Get-LatestApache -ComputeSha
Write-Info "httpd $($apache.version) $($apache.vs), mod_fcgid $($apache.fcgid.version)"

Write-Step 'phpMyAdmin'
$pma = Get-LatestPhpMyAdmin
Write-Info $pma.version

Write-Step 'Mailpit'
$mailpit = Get-LatestMailpit
Write-Info $mailpit.version

Write-Step 'mkcert'
$gh = Get-WebText 'https://api.github.com/repos/FiloSottile/mkcert/releases/latest' | ConvertFrom-Json
$asset = $gh.assets | Where-Object { $_.name -match 'windows-amd64\.exe$' } | Select-Object -First 1
$mkcert = [ordered]@{ version = $gh.tag_name; url = $asset.browser_download_url; sha256 = (Get-RemoteSha256 $asset.browser_download_url) }
Write-Info $gh.tag_name

Write-Step 'CA paketi (curl.se)'
$caSha = ((Get-WebText 'https://curl.se/ca/cacert.pem.sha256').Trim() -split '\s+')[0].ToLower()
if ($caSha -notmatch '^[0-9a-f]{64}$') { throw "cacert SHA256 okunamadi: $caSha" }

$manifest = [ordered]@{
    generated      = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    apache         = $apache
    php            = $php
    phpDefault     = $PhpDefault
    mariadb        = $mariadb
    mariadbDefault = $MariaDbDefault
    phpmyadmin     = $pma
    mailpit        = $mailpit
    mkcert         = $mkcert
    cacert         = [ordered]@{ url = 'https://curl.se/ca/cacert.pem'; sha256 = $caSha }
    vcredist       = [ordered]@{ url = 'https://aka.ms/vc14/vc_redist.x64.exe'; minVersion = '14.50' }
}
Write-JsonFile ([IO.Path]::GetFullPath($Out)) $manifest
Write-Ok "Yazildi: $Out"
