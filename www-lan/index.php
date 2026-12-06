<?php
// phpserver yerel ag paylasimi: agdaki cihazlar icin site listesi ve CA sertifikasi kurulum rehberi.
// Bilerek az bilgi gosterir: sadece site adlari ve portlari (klasor yollari vb. yok).
declare(strict_types=1);

$root = dirname(__DIR__);
$host = (string) ($_SERVER['HTTP_HOST'] ?? '');
$ip = preg_replace('/:\d+$/', '', $host);
if (!preg_match('/^[0-9a-zA-Z.\-\[\]:]+$/', $ip)) {
    $ip = (string) ($_SERVER['SERVER_ADDR'] ?? '');
}

$sites = [];
foreach (glob($root . '/config/sites/*.json') ?: [] as $f) {
    $s = json_decode((string) file_get_contents($f), true);
    if (is_array($s) && !empty($s['lanPort']) && !empty($s['lanShared'])) {
        $sites[] = ['name' => (string) $s['name'], 'domain' => (string) $s['domain'], 'port' => (int) $s['lanPort'], 'https' => !empty($s['lanHttps'])];
    }
}
usort($sites, fn($a, $b) => strcmp($a['name'], $b['name']));
// Sertifika bolumu sadece HTTPS ile paylasilan site varsa gosterilir (HTTP sitelerde gerek yok)
$anyHttps = (bool) array_filter($sites, fn($s) => $s['https']);

$fingerprint = '';
$ca = __DIR__ . '/phpserver-ca.crt';
if (is_file($ca)) {
    $pem = (string) file_get_contents($ca);
    if (preg_match('/-----BEGIN CERTIFICATE-----(.+?)-----END CERTIFICATE-----/s', $pem, $m)) {
        $fingerprint = implode(':', str_split(strtoupper(hash('sha256', base64_decode($m[1]))), 2));
    }
}
$h = fn(string $s): string => htmlspecialchars($s, ENT_QUOTES, 'UTF-8');
?>
<!DOCTYPE html>
<html lang="tr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>phpserver · Paylaşılan siteler</title>
<style>
  :root { color-scheme: light dark; --bg: #f6f7fb; --card: #fff; --text: #1d2033; --muted: #6b7086; --line: #e4e6ef; --accent: #5b5bd6; }
  @media (prefers-color-scheme: dark) { :root { --bg: #0f1117; --card: #171a23; --text: #e8eaf2; --muted: #9096ad; --line: #262a37; --accent: #8b8bf5; } }
  * { box-sizing: border-box; }
  body { margin: 0; font: 15px/1.55 system-ui, -apple-system, "Segoe UI", sans-serif; background: var(--bg); color: var(--text); }
  main { max-width: 720px; margin: 0 auto; padding: 28px 18px 48px; }
  h1 { font-size: 22px; margin: 0 0 4px; } h2 { font-size: 16px; margin: 0 0 12px; }
  .sub { color: var(--muted); margin: 0 0 22px; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: 14px; padding: 18px; margin-bottom: 16px; }
  a.site { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 14px 16px; margin: 0 -4px 8px; border: 1px solid var(--line); border-radius: 12px; color: inherit; text-decoration: none; }
  a.site:hover { border-color: var(--accent); }
  a.site b { font-size: 16px; } a.site small { display: block; color: var(--muted); }
  .url { font-family: ui-monospace, Consolas, monospace; font-size: 13px; color: var(--accent); white-space: nowrap; }
  .btn { display: inline-block; background: var(--accent); color: #fff; padding: 10px 16px; border-radius: 10px; text-decoration: none; font-weight: 600; }
  details { border-top: 1px solid var(--line); padding: 10px 0; } details:last-of-type { border-bottom: 1px solid var(--line); }
  summary { cursor: pointer; font-weight: 600; } ol { margin: 8px 0 0; padding-left: 20px; }
  code { font-family: ui-monospace, Consolas, monospace; font-size: 12px; word-break: break-all; color: var(--muted); }
  .note { color: var(--muted); font-size: 13px; }
</style>
</head>
<body>
<main>
  <h1>Paylaşılan siteler</h1>
  <p class="sub">Bu bilgisayardaki phpserver sitelerine aynı ağdaki cihazlardan erişebilirsiniz.</p>

  <div class="card">
    <?php if (!$sites): ?>
      <p class="note" style="margin:0">Henüz paylaşılan site yok.</p>
    <?php else: foreach ($sites as $s): $url = ($s['https'] ? 'https://' : 'http://') . $ip . ':' . $s['port'] . '/'; ?>
      <a class="site" href="<?= $h($url) ?>">
        <span><b><?= $h($s['name']) ?></b><small><?= $h($s['domain']) ?></small></span>
        <span class="url"><?= $h($ip . ':' . $s['port']) ?></span>
      </a>
    <?php endforeach; endif; ?>
  </div>

  <?php if ($anyHttps): ?>
  <div class="card">
    <h2>“Bağlantınız gizli değil” uyarısı çıkarsa</h2>
    <p style="margin:0 0 14px">Bazı siteler HTTPS ile açılır. Uyarının çıkmaması için bu cihaza phpserver sertifikasını <b>bir kez</b> kurun. Kurmak istemezseniz uyarıda <b>Gelişmiş → Devam et</b> diyerek de açabilirsiniz.</p>
    <p style="margin:0 0 16px"><a class="btn" href="/phpserver-ca.crt" download>Sertifikayı indir</a></p>

    <details><summary>Android</summary><ol>
      <li>Yukarıdaki düğmeyle sertifikayı indirin.</li>
      <li><b>Ayarlar → Güvenlik → Diğer güvenlik ayarları → Şifreleme ve kimlik bilgileri → Sertifika yükle → CA sertifikası</b> (menü adları markaya göre biraz değişebilir; Ayarlar'da “sertifika” diye aratın).</li>
      <li>İndirilen <b>phpserver-ca.crt</b> dosyasını seçin.</li>
    </ol></details>
    <details><summary>iPhone / iPad</summary><ol>
      <li>Bu sayfayı <b>Safari</b> ile açıp sertifikayı indirin, “İzin ver” deyin.</li>
      <li><b>Ayarlar → Profil İndirildi → Yükle</b>.</li>
      <li><b>Ayarlar → Genel → Hakkında → Sertifika Güven Ayarları</b> bölümünde phpserver sertifikasını açın.</li>
    </ol></details>
    <details><summary>Windows</summary><ol>
      <li>İndirilen dosyaya çift tıklayın → <b>Sertifika Yükle</b>.</li>
      <li><b>Yerel Makine</b> → <b>Tüm sertifikaları aşağıdaki depoya yerleştir</b> → <b>Güvenilen Kök Sertifika Yetkilileri</b> → Son.</li>
      <li>Tarayıcıyı kapatıp açın. (Firefox kendi sertifika deposunu kullanır: Ayarlar → Gizlilik ve Güvenlik → Sertifikaları Görüntüle → İçe Aktar.)</li>
    </ol></details>
    <details><summary>macOS</summary><ol>
      <li>İndirilen dosyaya çift tıklayın; Anahtar Zinciri açılır.</li>
      <li>phpserver sertifikasına çift tıklayın → <b>Güven → Her Zaman Güven</b>.</li>
    </ol></details>

    <?php if ($fingerprint): ?>
      <p class="note" style="margin:14px 0 4px">Doğru sertifikayı kurduğunuzdan emin olmak için parmak izini, geliştiricinin panelindekiyle karşılaştırabilirsiniz (SHA-256):</p>
      <code><?= $h($fingerprint) ?></code>
    <?php endif; ?>
    <p class="note" style="margin:14px 0 0">Sertifikayı sadece kendi cihazlarınıza ve güvendiğiniz bir geliştiricinin bilgisayarı için kurun. İşiniz bitince cihazın sertifika ayarlarından kaldırabilirsiniz.</p>
  </div>
  <?php endif; ?>
</main>
</body>
</html>
