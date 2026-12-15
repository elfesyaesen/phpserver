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
define('ROOT', dirname(__DIR__));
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

// Panelle gelen dosyalar (gizli bilgi icermez; giris sayfasi da fontu kullanir). Sadece bu liste sunulur.
// Arayuz dosyalari ?v=<surum> ile istenir; degistiklerinde adres degistigi icin uzun sure onbelleklenebilir.
const ASSETS = [
    '/assets/InterVariable.woff2' => 'font/woff2',
    '/assets/app.css' => 'text/css; charset=utf-8',
    '/assets/app.js' => 'text/javascript; charset=utf-8',
    '/assets/boot.js' => 'text/javascript; charset=utf-8',
];
if (isset(ASSETS[$path])) {
    header('Content-Type: ' . ASSETS[$path]);
    header('Cache-Control: public, max-age=31536000, immutable');
    header('X-Content-Type-Options: nosniff');
    readfile(__DIR__ . $path);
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
    // log indirme: JSON degil dosyanin kendisi
    if (($in['action'] ?? '') === 'log-download') {
        try {
            $f = log_path((string) ($in['which'] ?? ''));
        } catch (InvalidArgumentException $e) {
            http_response_code(400);
            echo json_encode(['ok' => false, 'output' => $e->getMessage()], JSON_UNESCAPED_UNICODE);
            exit;
        }
        header('Content-Type: text/plain; charset=utf-8');
        header('Content-Disposition: attachment; filename="' . basename($f) . '"');
        if (is_file($f)) {
            readfile($f);
        }
        exit;
    }
    try {
        echo json_encode(api((string) ($in['action'] ?? ''), $in), JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);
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
header("Content-Security-Policy: default-src 'none'; style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self'; img-src 'self' data:; font-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'");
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
            $r = ps(['doctor', '-json']);
            $start = strpos($r['output'], '{');
            $d = $start === false ? null : json_decode(substr($r['output'], $start), true);
            return $d ? ['ok' => true, 'doctor' => $d] : ['ok' => false, 'output' => $r['output']];

        case 'services':
            $r = ps(['services']);
            $start = strpos($r['output'], '{');
            $d = $start === false ? null : json_decode(substr($r['output'], $start), true);
            return $d ? ['ok' => true, 'services' => $d] : ['ok' => false, 'output' => $r['output']];

        case 'info':
            $kind = need($in, 'kind', '/^(php|apache|mariadb)$/D', 'bilgi');
            $args = ['info', $kind];
            if ($kind === 'php') {
                $args[] = need($in, 'branch', RE_BRANCH, 'surum');
            }
            return ps($args);

        case 'hosts-sync':
            return ps(['hosts', 'sync']);

        case 'site-cert':
            return ps(['site', 'cert', need($in, 'name', RE_NAME, 'site adi')]);

        // ---- ayar dosyalari (yazma her zaman phpserver.ps1 uzerinden: dogrula, yedekle, uygula, gerekirse geri al)
        case 'config-list':
            return ['ok' => true, 'files' => config_list()];

        case 'config-get':
            $id = (string) ($in['id'] ?? '');
            $f = config_file($id);
            if (is_file($f['path'])) {
                $content = (string) file_get_contents($f['path']);
            } else {
                $r = ps(['config', 'show', $id]);
                if (!$r['ok']) {
                    return $r;
                }
                $content = $r['output'] . "\r\n";
            }
            return ['ok' => true, 'content' => $content, 'path' => str_replace('/', '\\', $f['path']), 'exists' => is_file($f['path'])] + $f;

        case 'config-save':
            $id = (string) ($in['id'] ?? '');
            config_file($id);
            if (!is_string($in['content'] ?? null)) {
                throw new InvalidArgumentException('Dosya icerigi metin olmali');
            }
            $content = $in['content'];
            if (strlen($content) > 1024 * 1024) {
                throw new InvalidArgumentException('Dosya cok buyuk (en fazla 1 MB)');
            }
            $dir = ROOT . '/tmp';
            if (!is_dir($dir)) {
                @mkdir($dir, 0700, true);
            }
            $tmp = $dir . '/panel-config-' . bin2hex(random_bytes(8)) . '.txt';
            if (file_put_contents($tmp, $content) === false) {
                return ['ok' => false, 'output' => 'Gecici dosya yazilamadi'];
            }
            try {
                return ps(['config', 'save', $id, realpath($tmp)]);
            } finally {
                @unlink($tmp);
            }

        case 'config-history':
            $f = config_file((string) ($in['id'] ?? ''));
            $list = [];
            foreach ((array) glob(config_backup_dir($f['id']) . '/*.bak') as $b) {
                $list[] = ['name' => basename($b), 'size' => filesize($b), 'time' => date('Y-m-d H:i:s', (int) filemtime($b))];
            }
            usort($list, fn($a, $b) => strcmp($b['name'], $a['name']));
            return ['ok' => true, 'history' => $list];

        case 'config-backup':
            $f = config_file((string) ($in['id'] ?? ''));
            $name = need($in, 'name', '/^\d{8}-\d{6}-\d{3}\.bak$/D', 'yedek');
            $p = config_backup_dir($f['id']) . '/' . $name;
            if (!is_file($p)) {
                return ['ok' => false, 'output' => 'Yedek bulunamadi'];
            }
            return ['ok' => true, 'content' => file_get_contents($p)];

        case 'config-restore':
            $f = config_file((string) ($in['id'] ?? ''));
            return ps(['config', 'restore', $f['id'], need($in, 'name', '/^\d{8}-\d{6}-\d{3}\.bak$/D', 'yedek')]);

        // phpserver'in urettigi dosyalar: sadece okunur
        case 'generated-get':
            $id = (string) ($in['id'] ?? '');
            if ($id === 'httpd') {
                $p = ROOT . '/generated/apache/httpd.conf';
            } elseif (preg_match('/^vhost:([a-z0-9]([a-z0-9-]*[a-z0-9])?)$/D', $id, $m) && site_exists($m[1])) {
                $p = ROOT . '/generated/apache/sites/' . $m[1] . '.conf';
            } elseif (preg_match('/^myini:(\d+\.\d+)$/D', $id, $m)) {
                $p = ROOT . '/data/mariadb/' . $m[1] . '/my.ini';
            } else {
                throw new InvalidArgumentException("Gecersiz dosya: $id");
            }
            if (!is_file($p)) {
                return ['ok' => false, 'output' => 'Dosya henuz olusturulmamis'];
            }
            return ['ok' => true, 'content' => file_get_contents($p), 'path' => str_replace('/', '\\', realpath($p))];

        case 'php-ext':
            $b = need($in, 'branch', RE_BRANCH, 'surum');
            $list = [];
            foreach ((array) glob(ROOT . "/php/$b/ext/php_*.dll") as $dll) {
                $n = substr(basename($dll, '.dll'), 4);
                if (!in_array($n, ['opcache', 'xdebug'], true)) {
                    $list[] = $n;
                }
            }
            sort($list);
            return ['ok' => true, 'extensions' => $list];

        case 'apache-mods':
            $list = [];
            foreach ((array) glob(ROOT . '/apache/current/modules/mod_*.so') as $so) {
                $list[] = basename($so, '.so');
            }
            sort($list);
            return ['ok' => true, 'modules' => $list];

        // ---- loglar
        case 'log-list':
            return ['ok' => true, 'logs' => log_list()];

        case 'log-clear':
            $f = log_path((string) ($in['which'] ?? ''));
            if (!is_file($f)) {
                return ['ok' => true, 'output' => 'Log zaten bos'];
            }
            $fh = @fopen($f, 'r+');
            if (!$fh || !ftruncate($fh, 0)) {
                return ['ok' => false, 'output' => 'Log temizlenemedi (dosya kullaniliyor olabilir). Servisi durdurup tekrar deneyin.'];
            }
            fclose($fh);
            return ['ok' => true, 'output' => 'Log temizlendi'];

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

        case 'log':
            // offset verilirse sadece o noktadan sonra eklenenler doner (canli takip)
            $which = (string) ($in['which'] ?? '');
            $f = log_path($which);
            $lines = max(50, min(5000, (int) ($in['lines'] ?? 1000)));
            clearstatcache(true, $f);
            $size = is_file($f) ? (int) filesize($f) : 0;
            $base = ['ok' => true, 'which' => $which, 'size' => $size, 'offset' => $size, 'exists' => is_file($f), 'path' => str_replace('/', '\\', $f)];
            if (isset($in['offset']) && is_int($in['offset']) && $in['offset'] >= 0 && $in['offset'] <= $size) {
                $from = $in['offset'];
                if ($size - $from <= 512 * 1024) {
                    return $base + ['append' => true, 'content' => read_range($f, $from, $size - $from)];
                }
            }
            return $base + ['append' => false, 'content' => tail($f, $lines)];

        default:
            throw new InvalidArgumentException("Bilinmeyen islem: $action");
    }
}

// ---------------------------------------------------------------- ayar dosyalari

function site_names(): array
{
    $n = [];
    foreach ((array) glob(ROOT . '/config/sites/*.json') as $f) {
        $n[] = basename($f, '.json');
    }
    sort($n);
    return $n;
}

function site_exists(string $name): bool
{
    return preg_match(RE_NAME, $name) === 1 && is_file(ROOT . "/config/sites/$name.json");
}

function branches(string $dir, string $mustHave): array
{
    $list = [];
    foreach ((array) glob(ROOT . "/$dir/*", GLOB_ONLYDIR) as $d) {
        $b = basename($d);
        if (preg_match(RE_BRANCH, $b) && file_exists("$d/$mustHave")) {
            $list[] = $b;
        }
    }
    usort($list, 'version_compare');
    return array_reverse($list);
}

// Kimlik -> dosya. PowerShell tarafindaki Resolve-ConfigFile ile ayni eslemeyi yapar.
function config_file(string $id): array
{
    if ($id === 'apache') {
        return ['id' => $id, 'kind' => 'apache', 'label' => 'Apache (tüm siteler)', 'path' => ROOT . '/config/apache/custom.conf'];
    }
    if (preg_match('/^apache-site:(.+)$/D', $id, $m) && site_exists($m[1])) {
        return ['id' => $id, 'kind' => 'apache', 'label' => 'Apache · ' . $m[1], 'site' => $m[1], 'path' => ROOT . "/config/apache/sites/{$m[1]}.conf"];
    }
    if (preg_match('/^mariadb:(\d+\.\d+)$/D', $id, $m) && in_array($m[1], branches('mariadb', 'bin/mariadbd.exe'), true)) {
        return ['id' => $id, 'kind' => 'mariadb', 'label' => 'MariaDB ' . $m[1], 'branch' => $m[1], 'path' => ROOT . "/data/mariadb/{$m[1]}/my.custom.ini"];
    }
    if (preg_match('/^php:(\d+\.\d+)$/D', $id, $m) && in_array($m[1], branches('php', 'php-cgi.exe'), true)) {
        return ['id' => $id, 'kind' => 'php', 'label' => 'PHP ' . $m[1], 'branch' => $m[1], 'path' => ROOT . "/php/{$m[1]}/php.ini"];
    }
    throw new InvalidArgumentException("Gecersiz ayar dosyasi: $id");
}

function config_backup_dir(string $id): string
{
    return ROOT . '/config/backups/' . str_replace(':', '-', $id);
}

function config_list(): array
{
    $ids = array_merge(['apache'], array_map(fn($b) => "php:$b", branches('php', 'php-cgi.exe')),
        array_map(fn($b) => "mariadb:$b", branches('mariadb', 'bin/mariadbd.exe')), array_map(fn($n) => "apache-site:$n", site_names()));
    $out = [];
    foreach ($ids as $id) {
        $f = config_file($id);
        $f['exists'] = is_file($f['path']);
        $f['mtime'] = $f['exists'] ? date('Y-m-d H:i', (int) filemtime($f['path'])) : null;
        $f['backups'] = count((array) glob(config_backup_dir($id) . '/*.bak'));
        $f['path'] = str_replace('/', '\\', $f['path']);
        $out[] = $f;
    }
    return $out;
}

// ---------------------------------------------------------------- loglar
// Kimlikler: apache, apache-access, pma, pma-access, mariadb, mailpit, php:<dal>, site:<ad>, access:<ad>

function log_path(string $which): string
{
    static $fixed = [
        'apache' => '/logs/apache/error.log',
        'apache-access' => '/logs/apache/access.log',
        'pma' => '/logs/apache/phpmyadmin-error.log',
        'pma-access' => '/logs/apache/phpmyadmin-access.log',
        'mailpit' => '/logs/mailpit/mailpit.log',
    ];
    if (isset($fixed[$which])) {
        return ROOT . $fixed[$which];
    }
    if ($which === 'mariadb') {
        $stack = json_decode((string) file_get_contents(ROOT . '/config/stack.json'), true) ?: [];
        $b = (string) ($stack['mariadbActive'] ?? '');
        if (!preg_match(RE_BRANCH, $b)) {
            throw new InvalidArgumentException('Aktif MariaDB surumu bilinmiyor');
        }
        return ROOT . "/logs/mariadb/mariadb-$b.err";
    }
    if (preg_match('/^php:(\d+\.\d+)$/D', $which, $m)) {
        return ROOT . "/logs/php/php{$m[1]}-error.log";
    }
    if (preg_match('/^(site|access):(.+)$/D', $which, $m) && site_exists($m[2])) {
        return ROOT . "/logs/sites/{$m[2]}-" . ($m[1] === 'site' ? 'error' : 'access') . '.log';
    }
    throw new InvalidArgumentException("Gecersiz log: $which");
}

function log_list(): array
{
    $stack = json_decode((string) file_get_contents(ROOT . '/config/stack.json'), true) ?: [];
    $items = [
        ['apache', 'Servisler', 'Apache hata logu', 'error'],
        ['apache-access', 'Servisler', 'Apache erişim logu', 'access'],
        ['mariadb', 'Servisler', 'MariaDB ' . ($stack['mariadbActive'] ?? ''), 'error'],
    ];
    if (is_dir(ROOT . '/mailpit')) {
        $items[] = ['mailpit', 'Servisler', 'Mailpit', 'error'];
    }
    if (is_dir(ROOT . '/phpmyadmin')) {
        $items[] = ['pma', 'Servisler', 'phpMyAdmin hata logu', 'error'];
        $items[] = ['pma-access', 'Servisler', 'phpMyAdmin erişim logu', 'access'];
    }
    foreach (branches('php', 'php-cgi.exe') as $b) {
        $items[] = ["php:$b", 'PHP', "PHP $b hata logu", 'php'];
    }
    foreach (site_names() as $n) {
        $items[] = ["site:$n", 'Siteler', $n, 'error', $n];
        $items[] = ["access:$n", 'Siteler', $n, 'access', $n];
    }
    $out = [];
    foreach ($items as $it) {
        $f = log_path($it[0]);
        clearstatcache(true, $f);
        $e = is_file($f);
        $row = ['id' => $it[0], 'group' => $it[1], 'label' => $it[2], 'kind' => $it[3], 'site' => $it[4] ?? null,
            'size' => $e ? (int) filesize($f) : 0, 'mtime' => $e ? (int) filemtime($f) : null];
        if ($it[3] === 'php' && $e) {
            $row['recent'] = php_recent($f);
        }
        $out[] = $row;
    }
    return $out;
}

// PHP logunun sonundan son 24 saatteki hata/uyari sayisi
function php_recent(string $file): array
{
    $r = ['errors' => 0, 'warnings' => 0];
    $since = time() - 86400;
    $data = read_range($file, max(0, (int) filesize($file) - 256 * 1024), 256 * 1024);
    if (!preg_match_all('/^\[([^\]]+)\] PHP (Fatal error|Parse error|Warning|Deprecated|Notice)/m', $data, $m, PREG_SET_ORDER)) {
        return $r;
    }
    foreach ($m as $x) {
        // ornek: "15-Dec-2026 10:00:00 Europe/Istanbul" ya da "15-Dec-2026 10:00:00 UTC"
        $parts = explode(' ', $x[1]);
        try {
            $tz = new DateTimeZone($parts[2] ?? 'UTC');
        } catch (Throwable) {
            $tz = new DateTimeZone('UTC');
        }
        $t = DateTime::createFromFormat('d-M-Y H:i:s', ($parts[0] ?? '') . ' ' . ($parts[1] ?? ''), $tz);
        if (!$t || $t->getTimestamp() < $since) {
            continue;
        }
        if (str_ends_with($x[2], 'error')) {
            $r['errors']++;
        } elseif ($x[2] === 'Warning') {
            $r['warnings']++;
        }
    }
    return $r;
}

function read_range(string $file, int $from, int $len): string
{
    if ($len <= 0 || !is_file($file)) {
        return '';
    }
    $fh = fopen($file, 'rb');
    fseek($fh, $from);
    $data = (string) fread($fh, $len);
    fclose($fh);
    return $data;
}

function tail(string $file, int $lines): string
{
    if (!is_file($file)) {
        return '';
    }
    $size = (int) filesize($file);
    $read = min($size, max(256 * 1024, $lines * 400), 4 * 1024 * 1024);
    $data = read_range($file, $size - $read, $read);
    $all = preg_split('/\r?\n/', rtrim($data));
    if ($read < $size) {
        array_shift($all);   // yarim kalan ilk satir
    }
    return implode("\n", array_slice($all, -$lines));
}

// ---------------------------------------------------------------- arayuz
// Arayuz panel/ui.html dosyasindadir.
// {{V}}: arayuz dosyalarinin degisiklik zamani; guncellemeden sonra tarayici eski kopyayi kullanmaz
function render_page(): void
{
    $v = 0;
    foreach (['app.css', 'app.js', 'boot.js'] as $f) {
        $v = max($v, (int) @filemtime(__DIR__ . "/assets/$f"));
    }
    echo str_replace('{{V}}', (string) $v, (string) file_get_contents(__DIR__ . '/ui.html'));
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