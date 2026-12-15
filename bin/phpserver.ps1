#Requires -Version 5.1
# phpserver komut satiri araci. Kullanim: phpserver help

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }   # panel UTF-8 bekler
Import-Module (Join-Path $PSScriptRoot '..\core\PhpServer.psm1') -Force -DisableNameChecking

function Show-Help {
    @'
phpserver - yerel PHP gelistirme ortami

  phpserver panel                      Yonetim panelini tarayicida ac
  phpserver status                     Durum ozeti
  phpserver version                    Kurulu phpserver surumu
  phpserver start|stop|restart [apache|mariadb|mailpit]
  phpserver doctor                     Sorun tespiti (portlar, config, siteler)
  phpserver rebuild                    Apache yapilandirmasini yeniden uret
  phpserver lan on|off|status          Siteleri yerel agdaki cihazlarla paylas (http://IP:port)
  phpserver lan private                Bu agi 'Ozel' olarak isaretle (paylasim icin gerekli)
  phpserver site lan <ad> on [port]    Siteyi agda paylas (istege bagli port: 1024-65535)
  phpserver site lan <ad> off          Sitenin paylasimini kapat
  phpserver hosts sync                 hosts kayitlarini site listesine gore esitle
  phpserver tld [local]                Alan adi uzantisini goster/degistir (tum siteler)

  phpserver php list                   Kurulu PHP surumleri
  phpserver php use <8.5>              Varsayilan PHP surumunu degistir
  phpserver php ini [8.5]              php.ini dosyasini Not Defteri'nde duzenle (kontrol edilip uygulanir)
  phpserver php available              Kurulabilecek yeni PHP dallari (internet)
  phpserver php install <8.7>          Yeni bir PHP dalini mevcutlarin yanina kur
  phpserver php remove <8.4>           Bir PHP dalini kaldir (kullanilmiyorsa)

  phpserver site list
  phpserver site add <ad> [-path <klasor>] [-php <8.4>] [-docroot <public>]
  phpserver site php <ad> <8.4|default>
  phpserver site remove <ad>

  phpserver db list                    Kurulu MariaDB surumleri
  phpserver db use <11.8>              Aktif MariaDB surumunu degistir
  phpserver db shell                   MariaDB konsolu

  phpserver pma                        phpMyAdmin'i tarayicida ac (https://phpmyadmin.local)
  phpserver pma install                phpMyAdmin'i kur / onar

  phpserver mail                       Mailpit'i (gelen e-postalar) tarayicida ac (https://mail.local)
  phpserver mail install               Mailpit'i kur / onar (SMTP 127.0.0.1:1025)

  phpserver update check               Yeni surum var mi bak (internet)
  phpserver update                     Yeni surumleri kur (eskiler yedek olarak kalir)
  phpserver update rollback <php|mariadb|apache|phpmyadmin|mailpit> [dal]
                                       Bir onceki surume geri don
  phpserver versions                   Kurulu tum surumler (yedekler dahil)

  phpserver xdebug status
  phpserver xdebug on|off [8.5]        Xdebug ac/kapat (varsayilan: varsayilan PHP)

  phpserver apache conf [site]         Apache ayarlarini (genel ya da siteye ozel) Not Defteri'nde duzenle
  phpserver db conf [11.8]             MariaDB ayarlarini (my.custom.ini) duzenle
  phpserver config list                Duzenlenebilir ayar dosyalari
  phpserver config edit <kimlik>       apache | apache-site:<ad> | mariadb:<dal> | php:<dal>
  phpserver config history <kimlik>    Yedekler (her kayitta alinir, son 10 tanesi saklanir)
  phpserver config restore <kimlik> <yedek>
                                       Kaydetmeden once kontrol edilir; hata varsa eski hali korunur.
  phpserver site cert <ad>             Sitenin SSL sertifikasini yeniden uret
  phpserver info php <8.5>|apache|mariadb
                                       PHP bilgisi (php -i), Apache modulleri, MariaDB degiskenleri
'@ | Write-Host
}

# -anahtar deger ve --anahtar deger bicimini ayristirir
function Get-Opts([string[]]$a) {
    $o = @{ _ = @() }
    for ($i = 0; $i -lt $a.Count; $i++) {
        if ($a[$i] -match '^--?([a-z]+)$') {
            $k = $Matches[1]
            if ($i + 1 -lt $a.Count -and $a[$i + 1] -notmatch '^--?[a-z]') { $o[$k] = $a[$i + 1]; $i++ } else { $o[$k] = $true }
        } else { $o._ += $a[$i] }
    }
    $o
}

function Get-Components([string]$which) {
    if (-not $which -or $which -eq 'all') {
        if (Test-MailpitInstalled) { return @('mariadb', 'apache', 'mailpit') }
        return @('mariadb', 'apache')
    }
    if (@('apache', 'mariadb', 'mailpit') -notcontains $which) { throw "Bilinmeyen bilesen: $which (apache | mariadb | mailpit)" }
    @($which)
}

$cmd = if ($args.Count) { [string]$args[0] } else { 'help' }
$sub = if ($args.Count -gt 1) { [string]$args[1] } else { '' }
# @() sart: tek elemanli dizi if ifadesinden duz metin olarak doner, $rest[0] ilk harfi verir
$rest = @(if ($args.Count -gt 2) { $args[2..($args.Count - 1)] | ForEach-Object { [string]$_ } })

try {
    switch ($cmd) {
        { $_ -in 'version', '--version', '-v' } {
            $v = Get-PhpserverVersion
            Write-Host "phpserver $(if ($v) { $v } else { '(surum bilgisi yok)' })"
        }
        'status' {
            $s = Get-StackStatus
            $c = Get-StackConfig
            if ($s.Version) { Write-Host "phpserver: $($s.Version)" }
            Write-Host "Apache   : $($s.Apache)  ($($s.ApacheVersion), port $($c.ports.http)/$($c.ports.https))"
            Write-Host "MariaDB  : $($s.MariaDb)  ($($s.MariaDbActive), port $($c.ports.db))"
            Write-Host "PHP      : varsayilan $($s.PhpDefault)  (kurulu: $($s.PhpInstalled -join ', '))"
            Write-Host "Mod      : $($s.Mode)   Siteler: $($s.Sites)"
            if (Test-PmaInstalled) { Write-Host "phpMyAdmin: $(Get-CurrentVersion 'phpmyadmin' '')  ($(Get-PmaUrl $c))" }
            if (Test-MailpitInstalled) { Write-Host "Mailpit  : $(Get-ComponentState 'mailpit')  ($(Get-CurrentVersion 'mailpit' ''), $(Get-MailUrl $c), SMTP 127.0.0.1:$(Get-SmtpPort $c))" }
        }
        'start' { foreach ($x in Get-Components $sub) { Start-Component $x } }
        'stop' { foreach ($x in Get-Components $sub) { Stop-Component $x } }
        'restart' { foreach ($x in Get-Components $sub) { Stop-Component $x; Start-Component $x } }
        'rebuild' { Update-Apache; Write-Ok 'Yapilandirma yeniden uretildi' }
        'doctor' { if ($sub -eq '-json') { Invoke-DoctorJson } else { Invoke-Doctor } }
        'services' { Get-ServiceDetails | ConvertTo-Json -Depth 4 -Compress }
        'info' {
            if (-not $sub) { throw 'Kullanim: phpserver info php <dal> | apache | mariadb' }
            $b = if ($rest) { $rest[0] } else { (Get-StackConfig).phpDefault }
            Get-ComponentInfo $sub $b | Write-Output
        }
        'config' {
            $usage = 'Kullanim: phpserver config list | edit <kimlik> | history <kimlik> | restore <kimlik> <yedek>'
            switch ($sub) {
                'list' {
                    $ids = @('apache') + @(Get-Sites | ForEach-Object { "apache-site:$($_.name)" }) +
                        @(Get-MariaDbBranches | ForEach-Object { "mariadb:$_" }) + @(Get-PhpBranches | ForEach-Object { "php:$_" })
                    foreach ($i in $ids) { $f = Resolve-ConfigFile $i; Write-Host ("  {0,-28} {1}" -f $i, $f.Path) }
                }
                'edit' { if (-not $rest) { throw $usage }; Edit-ConfigFile $rest[0] }
                'history' {
                    if (-not $rest) { throw $usage }
                    $h = Get-ConfigHistory $rest[0]
                    if (-not $h.Count) { Write-Info 'Yedek yok' }
                    foreach ($f in $h) { Write-Host ("  {0}  {1}  {2,8} bayt" -f $f.Name, $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $f.Length) }
                }
                'restore' { if ($rest.Count -lt 2) { throw $usage }; Restore-ConfigBackup $rest[0] $rest[1] }
                'show' { if (-not $rest) { throw $usage }; Get-ConfigText (Resolve-ConfigFile $rest[0]) | Write-Output }
                # panel kullanir: icerik gecici dosyadan okunur
                'save' {
                    if ($rest.Count -lt 2) { throw 'Kullanim: phpserver config save <kimlik> <dosya>' }
                    Save-ConfigFile $rest[0] ([IO.File]::ReadAllText($rest[1], [Text.Encoding]::UTF8))
                }
                default { throw $usage }
            }
        }
        'apache' {
            if ($sub -ne 'conf') { throw 'Kullanim: phpserver apache conf [site]' }
            if ($rest) { Edit-ConfigFile "apache-site:$($rest[0])" } else { Edit-ConfigFile 'apache' }
        }
        'lan' {
            switch ($sub) {
                'on' { Enable-Lan }
                'off' { Disable-Lan }
                'private' { Set-NetworksPrivate }
                { $_ -in '', 'status' } {
                    $l = Get-LanState (Get-StackConfig)
                    if (-not $l.enabled) { Write-Host 'Yerel ag paylasimi kapali. Acmak icin: phpserver lan on' }
                    else {
                        Write-Host "Yerel ag paylasimi acik (bu bilgisayarin ag adresi: $($l.ip))"
                        foreach ($s in Get-Sites) {
                            if (Test-SiteLanShared $s) { Write-Host "  $($s.domain)  ->  $(Get-SiteLanUrl $s $l.ip)" }
                            else { Write-Host "  $($s.domain)  (paylasilmiyor)" }
                        }
                        foreach ($n in $l.publicNetworks) { Write-Warn "'$($n.name)' agi Genel olarak isaretli; diger cihazlar baglanamaz (phpserver lan private)" }
                    }
                }
                default { throw 'Kullanim: phpserver lan on|off|status|private' }
            }
        }
        'hosts' {
            if ($sub -ne 'sync') { throw 'Kullanim: phpserver hosts sync' }
            Sync-Hosts
        }
        'tld' { if (-not $sub) { Write-Host ".$((Get-StackConfig).tld)" } else { Set-Tld $sub } }
        'json' { Get-StackState | ConvertTo-Json -Depth 8 -Compress }
        'panel' {
            # yonetici terminalinde dogrudan giris koduyla acar; degilse giris sayfasi acilir
            Open-Panel
        }

        'php' {
            switch ($sub) {
                'list' {
                    $c = Get-StackConfig
                    foreach ($b in Get-PhpBranches) {
                        $i = Get-PhpInfo $b
                        $mark = if ($b -eq $c.phpDefault) { '*' } else { ' ' }
                        Write-Host (" {0} {1,-5} {2}" -f $mark, $b, $i.Version)
                    }
                }
                'use' { if (-not $rest) { throw 'Kullanim: phpserver php use <surum>' }; Set-DefaultPhp $rest[0] }
                'available' {
                    $feed = Get-PhpFeed
                    $active = Get-PhpActiveBranches
                    $new = @(Get-PhpNewBranches $feed $active)
                    if ($new.Count) {
                        foreach ($n in $new) {
                            $note = if ($n.newer) { '  (yeni)' } elseif (-not $n.supported) { '  (destegi bitti)' } else { '' }
                            Write-Host ("   {0,-5} {1}{2}" -f $n.branch, $n.version, $note)
                        }
                        Write-Info 'Kurmak icin: phpserver php install <dal>'
                    }
                    else { Write-Ok 'Kurulabilecek yeni PHP dali yok' }
                    if ($active) { foreach ($b in Get-PhpBranches) { if ($active -notcontains $b) { Write-Warn "PHP $b artik desteklenmiyor (guvenlik guncellemesi gelmez)" } } }
                }
                'install' { if (-not $rest) { throw 'Kullanim: phpserver php install <dal>  (ornek: 8.7)' }; Install-PhpBranch $rest[0] }
                'remove' { if (-not $rest) { throw 'Kullanim: phpserver php remove <dal>' }; Remove-PhpBranch $rest[0] }
                'ini' {
                    $b = if ($rest) { $rest[0] } else { (Get-StackConfig).phpDefault }
                    Edit-ConfigFile "php:$b"
                }
                default { Show-Help }
            }
        }

        'site' {
            switch ($sub) {
                'list' {
                    $c = Get-StackConfig
                    $sites = Get-Sites
                    if (-not $sites) { Write-Host 'Henuz site yok. Ekle: phpserver site add <ad>'; break }
                    foreach ($s in $sites) {
                        $php = if ($s.php -eq 'default') { "$($c.phpDefault) (varsayilan)" } else { $s.php }
                        Write-Host ("  {0,-30} PHP {1,-16} {2}" -f "https://$($s.domain)$(Get-HttpsSuffix $c)", $php, $s.docroot)
                    }
                }
                'add' {
                    $o = Get-Opts $rest
                    if (-not $o._) { throw 'Kullanim: phpserver site add <ad> [-path <klasor>] [-php <surum>] [-docroot <alt klasor>]' }
                    $p = @{ Name = $o._[0] }
                    if ($o.path) { $p.Path = $o.path }
                    if ($o.php) { $p.Php = $o.php }
                    if ($o.docroot) { $p.DocRoot = $o.docroot }
                    Add-Site @p
                }
                'php' { if ($rest.Count -lt 2) { throw 'Kullanim: phpserver site php <ad> <surum|default>' }; Set-SitePhp $rest[0] $rest[1] }
                'remove' { if (-not $rest) { throw 'Kullanim: phpserver site remove <ad>' }; Remove-Site $rest[0] }
                'cert' { if (-not $rest) { throw 'Kullanim: phpserver site cert <ad>' }; Update-SiteCert $rest[0] }
                'lan' {
                    $usage = 'Kullanim: phpserver site lan <ad> on [port] | off'
                    if ($rest.Count -lt 2 -or @('on', 'off') -notcontains $rest[1]) { throw $usage }
                    $port = 0
                    if ($rest.Count -ge 3) { if ($rest[2] -notmatch '^\d+$') { throw $usage }; $port = [int]$rest[2] }
                    Set-SiteLan $rest[0] ($rest[1] -eq 'on') $port
                }
                default { Show-Help }
            }
        }

        'db' {
            switch ($sub) {
                'list' {
                    $c = Get-StackConfig
                    foreach ($b in Get-MariaDbBranches) {
                        $v = Split-Path (Get-JunctionTarget (Join-Root 'mariadb' $b)) -Leaf
                        $mark = if ($b -eq $c.mariadbActive) { '*' } else { ' ' }
                        Write-Host (" {0} {1,-5} {2}" -f $mark, $b, $v)
                    }
                }
                'use' { if (-not $rest) { throw 'Kullanim: phpserver db use <surum>' }; Set-ActiveMariaDb $rest[0] }
                'conf' {
                    $b = if ($rest) { $rest[0] } else { (Get-StackConfig).mariadbActive }
                    Edit-ConfigFile "mariadb:$b"
                }
                'shell' {
                    $c = Get-StackConfig
                    $a = @('-uroot', '-h127.0.0.1', "-P$($c.ports.db)")
                    if ($c.dbRootPassword) { $a += "-p$($c.dbRootPassword)" }
                    & (Join-Root 'mariadb' $c.mariadbActive 'bin' 'mariadb.exe') @a
                }
                default { Show-Help }
            }
        }

        'pma' {
            switch ($sub) {
                '' {
                    if (-not (Test-PmaInstalled)) { throw 'phpMyAdmin kurulu degil. Kurmak icin: phpserver pma install' }
                    $u = Get-PmaUrl (Get-StackConfig)
                    Start-Process $u
                    Write-Info $u
                }
                'install' { Install-PhpMyAdminFull }
                default { throw 'Kullanim: phpserver pma [install]' }
            }
        }

        'mail' {
            switch ($sub) {
                '' {
                    if (-not (Test-MailpitInstalled)) { throw 'Mailpit kurulu degil. Kurmak icin: phpserver mail install' }
                    $c = Get-StackConfig
                    $u = Get-MailUrl $c
                    Start-Process $u
                    Write-Info "$u  (SMTP 127.0.0.1:$(Get-SmtpPort $c))"
                }
                'install' { Install-MailpitFull }
                default { throw 'Kullanim: phpserver mail [install]' }
            }
        }

        'update' {
            switch ($sub) {
                'check' {
                    $i = Get-UpdateInfo
                    if (-not $i.items.Count) { Write-Ok 'Her sey guncel' }
                    foreach ($it in $i.items) { Write-Host ("  {0,-10} {1,-5} {2} -> {3}" -f $it.kind, $it.branch, $it.current, $it.latest) }
                    if ($i.items.Count) { Write-Host "`nKurmak icin: phpserver update" }
                }
                'rollback' {
                    if (-not $rest) { throw 'Kullanim: phpserver update rollback <php|mariadb|apache|phpmyadmin|mailpit> [dal]' }
                    $b = if ($rest.Count -gt 1) { $rest[1] } else { '' }
                    Undo-Update $rest[0] $b
                }
                '' { Install-Updates }
                default { Show-Help }
            }
        }

        'versions' {
            $c = Get-StackConfig
            $rows = @()
            $rows += , @('apache', '', (Get-CurrentVersion 'apache' ''), (Get-VersionDirs 'apache' ''))
            foreach ($b in Get-PhpBranches) { $rows += , @('php', $b, (Get-CurrentVersion 'php' $b), (Get-VersionDirs 'php' $b)) }
            foreach ($b in Get-MariaDbBranches) { $rows += , @('mariadb', $b, (Get-CurrentVersion 'mariadb' $b), (Get-VersionDirs 'mariadb' $b)) }
            if (Test-PmaInstalled) { $rows += , @('phpmyadmin', '', (Get-CurrentVersion 'phpmyadmin' ''), (Get-VersionDirs 'phpmyadmin' '')) }
            if (Test-MailpitInstalled) { $rows += , @('mailpit', '', (Get-CurrentVersion 'mailpit' ''), (Get-VersionDirs 'mailpit' '')) }
            foreach ($r in $rows) {
                $others = @($r[3] | Where-Object { $_ -ne $r[2] })
                $bak = if ($others) { "  (yedek: $($others -join ', '))" } else { '' }
                Write-Host ("  {0,-10} {1,-5} {2}{3}" -f $r[0], $r[1], $r[2], $bak)
            }
            foreach ($b in Get-PhpBranches) {
                $xv = Get-XdebugVersion $b
                if ($xv) { Write-Host ("  {0,-10} {1,-5} {2}  ({3})" -f 'xdebug', $b, $xv, $(if (Test-XdebugEnabled $b) { 'acik' } else { 'kapali' })) }
            }
        }

        'xdebug' {
            $b = if ($rest) { $rest[0] } else { (Get-StackConfig).phpDefault }
            switch ($sub) {
                'on' { Enable-Xdebug $b }
                'off' { Disable-Xdebug $b }
                'status' {
                    foreach ($x in Get-PhpBranches) {
                        $st = if (Test-XdebugEnabled $x) { "ACIK (Xdebug $(Get-XdebugVersion $x))" } else { 'kapali' }
                        Write-Host ("  PHP {0,-5} {1}" -f $x, $st)
                    }
                }
                default { Show-Help }
            }
        }

        default { Show-Help }
    }
} catch {
    Write-Host "HATA: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
