<?php
// phpMyAdmin ayarlari - phpserver tarafindan uretildi, elle duzenlemeyin
// (kurulum, guncelleme ve veritabani portu/sifresi degisince yeniden yazilir).
// phpMyAdmin sadece bu bilgisayardan acilir; giris otomatiktir (root).
declare(strict_types=1);

$cfg['blowfish_secret'] = {{SECRET}};

$i = 1;
$cfg['Servers'][$i]['host'] = '127.0.0.1';
$cfg['Servers'][$i]['port'] = {{PORT}};
$cfg['Servers'][$i]['auth_type'] = 'config';
$cfg['Servers'][$i]['user'] = 'root';
$cfg['Servers'][$i]['password'] = {{PASSWORD}};
$cfg['Servers'][$i]['AllowNoPassword'] = true;

$cfg['TempDir'] = {{TEMPDIR}};
$cfg['DefaultLang'] = 'tr';
// Yeni surumler "phpserver update" ile kurulur; phpMyAdmin'in kendi uyarisi gereksiz
$cfg['VersionCheck'] = false;
// Ek ozellik deposu (yer imleri, tasarimci) istege bagli: Islemler sekmesinden tek tikla kurulabilir
$cfg['PmaNoRelation_DisableWarning'] = true;
$cfg['SendErrorReports'] = 'never';
