<?php
// phpserver karsilama sayfasi (localhost)
$root  = dirname(__DIR__);
$stack = json_decode((string) @file_get_contents($root . '/config/stack.json'), true) ?: [];
$sites = [];
foreach (glob($root . '/config/sites/*.json') ?: [] as $f) {
    $sites[] = json_decode((string) file_get_contents($f), true);
}
$httpsPort = (int) ($stack['ports']['https'] ?? 443);
$suffix    = $httpsPort === 443 ? '' : ':' . $httpsPort;
$h = fn ($s) => htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');

if (isset($_GET['phpinfo'])) { phpinfo(); exit; }
?>
<!DOCTYPE html>
<html lang="tr">
<head>
<meta charset="utf-8">
<title>phpserver</title>
<style>
  body { font: 15px/1.5 system-ui, sans-serif; max-width: 860px; margin: 40px auto; padding: 0 20px; color: #1f2328; }
  h1 { margin-bottom: 4px; } .muted { color: #656d76; }
  table { border-collapse: collapse; width: 100%; margin-top: 12px; }
  th, td { text-align: left; padding: 8px 10px; border-bottom: 1px solid #d0d7de; }
  code { background: #f6f8fa; padding: 2px 6px; border-radius: 4px; }
  a { color: #0969da; }
</style>
</head>
<body>
<h1>phpserver</h1>
<p class="muted">Bu sayfa PHP <?= $h(PHP_VERSION) ?> ile calisiyor &middot; <a href="?phpinfo=1">phpinfo()</a></p>

<h2>Siteler</h2>
<?php if (!$sites): ?>
  <p>Henuz site yok. Eklemek icin: <code>phpserver site add projem</code></p>
<?php else: ?>
<table>
  <tr><th>Adres</th><th>PHP</th><th>Klasor</th></tr>
  <?php foreach ($sites as $s): $php = ($s['php'] ?? 'default') === 'default' ? ($stack['phpDefault'] ?? '?') . ' (varsayilan)' : $s['php']; ?>
  <tr>
    <td><a href="https://<?= $h($s['domain'] . $suffix) ?>/">https://<?= $h($s['domain'] . $suffix) ?></a></td>
    <td><?= $h($php) ?></td>
    <td><code><?= $h($s['docroot']) ?></code></td>
  </tr>
  <?php endforeach; ?>
</table>
<?php endif; ?>

<h2>Veritabani</h2>
<p>MariaDB <?= $h($stack['mariadbActive'] ?? '?') ?> &middot; <code>127.0.0.1:<?= $h($stack['ports']['db'] ?? 3306) ?></code> &middot; kullanici <code>root</code></p>
<?php if (is_file($root . '/phpmyadmin/current/index.php')): $pma = 'https://phpmyadmin.' . ($stack['tld'] ?? 'local') . $suffix . '/'; ?>
<p>Yonetim: <a href="<?= $h($pma) ?>"><?= $h($pma) ?></a> (phpMyAdmin)</p>
<?php endif; ?>
<?php if (is_file($root . '/mailpit/current/mailpit.exe')): $mail = 'https://mail.' . ($stack['tld'] ?? 'local') . $suffix . '/'; ?>
<h2>E-posta</h2>
<p>Projelerin gonderdigi e-postalar gercek alicilara gitmez: <a href="<?= $h($mail) ?>"><?= $h($mail) ?></a> (Mailpit) &middot; SMTP <code>127.0.0.1:<?= $h($stack['ports']['smtp'] ?? 1025) ?></code></p>
<?php endif; ?>
</body>
</html>
