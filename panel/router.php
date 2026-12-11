<?php
/**
 * phpserver paneli
 * Calistirma: php -n -S 127.0.0.1:7070 -t panel panel/router.php   (Gorev Zamanlayici, SYSTEM)
 * Tum islemler bin\phpserver.ps1 uzerinden yapilir; panelin kendi is mantigi yoktur.
 *
 * Guvenlik:
 *  - Sadece 127.0.0.1 dinlenir; Host basligi kontrol edilir (DNS rebinding'e karsi).
 *  - Giris: bin\phpserver-panel.ps1 yonetici onayiyla (UAC) tek kullanimlik bir kod uretir
 *    (config\panel-login, sadece Administrators/SYSTEM). /login?c=KOD bu kodu bir kez kabul eder ve
 *    30 gunluk oturum cerezi verir (HttpOnly, SameSite=Strict). Sayfada hicbir gizli bilgi yoktur;
 *    oturumu olmayan istemci (yerel baska bir kullanici/program dahil) sadece giris sayfasini gorur.
 *  - API ayrica X-Phpserver basligi ister (CSRF'e karsi ikinci kat).
 */
declare(strict_types=1);

// Not: dosya duzeyindeki const'lar calisma aninda tanimlanir; exit'ten once olmalilar.
const ROOT = __DIR__ . '/..';
// D bayragi: $ sondaki satir sonunu kabul etmesin ("8.4\n" gecersiz)
const RE_BRANCH = '/^\d+\.\d+$/D';
const RE_BRANCH_OR_DEFAULT = '/^(\d+\.\d+|default)$/D';
const RE_NAME = '/^[a-z0-9]([a-z0-9-]*[a-z0-9])?$/D';
const RE_TARGET = '/^(apache|mariadb|mailpit|all)$/D';
const COOKIE = 'phpserver_session';
const SESSION_TTL = 30 * 86400;
const LOGIN_TTL = 120;

ini_set('display_errors', '0');

$port = (int) ($_SERVER['SERVER_PORT'] ?? 7070);
$host = strtolower($_SERVER['HTTP_HOST'] ?? '');
if (!in_array($host, ["127.0.0.1:$port", "localhost:$port"], true)) {
    http_response_code(403);
    exit('Forbidden');
}

$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '/';

// Sekme simgesi: phpserver.ico (kurulum klasorunde)
if ($path === '/favicon.ico') {
    $ico = ROOT . '/phpserver.ico';
    if (!is_file($ico)) {
        http_response_code(404);
        exit;
    }
    header('Content-Type: image/x-icon');
    header('Cache-Control: public, max-age=86400');
    header('X-Content-Type-Options: nosniff');
    readfile($ico);
    exit;
}

// Panelle gelen font (gizli bilgi degil; giris sayfasi da kullanir). Sadece bu dosya sunulur.
if ($path === '/assets/InterVariable.woff2') {
    header('Content-Type: font/woff2');
    header('Cache-Control: public, max-age=31536000, immutable');
    header('X-Content-Type-Options: nosniff');
    readfile(__DIR__ . '/assets/InterVariable.woff2');
    exit;
}

header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: no-referrer');

if ($path === '/login') {
    login((string) ($_GET['c'] ?? ''));
    exit;
}

$authed = session_ok();

if ($path === '/api') {
    header('Content-Type: application/json; charset=utf-8');
    if ($_SERVER['REQUEST_METHOD'] !== 'POST' || ($_SERVER['HTTP_X_PHPSERVER'] ?? '') !== '1') {
        http_response_code(403);
        echo json_encode(['ok' => false, 'output' => 'Yetkisiz istek']);
        exit;
    }
    if (!$authed) {
        http_response_code(401);
        echo json_encode(['ok' => false, 'auth' => true, 'output' => 'Oturum yok ya da süresi doldu']);
        exit;
    }
    $in = json_decode((string) file_get_contents('php://input'), true) ?: [];
    try {
        echo json_encode(api((string) ($in['action'] ?? ''), $in), JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    } catch (InvalidArgumentException $e) {
        http_response_code(400);
        echo json_encode(['ok' => false, 'output' => $e->getMessage()], JSON_UNESCAPED_UNICODE);
    } catch (Throwable $e) {
        http_response_code(500);
        echo json_encode(['ok' => false, 'output' => 'Panel hatasi: ' . $e->getMessage()], JSON_UNESCAPED_UNICODE);
    }
    exit;
}

if ($path !== '/') {
    http_response_code(404);
    exit('Not found');
}

header('Content-Type: text/html; charset=utf-8');
header("Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; img-src 'self' data:; font-src 'self'; frame-ancestors 'none'; form-action 'none'");
if ($authed) {
    render_page();
} else {
    render_login();
}
exit;

// ---------------------------------------------------------------- oturum

function session_dir(): string
{
    return ROOT . '/config/panel-sessions';
}

function session_ok(): bool
{
    $id = (string) ($_COOKIE[COOKIE] ?? '');
    if (!preg_match('/^[a-f0-9]{64}$/D', $id)) {
        return false;
    }
    $f = session_dir() . '/' . hash('sha256', $id);
    clearstatcache(true, $f);
    if (!is_file($f)) {
        return false;
    }
    if (time() - (int) filemtime($f) > SESSION_TTL) {
        @unlink($f);
        return false;
    }
    return true;
}

function login(string $code): void
{
    header('Content-Type: text/html; charset=utf-8');
    header("Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; font-src 'self'; frame-ancestors 'none'; form-action 'none'");
    if (!preg_match('/^[a-f0-9]{64}$/D', $code)) {
        render_login('Giriş bağlantısı geçersiz.');
        return;
    }
    $f = ROOT . '/config/panel-login/' . $code;
    clearstatcache(true, $f);
    // tek kullanimlik: once silinir, sonra kontrol edilir (ayni kod ikinci kez kullanilamaz)
    $ok = is_file($f) && (time() - (int) filemtime($f)) <= LOGIN_TTL;
    if (is_file($f) && !@unlink($f)) {
        $ok = false;
    }
    if (!$ok) {
        render_login('Giriş bağlantısının süresi doldu. Aşağıdaki düğmeyle tekrar açın.');
        return;
    }
    $dir = session_dir();
    if (!is_dir($dir)) {
        @mkdir($dir, 0700, true);
    }
    // suresi gecmis oturumlari temizle
    foreach ((array) glob($dir . '/*') as $old) {
        if (is_file($old) && time() - (int) filemtime($old) > SESSION_TTL) {
            @unlink($old);
        }
    }
    $id = bin2hex(random_bytes(32));
    if (file_put_contents($dir . '/' . hash('sha256', $id), '') === false) {
        render_login('Oturum oluşturulamadı (config\\panel-sessions yazılamıyor).');
        return;
    }
    setcookie(COOKIE, $id, ['expires' => time() + SESSION_TTL, 'path' => '/', 'httponly' => true, 'samesite' => 'Strict']);
    header('Location: /', true, 303);
}

function logout(): void
{
    $id = (string) ($_COOKIE[COOKIE] ?? '');
    if (preg_match('/^[a-f0-9]{64}$/D', $id)) {
        @unlink(session_dir() . '/' . hash('sha256', $id));
    }
    setcookie(COOKIE, '', ['expires' => 1, 'path' => '/', 'httponly' => true, 'samesite' => 'Strict']);
}

// ---------------------------------------------------------------- API

function ps(array $args): array
{
    $cmd = array_merge(
        ['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', realpath(ROOT . '/bin/phpserver.ps1')],
        $args
    );
    $proc = proc_open($cmd, [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['redirect', 1]], $pipes, realpath(ROOT), null, ['bypass_shell' => true]);
    if (!is_resource($proc)) {
        return ['ok' => false, 'output' => 'powershell baslatilamadi'];
    }
    fclose($pipes[0]);
    $out = stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    $code = proc_close($proc);
    $out = trim((string) $out);
    if (!mb_check_encoding_safe($out)) {
        $out = utf8_from_oem($out);
    }
    return ['ok' => $code === 0, 'output' => $out];
}

function mb_check_encoding_safe(string $s): bool
{
    return (bool) preg_match('//u', $s);
}

// powershell ciktisi OEM kod sayfasinda (857) gelebilir; ASCII disini temizle
function utf8_from_oem(string $s): string
{
    return preg_replace('/[\x80-\xFF]/', '?', $s);
}

function need_port(array $in): int
{
    $p = filter_var($in['port'] ?? null, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1024, 'max_range' => 65535]]);
    if ($p === false) {
        throw new InvalidArgumentException('Port 1024 ile 65535 arasinda bir sayi olmali (ornek: 8001)');
    }
    return $p;
}

function need(array $in, string $key, string $pattern, string $label): string
{
    $v = (string) ($in[$key] ?? '');
    if (!preg_match($pattern, $v)) {
        throw new InvalidArgumentException("Gecersiz $label: $v");
    }
    return $v;
}

function api(string $action, array $in): array
{
    switch ($action) {
        case 'logout':
            logout();
            return ['ok' => true, 'output' => 'Oturum kapatıldı'];

        case 'state':
            $r = ps(['json']);
            if (!$r['ok']) {
                return $r;
            }
            $start = strpos($r['output'], '{');
            $state = json_decode(substr($r['output'], $start === false ? 0 : $start), true);
            return $state ? ['ok' => true, 'state' => $state] : ['ok' => false, 'output' => $r['output']];

        case 'service':
            $cmd = need($in, 'cmd', '/^(start|stop|restart)$/', 'komut');
            return ps([$cmd, need($in, 'target', RE_TARGET, 'bilesen')]);

        case 'php-install':
            return ps(['php', 'install', need($in, 'branch', RE_BRANCH, 'surum')]);

        case 'php-remove':
            return ps(['php', 'remove', need($in, 'branch', RE_BRANCH, 'surum')]);

        case 'php-default':
            return ps(['php', 'use', need($in, 'branch', RE_BRANCH, 'surum')]);

        case 'site-php':
            return ps(['site', 'php', need($in, 'name', RE_NAME, 'site adi'), need($in, 'branch', RE_BRANCH_OR_DEFAULT, 'surum')]);

        case 'site-add':
            $args = ['site', 'add', need($in, 'name', RE_NAME, 'site adi')];
            $p = trim((string) ($in['path'] ?? ''));
            if ($p !== '') {
                if (!preg_match('/^[A-Za-z]:\\\\[^"<>|?*\r\n]*$/D', $p)) {
                    throw new InvalidArgumentException('Klasor tam yol olmali (ornek C:\\public_html\\projem)');
                }
                array_push($args, '-path', $p);
            }
            $php = (string) ($in['php'] ?? 'default');
            array_push($args, '-php', need(['v' => $php], 'v', RE_BRANCH_OR_DEFAULT, 'surum'));
            $d = trim((string) ($in['docroot'] ?? ''));
            if ($d !== '') {
                // proje klasorune gore goreli yol (ornek: public, web/public); "-" ile baslayamaz
                if (!preg_match('/^[A-Za-z0-9_.\\\\\/-]+$/D', $d) || str_contains($d, '..') || $d[0] === '-') {
                    throw new InvalidArgumentException('Gecersiz belge koku');
                }
                array_push($args, '-docroot', $d);
            }
            return ps($args);

        case 'site-remove':
            return ps(['site', 'remove', need($in, 'name', RE_NAME, 'site adi')]);

        case 'db-use':
            return ps(['db', 'use', need($in, 'branch', RE_BRANCH, 'surum')]);

        case 'lan':
            return ps(['lan', empty($in['on']) ? 'off' : 'on']);

        case 'lan-private':
            return ps(['lan', 'private']);

        case 'site-lan':
            $args = ['site', 'lan', need($in, 'name', RE_NAME, 'site adi'), empty($in['shared']) ? 'off' : 'on'];
            if (($in['port'] ?? '') !== '' && ($in['port'] ?? null) !== null) {
                $args[] = (string) need_port($in);
            }
            return ps($args);

        case 'doctor':
            return ps(['doctor']);

        case 'pma-install':
            return ps(['pma', 'install']);

        case 'mail-install':
            return ps(['mail', 'install']);

        case 'update-check':
            return ps(['update', 'check']);

        case 'update-apply':
            return ps(['update']);

        case 'rollback':
            $args = ['update', 'rollback', need($in, 'kind', '/^(php|mariadb|apache|phpmyadmin|mailpit)$/D', 'bilesen')];
            if (($in['branch'] ?? '') !== '') {
                $args[] = need($in, 'branch', RE_BRANCH, 'surum');
            }
            return ps($args);

        case 'xdebug':
            return ps(['xdebug', empty($in['on']) ? 'off' : 'on', need($in, 'branch', RE_BRANCH, 'surum')]);

        case 'ini-get':
            $b = need($in, 'branch', RE_BRANCH, 'surum');
            $f = ROOT . "/php/$b/php.ini";
            if (!is_file($f)) {
                return ['ok' => false, 'output' => "PHP $b php.ini bulunamadi"];
            }
            return ['ok' => true, 'content' => file_get_contents($f), 'path' => realpath($f)];

        case 'ini-save':
            $b = need($in, 'branch', RE_BRANCH, 'surum');
            $f = ROOT . "/php/$b/php.ini";
            $content = (string) ($in['content'] ?? '');
            if (!is_file($f) || strlen($content) < 10) {
                return ['ok' => false, 'output' => 'Kaydedilemedi'];
            }
            copy($f, $f . '.bak');
            file_put_contents($f, $content);
            $check = php_check($b);
            $r = ps(['rebuild']);
            $r['output'] = ($check === '' ? "php.ini kaydedildi (yedek: php.ini.bak)\n" : "php.ini kaydedildi ama PHP uyari verdi:\n$check\n") . $r['output'];
            return $r;

        case 'log':
            $which = need($in, 'which', '/^(apache|mariadb|mailpit|php-\d+\.\d+|site-[a-z0-9-]+)$/D', 'log');
            return ['ok' => true, 'content' => tail(log_path($which), 300)];

        default:
            throw new InvalidArgumentException("Bilinmeyen islem: $action");
    }
}

function php_check(string $branch): string
{
    $exe = realpath(ROOT . "/php/$branch/php.exe");
    $ini = realpath(ROOT . "/php/$branch/php.ini");
    $p = proc_open([$exe, '-c', $ini, '-r', 'echo "";'], [1 => ['pipe', 'w'], 2 => ['redirect', 1]], $pipes, null, null, ['bypass_shell' => true]);
    $out = trim((string) stream_get_contents($pipes[1]));
    fclose($pipes[1]);
    proc_close($p);
    return $out;
}

function log_path(string $which): string
{
    $stack = json_decode((string) file_get_contents(ROOT . '/config/stack.json'), true) ?: [];
    if ($which === 'apache') {
        return ROOT . '/logs/apache/error.log';
    }
    if ($which === 'mailpit') {
        return ROOT . '/logs/mailpit/mailpit.log';
    }
    if ($which === 'mariadb') {
        return ROOT . '/logs/mariadb/mariadb-' . ($stack['mariadbActive'] ?? '') . '.err';
    }
    if (str_starts_with($which, 'php-')) {
        return ROOT . '/logs/php/php' . substr($which, 4) . '-error.log';
    }
    return ROOT . '/logs/sites/' . substr($which, 5) . '-error.log';
}

function tail(string $file, int $lines): string
{
    if (!is_file($file)) {
        return '(log dosyasi henuz yok)';
    }
    $size = (int) filesize($file);
    if ($size === 0) {
        return '(log bos)';
    }
    $fh = fopen($file, 'rb');
    $read = min($size, 256 * 1024);
    fseek($fh, -$read, SEEK_END);
    $data = (string) fread($fh, $read);
    fclose($fh);
    $all = preg_split('/\r?\n/', rtrim($data));
    $text = implode("\n", array_slice($all, -$lines));
    return preg_match('//u', $text) ? $text : utf8_from_oem($text);
}

// ---------------------------------------------------------------- arayuz
// Arayuz panel/ui.html dosyasindadir.
function render_page(): void
{
    readfile(__DIR__ . '/ui.html');
}

// Oturumu olmayanlara gosterilen sayfa: gizli bilgi icermez. Dugme phpserver-panel:// baglantisiyla
// bin\phpserver-panel.ps1'i calistirir (UAC onayi -> tek kullanimlik kod -> /login).
function render_login(string $error = ''): void
{
    $err = $error === '' ? '' : '<p class="err">' . htmlspecialchars($error, ENT_QUOTES) . '</p>';
    echo <<<HTML
<!DOCTYPE html>
<html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>phpserver Paneli</title>
<style>
@font-face{font-family:"Inter";font-weight:100 900;font-display:swap;src:url("/assets/InterVariable.woff2") format("woff2")}
:root{color-scheme:light dark;--bg:#f4f5f7;--card:#fff;--text:#1d2129;--muted:#626a78;--line:#e3e6ea;--accent:#4f46e5}
@media (prefers-color-scheme:dark){:root{--bg:#0f1115;--card:#171a20;--text:#e7e9ee;--muted:#9aa2b1;--line:#262a33;--accent:#818cf8}}
*{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;background:var(--bg);color:var(--text);font:15px/1.55 "Inter","Segoe UI",system-ui,sans-serif;font-feature-settings:"cv11","ss03";padding:24px}
.card{width:100%;max-width:420px;background:var(--card);border:1px solid var(--line);border-radius:16px;padding:32px;box-shadow:0 10px 30px rgba(0,0,0,.06)}
.logo{width:44px;height:44px;border-radius:12px;background:var(--accent);color:#fff;display:grid;place-items:center;font-weight:700;margin-bottom:18px}
h1{font-size:20px;margin:0 0 6px}p{margin:0 0 14px;color:var(--muted)}
.btn{display:block;text-align:center;background:var(--accent);color:#fff;text-decoration:none;font-weight:600;padding:11px 16px;border-radius:10px;margin:20px 0 12px}
.btn:hover{filter:brightness(1.08)}small{color:var(--muted);font-size:12.5px}
.err{background:color-mix(in srgb,#dc2626 12%,transparent);color:#dc2626;border-radius:8px;padding:9px 12px;font-size:13.5px}
</style></head><body><main class="card">
<div class="logo">ps</div>
<h1>phpserver Paneli</h1>
<p>Panel bilgisayarınızdaki sunucu ayarlarını değiştirebildiği için açılırken bir kez yönetici izni ister. İzin verdiğinizde bu tarayıcıda 30 gün boyunca tekrar sorulmaz.</p>
$err
<a class="btn" href="phpserver-panel://open">Paneli aç</a>
<small>Windows izin sorduğunda “Evet” deyin. Düğme çalışmazsa Başlat menüsünden <b>phpserver Panel</b> kısayolunu ya da yönetici terminalinde <b>phpserver panel</b> komutunu kullanın.</small>
</main></body></html>
HTML;
}