#Requires -Version 5.1
<#
.SYNOPSIS
  phpserver'i sistemden kaldirir: servisler, panel gorevi, PATH ve hosts kayitlari.
.DESCRIPTION
  Parametresiz: sadece sisteme yapilan eklemeler kaldirilir; C:\phpserver klasoru oldugu gibi kalir
                (tekrar install.ps1 calistirilinca kaldigi yerden devam eder).
  -RemoveBinaries : programlar (Apache, PHP, MariaDB...) silinir; veritabanlari (data),
                    ayarlar (config) ve sertifikalar (ssl) KALIR. Tekrar kurulunca geri gelir.
  -RemoveData     : klasor tamamen silinir (TUM VERITABANLARI DAHIL).
  Her durumda phpserver'in yerel sertifika otoritesi Windows guven deposundan cikarilir.
  Proje klasorlerinize (sites kokunuz) hicbir durumda dokunulmaz.
  Setup.exe kaldiricisinin dosyalari (unins*) silinmez; onlari kaldirici kendisi siler.
#>
param(
    [string]$Root = 'C:\phpserver',
    [switch]$RemoveBinaries,
    [switch]$RemoveData
)
$ErrorActionPreference = 'Stop'

# Bir adim basarisiz olsa da digerleri calisir; hatalar %TEMP%\phpserver-uninstall.log dosyasina yazilir
$log = Join-Path $env:TEMP 'phpserver-uninstall.log'
$script:failed = 0
Set-Content -LiteralPath $log -Value "phpserver kaldirma $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -Encoding UTF8
function Invoke-Step([string]$Name, [scriptblock]$Body) {
    try { & $Body }
    catch {
        $script:failed++
        $m = "[$Name] $($_.Exception.Message)"
        Write-Host "  [UYARI] $m" -ForegroundColor Yellow
        Add-Content -LiteralPath $log -Value $m -Encoding UTF8
    }
}

$isAdmin = (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Write-Host 'Yonetici olarak calistirin.' -ForegroundColor Red; exit 1 }

try { Import-Module (Join-Path $Root 'core\PhpServer.psm1') -Force -DisableNameChecking }
catch { Add-Content -LiteralPath $log -Value "Modul yuklenemedi: $($_.Exception.Message)" -Encoding UTF8; Write-Host "HATA: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }

Write-Step 'Servisler'
Invoke-Step 'servis' { try { Stop-Component 'apache' } catch { }; try { Stop-Component 'mariadb' } catch { }; Unregister-Services }

Write-Step 'Panel'
Invoke-Step 'panel' { Unregister-ScheduledTask -TaskName 'phpserver-panel' -Confirm:$false -ErrorAction SilentlyContinue }
Invoke-Step 'mailpit' {
    Stop-ScheduledTask -TaskName 'phpserver-mailpit' -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName 'phpserver-mailpit' -Confirm:$false -ErrorAction SilentlyContinue
}
Invoke-Step 'islemler' {
    Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase) } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
Invoke-Step 'kisayol' { Remove-Item (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\phpserver Panel.url') -Force -ErrorAction SilentlyContinue }
Invoke-Step 'protokol' { Unregister-HostsProtocol }
Invoke-Step 'guvenlik duvari' { Get-NetFirewallRule -Group 'phpserver' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue }
Write-Ok 'Panel gorevi kaldirildi'

Write-Step 'hosts'
Invoke-Step 'hosts' {
    $lines = @(Get-HostsLines | Where-Object { $_ -notmatch '#\s*phpserver\s*$' })
    Save-HostsLines $lines
    Write-Ok 'phpserver kayitlari silindi'
}

Write-Step 'PATH'
Invoke-Step 'PATH' {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $parts = @($machinePath -split ';' | Where-Object { $_ -and -not $_.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase) })
    [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'Machine')
    Write-Ok 'PATH temizlendi'
}

# Her kaldirmada: phpserver'in CA'si guven deposundan cikarilir (anahtar ssl\ca icinde kalsa bile artik
# hicbir sertifikaya guvenilmez). Tekrar kurulunca install.ps1 yeniden ekler.
Write-Step 'Sertifika otoritesi'
Invoke-Step 'CA' { Remove-MkcertTrust; Write-Ok 'Windows guven deposundan cikarildi' }
function Remove-Tree([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    # once junction'lar: PS 5.1'de Remove-Item -Recurse junction hedefine girebilir
    Get-ChildItem -LiteralPath $Path -Recurse -Force -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.LinkType -eq 'Junction' } | ForEach-Object { [IO.Directory]::Delete($_.FullName, $false) }
    for ($i = 0; $i -lt 5; $i++) {
        try { Remove-Item -LiteralPath $Path -Recurse -Force; return }
        catch { Start-Sleep -Milliseconds 800 }   # servis/process kapanirken dosyalar kisa sure kilitli kalabilir
    }
    Write-Warn "Silinemedi: $Path"; $script:failed++; Add-Content -LiteralPath $log -Value "Silinemedi: $Path" -Encoding UTF8
}

if ($RemoveData -or $RemoveBinaries) {
    Set-Location $env:SystemRoot   # not: modulu kaldirma; asagida Write-Step/Write-Warn kullaniliyor
    $keep = @()
    if (-not $RemoveData) { $keep = @('data', 'config', 'ssl') }
    Write-Step "Dosyalar siliniyor: $Root"
    Invoke-Step 'dosyalar' {
        Get-ChildItem -LiteralPath $Root -Force | Where-Object { $keep -notcontains $_.Name -and $_.Name -notlike 'unins*' } |
            ForEach-Object { if ($_.PSIsContainer) { Remove-Tree $_.FullName } else { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } }
    }
    if ($RemoveData) { Write-Ok 'Tum dosyalar silindi' }
    else { Write-Ok "Programlar silindi. Veritabanlari ve ayarlar duruyor: $Root\data, $Root\config" }
} else {
    Write-Host ''
    Write-Host "Kaldirildi. Klasor duruyor: $Root" -ForegroundColor Green
    Write-Host 'Programlari silmek icin -RemoveBinaries, her seyi silmek icin -RemoveData'
}

if ($script:failed) { Write-Host "Bazi adimlar tamamlanamadi. Ayrintilar: $log" -ForegroundColor Yellow; exit 1 }
exit 0
