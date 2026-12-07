#Requires -Version 5.1
# Setup.exe kurulumdan once calistirir: gerekli portlari baska bir program kullaniyor mu?
# Cikti: her satir "PORT|PROGRAM|IPUCU"; port bos ise hic satir yok. Cikis kodu: 0 bos, 1 dolu,
# 2 kontrol yapilamadi (Setup bu durumda kurulumu engellemez; install.ps1 de portlari kontrol eder).
param([string]$Root = 'C:\phpserver')

trap { exit 2 }
$ErrorActionPreference = 'Stop'

# Guncellemede kullanicinin sectigi portlar (ornek -HttpPort 8080) gecerlidir
$ports = @(80, 443, 3306, 7070)
$cfgFile = Join-Path $Root 'config\stack.json'
if (Test-Path -LiteralPath $cfgFile) {
    try {
        $c = [IO.File]::ReadAllText($cfgFile) | ConvertFrom-Json
        $ports = @([int]$c.ports.http, [int]$c.ports.https, [int]$c.ports.db)
        if ($c.ports.PSObject.Properties.Name -contains 'panel') { $ports += [int]$c.ports.panel } else { $ports += 7070 }
    } catch { }
}

$busy = @()
foreach ($p in $ports) {
    $conn = Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $conn) { continue }
    $proc = Get-Process -Id $conn.OwningProcess -ErrorAction SilentlyContinue
    $path = $null
    try { $path = $proc.Path } catch { }
    # phpserver'in kendisi (yeniden kurulum/guncelleme) sorun degil
    if ($path -and $path.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase)) { continue }

    $name = if ($proc) { $proc.ProcessName } else { '?' }
    $hint = 'Bu programi kapatin.'
    if ($conn.OwningProcess -eq 4) {
        $name = 'Windows (IIS / HTTP.sys)'
        $hint = 'IIS ya da "World Wide Web Yayimlama Hizmeti" acik olabilir. Hizmetler (services.msc) icinden durdurun.'
    } elseif ($path -match 'xampp') {
        $hint = 'XAMPP Control Panel''den Apache ve MySQL''i durdurun (Stop).'
    } elseif ($path -match 'wamp') {
        $hint = 'WampServer''i sag alttaki simgesinden kapatin (Exit).'
    } elseif ($path -match 'laragon') {
        $hint = 'Laragon''u kapatin (Stop All).'
    } elseif ($name -match '^(mysqld|mariadbd)$') {
        $hint = 'Bilgisayarda baska bir MySQL/MariaDB calisiyor. Hizmetler (services.msc) icinden durdurun.'
    } elseif ($name -match '^(httpd|nginx)$') {
        $hint = 'Bilgisayarda baska bir web sunucusu calisiyor. Kapatin ya da hizmetini durdurun.'
    } elseif ($name -match 'skype') {
        $hint = 'Skype''i kapatin.'
    }
    $busy += "$p|$name|$hint"
}
$busy | ForEach-Object { Write-Output $_ }
if ($busy.Count) { exit 1 } else { exit 0 }
