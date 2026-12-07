#Requires -Version 5.1
# Panele giris. Paneldeki "Paneli aç" düğmesi (phpserver-panel:// bağlantısı), kurulum sonu ve
# "phpserver panel" komutu bu betiği kullanır.
#
# Panel SYSTEM olarak çalıştığı için her istek yetkili olmalıdır. Bu betik yönetici onayıyla (UAC)
# tek kullanımlık bir giriş kodu üretir ve paneli o kodla açar; panel kodu 30 günlük bir oturum
# çerezine çevirir. Bağlantıdan gelen hiçbir değer kullanılmaz.

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

function Show-Box([string]$Text, [string]$Kind = 'Information') {
    [void][System.Windows.Forms.MessageBox]::Show($Text, 'phpserver', 'OK', $Kind)
}

$isAdmin = (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs -WindowStyle Hidden `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    } catch {
        Show-Box "Yönetici izni verilmedi, panel açılamadı.`n`nPanel bilgisayarınızdaki ayarları değiştirebildiği için açılırken bir kez yönetici izni ister. Tekrar deneyip Windows sorduğunda 'Evet' deyin." 'Warning'
    }
    exit
}

try {
    Import-Module (Join-Path $PSScriptRoot '..\core\PhpServer.psm1') -Force -DisableNameChecking
    Open-Panel
} catch {
    Show-Box ("Panel açılamadı:`n`n" + $_.Exception.Message) 'Error'
    exit 1
}
