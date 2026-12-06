<?php
/**
 * phpserver paneli
 * Calistirma: php -n -S 127.0.0.1:7070 -t panel panel/router.php   (Gorev Zamanlayici, SYSTEM)
 * Tum islemler bin\phpserver.ps1 uzerinden yapilir; panelin kendi is mantigi yoktur.
 *
 * Guvenlik:
 *  - Sadece 127.0.0.1 dinlenir.
 *  - Host basligi kontrol edilir (DNS rebinding'e karsi).
 *  - API cagrilari X-Phpserver-Token basligi ister. Ozel baslik, baska sitelerin
 *    tarayici uzerinden istek gondermesini (CSRF) engeller; token sadece panelin
 *    kendi sayfasina gomulur.
 */
declare(strict_types=1);

// Not: dosya duzeyindeki const'lar calisma aninda tanimlanir; exit'ten once olmalilar.
const ROOT = __DIR__ . '/..';
const RE_BRANCH = '/^\d+\.\d+$/';
const RE_BRANCH_OR_DEFAULT = '/^(\d+\.\d+|default)$/';
const RE_NAME = '/^[a-z0-9]([a-z0-9-]*[a-z0-9])?$/';
const RE_TARGET = '/^(apache|mariadb|all)$/';

ini_set('display_errors', '0');

$port = (int) ($_SERVER['SERVER_PORT'] ?? 7070);
$host = strtolower($_SERVER['HTTP_HOST'] ?? '');
if (!in_array($host, ["127.0.0.1:$port", "localhost:$port"], true)) {
    http_response_code(403);
    exit('Forbidden');
}

$token = trim((string) @file_get_contents(ROOT . '/config/panel.token'));
if ($token === '') {
    http_response_code(500);
    exit('config/panel.token yok. install.ps1 calistirin.');
}

$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '/';

if ($path === '/api') {
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store');
    if ($_SERVER['REQUEST_METHOD'] !== 'POST' || !hash_equals($token, $_SERVER['HTTP_X_PHPSERVER_TOKEN'] ?? '')) {
        http_response_code(403);
        echo json_encode(['ok' => false, 'output' => 'Yetkisiz istek']);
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
header('Cache-Control: no-store');
header("Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'");
render_page($token);
exit;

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

        case 'php-default':
            return ps(['php', 'use', need($in, 'branch', RE_BRANCH, 'surum')]);

        case 'site-php':
            return ps(['site', 'php', need($in, 'name', RE_NAME, 'site adi'), need($in, 'branch', RE_BRANCH_OR_DEFAULT, 'surum')]);

        case 'site-add':
            $args = ['site', 'add', need($in, 'name', RE_NAME, 'site adi')];
            $p = trim((string) ($in['path'] ?? ''));
            if ($p !== '') {
                if (!preg_match('/^[A-Za-z]:\\\\[^"<>|?*]*$/', $p)) {
                    throw new InvalidArgumentException('Klasor tam yol olmali (ornek C:\\public_html\\projem)');
                }
                array_push($args, '-path', $p);
            }
            $php = (string) ($in['php'] ?? 'default');
            array_push($args, '-php', need(['v' => $php], 'v', RE_BRANCH_OR_DEFAULT, 'surum'));
            $d = trim((string) ($in['docroot'] ?? ''));
            if ($d !== '') {
                if (!preg_match('/^[A-Za-z0-9_.\\\\\/-]+$/', $d) || str_contains($d, '..')) {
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

        case 'site-lan-https':
            return ps(['site', 'lan', need($in, 'name', RE_NAME, 'site adi'), 'https', empty($in['on']) ? 'off' : 'on']);

        case 'lan-port':
            return ps(['lan', 'port', (string) need_port($in)]);

        case 'site-lan':
            $args = ['site', 'lan', need($in, 'name', RE_NAME, 'site adi'), empty($in['shared']) ? 'off' : 'on'];
            if (($in['port'] ?? '') !== '' && ($in['port'] ?? null) !== null) {
                $args[] = (string) need_port($in);
            }
            return ps($args);

        case 'doctor':
            return ps(['doctor']);

        case 'update-check':
            return ps(['update', 'check']);

        case 'update-apply':
            return ps(['update']);

        case 'rollback':
            $args = ['update', 'rollback', need($in, 'kind', '/^(php|mariadb|apache)$/', 'bilesen')];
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
            $which = need($in, 'which', '/^(apache|mariadb|php-\d+\.\d+|site-[a-z0-9-]+)$/', 'log');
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
// Arayuz panel/ui.html dosyasindadir; token yer tutucusu burada doldurulur.
function render_page(string $token): void
{
    $html = (string) file_get_contents(__DIR__ . '/ui.html');
    echo str_replace('{{TOKEN}}', htmlspecialchars($token, ENT_QUOTES), $html);
}