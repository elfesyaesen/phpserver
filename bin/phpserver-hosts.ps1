#Requires -Version 5.1
# Paneldeki "Yonetici izni ver" dugmesi (phpserver:// baglantisi) bu betigi kullanicinin oturumunda calistirir.
# Panel arka planda SYSTEM olarak calisir; antivirus hosts degisikligi icin soru sormak isterse orada
# soracak kimse yoktur ve istek reddedilir. Burada kullanici UAC ile onay verir, hosts kendi oturumunda yazilir.
#
# Guvenlik: baglantidan gelen hicbir deger kullanilmaz (komut satirinda %1 yok). Tek ve sabit bir is yapar:
# hosts dosyasindaki phpserver kayitlarini config\sites listesine gore esitler.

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
        Show-Box "Yönetici izni verilmedi, site adresleri etkinleştirilemedi.`n`nPanelde 'Yönetici izni ver' düğmesine tekrar basıp Windows sorduğunda 'Evet' deyin." 'Warning'
    }
    exit
}

try {
    Import-Module (Join-Path $PSScriptRoot '..\core\PhpServer.psm1') -Force -DisableNameChecking
    Sync-Hosts | Out-Null
    Show-Box "Site adresleri etkinleştirildi.`n`nPanele dönebilirsiniz."
} catch {
    Show-Box ("Site adresleri etkinleştirilemedi:`n`n" + $_.Exception.Message + "`n`nAntivirüs programınız bir uyarı gösterdiyse 'İzin ver' deyip panelde düğmeye tekrar basın.") 'Error'
    exit 1
}
