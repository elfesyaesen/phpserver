'use strict';

let S = null;              // son durum
let LOGS = null;           // log listesi (boyutlar, son 24 saat PHP hatalari)
let siteFilter = '';
let busyNow = false;

// ---------------------------------------------------------- yardimcilar
const q = (s, r = document) => r.querySelector(s);
const qa = (s, r = document) => [...r.querySelectorAll(s)];
function el(tag, attrs = {}, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === false || v == null) continue;
    if (k === 'class') e.className = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'value') e.value = v;
    else if (k === 'checked' || k === 'disabled' || k === 'selected') e[k] = !!v;
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const k of kids.flat(Infinity)) if (k != null && k !== false) e.append(k instanceof Node ? k : document.createTextNode(String(k)));
  return e;
}
// replaceChildren null/false degerleri 'null' metni olarak ekler; once ayikla
function setKids(node, ...kids) { node.replaceChildren(...kids.flat(Infinity).filter(k => k != null && k !== false)); }
function icon(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const s = document.createElementNS(ns, 'svg'), u = document.createElementNS(ns, 'use');
  u.setAttribute('href', '#i-' + name); s.append(u); return s;
}
const btn = (label, opts = {}, ic = null) => el('button', { type: 'button', class: 'btn ' + (opts.cls || ''), id: opts.id, title: opts.title, onclick: opts.onclick, disabled: opts.disabled }, ic ? icon(ic) : null, label);
const pill = (text, cls = '') => el('span', { class: 'pill ' + cls }, text);

async function api(action, data = {}) {
  const r = await fetch('/api', { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-Phpserver': '1' }, body: JSON.stringify({ action, ...data }) });
  // oturum yok / suresi doldu: sayfayi yenile, panel giris ekranini gosterir
  if (r.status === 401) { location.reload(); return new Promise(() => {}); }
  return r.json();
}
async function logout() {
  try { await api('logout'); } finally { location.reload(); }
}

function toast(msg, type = 'ok') {
  const t = el('div', { class: 'toast ' + type }, icon(type === 'ok' ? 'check' : type === 'err' ? 'alert' : 'info'), el('span', {}, msg));
  q('#toasts').append(t);
  setTimeout(() => t.remove(), type === 'err' ? 6000 : 3200);
}
function busy(on, msg = 'İşleniyor…') { busyNow = on; q('#busy-msg').textContent = msg; q('#busy').classList.toggle('show', on); }

function colorize(text) {
  const pre = el('pre', { class: 'out' });
  for (const line of String(text || '').split('\n')) {
    let cls = '';
    if (/\[OK\]/.test(line)) cls = 'ok';
    else if (/\[UYARI\]|sorun bulundu/.test(line)) cls = 'warn';
    else if (/^==>/.test(line)) cls = 'step';
    else if (/HATA|hatali|Failed|failed/.test(line)) cls = 'err';
    pre.append(el('span', { class: cls }, line + '\n'));
  }
  return pre;
}

// Islem calistir: basarida toast, hatada ayrintili pencere
async function run(action, data, { ok, msg } = {}) {
  busy(true, msg);
  let r;
  try { r = await api(action, data); }
  catch (e) { r = { ok: false, output: String(e) }; }
  busy(false);
  // hosts yazilamadi (antivirus vb.): islem tamam, sadece kullanicidan yonetici izni gerekiyor
  r.hostsPending = String(r.output || '').includes(HOSTS_MARK);
  if (r.hostsPending) r.output = r.output.split('\n').filter(l => !l.includes(HOSTS_MARK)).join('\n');
  if (r.ok && r.hostsPending) { await refresh(); hostsDialog(); return r; }
  if (r.ok) { if (ok) toast(ok); }
  else showOutput('İşlem başarısız', r.output);
  await refresh();
  return r;
}

// ---------------------------------------------------------- hosts izni
// Panel arka planda calisir; antivirus hosts degisikligine orada izin vermeyebilir. phpserver:// baglantisi
// kullanicinin oturumunda kucuk bir betik acar, Windows yonetici izni ister ve hosts kayitlarini esitler.
const HOSTS_MARK = 'HOSTS_IZIN_GEREKLI';
let hostsTimer = null;
function hostsDialog() {
  const status = el('p', { class: 'hint', style: 'margin:14px 0 0;min-height:1.4em' }, '');
  const d = openDlg({ title: 'Yönetici izni gerekiyor', body: el('div', {},
    el('p', { style: 'margin:0 0 12px' }, 'Site hazır. Adresinin bu bilgisayarda açılabilmesi için Windows hosts dosyasına kayıt eklenmesi gerekiyor; bunun için bir kez yönetici izni vermeniz yeterli.'),
    el('ol', { style: 'margin:0;padding-left:20px;line-height:1.8' },
      el('li', {}, el('b', {}, 'Yönetici izni ver'), ' düğmesine basın.'),
      el('li', {}, 'Tarayıcı “phpserver açılsın mı?” diye sorarsa ', el('b', {}, 'Aç'), ' deyin.'),
      el('li', {}, 'Windows izin isterse ', el('b', {}, 'Evet'), ' deyin.'),
      el('li', {}, 'Antivirüs programınız uyarı gösterirse ', el('b', {}, 'İzin ver'), ' deyin.')),
    status),
    foot: [
      btn('Daha sonra', { onclick: () => d.close() }),
      btn('Yönetici izni ver', { cls: 'primary', onclick: () => {
        location.href = 'phpserver://hosts';
        status.textContent = 'Onayınız bekleniyor…';
        waitHosts(d, status);
      } }, 'check')] });
}
function waitHosts(d, status) {
  clearInterval(hostsTimer);
  const until = Date.now() + 120000;
  hostsTimer = setInterval(async () => {
    if (!d.open || Date.now() > until) { clearInterval(hostsTimer); if (d.open) status.textContent = 'Onay gelmedi. Düğmeye tekrar basabilirsiniz.'; return; }
    try {
      const r = await api('state');
      if (r.ok && !r.state.hostsPending) {
        clearInterval(hostsTimer); S = r.state; render(); d.close();
        toast('Site adresleri etkinleştirildi');
      }
    } catch (e) { /* panel mesgul */ }
  }, 2000);
}
// ---------------------------------------------------------- yerel ag paylasimi
// Agda paylasilan siteler her zaman duz HTTP ile acilir (HTTPS sadece bu bilgisayarda: https://site.local)
const lanUrl = s => (S.lan && S.lan.enabled && s.lanShared && s.lanPort && S.lan.ip) ? 'http://' + S.lan.ip + ':' + s.lanPort + '/' : '';
// Port secme penceresi (1024-65535). Dolu/ayrilmis port hatasini sunucu anlasilir sekilde dondurur.
function portDialog(title, current, onSave) {
  const input = el('input', { type: 'number', min: '1024', max: '65535', step: '1', required: true, value: current || '', style: 'width:160px' });
  const form = el('form', { class: 'form', id: 'port-form' },
    el('div', { class: 'field' }, el('label', {}, 'Port'), input,
      el('span', { class: 'hint' }, '1024 ile 65535 arasında bir sayı. Yaygın seçimler: 8001-8099. Başka bir programın kullandığı port seçilirse uyarı verilir.')));
  const d = openDlg({ title, body: form, foot: [
    btn('Vazgeç', { onclick: () => d.close() }),
    el('button', { class: 'btn primary', type: 'submit', form: 'port-form' }, 'Kaydet')] });
  form.addEventListener('submit', e => { e.preventDefault(); if (!form.reportValidity()) return; d.close(); onSave(parseInt(input.value, 10)); });
  setTimeout(() => { input.focus(); input.select(); }, 50);
}

function siteLanCell(s) {
  const sw = el('input', { type: 'checkbox', checked: !!s.lanShared, onchange: e => run('site-lan', { name: s.name, shared: e.target.checked },
    { ok: s.domain + (e.target.checked ? ' ağda paylaşılıyor' : ' artık paylaşılmıyor'), msg: e.target.checked ? 'Site paylaşılıyor…' : 'Paylaşım kapatılıyor…' }) });
  const url = lanUrl(s);
  return el('div', { class: 'lan-cell' },
    el('label', { class: 'switch', title: 'Bu siteyi yerel ağda paylaş' }, sw, el('span', { class: 'track' }),
      el('span', { class: 'lan-state' + (s.lanShared ? ' on' : '') }, s.lanShared ? 'Paylaşılıyor' : 'Paylaşılmıyor')),
    url ? el('div', { class: 'lan-url mono' },
      el('a', { href: url, target: '_blank', rel: 'noopener', title: 'Diğer cihazlarda bu adresi açın' }, url.replace(/\/$/, '')),
      el('button', { class: 'btn ghost icon', style: 'padding:2px', title: 'Adresi kopyala', onclick: () => copy(url) }, icon('copy'))) : null,
    s.lanShared && s.lanPort ? el('div', { class: 'lan-opts' }, 'Port ' + s.lanPort + ' · ',
      el('button', { class: 'linkbtn', title: 'Portu değiştir', onclick: () => portDialog(s.domain + ' · ağ portu', s.lanPort,
        port => run('site-lan', { name: s.name, shared: true, port }, { ok: s.domain + ' portu ' + port + ' oldu', msg: 'Port değiştiriliyor…' })) }, 'Değiştir')) : null);
}function lanCard() {
  const L = S.lan || {};
  const sw = el('input', { type: 'checkbox', checked: !!L.enabled, onchange: e => {
    const on = e.target.checked;
    if (on) {
      e.target.checked = false;
      confirmDlg('Siteler yerel ağda paylaşılsın mı?',
        'Aynı ağdaki (Wi-Fi / ofis ağı) herkes sitelerinizi açabilir. Veritabanı ve bu panel paylaşılmaz. Sadece güvendiğiniz ağlarda açın; işiniz bitince kapatın.',
        'Paylaş', () => run('lan', { on: true }, { ok: 'Yerel ağ paylaşımı açıldı', msg: 'Siteler ağda paylaşılıyor…' }));
    } else run('lan', { on: false }, { ok: 'Paylaşım kapatıldı', msg: 'Paylaşım kapatılıyor…' });
  } });
  const head = el('div', { class: 'card-h' }, el('h2', {}, 'Yerel ağda paylaşım'),
    el('div', { class: 'right' }, el('label', { class: 'switch', title: 'Yerel ağda paylaş' }, sw, el('span', { class: 'track' }),
      el('span', { style: 'font-size:13px;color:var(--muted)' }, L.enabled ? 'Açık' : 'Kapalı'))));
  if (!L.enabled) return el('div', { class: 'card' }, head, el('div', { class: 'card-b' },
    el('p', { style: 'margin:0;color:var(--muted);font-size:13px' }, 'Açarsanız telefon, tablet veya başka bir bilgisayardan sitelerinize aynı ağ üzerinden erişebilirsiniz. Hangi sitelerin paylaşılacağını aşağıdaki listeden seçersiniz.')));
  const pub = (L.publicNetworks || []);
  const body = [
    pub.length ? el('div', { class: 'banner', style: 'margin:0' }, icon('alert'),
      el('span', {}, '“' + pub.map(n => n.name).join(', ') + '” ağı Genel olarak işaretli; diğer cihazlar bağlanamaz. Ev, okul veya ofis ağındaysanız Özel yapın.'),
      btn('Özel ağ yap', { cls: 'sm primary', onclick: () => run('lan-private', {}, { ok: 'Ağ Özel olarak işaretlendi', msg: 'Ağ ayarı değiştiriliyor…' }) })) : null,
    el('p', { style: 'margin:' + (pub.length ? '12px' : '0') + ' 0 0;font-size:13px;color:var(--muted)' },
      'Paylaşmak istediğiniz siteleri aşağıdaki listeden açın. Diğer cihazlarda sitenin ağ adresini (http://' + (L.ip || 'IP') + ':port) yazmanız yeterli; sertifika veya kurulum gerekmez. https:// adresleri sadece bu bilgisayarda çalışır.'),
  ].filter(Boolean);
  return el('div', { class: 'card' }, head, body.length ? el('div', { class: 'card-b' }, body) : null);
}

function hostsBanner() {
  return S.hostsPending ? el('div', { class: 'banner' }, icon('alert'),
    el('span', {}, 'Bazı site adreslerinin açılması için yönetici izni gerekiyor.'),
    btn('İzin ver', { cls: 'sm primary', onclick: hostsDialog })) : null;
}

async function refresh() {
  try {
    const [r] = await Promise.all([api('state'), loadLogList()]);
    if (!r.ok) { showOutput('Durum okunamadı', r.output); return; }
    S = r.state; render();
  } catch (e) { /* panel yeniden basliyor olabilir */ }
}

// ---------------------------------------------------------- pencereler
function openDlg({ title, sub, body, foot = [], wide = false, cls = '', guard = null }) {
  const d = q('#dlg');
  d.className = (wide ? 'wide ' : '') + cls;
  // guard: kapatmadan once sorulur (kaydedilmemis degisiklik vb.)
  const tryClose = () => { if (!guard || guard()) d.close(); };
  d.oncancel = e => { if (guard && !guard()) e.preventDefault(); };
  setKids(d,
    el('div', { class: 'dlg-h' }, el('h3', {}, title), sub ? el('span', { class: 'sub', title: sub }, sub) : null,
      el('button', { class: 'btn ghost icon', title: 'Kapat', onclick: tryClose }, icon('x'))),
    el('div', { class: 'dlg-b' }, body),
    foot.length ? el('div', { class: 'dlg-f' }, foot) : null);
  if (!d.open) d.showModal();
  return d;
}
function showOutput(title, text) { openDlg({ title, body: colorize(text), wide: true, foot: [btn('Kapat', { onclick: () => q('#dlg').close() })] }); }

function addSiteDialog() {
  const c = S.config;
  const name = el('input', { type: 'text', name: 'name', required: true, autocomplete: 'off', placeholder: 'projem', pattern: '[a-z0-9]([a-z0-9\\-]*[a-z0-9])?' });
  const path = el('input', { type: 'text', name: 'path', autocomplete: 'off', placeholder: c.sitesRoot + '\\projem' });
  const php = el('select', { name: 'php' }, phpOptions('default'));
  const docroot = el('input', { type: 'text', name: 'docroot', autocomplete: 'off', placeholder: 'boş bırakın veya: public' });
  name.addEventListener('input', () => { name.value = name.value.toLowerCase().replace(/[^a-z0-9-]/g, ''); path.placeholder = c.sitesRoot + '\\' + (name.value || 'projem'); });
  const form = el('form', { class: 'form', id: 'add-form' },
    el('div', { class: 'field' }, el('label', {}, 'Site adı'),
      el('div', { class: 'input-suffix' }, name, el('span', {}, '.' + c.tld)),
      el('span', { class: 'hint' }, 'Küçük harf, rakam ve tire.')),
    el('div', { class: 'field' }, el('label', {}, 'Proje klasörü'), path,
      el('span', { class: 'hint' }, 'Boş bırakırsanız ' + c.sitesRoot + ' altında oluşturulur. Klasör yoksa örnek bir index.php ile açılır.')),
    el('div', { class: 'row2' },
      el('div', { class: 'field' }, el('label', {}, 'PHP sürümü'), php),
      el('div', { class: 'field' }, el('label', {}, 'Belge kökü'), docroot, el('span', { class: 'hint' }, 'public\\index.php varsa otomatik seçilir. Yazdığınız klasör yoksa oluşturulur.'))));
  const d = openDlg({ title: 'Yeni site', body: form, foot: [
    btn('Vazgeç', { onclick: () => d.close() }),
    el('button', { class: 'btn primary', type: 'submit', form: 'add-form' }, icon('plus'), 'Siteyi oluştur')] });
  form.addEventListener('submit', async e => {
    e.preventDefault();
    if (!form.reportValidity()) return;
    const data = Object.fromEntries(new FormData(form));
    d.close();
    const r = await run('site-add', data, { msg: data.name + '.' + c.tld + ' oluşturuluyor…' });
    if (r.ok && !r.hostsPending) toast('https://' + data.name + '.' + c.tld + ' hazır');
  });
  setTimeout(() => name.focus(), 50);
}

function confirmDlg(title, text, okLabel, onOk, danger = false) {
  const d = openDlg({ title, body: el('p', { style: 'margin:0' }, text), foot: [
    btn('Vazgeç', { onclick: () => d.close() }),
    btn(okLabel, { cls: danger ? 'primary danger-bg' : 'primary', onclick: () => { d.close(); onOk(); } })] });
}

// ---------------------------------------------------------- yardimci veri
const httpsSuffix = () => S.config.ports.https == 443 ? '' : ':' + S.config.ports.https;
const siteUrl = s => 'https://' + s.domain + httpsSuffix() + '/';
const sitePhp = s => (s.php && s.php !== 'default') ? s.php : S.config.phpDefault;
const isOn = k => S[k].state === 'calisiyor';
function phpOptions(sel) {
  return [el('option', { value: 'default', selected: sel === 'default' }, 'Varsayılan (' + S.config.phpDefault + ')'),
    ...S.php.map(p => el('option', { value: p.branch, selected: sel === p.branch }, 'PHP ' + p.branch))];
}
function copy(text) { navigator.clipboard.writeText(text).then(() => toast('Kopyalandı: ' + text, 'info')); }

// ---------------------------------------------------------- gorunumler
const VIEWS = {
  overview: { title: 'Genel Bakış', sub: 'Yerel geliştirme ortamınızın özeti' },
  sites: { title: 'Siteler', sub: 'Her site kendi PHP sürümünü kullanabilir' },
  php: { title: 'PHP', sub: 'Sürümler, php.ini ve Xdebug' },
  mariadb: { title: 'MariaDB', sub: 'Veritabanı sunucusu' },
  updates: { title: 'Güncellemeler', sub: 'Yeni sürümleri kurun, gerekirse geri alın' },
  logs: { title: 'Loglar', sub: 'Hata ve erişim kayıtları; canlı takip, arama ve filtre' },
  tools: { title: 'Araçlar', sub: 'Servisler, yapılandırma, sorun tespiti ve sistem bilgisi' },
};
// adres: #gorunum/alt (ornek #tools/config, #logs/php:8.5)
const hashParts = () => location.hash.slice(1).split('/').map(x => { try { return decodeURIComponent(x); } catch (e) { return x; } });
const currentView = () => (hashParts()[0] in VIEWS) ? hashParts()[0] : 'overview';

function render() {
  if (!S) return;
  // #edit/<kimlik>[/sekme]: ayar duzenleyiciyi dogrudan acar (Yapilandirma sekmesinin ustunde)
  if (hashParts()[0] === 'edit' && hashParts()[1]) {
    const [, id, tab] = hashParts();
    history.replaceState(null, '', '#tools/config');
    openConfig(id, tab);
  }
  const v = currentView();
  qa('#nav a').forEach(a => a.classList.toggle('active', a.dataset.view === v));
  qa('.view').forEach(s => s.classList.toggle('active', s.id === 'view-' + v));
  q('#title').textContent = VIEWS[v].title;
  q('#subtitle').textContent = VIEWS[v].sub;
  q('#crumb').textContent = VIEWS[v].title;
  document.title = VIEWS[v].title + ' · phpserver';

  // kenar cubugu
  for (const k of ['apache', 'mariadb']) q('#sdot-' + k).className = 'dot ' + (isOn(k) ? 'on' : 'off');
  q('#sver-apache').textContent = (S.apache.version || '').split('-')[0];
  q('#app-ver').textContent = S.version ? 'phpserver ' + S.version : '';
  q('#sver-mariadb').textContent = S.mariadb.active;
  q('#nav-sites').textContent = S.sites.length || '';
  const pmaLink = q('#nav-pma'), pma = S.phpmyadmin;
  pmaLink.hidden = !(pma && pma.active);
  if (pma) pmaLink.href = pma.url;
  const mailLink = q('#nav-mail'), mp = S.mailpit;
  mailLink.hidden = !(mp && mp.active);
  if (mp) mailLink.href = mp.url;
  const nl = q('#nav-logs'), nLogs = newLogs().length;
  nl.hidden = !nLogs; nl.textContent = nLogs; nl.title = nLogs + ' logda yeni kayıt var';
  if (v !== 'logs') setLive(false, true);
  const upd = (S.updates && S.updates.items) || [];
  const updCount = upd.length + phpNewList().filter(n => n.newer).length;
  const nb = q('#nav-upd'); nb.hidden = !updCount; nb.textContent = updCount;

  // ust eylemler
  const actions = q('#actions'); actions.replaceChildren();
  if (v === 'overview' || v === 'sites') actions.append(btn('Yeni site', { cls: 'primary', onclick: addSiteDialog }, 'plus'));
  if (v === 'updates') actions.append(btn('Kontrol et', { onclick: () => run('update-check', {}, { ok: 'Kontrol tamamlandı', msg: 'Yeni sürümler kontrol ediliyor…' }) }, 'refresh'));

  keepFocus(() => ({ overview: renderOverview, sites: renderSites, php: renderPhp, mariadb: renderDb, updates: renderUpdates, logs: renderLogs, tools: renderTools })[v](q('#view-' + v)));
}
// yeniden cizimde odaktaki (id'li) arama kutusu ve imlec konumu korunur
function keepFocus(fn) {
  const fa = document.activeElement, fid = fa && fa.id;
  let fs = null, fe = null;
  try { fs = fa.selectionStart; fe = fa.selectionEnd; } catch (e) { /* yok */ }
  fn();
  if (fid && fa !== document.activeElement) {
    const n = document.getElementById(fid);
    if (n) { n.focus(); try { if (fs != null) n.setSelectionRange(fs, fe); } catch (e) { /* yok */ } }
  }
}

function svcButton(k) {
  return isOn(k)
    ? btn('Durdur', { cls: 'sm', onclick: () => run('service', { cmd: 'stop', target: k }, { ok: k + ' durduruldu' }) }, 'stop')
    : btn('Başlat', { cls: 'sm primary', onclick: () => run('service', { cmd: 'start', target: k }, { ok: k + ' başlatıldı' }) }, 'play');
}

function renderOverview(root) {
  const c = S.config, upd = (S.updates && S.updates.items) || [];
  const stat = (label, ic, value, meta) => el('div', { class: 'card stat' }, el('div', { class: 'label' }, icon(ic), label), el('div', { class: 'value' }, value), el('div', { class: 'meta' }, meta));
  const status = k => pill(isOn(k) ? 'Çalışıyor' : 'Durdu', isOn(k) ? 'ok' : 'bad');

  setKids(root,
    hostsBanner(),
    phpRecentBanner(),
    upd.length ? el('div', { class: 'banner' }, icon('down'), el('span', {}, upd.length + ' güncelleme mevcut: ' + upd.map(u => KIND_NAMES[u.kind] + ' ' + u.latest).join(', ')),
      el('a', { class: 'btn sm', href: '#updates' }, 'Görüntüle')) : null,
    el('div', { class: 'grid stats' },
      stat('Apache', 'globe', (S.apache.version || '').split('-')[0], [status('apache'), svcButton('apache')]),
      stat('MariaDB', 'db', S.mariadb.active, [status('mariadb'), svcButton('mariadb')]),
      stat('Varsayılan PHP', 'code', c.phpDefault, [el('span', {}, (S.php.find(p => p.default) || {}).version || '')]),
      stat('Siteler', 'globe', String(S.sites.length), [el('span', {}, '.' + c.tld + ' alan adları')])),
    el('div', { class: 'grid two' },
      el('div', { class: 'card' },
        el('div', { class: 'card-h' }, el('h2', {}, 'Siteler'), el('div', { class: 'right' }, el('a', { href: '#sites' }, 'Tümünü yönet'))),
        S.sites.length
          ? el('div', { class: 'quick-sites' }, S.sites.slice(0, 8).map(s =>
              el('a', { href: siteUrl(s), target: '_blank', rel: 'noopener' }, icon('globe'), el('span', { class: 'site-name' }, s.domain), pill('PHP ' + sitePhp(s), s.php === 'default' ? '' : 'accent'))))
          : emptyState('Henüz site yok', 'İlk sitenizi ekleyin; https adresi ve sertifikası otomatik hazırlanır.', 'Yeni site', addSiteDialog)),
      el('div', { class: 'card' },
        el('div', { class: 'card-h' }, el('h2', {}, 'Hızlı PHP değişimi')),
        el('div', { class: 'card-b' },
          el('p', { style: 'margin:0 0 12px;color:var(--muted);font-size:13px' }, 'Kendine özel sürüm seçilmemiş siteler ve komut satırı bu sürümü kullanır.'),
          phpSeg()))));
}

function phpSeg() {
  return el('div', { class: 'seg' }, S.php.map(p => el('button', { class: p.default ? 'active' : '', title: p.default ? 'Varsayılan sürüm' : 'Varsayılan yap',
    onclick: () => !p.default && run('php-default', { branch: p.branch }, { ok: 'Varsayılan PHP artık ' + p.branch, msg: 'PHP ' + p.branch + ' varsayılan yapılıyor…' }) },
    el('b', {}, p.branch), el('small', {}, p.default ? p.version + ' · varsayılan' : p.version))));
}

function emptyState(title, text, label, action) {
  return el('div', { class: 'empty' }, icon('globe'), el('h3', {}, title), el('p', {}, text), label ? btn(label, { cls: 'primary', onclick: action }, 'plus') : null);
}

function renderSites(root) {
  const keepFocus = document.activeElement && document.activeElement.id === 'site-search';
  const search = el('input', { type: 'search', id: 'site-search', placeholder: 'Site ara…', value: siteFilter, style: 'width:240px',
    oninput: e => { siteFilter = e.target.value.toLowerCase(); renderSites(root); } });
  const list = S.sites.filter(s => !siteFilter || s.domain.includes(siteFilter) || s.docroot.toLowerCase().includes(siteFilter));
  setKids(root, hostsBanner(), lanCard(), el('div', { class: 'card' },
    el('div', { class: 'card-h' }, el('h2', {}, S.sites.length + ' site'), el('div', { class: 'right' }, search)),
    !S.sites.length
      ? emptyState('Henüz site yok', 'Bir site eklediğinizde https://ad.' + S.config.tld + ' adresi, SSL sertifikası ve hosts kaydı otomatik oluşturulur.', 'Yeni site', addSiteDialog)
      : !list.length ? el('div', { class: 'empty' }, el('p', {}, 'Aramayla eşleşen site yok.'))
      : el('table', {},
          el('thead', {}, el('tr', {}, el('th', {}, 'Site'), el('th', { style: 'width:200px' }, 'PHP sürümü'),
            S.lan && S.lan.enabled ? el('th', { style: 'width:260px' }, 'Yerel ağ') : null, el('th', { style: 'width:1%' }, ''))),
          el('tbody', {}, list.map(s => el('tr', {},
            el('td', {}, el('a', { class: 'site-name', href: siteUrl(s), target: '_blank', rel: 'noopener' }, s.domain),
              s.hostsOk === false ? el('button', { class: 'pill warn', style: 'margin-left:8px;cursor:pointer', title: 'Yönetici izni ver', onclick: hostsDialog }, 'İzin bekliyor') : null,
              el('span', { class: 'sub' }, 'Klasör: ', el('span', { class: 'mono' }, s.docroot))),
            el('td', {}, el('select', { onchange: e => run('site-php', { name: s.name, branch: e.target.value }, { ok: s.domain + ' → PHP ' + (e.target.value === 'default' ? S.config.phpDefault + ' (varsayılan)' : e.target.value), msg: 'PHP sürümü değiştiriliyor…' }) }, phpOptions(s.php))),
            S.lan && S.lan.enabled ? el('td', {}, siteLanCell(s)) : null,
            el('td', { class: 'actions' },
              el('a', { class: 'btn ghost icon', href: siteUrl(s), target: '_blank', rel: 'noopener', title: 'Tarayıcıda aç' }, icon('ext')),
              btn('', { cls: 'ghost icon', title: 'Klasör yolunu kopyala', onclick: () => copy(s.path) }, 'copy'),
              btn('', { cls: 'ghost icon', title: 'Apache ayarları (bu site)', onclick: () => openConfig('apache-site:' + s.name) }, 'sliders'),
              btn('', { cls: 'ghost icon', title: 'Loglar', onclick: () => goLog('site:' + s.name) }, 'logs'),
              btn('', { cls: 'ghost icon danger', title: 'Siteyi kaldır', onclick: () => confirmDlg(s.domain + ' kaldırılsın mı?', 'Site, sertifikası ve hosts kaydı silinir. Proje dosyalarınıza (' + s.path + ') dokunulmaz.', 'Kaldır', () => run('site-remove', { name: s.name }, { ok: s.domain + ' kaldırıldı' })) }, 'trash'))))))));
  if (keepFocus) { const i = q('#site-search'); i.focus(); i.setSelectionRange(i.value.length, i.value.length); }
}

const phpNewList = () => ((S.updates && S.updates.phpNew) || []);
const phpEolList = () => ((S.updates && S.updates.phpEol) || []);

function installPhpBranch(n) {
  confirmDlg('PHP ' + n.branch + ' kurulsun mu?',
    'PHP ' + n.version + ' indirilip mevcut sürümlerin yanına kurulur. Siteleriniz etkilenmez; istediğiniz siteye ya da varsayılan sürüme sonra seçersiniz. İnternet bağlantısı gerekir, bir-iki dakika sürebilir.',
    'Kur', () => run('php-install', { branch: n.branch }, { ok: 'PHP ' + n.branch + ' kuruldu', msg: 'PHP ' + n.branch + ' indiriliyor ve kuruluyor…' }));
}

function removePhpBranch(p) {
  confirmDlg('PHP ' + p.branch + ' kaldırılsın mı?',
    'PHP ' + p.version + ' ve bu dalın php.ini dosyası silinir. Proje dosyalarınıza dokunulmaz. Gerekirse daha sonra Güncellemeler sayfasından tekrar kurabilirsiniz.',
    'Kaldır', () => run('php-remove', { branch: p.branch }, { ok: 'PHP ' + p.branch + ' kaldırıldı', msg: 'PHP ' + p.branch + ' kaldırılıyor…' }));
}

function phpNewCard(compact) {
  const list = phpNewList();
  if (!list.length) return null;
  return el('div', { class: 'card' },
    el('div', { class: 'card-h' }, el('h2', {}, 'Kurulabilecek PHP sürümleri'),
      el('p', {}, compact ? 'Yeni bir dalı mevcutların yanına kurabilirsiniz.' : 'Mevcut sürümlerin yanına kurulur; siteleriniz etkilenmez.')),
    list.map(n => el('div', { class: 'list-row' },
      el('div', { class: 'ver' }, el('b', {}, n.branch), el('small', {}, n.version)),
      el('div', { class: 'grow' }, n.newer ? pill('Yeni sürüm', 'ok') : n.supported === false ? pill('Desteği bitti', 'warn') : pill('Eski dal'),
        n.newer ? null : el('span', {}, n.supported === false ? 'Yalnızca eski projeler için; güvenlik güncellemesi gelmez' : 'Eski projeler için')),
      el('div', { class: 'end' }, btn('Kur', { cls: 'sm ' + (n.newer ? 'primary' : ''), onclick: () => installPhpBranch(n) }, 'down')))));
}

function phpEolBanner() {
  const eol = phpEolList();
  if (!eol.length) return null;
  return el('div', { class: 'banner warn' }, icon('alert'),
    el('span', {}, 'PHP ' + eol.join(', ') + ' artık desteklenmiyor: güvenlik güncellemesi gelmez. Sitelerinizi daha yeni bir sürüme taşıyıp bu sürümü PHP sayfasından kaldırabilirsiniz.'));
}

function renderPhp(root) {
  const usage = b => S.sites.filter(s => sitePhp(s) === b).length;
  const own = b => S.sites.filter(s => s.php === b).length;   // bu dali acikca secmis siteler
  const eol = phpEolList();
  setKids(root, phpEolBanner(),
    el('div', { class: 'card' },
      el('div', { class: 'card-h' }, el('h2', {}, 'Varsayılan sürüm')),
      el('div', { class: 'card-b' }, phpSeg())),
    el('div', { class: 'card' },
      el('div', { class: 'card-h' }, el('h2', {}, 'Kurulu sürümler'), el('p', {}, 'Xdebug: kod içinde adım adım hata ayıklama (port 9003). Açıkken siteler yavaşlar.')),
      S.php.map(p => {
        const sw = el('input', { type: 'checkbox', checked: p.xdebug, onchange: e => run('xdebug', { branch: p.branch, on: e.target.checked }, { ok: 'Xdebug ' + (e.target.checked ? 'açıldı' : 'kapatıldı') + ' · PHP ' + p.branch, msg: e.target.checked ? 'Xdebug hazırlanıyor…' : 'Xdebug kapatılıyor…' }) });
        return el('div', { class: 'list-row' },
          el('div', { class: 'ver' }, el('b', {}, p.branch), el('small', {}, p.version)),
          el('div', { class: 'grow' },
            p.default ? pill('Varsayılan', 'accent') : null,
            eol.includes(p.branch) ? pill('Desteği bitti', 'warn') : null,
            pill(usage(p.branch) + ' site'),
            p.xdebug ? pill('Xdebug ' + (p.xdebugVersion || ''), 'warn') : null),
          el('div', { class: 'end' },
            el('label', { class: 'switch', title: 'Xdebug' }, sw, el('span', { class: 'track' }), el('span', { style: 'font-size:13px;color:var(--muted)' }, 'Xdebug')),
            btn('Ayarlar', { cls: 'sm', title: 'php.ini: kolay ayarlar, eklentiler ve dosya düzenleyici', onclick: () => openConfig('php:' + p.branch) }, 'sliders'),
            btn('Log', { cls: 'sm', onclick: () => goLog('php:' + p.branch) }, 'logs'),
            p.default ? null : btn('Varsayılan yap', { cls: 'sm', onclick: () => run('php-default', { branch: p.branch }, { ok: 'Varsayılan PHP artık ' + p.branch }) }),
            btn('', { cls: 'ghost icon sm danger', disabled: p.default || own(p.branch) > 0 || S.php.length < 2,
              title: p.default ? 'Varsayılan sürüm kaldırılamaz' : own(p.branch) ? own(p.branch) + ' site bu sürümü kullanıyor; önce o sitelerin PHP sürümünü değiştirin' : 'PHP ' + p.branch + ' sürümünü kaldır',
              onclick: () => removePhpBranch(p) }, 'trash')));
      })),
    phpNewCard(true));
}

// phpMyAdmin: kuruluysa yeni sekmede acar, degilse kurar
function pmaButton() {
  const p = S.phpmyadmin;
  if (p && p.active) return el('a', { class: 'btn sm primary', href: p.url, target: '_blank', rel: 'noopener', title: p.url }, icon('table'), 'phpMyAdmin');
  if (p) return el('span', { style: 'color:var(--muted);font-size:12.5px' }, '"phpmyadmin" adlı bir site phpMyAdmin adresini kullanıyor');
  return btn('phpMyAdmin kur', { cls: 'sm', onclick: () => run('pma-install', {}, { ok: 'phpMyAdmin kuruldu', msg: 'phpMyAdmin kuruluyor…' }) }, 'down');
}

function renderDb(root) {
  const c = S.config;
  const kv = (k, v, copyVal) => [el('dt', {}, k), el('dd', {}, v), copyVal != null ? btn('', { cls: 'ghost icon sm', title: 'Kopyala', onclick: () => copy(copyVal) }, 'copy') : el('span')];
  setKids(root, el('div', { class: 'grid two' },
    el('div', { class: 'card' },
      el('div', { class: 'card-h' }, el('h2', {}, 'Sürümler'), el('p', {}, 'Aynı anda bir sürüm çalışır; her sürümün veritabanları ayrıdır.')),
      S.mariadb.installed.map(d => {
        const act = d.branch === S.mariadb.active;
        return el('div', { class: 'list-row' },
          el('div', { class: 'ver' }, el('b', {}, d.branch), el('small', {}, d.version)),
          el('div', { class: 'grow' }, act ? pill(isOn('mariadb') ? 'Aktif · çalışıyor' : 'Aktif · durdu', isOn('mariadb') ? 'ok' : 'bad') : null),
          el('div', { class: 'end' }, btn('Ayarlar', { cls: 'sm', title: 'my.custom.ini', onclick: () => openConfig('mariadb:' + d.branch) }, 'sliders'),
            act ? btn('Log', { cls: 'sm', onclick: () => goLog('mariadb') }, 'logs') : null, act ? svcButton('mariadb')
            : btn('Bu sürüme geç', { cls: 'sm', onclick: () => confirmDlg('MariaDB ' + d.branch + ' sürümüne geçilsin mi?', 'Şu anki sürüm (' + S.mariadb.active + ') durdurulur ve ' + d.branch + ' başlatılır. ' + d.branch + ' kendi veritabanlarıyla açılır; mevcut veritabanlarınız silinmez, ' + S.mariadb.active + ' sürümüne döndüğünüzde yerinde olur.', 'Geç', () => run('db-use', { branch: d.branch }, { ok: 'MariaDB ' + d.branch + ' aktif', msg: 'MariaDB ' + d.branch + ' başlatılıyor…' })) })));
      })),
    el('div', { class: 'card' },
      el('div', { class: 'card-h' }, el('h2', {}, 'Bağlantı bilgileri'), el('div', { class: 'right' }, pmaButton())),
      el('div', { class: 'card-b' },
        el('dl', { class: 'kv', style: 'margin:0' },
          kv('Sunucu', '127.0.0.1', '127.0.0.1'), kv('Port', String(c.ports.db), String(c.ports.db)),
          kv('Kullanıcı', 'root', 'root'), kv('Şifre', c.dbRootPassword ? '••••••' : '(boş)', null)),
        el('p', { style: 'margin:16px 0 0;color:var(--muted);font-size:12.5px' }, 'Sadece bu bilgisayardan erişilebilir. Bellek, paket boyutu, SQL modu gibi ayarlar için sürümün yanındaki ', el('b', {}, 'Ayarlar'), ' düğmesini kullanın.')))));
}

const KIND_NAMES = { php: 'PHP', mariadb: 'MariaDB', apache: 'Apache', xdebug: 'Xdebug', phpmyadmin: 'phpMyAdmin', mailpit: 'Mailpit' };

function renderUpdates(root) {
  const u = S.updates || {}, items = u.items || [];
  const NAMES = KIND_NAMES;
  const rb = [];
  for (const p of S.php) if (p.previous) rb.push(['php', p.branch, p.version, p.previous]);
  for (const d of S.mariadb.installed) if (d.previous) rb.push(['mariadb', d.branch, d.version, d.previous]);
  if (S.apache.previous) rb.push(['apache', '', S.apache.version, S.apache.previous]);
  if (S.phpmyadmin && S.phpmyadmin.previous) rb.push(['phpmyadmin', '', S.phpmyadmin.version, S.phpmyadmin.previous]);
  if (S.mailpit && S.mailpit.previous) rb.push(['mailpit', '', S.mailpit.version, S.mailpit.previous]);

  setKids(root, phpEolBanner(),
    el('div', { class: 'card' },
      el('div', { class: 'card-h' }, el('h2', {}, items.length ? items.length + ' güncelleme mevcut' : 'Güncellemeler'),
        el('p', {}, u.checked ? 'Son kontrol: ' + u.checked : 'Henüz kontrol edilmedi'),
        el('div', { class: 'right' }, items.length ? btn('Hepsini güncelle', { cls: 'primary', onclick: () => confirmDlg('Güncellemeler kurulsun mu?', 'Yeni sürümler indirilip kurulur. Eski sürümler yedek olarak kalır; sorun olursa tek tıkla geri dönebilirsiniz. Ayarlarınız ve veritabanlarınız korunur. Birkaç dakika sürebilir.', 'Güncelle', () => run('update-apply', {}, { ok: 'Güncelleme tamamlandı', msg: 'Güncelleniyor, lütfen bekleyin…' })) }, 'down') : null)),
      items.length
        ? items.map(it => el('div', { class: 'list-row' },
            el('div', { class: 'ver' }, el('b', { style: 'font-size:15px' }, NAMES[it.kind] + (it.branch ? ' ' + it.branch : ''))),
            el('div', { class: 'grow mono' }, it.current, ' → ', el('strong', { style: 'color:var(--ok)' }, it.latest))))
        : el('div', { class: 'empty' }, icon('check'), el('h3', {}, u.checked ? 'Her şey güncel' : 'Kontrol edilmedi'),
            el('p', {}, u.checked ? 'Kurulu tüm bileşenler en son sürümde.' : 'Yeni sürüm olup olmadığını görmek için kontrol edin.'),
            btn('Şimdi kontrol et', { onclick: () => run('update-check', {}, { ok: 'Kontrol tamamlandı', msg: 'Yeni sürümler kontrol ediliyor…' }) }, 'refresh'))),
    phpNewCard(false),
    el('div', { class: 'card' },
      el('div', { class: 'card-h' }, el('h2', {}, 'Geri al'), el('p', {}, 'Güncellemeden sonra sorun olursa önceki sürüme dönün.')),
      rb.length
        ? rb.map(([kind, branch, cur, prev]) => el('div', { class: 'list-row' },
            el('div', { class: 'ver' }, el('b', { style: 'font-size:15px' }, NAMES[kind] + (branch ? ' ' + branch : ''))),
            el('div', { class: 'grow mono' }, cur, ' → ', prev),
            el('div', { class: 'end' }, btn('Geri al', { cls: 'sm', onclick: () => confirmDlg(NAMES[kind] + ' ' + branch + ' geri alınsın mı?', cur + ' sürümünden ' + prev + ' sürümüne dönülecek. Ayarlarınız korunur.', 'Geri al', () => run('rollback', { kind, branch }, { ok: 'Geri alındı: ' + prev })) }, 'undo'))))
        : el('div', { class: 'card-b', style: 'color:var(--muted)' }, 'Geri dönülebilecek eski sürüm yok. Bir güncelleme yaptığınızda önceki sürüm burada görünür.')));
}

// E-posta (Mailpit): projeler icin SMTP ayarlari; kurulu degilse kurma dugmesi
function mailCard() {
  const m = S.mailpit;
  const head = (right) => el('div', { class: 'card-h' }, el('h2', {}, 'E-posta (Mailpit)'),
    el('p', {}, 'Projelerin gönderdiği e-postalar gerçek alıcılara gitmez, burada toplanır.'), el('div', { class: 'right' }, right));
  if (!m) return el('div', { class: 'card' }, head(btn('Mailpit kur', { cls: 'primary', onclick: () => run('mail-install', {}, { ok: 'Mailpit kuruldu', msg: 'Mailpit kuruluyor…' }) }, 'down')));
  const port = String(m.smtpPort);
  const env = 'MAIL_MAILER=smtp\nMAIL_HOST=127.0.0.1\nMAIL_PORT=' + port + '\nMAIL_USERNAME=null\nMAIL_PASSWORD=null\nMAIL_ENCRYPTION=null';
  const kv = (k, v) => [el('dt', {}, k), el('dd', {}, v), btn('', { cls: 'ghost icon sm', title: 'Kopyala', onclick: () => copy(v) }, 'copy')];
  return el('div', { class: 'card' },
    head(m.active ? el('a', { class: 'btn sm primary', href: m.url, target: '_blank', rel: 'noopener', title: m.url }, icon('mail'), 'Gelen e-postalar') : null),
    el('div', { class: 'card-b' },
      el('dl', { class: 'kv', style: 'margin:0' }, kv('SMTP sunucu', '127.0.0.1'), kv('Port', port)),
      el('p', { style: 'margin:14px 0 6px;color:var(--muted);font-size:12.5px' }, 'PHP mail() ve WordPress ayar gerektirmez. Laravel için .env:'),
      el('div', { style: 'display:flex;gap:8px;align-items:flex-start' },
        el('pre', { class: 'mono', style: 'margin:0;flex:1;font-size:12.5px;background:var(--bg);padding:10px 12px;border-radius:8px;border:1px solid var(--line)' }, env),
        btn('', { cls: 'ghost icon sm', title: 'Kopyala', onclick: () => copy(env) }, 'copy'))));
}

// ---------------------------------------------------------- bicimlendirme
const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
function fmtSize(n) {
  if (n == null) return '';
  if (n < 1024) return n + ' B';
  if (n < 1048576) return (n / 1024).toFixed(n < 10240 ? 1 : 0) + ' KB';
  return (n / 1048576).toFixed(1) + ' MB';
}
function fmtUptime(iso) {
  if (!iso) return '—';
  let s = Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
  const d = Math.floor(s / 86400); s -= d * 86400;
  const h = Math.floor(s / 3600); s -= h * 3600;
  const m = Math.floor(s / 60);
  return d ? d + ' gün ' + h + ' sa' : h ? h + ' sa ' + m + ' dk' : m ? m + ' dk' : 'az önce';
}
function fmtAgo(unix) {
  if (!unix) return '';
  const s = Date.now() / 1000 - unix;
  if (s < 60) return 'az önce';
  if (s < 3600) return Math.floor(s / 60) + ' dk önce';
  if (s < 86400) return Math.floor(s / 3600) + ' sa önce';
  return Math.floor(s / 86400) + ' gün önce';
}
// metinde aranan ifadeyi <mark> ile isaretler (HTML guvenli)
function markText(text, needle) {
  if (!needle) return esc(text);
  const low = text.toLowerCase();
  let out = '', i = 0, j;
  while ((j = low.indexOf(needle, i)) !== -1) {
    out += esc(text.slice(i, j)) + '<mark>' + esc(text.slice(j, j + needle.length)) + '</mark>';
    i = j + needle.length;
  }
  return out + esc(text.slice(i));
}
const loadingBox = (msg = 'Yükleniyor…') => el('div', { class: 'loading' }, el('div', { class: 'spinner' }), msg);
const siteDomain = name => ((S.sites || []).find(s => s.name === name) || {}).domain || name;

// ---------------------------------------------------------- loglar
const LG = { id: null, lines: 1000, rows: [], partial: '', offset: 0, live: false, timer: null, wrap: false, q: '',
  lv: { error: true, warn: true, note: true, info: true }, st: { 2: true, 3: true, 4: true, 5: true }, meta: null, toBottom: true };
try {
  const p = JSON.parse(localStorage.getItem('phpserver.logprefs') || '{}');
  if ([200, 1000, 5000].includes(p.lines)) LG.lines = p.lines;
  LG.wrap = !!p.wrap;
} catch (e) { /* yok */ }
function saveLogPrefs() { try { localStorage.setItem('phpserver.logprefs', JSON.stringify({ lines: LG.lines, wrap: LG.wrap })); } catch (e) { /* yok */ } }

// "yeni kayit" isareti: her logun son gorulen boyutu tarayicida saklanir
function logSeen() { try { return JSON.parse(localStorage.getItem('phpserver.logseen') || 'null'); } catch (e) { return null; } }
function saveSeen(o) { try { localStorage.setItem('phpserver.logseen', JSON.stringify(o)); } catch (e) { /* yok */ } }
function markSeen(id, size) { const o = logSeen() || {}; o[id] = size; saveSeen(o); }
function newLogs() {
  if (!LOGS) return [];
  let seen = logSeen();
  if (!seen) { seen = {}; for (const l of LOGS) seen[l.id] = l.size; saveSeen(seen); }   // ilk kullanim: hepsi gorulmus
  return LOGS.filter(l => l.kind !== 'access' && l.size > (seen[l.id] ?? 0) && !(currentView() === 'logs' && l.id === LG.id));
}
const goLog = id => { location.hash = '#logs/' + encodeURIComponent(id); };
async function loadLogList() {
  try { const r = await api('log-list'); if (r.ok) LOGS = r.logs; } catch (e) { /* panel mesgul */ }
}

// Satirin seviyesi: error | warn | note | info; null = onceki satirin devami (yigin izi vb.)
function lineLevel(line) {
  if (!line.trim()) return null;
  if (/^\s|^#\d|^Stack trace|^\s*thrown in|^Next /.test(line)) return null;
  if (/PHP (Fatal error|Parse error|Recoverable fatal error)|\[(\w+:)?(error|crit|alert|emerg)\]|level=(error|fatal)|\bUncaught\b/i.test(line)) return 'error';
  if (/PHP Warning|\[(\w+:)?warn(ing)?\]|level=warn/i.test(line)) return 'warn';
  if (/PHP (Notice|Deprecated|Strict)|\[(\w+:)?(notice|note)\]/i.test(line)) return 'note';
  return 'info';
}
const LEVELS = [['error', 'Hata'], ['warn', 'Uyarı'], ['note', 'Bildirim'], ['info', 'Diğer']];
const ACC_RE = /^(\S+) \S+ \S+ \[([^\]]+)\] "(\S+)(?: (\S*))?[^"]*" (\d{3}) (\S+)(?: "([^"]*)" "([^"]*)")?/;

function logMeta() { return (LOGS || []).find(l => l.id === LG.id) || { id: LG.id, label: LG.id, kind: 'error', group: '' }; }
function logTitle(m) {
  if (m.site) return siteDomain(m.site) + (m.kind === 'access' ? ' · erişim logu' : ' · hata logu');
  return m.label;
}

function renderLogs(root) {
  if (!LOGS) { setKids(root, loadingBox('Loglar yükleniyor…')); loadLogList().then(() => { if (currentView() === 'logs') render(); }); return; }
  let want = hashParts()[1] || LG.id || 'apache';
  if (!LOGS.some(l => l.id === want)) want = LOGS[0] ? LOGS[0].id : 'apache';
  const layout = root.querySelector('.logs-layout');
  if (layout && want === LG.id) { layout.firstChild.replaceWith(logSrcCard()); return; }   // sadece liste tazelenir
  if (want !== LG.id) { LG.id = want; LG.rows = []; LG.partial = ''; LG.offset = 0; LG.q = ''; LG.toBottom = true; }
  setKids(root, el('div', { class: 'logs-layout' }, logSrcCard(), logViewerCard()));
  loadLog(true);
}

function logSrcCard() {
  const seen = logSeen() || {};
  const groups = {};
  for (const l of LOGS) (groups[l.group] = groups[l.group] || []).push(l);
  return el('div', { class: 'card log-src' }, Object.entries(groups).map(([g, list]) => [
    el('div', { class: 'grp' }, g),
    list.map(l => el('button', { class: 'item' + (l.id === LG.id ? ' active' : '') + (l.size ? '' : ' empty-log'), type: 'button',
      title: (l.site ? siteDomain(l.site) + ' · ' + (l.kind === 'access' ? 'erişim' : 'hata') : l.label) + (l.mtime ? ' · son kayıt ' + fmtAgo(l.mtime) : ''),
      onclick: () => goLog(l.id) },
      icon(l.kind === 'access' ? 'activity' : l.kind === 'php' ? 'code' : 'file'),
      el('span', { class: 'lbl' }, l.site ? siteDomain(l.site) : l.label),
      l.site ? el('span', { class: 'kind' }, l.kind === 'access' ? 'erişim' : 'hata') : null,
      l.kind !== 'access' && l.id !== LG.id && l.size > (seen[l.id] ?? 0) ? el('span', { class: 'new', title: 'Yeni kayıt var' }) : null,
      el('span', { class: 'sz' }, l.size ? fmtSize(l.size) : '—')))]));
}

function liveButton() {
  return btn(LG.live ? 'Canlı' : 'Canlı takip', { cls: 'sm toggle-btn' + (LG.live ? ' on' : ''), title: LG.live ? 'Canlı takibi durdur' : 'Yeni satırları 2 saniyede bir otomatik getir',
    onclick: () => setLive(!LG.live) }, LG.live ? 'pause' : 'activity');
}
function setLive(on, quiet) {
  if (!on && !LG.live) return;
  LG.live = on;
  clearInterval(LG.timer);
  if (on) LG.timer = setInterval(() => { if (!document.hidden && currentView() === 'logs') loadLog(false); }, 2000);
  if (!quiet) { const b = q('#log-live'); if (b) { const n = liveButton(); n.id = 'log-live'; b.replaceWith(n); } }
  const f = q('#log-livedot'); if (f) f.hidden = !on;
}

function logViewerCard() {
  const m = logMeta();
  const search = el('input', { type: 'search', id: 'log-search', placeholder: m.kind === 'access' ? 'Adres, IP, durum kodu ara…' : 'Loglarda ara…', value: LG.q,
    oninput: e => { LG.q = e.target.value; paintLog(); } });
  const lines = el('select', { title: 'Gösterilecek satır sayısı', onchange: e => { LG.lines = +e.target.value; saveLogPrefs(); LG.toBottom = true; loadLog(true); } },
    [200, 1000, 5000].map(n => el('option', { value: n, selected: LG.lines === n }, 'Son ' + n + ' satır')));
  const live = liveButton(); live.id = 'log-live';
  const wrap = btn('', { cls: 'sm icon toggle-btn' + (LG.wrap ? ' on' : ''), title: 'Uzun satırları kaydır', onclick: e => {
    LG.wrap = !LG.wrap; saveLogPrefs(); e.currentTarget.classList.toggle('on', LG.wrap); q('#logview').classList.toggle('wrap', LG.wrap); } }, 'wrap');
  return el('div', { class: 'card' },
    el('div', { class: 'log-head' },
      el('h2', {}, logTitle(m)),
      el('span', { class: 'path mono', id: 'log-path' }, ''),
      el('div', { class: 'row' },
        live, btn('', { cls: 'sm icon', title: 'Yenile', onclick: () => loadLog(true) }, 'refresh'),
        btn('', { cls: 'ghost icon sm', title: 'Görünen satırları kopyala', onclick: () => { const v = q('#logview'); navigator.clipboard.writeText(v.innerText).then(() => toast('Görünen satırlar kopyalandı', 'info')); } }, 'copy'),
        btn('', { cls: 'ghost icon sm', title: 'Log dosyasını indir', onclick: downloadLog }, 'down'),
        btn('Temizle', { cls: 'sm danger', title: 'Log dosyasını boşalt', onclick: clearLog }, 'eraser'))),
    el('div', { class: 'log-tools' }, search, el('div', { class: 'row', id: 'log-chips' }), el('span', { class: 'spacer' }), lines, wrap),
    el('div', { class: 'logview' + (LG.wrap ? ' wrap' : ''), id: 'logview' }, loadingBox()),
    el('div', { class: 'log-foot' }, el('span', { id: 'log-count' }), el('span', { class: 'spacer' }),
      el('span', { class: 'row', id: 'log-livedot', hidden: !LG.live }, el('span', { class: 'live-dot' }), 'Canlı takip açık'), el('span', { id: 'log-size' })));
}

async function loadLog(full) {
  const id = LG.id;
  let r;
  try { r = await api('log', full ? { which: id, lines: LG.lines } : { which: id, lines: LG.lines, offset: LG.offset }); }
  catch (e) { return; }
  if (id !== LG.id || currentView() !== 'logs') return;
  const view = q('#logview');
  if (!view) return;
  if (!r.ok) { setKids(view, el('div', { class: 'empty' }, el('p', {}, r.output || 'Log okunamadı'))); return; }
  LG.meta = r;
  let fresh = 0;
  if (r.append) {
    if (r.content) {
      const parts = (LG.partial + r.content).split(/\r?\n/);
      LG.partial = parts.pop();
      fresh = parts.length;
      LG.rows.push(...parts);
      if (LG.rows.length > LG.lines) LG.rows.splice(0, LG.rows.length - LG.lines);
    }
  } else {
    LG.rows = r.content ? r.content.split(/\r?\n/) : [];
    LG.partial = '';
    LG.toBottom = true;
  }
  LG.offset = r.offset;
  markSeen(id, r.size);
  const meta = (LOGS || []).find(l => l.id === id);
  if (meta && meta.size !== r.size) { meta.size = r.size; meta.mtime = Date.now() / 1000; }
  q('#log-path').textContent = r.path; q('#log-path').title = r.path;
  q('#log-size').textContent = r.exists ? fmtSize(r.size) : '';
  if (fresh || !r.append) paintLog(fresh);
}

function chip(cls, label, n, on, onclick) {
  return el('button', { type: 'button', class: 'chip ' + cls + (on ? ' on' : ''), title: on ? label + ' satırlarını gizle' : label + ' satırlarını göster', onclick }, label, el('span', { class: 'n' }, String(n)));
}

function paintLog(fresh = 0) {
  const view = q('#logview');
  if (!view) return;
  const m = logMeta(), r = LG.meta || {};
  const atBottom = view.scrollHeight - view.scrollTop - view.clientHeight < 60;
  const needle = LG.q.trim().toLowerCase();
  const total = LG.rows.length;
  let html = '', shown = 0;
  if (m.kind === 'access') {
    const counts = { 2: 0, 3: 0, 4: 0, 5: 0 };
    const rows = LG.rows.filter(l => l.trim()).map(l => {
      const x = l.match(ACC_RE);
      if (!x) return { raw: l, cls: 0 };
      const c = +x[5][0];
      if (counts[c] != null) counts[c]++;
      return { raw: l, ip: x[1], time: x[2].replace(/^(\d+\/\w+)\/\d+:(\S+).*/, '$1 $2'), method: x[3], url: x[4] || '', status: x[5], size: x[6], ref: x[7], ua: x[8], cls: c };
    });
    for (const x of rows) {
      if (x.cls && LG.st[x.cls] === false) continue;
      if (needle && !x.raw.toLowerCase().includes(needle)) continue;
      shown++;
      html += x.ip
        ? '<tr title="' + esc((x.ua || '') + (x.ref && x.ref !== '-' ? '\nReferer: ' + x.ref : '')) + '"><td>' + esc(x.time) + '</td><td>' + markText(x.ip, needle) + '</td><td>' + esc(x.method) +
          '</td><td class="url">' + markText(x.url, needle) + '</td><td><span class="st s' + x.cls + '">' + x.status + '</span></td><td class="num">' + (x.size === '-' ? '' : esc(fmtSize(+x.size))) + '</td></tr>'
        : '<tr><td colspan="6">' + markText(x.raw, needle) + '</td></tr>';
    }
    if (html) html = '<table class="access"><thead><tr><th>Zaman</th><th>IP</th><th>Metot</th><th>Adres</th><th>Durum</th><th style="text-align:right">Boyut</th></tr></thead><tbody>' + html + '</tbody></table>';
    setKids(q('#log-chips'), [['2', '2xx'], ['3', '3xx'], ['4', '4xx'], ['5', '5xx']].map(([k, l]) =>
      chip('s' + k, l, counts[k], LG.st[k], () => { LG.st[k] = !LG.st[k]; paintLog(); })));
  } else {
    const counts = { error: 0, warn: 0, note: 0, info: 0 };
    let prev = 'info';
    const lv = LG.rows.map(line => { const x = lineLevel(line) || prev; prev = x; counts[x]++; return x; });
    for (let i = 0; i < total; i++) {
      if (!LG.lv[lv[i]]) continue;
      const line = LG.rows[i];
      if (needle && !line.toLowerCase().includes(needle)) continue;
      shown++;
      html += '<div class="ll lv-' + lv[i] + (i >= total - fresh ? ' fresh' : '') + '"><span class="ln">' + (i + 1) + '</span><span class="lt">' + (markText(line, needle) || ' ') + '</span></div>';
    }
    setKids(q('#log-chips'), LEVELS.map(([k, l]) => chip(k, l, counts[k], LG.lv[k], () => { LG.lv[k] = !LG.lv[k]; paintLog(); })));
  }
  if (!html) {
    const msg = r.exists === false ? ['Log dosyası henüz oluşmadı', 'İlk kayıt yazıldığında burada görünür.']
      : !total ? ['Log boş', 'Henüz kayıt yok.'] : ['Eşleşen satır yok', 'Arama ya da filtreleri değiştirin.'];
    setKids(view, el('div', { class: 'empty' }, icon('check'), el('h3', {}, msg[0]), el('p', {}, msg[1])));
  } else view.innerHTML = html;
  q('#log-count').textContent = total ? (shown === total ? total + ' satır' : shown + ' / ' + total + ' satır gösteriliyor') : '';
  if (LG.toBottom || (fresh && atBottom)) { view.scrollTop = view.scrollHeight; LG.toBottom = false; }
}

async function downloadLog() {
  const r = await fetch('/api', { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-Phpserver': '1' },
    body: JSON.stringify({ action: 'log-download', which: LG.id }) });
  if (r.status === 401) { location.reload(); return; }
  if (!r.ok) { toast('Log indirilemedi', 'err'); return; }
  const blob = await r.blob();
  const name = ((r.headers.get('Content-Disposition') || '').match(/filename="([^"]+)"/) || [])[1] || 'log.txt';
  const a = el('a', { href: URL.createObjectURL(blob), download: name });
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 10000);
}

function clearLog() {
  const m = logMeta();
  confirmDlg(logTitle(m) + ' temizlensin mi?', 'Dosyadaki tüm kayıtlar silinir; bu işlem geri alınamaz. Gerekirse önce İndir düğmesiyle bir kopyasını alın.', 'Temizle', async () => {
    const r = await api('log-clear', { which: LG.id });
    if (!r.ok) { showOutput('Log temizlenemedi', r.output); return; }
    toast('Log temizlendi');
    LG.offset = 0;
    await loadLog(true);
    await loadLogList(); render();
  }, true);
}

function phpRecent() {
  let errors = 0, warnings = 0, first = null;
  for (const l of LOGS || []) {
    if (l.kind !== 'php' || !l.recent) continue;
    errors += l.recent.errors; warnings += l.recent.warnings;
    if (!first && (l.recent.errors || l.recent.warnings)) first = l.id;
  }
  return { errors, warnings, first };
}
function phpRecentBanner() {
  const r = phpRecent();
  if (!r.errors && !r.warnings) return null;
  const parts = [r.errors ? r.errors + ' hata' : '', r.warnings ? r.warnings + ' uyarı' : ''].filter(Boolean).join(', ');
  return el('div', { class: 'banner' + (r.errors ? ' warn' : '') }, icon('alert'), el('span', {}, 'Son 24 saatte PHP loglarında ' + parts + ' var.'),
    btn('Loglara git', { cls: 'sm', onclick: () => goLog(r.first) }, 'logs'));
}

// ---------------------------------------------------------- araclar
const TOOL_TABS = [['services', 'Servisler', 'server'], ['config', 'Yapılandırma', 'sliders'], ['doctor', 'Sorun tespiti', 'bug'], ['info', 'Bilgi', 'info']];
let SVC = null, SVC_AT = 0, CFG = null, DOC = null;
const LASTERR = {};
const INFO = { kind: null, text: '', loading: false, q: '' };
const toolTab = () => TOOL_TABS.some(t => t[0] === hashParts()[1]) ? hashParts()[1] : 'services';

function renderTools(root) {
  const tab = toolTab();
  const body = el('div', { class: 'stack' });
  setKids(root, el('div', { class: 'tabs' }, TOOL_TABS.map(([k, l, ic]) => el('a', { href: '#tools/' + k, class: k === tab ? 'active' : '' }, icon(ic), l))), body);
  ({ services: toolsServices, config: toolsConfig, doctor: toolsDoctor, info: toolsInfo })[tab](body);
}
const rerenderTools = tab => { if (currentView() === 'tools' && toolTab() === tab) keepFocus(() => renderTools(q('#view-tools'))); };

function pickErrors(text) {
  const out = [];
  for (const line of String(text || '').split(/\r?\n/)) {
    const lv = lineLevel(line);
    if (lv === 'error' || lv === 'warn') out.push([lv, line]);
  }
  return out.slice(-3);
}
async function loadServices() {
  if (loadServices.busy) return;
  loadServices.busy = true;
  try {
    const names = ['apache', 'mariadb', 'mailpit'];
    const [r, ...logs] = await Promise.all([api('services'), ...names.map(w => api('log', { which: w, lines: 200 }).catch(() => null))]);
    if (r.ok) SVC = r.services;
    names.forEach((w, i) => { LASTERR[w] = logs[i] && logs[i].ok ? pickErrors(logs[i].content) : []; });
  } catch (e) { /* panel mesgul */ }
  finally { SVC_AT = Date.now(); loadServices.busy = false; }
  rerenderTools('services');
}

function toolsServices(body) {
  if (Date.now() - SVC_AT > 15000) loadServices();
  const comps = [['apache', 'Apache'], ['mariadb', 'MariaDB']];
  if (S.mailpit) comps.push(['mailpit', 'Mailpit']);
  setKids(body, el('div', { class: 'svc-cards' }, comps.map(([k, l]) => svcCard(k, l))), mailCard());
}

function svcCard(k, label) {
  const on = isOn(k), d = SVC && SVC[k];
  const ver = k === 'apache' ? (S.apache.version || '').split('-')[0]
    : k === 'mariadb' ? ((S.mariadb.installed.find(x => x.branch === S.mariadb.active) || {}).version || S.mariadb.active) : (S.mailpit.version || '');
  const cfg = k === 'apache' ? 'apache' : k === 'mariadb' ? 'mariadb:' + S.mariadb.active : null;
  const errs = LASTERR[k] || [];
  const dd = v => el('dd', {}, d ? v : '…');
  return el('div', { class: 'card svc-card' },
    el('div', { class: 'card-h' }, el('h2', {}, el('span', { class: 'dot ' + (on ? 'on' : 'off') }), label),
      el('div', { class: 'right' }, pill(on ? 'Çalışıyor' : 'Durdu', on ? 'ok' : 'bad'))),
    el('div', { class: 'card-b' },
      el('dl', {},
        el('dt', {}, 'Sürüm'), el('dd', {}, ver || '—'),
        el('dt', {}, 'Çalışma süresi'), dd(on && d ? fmtUptime(d.started) : '—'),
        el('dt', {}, 'Bellek'), dd(on && d ? d.memoryMB + ' MB' + (d.procs > 1 ? ' · ' + d.procs + ' işlem' : '') : '—'),
        el('dt', {}, 'PID'), dd(on && d && d.pid ? String(d.pid) : '—'),
        el('dt', {}, 'Portlar'), dd(d ? d.ports.join(', ') : '')),
      errs.length ? el('div', { class: 'lasterr', title: 'Logdaki son hata/uyarı satırları' },
        errs.map(([lv, line]) => el('div', { class: lv === 'error' ? 'e' : 'w' }, line))) : null),
    el('div', { class: 'acts' },
      on ? btn('Durdur', { cls: 'sm', onclick: () => svcAction('stop', k, label) }, 'stop') : btn('Başlat', { cls: 'sm primary', onclick: () => svcAction('start', k, label) }, 'play'),
      btn('Yeniden başlat', { cls: 'sm', onclick: () => svcAction('restart', k, label) }, 'refresh'),
      el('span', { class: 'spacer' }),
      btn('', { cls: 'sm ghost icon', title: label + ' logu', onclick: () => goLog(k) }, 'logs'),
      cfg ? btn('', { cls: 'sm ghost icon', title: label + ' ayarları', onclick: () => openConfig(cfg) }, 'sliders') : null));
}
async function svcAction(cmd, k, label) {
  const done = { start: 'başlatıldı', stop: 'durduruldu', restart: 'yeniden başlatıldı' }[cmd];
  await run('service', { cmd, target: k }, { ok: label + ' ' + done, msg: label + (cmd === 'stop' ? ' durduruluyor…' : ' başlatılıyor…') });
  SVC_AT = 0;
  rerenderTools('services');
}

async function loadConfigList() {
  try { const r = await api('config-list'); CFG = r.ok ? r.files : []; } catch (e) { CFG = []; }
  rerenderTools('config');
}
function toolsConfig(body) {
  if (!CFG || CFG.filter(f => f.id.startsWith('apache-site:')).length !== S.sites.length) {
    setKids(body, loadingBox('Ayar dosyaları okunuyor…'));
    if (!toolsConfig.busy) { toolsConfig.busy = true; loadConfigList().finally(() => { toolsConfig.busy = false; }); }
    return;
  }
  const by = p => CFG.filter(f => f.id === p || f.id.startsWith(p + ':'));
  const row = (f, ic, title, sub, extra) => el('div', { class: 'cfg-row' },
    el('div', { class: 'ic' }, icon(ic)),
    el('div', { class: 'what' }, el('b', {}, title), el('span', { class: 'sub mono', title: f.path }, sub || f.path)),
    el('div', { class: 'row small muted' }, f.backups ? pill(f.backups + ' yedek') : null, f.mtime ? el('span', { title: 'Son değişiklik' }, f.mtime) : f.exists ? null : el('span', {}, 'Henüz ayar yok')),
    el('div', { class: 'end' }, extra, btn('Düzenle', { cls: 'sm primary', onclick: () => openConfig(f.id) }, 'sliders')));
  const gen = (id, title) => btn('', { cls: 'sm ghost icon', title: title + ' (phpserver üretir; sadece okunur)', onclick: () => openGenerated(id, title) }, 'eye');
  const card = (title, sub, rows) => el('div', { class: 'card' }, el('div', { class: 'card-h' }, el('h2', {}, title), el('p', {}, sub)), rows);
  setKids(body,
    el('div', { class: 'banner' }, icon('info'), el('span', {}, 'Kaydettiğiniz her dosya önce kontrol edilir (Apache: httpd -t, PHP: php -c, MariaDB: mariadbd). Hata varsa eski hali korunur; servis başlamazsa otomatik geri alınır. Her kayıtta yedek alınır (son 10).')),
    card('Apache', 'Tüm siteler için geçerli ek ayarlar ve modüller', [
      ...by('apache').map(f => row(f, 'globe', 'Genel Apache ayarları', null, gen('httpd', 'httpd.conf')))]),
    card('PHP', 'Her sürümün kendi php.ini dosyası', by('php').map(f => row(f, 'code', 'PHP ' + f.branch + ' · php.ini'))),
    card('MariaDB', 'Kendi ayarlarınız (my.custom.ini); phpserver ayarlarından sonra yüklenir', by('mariadb').map(f =>
      row(f, 'db', 'MariaDB ' + f.branch + (f.branch === S.mariadb.active ? ' (aktif)' : ''), null, gen('myini:' + f.branch, 'my.ini · MariaDB ' + f.branch)))),
    card('Siteye özel Apache ayarları', 'Sitenin <VirtualHost> bloğuna eklenir: başlık, yönlendirme, vekil (proxy), takma ad…',
      by('apache-site').length ? by('apache-site').map(f => row(f, 'globe', siteDomain(f.site), null, gen('vhost:' + f.site, siteDomain(f.site) + ' sanal sunucusu'))) :
        el('div', { class: 'card-b muted' }, 'Henüz site yok.')));
}

async function runDoctor() {
  busy(true, 'Kontrol ediliyor…');
  let r;
  try { r = await api('doctor'); } catch (e) { r = { ok: false, output: String(e) }; } finally { busy(false); }
  if (!r.ok) { showOutput('Kontrol çalıştırılamadı', r.output); return; }
  DOC = Object.assign(r.doctor, { at: new Date() });
  rerenderTools('doctor');
}
async function doctorFix(action, data, ok) {
  const r = await run(action, data, { ok, msg: 'Düzeltiliyor…' });
  if (r.ok) runDoctor();
}
function doctorFixes(text, step) {
  const f = [];
  if (/hosts/i.test(text)) f.push(btn('hosts kayıtlarını eşitle', { cls: 'sm', onclick: () => doctorFix('hosts-sync', {}, 'hosts kayıtları eşitlendi') }, 'refresh'));
  if (step === 'Siteler' && /sertifika/.test(text)) {
    const s = S.sites.find(x => text.startsWith(x.domain + ':'));
    if (s) f.push(btn('Sertifikayı yenile', { cls: 'sm', onclick: () => doctorFix('site-cert', { name: s.name }, s.domain + ' sertifikası yenilendi') }, 'refresh'));
  }
  if (/pma install/.test(text)) f.push(btn('phpMyAdmin onar', { cls: 'sm', onclick: () => doctorFix('pma-install', {}, 'phpMyAdmin onarıldı') }, 'tool'));
  if (/mail install/.test(text)) f.push(btn('Mailpit onar', { cls: 'sm', onclick: () => doctorFix('mail-install', {}, 'Mailpit onarıldı') }, 'tool'));
  if (/start mailpit/.test(text)) f.push(btn('Mailpit başlat', { cls: 'sm', onclick: () => doctorFix('service', { cmd: 'start', target: 'mailpit' }, 'Mailpit başlatıldı') }, 'play'));
  if (step === 'Apache') f.push(btn('Apache ayarları', { cls: 'sm', onclick: () => openConfig('apache', 'file') }, 'sliders'));
  const pb = step === 'PHP' && (text.match(/PHP (\d+\.\d+)/) || [])[1];
  if (pb) f.push(btn('php.ini', { cls: 'sm', onclick: () => openConfig('php:' + pb, 'file') }, 'sliders'));
  return f;
}
function toolsDoctor(body) {
  const head = el('div', { class: 'card-h' }, el('h2', {}, 'Sorun tespiti'),
    el('p', {}, 'Portlar, Apache yapılandırması, PHP sürümleri, siteler, phpMyAdmin ve Mailpit kontrol edilir.'),
    el('div', { class: 'right' }, btn(DOC ? 'Tekrar çalıştır' : 'Çalıştır', { cls: 'primary', onclick: runDoctor }, 'bug')));
  if (!DOC) { setKids(body, el('div', { class: 'card' }, head, el('div', { class: 'empty' }, icon('bug'), el('h3', {}, 'Henüz kontrol yapılmadı'), el('p', {}, 'Bir sorun yaşıyorsanız önce bunu çalıştırın; bulunan sorunların çoğu tek tıkla düzeltilebilir.')))); return; }
  let step = '';
  const items = DOC.items.map(it => {
    if (it.type === 'step') { step = it.text; return el('div', { class: 'doc-step' }, it.text); }
    return el('div', { class: 'doc-item ' + it.type }, icon(it.type === 'ok' ? 'check' : it.type === 'warn' ? 'alert' : 'info'), el('span', { class: 'txt' }, it.text),
      it.type === 'warn' ? el('div', { class: 'fix' }, doctorFixes(it.text, step)) : null);
  });
  setKids(body, el('div', { class: 'card' }, head,
    el('div', { class: 'doc-sum' }, el('span', { style: 'color:var(--' + (DOC.problems ? 'warn' : 'ok') + ')' }, icon(DOC.problems ? 'alert' : 'check')),
      el('b', {}, DOC.problems ? DOC.problems + ' sorun bulundu' : 'Her şey yolunda'),
      el('span', { class: 'muted small' }, 'Kontrol: ' + DOC.at.toLocaleTimeString('tr-TR'))),
    el('div', { style: 'padding:6px 0 12px' }, items)));
}

async function loadInfo(kind) {
  INFO.kind = kind; INFO.text = ''; INFO.loading = true;
  rerenderTools('info');
  const [k, b] = kind.split(':');
  let r;
  try { r = await api('info', { kind: k, branch: b }); } catch (e) { r = { ok: false, output: String(e) }; }
  INFO.loading = false;
  INFO.text = r.ok ? r.output : 'Bilgi alınamadı:\n' + r.output;
  rerenderTools('info');
}
function toolsInfo(body) {
  const kinds = [...S.php.map(p => ['php:' + p.branch, 'PHP ' + p.branch]), ['apache', 'Apache modülleri'], ['mariadb', 'MariaDB değişkenleri']];
  const cur = INFO.kind && kinds.some(x => x[0] === INFO.kind) ? INFO.kind : kinds[0][0];
  if (INFO.kind !== cur) { loadInfo(cur); return; }
  const needle = INFO.q.trim().toLowerCase();
  const lines = INFO.text.split(/\r?\n/);
  const shown = needle ? lines.filter(l => l.toLowerCase().includes(needle)) : lines;
  const out = el('pre', { class: 'info-out' });
  out.innerHTML = shown.map(l => markText(l, needle)).join('\n') || (INFO.loading ? '' : 'Eşleşen satır yok.');
  const root = S.root || '';
  const paths = [['Kurulum', root], ['Siteler', S.config.sitesRoot], ['Loglar', root + '\\logs'], ['Apache ayarları', root + '\\config\\apache'], ['Ayar yedekleri', root + '\\config\\backups']];
  setKids(body,
    el('div', { class: 'card' },
      el('div', { class: 'card-h' }, el('div', { class: 'row' }, kinds.map(([k, l]) => btn(l, { cls: 'sm' + (k === cur ? ' primary' : ''), onclick: () => loadInfo(k) }))),
        el('div', { class: 'right' }, el('input', { type: 'search', id: 'info-filter', placeholder: 'Süz (ör. upload, mbstring)…', value: INFO.q, style: 'width:220px',
          oninput: e => { INFO.q = e.target.value; rerenderTools('info'); } }))),
      INFO.loading ? loadingBox('Bilgi alınıyor…') : out),
    root ? el('div', { class: 'card' }, el('div', { class: 'card-h' }, el('h2', {}, 'Klasörler')),
      el('div', { class: 'card-b' }, el('dl', { class: 'kv', style: 'margin:0;grid-template-columns:140px 1fr auto' },
        paths.map(([k, v]) => [el('dt', {}, k), el('dd', {}, v), btn('', { cls: 'ghost icon sm', title: 'Kopyala', onclick: () => copy(v) }, 'copy')])))) : null);
}

// ---------------------------------------------------------- ayar duzenleyici
// Acik dosyanin durumu. Metin her zaman LF ile tutulur (sunucu CRLF'e cevirir).
let ED = null;

async function openConfig(id, tab) {
  busy(true, 'Açılıyor…');
  let r, extra = {};
  try {
    r = await api('config-get', { id });
    if (r.ok && r.kind === 'php') { const x = await api('php-ext', { branch: r.branch }); extra.exts = x.ok ? x.extensions : []; }
    if (r.ok && r.kind === 'apache' && !r.site) { const x = await api('apache-mods'); extra.mods = x.ok ? x.modules : []; }
  } catch (e) { r = { ok: false, output: String(e) }; }
  finally { busy(false); }
  if (!r.ok) { showOutput('Ayar dosyası açılamadı', r.output); return; }
  const text = r.content.replace(/\r\n/g, '\n');
  ED = Object.assign({ id, kind: r.kind, site: r.site, branch: r.branch, path: r.path, exists: r.exists, original: text, text, err: '', errLine: 0, view: 'edit' }, extra);
  ED.form = r.kind === 'apache' ? (r.site ? 'site' : 'apache') : r.kind;
  ED.tab = tab || 'form';
  ED.title = r.kind === 'php' ? 'PHP ' + r.branch + ' ayarları' : r.kind === 'mariadb' ? 'MariaDB ' + r.branch + ' ayarları' : r.site ? siteDomain(r.site) + ' · Apache ayarları' : 'Apache ayarları';
  edRender();
}
const edDirty = () => ED && ED.text !== ED.original;
const edGuard = () => !edDirty() || confirm('Kaydedilmemiş değişiklikler var. Yine de kapatılsın mı?');
function edClose() { if (edGuard()) q('#dlg').close(); }
function edStatus(msg) {
  const st = q('#ed-status'), sv = q('#ed-save');
  if (!st) return;
  const dirty = edDirty();
  st.className = 'status' + (dirty ? ' dirty' : '');
  st.textContent = msg || (dirty ? 'Kaydedilmemiş değişiklikler var' : ED.exists ? 'Değişiklik yok' : 'Dosya henüz yok; kaydedince oluşturulur');
  if (sv) sv.disabled = !dirty;
}

function edRender() {
  const tabs = [['form', ED.form === 'site' ? 'Hazır örnekler' : 'Kolay ayarlar', 'sliders'], ['file', 'Dosya', 'file'], ['history', 'Geçmiş', 'history']];
  let body, foot;
  if (ED.view === 'diff') {
    const ops = lineDiff(ED.original, ED.text);
    const add = ops.filter(o => o[0] === '+').length, del = ops.filter(o => o[0] === '-').length;
    body = el('div', {},
      el('div', { class: 'diff-sum' }, el('b', {}, 'Kaydedilecek değişiklikler'), el('span', { class: 'a' }, '+' + add + ' satır'), el('span', { class: 'd' }, '−' + del + ' satır'),
        el('span', { class: 'muted' }, ED.kind === 'mariadb' ? 'Kaydedince MariaDB yeniden başlatılır.' : 'Kaydedince Apache yeniden yüklenir.')),
      diffView(ops));
    foot = [el('span', { class: 'status', id: 'ed-status' }, ''),
      btn('Geri dön', { onclick: () => { ED.view = 'edit'; edRender(); } }, 'undo'),
      btn('Onayla ve uygula', { cls: 'primary', id: 'ed-apply', onclick: edSave }, 'check')];
  } else {
    let content;
    if (ED.tab === 'form') content = el('div', { class: 'dlg-scroll' }, edForm());
    else if (ED.tab === 'history') { content = el('div', { class: 'dlg-scroll' }, loadingBox()); edHistory(content); }
    else {
      const ce = codeEditor({ value: ED.text, kind: ED.kind, errLine: ED.errLine, onInput: v => { ED.text = v; edStatus(); }, onSave: edReview });
      content = [ED.err ? el('div', { class: 'err-box' }, el('b', {}, 'Kaydedilmedi: dosyada hata var' + (ED.errLine ? ' (satır ' + ED.errLine + ')' : '')), ED.err) : null, ce.el];
      setTimeout(() => {
        ce.paint();
        // ilk acilis: hata satiri, yoksa php.ini'de phpserver blogu, yoksa dosyanin basi
        const mark = ED.kind === 'php' ? ED.text.indexOf('phpserver ayarlari') : -1;
        const line = ED.errLine || (mark > 0 ? ED.text.slice(0, mark).split('\n').length : 1);
        const pos = ED.text.split('\n').slice(0, line - 1).join('\n').length + (line > 1 ? 1 : 0);
        ce.ta.focus({ preventScroll: true });
        ce.ta.setSelectionRange(pos, pos);
        ce.gotoLine(ED.errLine ? line : line + 8);
      }, 30);
    }
    body = el('div', {}, el('div', { class: 'tabs' }, tabs.map(([k, l, ic]) => el('button', { type: 'button', class: ED.tab === k ? 'active' : '',
      onclick: () => { ED.tab = k; edRender(); } }, icon(ic), l))), content);
    foot = [el('span', { class: 'status', id: 'ed-status' }, ''),
      btn('Vazgeç', { onclick: edClose }),
      btn('Kaydet', { cls: 'primary', id: 'ed-save', title: 'Değişiklikleri gözden geçir ve kaydet (Ctrl+S)', onclick: edReview }, 'save')];
  }
  openDlg({ title: ED.title, sub: ED.path, body, foot, cls: 'editor', guard: edGuard });
  edStatus();
  if (ED.view === 'diff') edStatus('Uygulamadan önce değişiklikleri kontrol edin');
}
// btn() id kabul etmez; id'li dugme
function edReview() { if (!edDirty()) { toast('Değişiklik yok', 'info'); return; } ED.view = 'diff'; edRender(); }

async function edSave() {
  const ap = q('#ed-apply'); if (ap) ap.disabled = true;
  const st = q('#ed-status');
  setKids(st, el('span', { class: 'row' }, el('span', { class: 'spinner' }), ED.kind === 'mariadb' ? 'Kontrol ediliyor, MariaDB yeniden başlatılıyor…' : 'Kontrol ediliyor ve uygulanıyor…'));
  busyNow = true;
  let r;
  try { r = await api('config-save', { id: ED.id, content: ED.text }); } catch (e) { r = { ok: false, output: String(e) }; }
  finally { busyNow = false; }
  if (r.ok) {
    ED.original = ED.text;
    q('#dlg').close();
    toast(ED.title + ' kaydedildi ve uygulandı');
    CFG = null; SVC_AT = 0;
    refresh();
    return;
  }
  ED.err = cleanErr(r.output);
  ED.errLine = findErrLine(r.output, ED.text);
  ED.view = 'edit'; ED.tab = 'file';
  edRender();
}
const cleanErr = s => String(s || '').replace(/^HATA:\s*/m, '').trim();

// Hata ciktisindan ilgili satiri bulur (Apache/PHP "line N", MariaDB degisken adi)
function findErrLine(out, text) {
  out = String(out || '');
  const lines = text.split('\n');
  const m = out.match(/on line (\d+)(?: of ([^\n:]+(?::[^\n:]+)?))?/i);
  if (m) {
    if (ED.kind === 'apache' && m[2]) {
      const mine = (ED.site ? 'sites/' + ED.site + '.conf' : 'apache/custom.conf').toLowerCase();
      if (!m[2].replace(/\\/g, '/').toLowerCase().endsWith(mine)) return 0;
    }
    const n = +m[1];
    return n > 0 && n <= lines.length ? n : 0;
  }
  const v = out.match(/unknown (?:variable|option) '(?:--)?([^=']+)/i) || out.match(/to '([\w-]+)'/) || out.match(/variable '([\w-]+)'/);
  if (v) {
    const key = v[1].trim().toLowerCase().replace(/-/g, '_');
    for (let i = lines.length - 1; i >= 0; i--) {
      const k = (lines[i].match(/^\s*([^;#=\s][^=]*?)\s*(=|$)/) || [])[1];
      if (k && k.toLowerCase().replace(/-/g, '_') === key) return i + 1;
    }
  }
  return 0;
}

async function edHistory(box) {
  const r = await api('config-history', { id: ED.id });
  if (!q('#dlg').open || ED.tab !== 'history') return;
  if (!r.ok || !r.history.length) {
    setKids(box, el('div', { class: 'empty' }, icon('history'), el('h3', {}, 'Henüz yedek yok'), el('p', {}, 'Her kayıttan önce dosyanın o anki hali yedeklenir; son 10 yedek saklanır.')));
    return;
  }
  setKids(box, el('p', { class: 'muted small', style: 'margin:0 0 6px' }, 'Her kayıttan önce dosyanın o anki hali yedeklenir. Geri yüklenen yedek de aynı kontrolden geçer.'),
    r.history.map(h => el('div', { class: 'hist-row' }, icon('history'),
      el('div', { class: 'grow' }, el('b', {}, h.time), el('span', { class: 'muted small' }, ' · ' + fmtSize(h.size))),
      btn('Farkı gör', { cls: 'sm', onclick: async () => {
        const b = await api('config-backup', { id: ED.id, name: h.name });
        if (!b.ok) { toast(b.output, 'err'); return; }
        setKids(box, el('div', { class: 'row', style: 'margin-bottom:10px' }, btn('Listeye dön', { cls: 'sm', onclick: () => edHistory(box) }, 'undo'),
          el('span', { class: 'muted small' }, h.time + ' yedeği → şu anki dosya (yeşil: yedekten sonra eklenen)')),
          diffView(lineDiff(b.content.replace(/\r\n/g, '\n'), ED.original)));
      } }, 'eye'),
      btn('Geri yükle', { cls: 'sm', onclick: async () => {
        if (!confirm(h.time + ' yedeği geri yüklensin mi? Şu anki dosya da yedeklenir.' + (edDirty() ? '\nKaydedilmemiş değişiklikleriniz kaybolur.' : ''))) return;
        busyNow = true;
        setKids(box, loadingBox('Yedek kontrol ediliyor ve uygulanıyor…'));
        let x;
        try { x = await api('config-restore', { id: ED.id, name: h.name }); } catch (e) { x = { ok: false, output: String(e) }; }
        finally { busyNow = false; }
        if (x.ok) { ED.original = ED.text; q('#dlg').close(); toast('Yedek geri yüklendi'); CFG = null; refresh(); }
        else { setKids(box, el('div', { class: 'err-box' }, el('b', {}, 'Geri yüklenemedi'), cleanErr(x.output)), btn('Listeye dön', { cls: 'sm', onclick: () => edHistory(box) }, 'undo')); }
      } }, 'undo'))));
}

async function openGenerated(id, title) {
  const r = await api('generated-get', { id });
  if (!r.ok) { showOutput(title, r.output); return; }
  const ce = codeEditor({ value: r.content.replace(/\r\n/g, '\n'), kind: id.startsWith('myini') ? 'mariadb' : 'apache', readonly: true });
  openDlg({ title, sub: r.path, cls: 'editor', body: el('div', {},
    el('div', { class: 'banner', style: 'margin:14px 0' }, icon('info'), el('span', {}, 'Bu dosyayı phpserver üretir ve her değişiklikte yeniden yazar; elle düzenlenmez. Kendi ayarlarınız için Yapılandırma sekmesindeki dosyaları kullanın.')),
    ce.el), foot: [btn('Kopyala', { onclick: () => navigator.clipboard.writeText(r.content).then(() => toast('Kopyalandı', 'info')) }, 'copy'), btn('Kapat', { cls: 'primary', onclick: () => q('#dlg').close() })] });
  setTimeout(ce.paint, 30);
}

// ---- kod duzenleyici: textarea + renklendirilmis katman + satir numaralari + arama
function hlVal(v, kind) {
  const re = kind === 'apache' ? /("[^"]*"?)/g : /("[^"]*"?)|(\s[;#].*$)/g;
  let out = '', i = 0, m;
  while ((m = re.exec(v))) {
    out += esc(v.slice(i, m.index)) + (m[1] ? '<span class="t-str">' + esc(m[1]) + '</span>' : '<span class="t-c">' + esc(m[2]) + '</span>');
    i = re.lastIndex;
    if (!m[0]) re.lastIndex++;
  }
  return out + esc(v.slice(i));
}
function hlConf(line, kind) {
  if (!line) return '';
  const c = line.match(/^(\s*)([;#].*)$/);
  if (c) return esc(c[1]) + '<span class="t-c">' + esc(c[2]) + '</span>';
  if (kind === 'apache') {
    const t = line.match(/^(\s*)(<\/?[\w.:]+)(.*?)(>?)(\s*)$/);
    if (t) return esc(t[1]) + '<span class="t-tag">' + esc(t[2]) + '</span>' + hlVal(t[3], kind) + '<span class="t-tag">' + esc(t[4]) + '</span>' + esc(t[5]);
    const d = line.match(/^(\s*)(\S+)(.*)$/);
    return d ? esc(d[1]) + '<span class="t-k">' + esc(d[2]) + '</span>' + hlVal(d[3], kind) : esc(line);
  }
  if (/^\s*\[[^\]]*\]\s*$/.test(line)) return '<span class="t-s">' + esc(line) + '</span>';
  if (/^\s*!include/.test(line)) return '<span class="t-tag">' + esc(line) + '</span>';
  const m = line.match(/^(\s*)([^=]+?)(\s*=\s*)(.*)$/);
  if (m) return esc(m[1]) + '<span class="t-k">' + esc(m[2]) + '</span><span class="t-op">' + esc(m[3]) + '</span>' + hlVal(m[4], kind);
  return '<span class="t-k">' + esc(line) + '</span>';
}

function codeEditor({ value, kind, readonly = false, errLine = 0, onInput, onSave }) {
  const LH = 20;
  const gut = el('div', { class: 'ed-gut' });
  const hl = el('pre', { class: 'ed-hl', 'aria-hidden': 'true' });
  const ta = el('textarea', { class: 'ed-ta', spellcheck: 'false', autocomplete: 'off', wrap: 'off', readonly, 'aria-label': 'Dosya içeriği' });
  ta.value = value;
  let raf = 0, err = errLine, count = -1;
  const sync = () => { hl.scrollTop = ta.scrollTop; hl.scrollLeft = ta.scrollLeft; gut.scrollTop = ta.scrollTop; };
  const paint = () => {
    raf = 0;
    const lines = ta.value.split('\n');
    hl.innerHTML = lines.map((l, i) => i + 1 === err ? '<span class="ed-errline">' + (hlConf(l, kind) || ' ') + '</span>' : hlConf(l, kind)).join('\n') + '\n\n\n';
    if (lines.length !== count || err) {
      count = lines.length;
      gut.innerHTML = lines.map((_, i) => '<div' + (i + 1 === err ? ' class="err"' : '') + '>' + (i + 1) + '</div>').join('') + '<div></div><div></div><div></div>';
    }
    sync();
  };
  ta.addEventListener('input', () => {
    if (err) { err = 0; count = -1; }
    if (!raf) raf = requestAnimationFrame(paint);
    if (onInput) onInput(ta.value);
  });
  ta.addEventListener('scroll', sync);

  const find = el('input', { type: 'search', placeholder: 'Bul (Ctrl+F)', 'aria-label': 'Dosyada ara' });
  const cnt = el('span', { class: 'n' });
  const gotoLine = n => { ta.scrollTop = Math.max(0, (n - 1) * LH - ta.clientHeight / 2); sync(); };
  const go = (dir, focus) => {
    const needle = find.value.toLowerCase();
    if (!needle) { cnt.textContent = ''; return; }
    const hay = ta.value.toLowerCase(), all = [];
    for (let i = hay.indexOf(needle); i !== -1; i = hay.indexOf(needle, i + 1)) all.push(i);
    if (!all.length) { cnt.textContent = 'Bulunamadı'; return; }
    const cur = ta.selectionStart;
    let k = dir < 0 ? all.map(p => p < cur).lastIndexOf(true) : all.findIndex(p => dir > 0 ? p > cur : p >= cur);
    if (k < 0) k = dir < 0 ? all.length - 1 : 0;
    const p = all[k];
    if (focus) ta.focus();
    ta.setSelectionRange(p, p + needle.length);
    gotoLine(ta.value.slice(0, p).split('\n').length);
    cnt.textContent = (k + 1) + ' / ' + all.length;
  };
  find.addEventListener('input', () => go(0, false));
  find.addEventListener('keydown', e => { if (e.key === 'Enter') { e.preventDefault(); go(e.shiftKey ? -1 : 1, true); } });
  ta.addEventListener('keydown', e => {
    const mod = e.ctrlKey || e.metaKey, key = e.key.toLowerCase();
    if (mod && key === 's') { e.preventDefault(); if (onSave) onSave(); }
    else if (mod && key === 'f') { e.preventDefault(); find.focus(); find.select(); }
    else if (e.key === 'F3') { e.preventDefault(); go(e.shiftKey ? -1 : 1, true); }
    else if (e.key === 'Tab' && !readonly && !mod) { e.preventDefault(); document.execCommand('insertText', false, '    '); }
  });
  const root = el('div', {},
    el('div', { class: 'ed-find' }, icon('search'), find,
      btn('', { cls: 'sm ghost icon', title: 'Önceki (Shift+F3)', onclick: () => go(-1, true) }, 'up'),
      btn('', { cls: 'sm ghost icon', title: 'Sonraki (F3)', onclick: () => go(1, true) }, 'chev-down'), cnt,
      el('span', { class: 'spacer' }), readonly ? null : el('span', { class: 'muted small' }, 'Ctrl+S: kaydet · Tab: 4 boşluk')),
    el('div', { class: 'ed' }, gut, el('div', { class: 'ed-main' }, hl, ta)));
  paint();
  return { el: root, ta, paint, gotoLine };
}

// ---- satir farki (ortak bas/son kirpilir, ortasi LCS)
function lineDiff(a, b) {
  const A = a.split('\n'), B = b.split('\n'), ops = [];
  let s = 0;
  while (s < A.length && s < B.length && A[s] === B[s]) s++;
  let e = 0;
  while (e < A.length - s && e < B.length - s && A[A.length - 1 - e] === B[B.length - 1 - e]) e++;
  const a2 = A.slice(s, A.length - e), b2 = B.slice(s, B.length - e), n = a2.length, m = b2.length;
  for (let i = 0; i < s; i++) ops.push([' ', A[i], i + 1, i + 1]);
  if (n * m <= 4e6) {
    const W = m + 1, L = new Uint32Array((n + 1) * W);
    for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--)
      L[i * W + j] = a2[i] === b2[j] ? L[(i + 1) * W + j + 1] + 1 : Math.max(L[(i + 1) * W + j], L[i * W + j + 1]);
    let i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && a2[i] === b2[j]) { ops.push([' ', a2[i], s + i + 1, s + j + 1]); i++; j++; }
      else if (j < m && (i >= n || L[i * W + j + 1] >= L[(i + 1) * W + j])) { ops.push(['+', b2[j], null, s + j + 1]); j++; }
      else { ops.push(['-', a2[i], s + i + 1, null]); i++; }
    }
  } else {
    a2.forEach((l, i) => ops.push(['-', l, s + i + 1, null]));
    b2.forEach((l, j) => ops.push(['+', l, null, s + j + 1]));
  }
  for (let k = 0; k < e; k++) ops.push([' ', A[A.length - e + k], A.length - e + k + 1, B.length - e + k + 1]);
  return ops;
}
function diffView(ops) {
  const ch = ops.map(o => o[0] !== ' ');
  if (!ch.some(Boolean)) return el('div', { class: 'diff' }, el('div', {}, el('span', { class: 'n' }, ''), 'Fark yok'));
  const near = i => { for (let k = Math.max(0, i - 3); k <= Math.min(ops.length - 1, i + 3); k++) if (ch[k]) return true; return false; };
  const rows = [];
  let gap = true;
  ops.forEach((o, i) => {
    if (!near(i)) { gap = true; return; }
    if (gap) { rows.push(el('div', { class: 'hunk' }, el('span', { class: 'n' }, '⋯'), 'satır ' + (o[3] || o[2]))); gap = false; }
    rows.push(el('div', { class: o[0] === '+' ? 'add' : o[0] === '-' ? 'del' : '' }, el('span', { class: 'n' }, String((o[0] === '+' ? o[3] : o[2]) || '')),
      (o[0] === ' ' ? '  ' : o[0] + ' ') + o[1]));
  });
  return el('div', { class: 'diff' }, rows);
}

// ---------------------------------------------------------- kolay ayarlar (formlar)
// Form degerleri dogrudan dosya metnine yazilir; kaydetme yine ayni kontrol/yedek yolundan gecer.
const normKey = k => k.trim().toLowerCase().replace(/-/g, '_');
function iniScan(lines, key, section) {
  const K = normKey(key);
  let cur = '', hits = [], secLast = -1, secSeen = false;
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i], s = l.match(/^\s*\[([^\]]+)\]\s*$/);
    if (s) { cur = s[1].trim().toLowerCase(); if (cur === section) { secSeen = true; secLast = i; } continue; }
    if (section && cur !== section) continue;
    if (section && l.trim()) secLast = i;
    const m = l.match(/^\s*([^;#=\s[][^=]*?)\s*(=|$)/);
    if (m && normKey(m[1]) === K) hits.push(i);
  }
  return { hits, secLast, secSeen };
}
function iniGet(text, key, section) {
  const lines = text.split('\n'), { hits } = iniScan(lines, key, section);
  if (!hits.length) return null;
  let v = lines[hits[hits.length - 1]].replace(/^[^=]*=?/, '').trim().replace(/\s+[;#].*$/, '');
  const qm = v.match(/^"(.*)"$/);
  return qm ? qm[1] : v;
}
function iniSet(text, key, val, section, sep = ' = ') {
  const lines = text.split('\n');
  const { hits, secLast, secSeen } = iniScan(lines, key, section);
  if (val == null) { for (const i of hits.reverse()) lines.splice(i, 1); return lines.join('\n'); }
  const v = /[\s;#"=]/.test(val) && !/^".*"$/.test(val) && !/[&~|]/.test(val) ? '"' + val.replace(/"/g, '') + '"' : val;
  const line = key + sep + v;
  if (hits.length) lines[hits[hits.length - 1]] = line;
  else if (section && secSeen) lines.splice(secLast + 1, 0, line);
  else {
    while (lines.length && !lines[lines.length - 1].trim()) lines.pop();
    if (section) lines.push('', '[' + section + ']');
    lines.push(line, '');
  }
  return lines.join('\n');
}
const reEsc = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const extRe = (n, off) => new RegExp('^\\s*' + (off ? ';\\s*' : '') + 'extension\\s*=\\s*"?(php_)?' + reEsc(n) + '(\\.dll)?"?\\s*$', 'i');
const extOn = (text, n) => text.split('\n').some(l => extRe(n).test(l));
function extSet(text, n, on) {
  const lines = text.split('\n'), re = extRe(n), off = extRe(n, true);
  if (!on) return lines.map(l => re.test(l) ? ';' + l.trimStart() : l).join('\n');
  if (lines.some(l => re.test(l))) return text;
  let last = -1, lastOff = -1;
  lines.forEach((l, i) => { if (/^\s*extension\s*=/i.test(l)) last = i; if (off.test(l)) lastOff = i; });
  if (lastOff >= 0) lines[lastOff] = 'extension=' + n;          // yorumdaki satiri ac
  else if (last >= 0) lines.splice(last + 1, 0, 'extension=' + n);
  else { while (lines.length && !lines[lines.length - 1].trim()) lines.pop(); lines.push('extension=' + n, ''); }
  return lines.join('\n');
}
// Apache: ust duzey yonergeler (Timeout 600), Define ve LoadModule satirlari
function confScan(lines, re) { const h = []; lines.forEach((l, i) => { if (re.test(l)) h.push(i); }); return h; }
const dirRe = k => new RegExp('^\\s*' + reEsc(k) + '\\s+\\S', 'i');
function confGet(text, k) {
  const lines = text.split('\n'), h = confScan(lines, dirRe(k));
  return h.length ? lines[h[h.length - 1]].trim().replace(/^\S+\s+/, '').replace(/^"(.*)"$/, '$1') : null;
}
function confSetLine(text, re, line) {
  const lines = text.split('\n'), h = confScan(lines, re);
  if (line == null) { for (const i of h.reverse()) lines.splice(i, 1); return lines.join('\n'); }
  if (h.length) lines[h[h.length - 1]] = line;
  else { while (lines.length && !lines[lines.length - 1].trim()) lines.pop(); lines.push(line, ''); }
  return lines.join('\n');
}
const defRe = n => new RegExp('^\\s*Define\\s+' + reEsc(n) + '\\s*$', 'i');
const modRe = n => new RegExp('^\\s*LoadModule\\s+' + reEsc(n) + '_module\\s', 'i');

const PHP_FORM = [
  { sec: 'Kaynaklar' },
  { k: 'memory_limit', label: 'Bellek sınırı', def: '512M', opts: ['128M', '256M', '512M', '1G', '2G', '-1'], hint: 'Bir betiğin kullanabileceği en fazla bellek. -1: sınırsız.' },
  { k: 'max_execution_time', label: 'En uzun çalışma süresi', unit: 'sn', def: '300', opts: ['30', '60', '300', '600', '0'], hint: '0: sınırsız. Uzun içe aktarma işlemlerinde artırın.' },
  { k: 'upload_max_filesize', also: 'post_max_size', label: 'En büyük dosya yükleme', def: '256M', opts: ['8M', '64M', '256M', '512M', '1G', '2G'], hint: 'post_max_size da aynı değere ayarlanır.' },
  { k: 'max_input_vars', label: 'En fazla form alanı', def: '5000', opts: ['1000', '5000', '10000', '20000'], hint: 'Çok alanlı formlar (WooCommerce, menü düzenleyici) için artırın.' },
  { sec: 'Hatalar' },
  { k: 'display_errors', label: 'Hataları sayfada göster', type: 'bool', def: 'On', hint: 'Geliştirme ortamında açık kalması önerilir.' },
  { k: 'log_errors', label: 'Hataları loga yaz', type: 'bool', def: 'On', hint: 'Loglar sayfasındaki PHP hata loguna yazılır.' },
  { k: 'error_reporting', label: 'Raporlanan hatalar', type: 'select', def: 'E_ALL', opts: [['E_ALL', 'Tümü'], ['E_ALL & ~E_DEPRECATED', 'Deprecated hariç'], ['E_ALL & ~E_NOTICE & ~E_DEPRECATED', 'Sadece hata ve uyarılar']],
    hint: 'Eski projeler çok sayıda "Deprecated" uyarısı veriyorsa daraltın.' },
  { sec: 'Genel' },
  { k: 'date.timezone', label: 'Saat dilimi', type: 'select', def: 'Europe/Istanbul', opts: ['Europe/Istanbul', 'UTC', 'Europe/London', 'Europe/Berlin', 'Europe/Moscow', 'Asia/Dubai', 'America/New_York'] },
  { k: 'opcache.enable', label: 'OPcache', type: 'bool', def: '1', on: '1', off: '0', hint: 'Kodu önbelleğe alır; dosya değişiklikleri yine anında görünür.' },
  { k: 'short_open_tag', label: 'Kısa açılış etiketi (<?)', type: 'bool', def: 'Off', hint: 'Sadece <? kullanan eski projeler için açın.' },
  { k: 'session.gc_maxlifetime', label: 'Oturum süresi', unit: 'sn', def: '1440', opts: ['1440', '3600', '28800', '86400'] },
];
const DB_FORM = [
  { sec: 'Bellek ve bağlantılar' },
  { k: 'innodb_buffer_pool_size', label: 'InnoDB önbelleği', def: '256M', opts: ['128M', '256M', '512M', '1G', '2G', '4G'], hint: 'Büyük veritabanlarında artırın; bilgisayar belleğinin en fazla dörtte biri önerilir.' },
  { k: 'max_allowed_packet', label: 'En büyük paket', def: '256M', opts: ['16M', '64M', '256M', '1G'], hint: 'Büyük .sql içe aktarırken "packet too large" hatası alırsanız artırın.' },
  { k: 'max_connections', label: 'En fazla bağlantı', def: '200', opts: ['100', '200', '500'] },
  { k: 'wait_timeout', label: 'Boşta bağlantı zaman aşımı', unit: 'sn', def: '28800', opts: ['600', '3600', '28800'] },
  { sec: 'Davranış' },
  { k: 'sql_mode', label: 'SQL modu', type: 'select', def: null, opts: [[null, 'MariaDB varsayılanı (katı)'], ['NO_ENGINE_SUBSTITUTION', 'Gevşek: eski projeler için'],
    ['ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,ERROR_FOR_DIVISION_BY_ZERO,NO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION', 'MySQL 8 uyumlu (en katı)']],
    hint: 'Eski projelerde "Incorrect integer value" ya da "doesn\'t have a default value" hatası alıyorsanız gevşek modu seçin.' },
  { k: 'slow_query_log', label: 'Yavaş sorgu logu', type: 'bool', def: null, on: '1', hint: 'Sınırı aşan sorgular veri klasöründeki *-slow.log dosyasına yazılır.' },
  { k: 'long_query_time', label: 'Yavaş sorgu sınırı', unit: 'sn', def: null, opts: ['0.5', '1', '2', '5'], ph: '10' },
];
const APACHE_FORM = [
  { sec: 'Genel' },
  { k: 'Timeout', label: 'Zaman aşımı', unit: 'sn', def: null, ph: '600', opts: ['60', '300', '600', '1200'], hint: 'Uzun süren PHP istekleri için (FcgidIOTimeout da 600 sn).' },
  { k: 'LogLevel', label: 'Log ayrıntısı', type: 'select', def: null, opts: [[null, 'phpserver varsayılanı (uyarılar)'], ['error', 'Sadece hatalar'], ['warn', 'Uyarılar'], ['notice', 'Bildirimler'], ['info', 'Bilgi'], ['debug', 'Hata ayıklama (çok ayrıntılı)']] },
  { define: 'PHPSERVER_NO_ACCESS_LOG', label: 'Erişim logları', type: 'bool', hint: 'Kapatırsanız sitelerin erişim logları yazılmaz; disk kullanımı azalır.' },
  { sec: 'Ek modüller', mods: true },
];
const APACHE_MODS = [['brotli', 'Brotli sıkıştırma'], ['proxy_fcgi', 'PHP-FPM / FastCGI vekili'], ['remoteip', 'Vekil arkasında gerçek IP'], ['substitute', 'Yanıtta metin değiştirme'],
  ['cache', 'HTTP önbelleği'], ['cache_disk', 'Disk önbelleği (HTTP önbelleği ile)'], ['vhost_alias', 'Dinamik sanal sunucu'], ['info', 'Sunucu bilgi sayfası'],
  ['status', 'Sunucu durum sayfası'], ['unique_id', 'İstek kimliği (UNIQUE_ID)'], ['ratelimit', 'Bant genişliği sınırı'], ['include', 'SSI (sunucu tarafı içerme)'], ['auth_digest', 'Digest kimlik doğrulama'], ['speling', 'Büyük/küçük harf hatalı adresleri düzelt']];
const SITE_SNIPS = [
  ['Güvenlik başlıkları', 'X-Frame-Options, nosniff, Referrer-Policy', 'Header always set X-Frame-Options "SAMEORIGIN"\nHeader always set X-Content-Type-Options "nosniff"\nHeader always set Referrer-Policy "strict-origin-when-cross-origin"'],
  ['CORS izni', 'Başka adreslerden gelen API isteklerine izin ver', 'Header always set Access-Control-Allow-Origin "*"\nHeader always set Access-Control-Allow-Headers "Content-Type, Authorization"\nHeader always set Access-Control-Allow-Methods "GET, POST, PUT, PATCH, DELETE, OPTIONS"'],
  ['API vekili (Node, Vite…)', '/api isteklerini 127.0.0.1:3000 adresine yönlendir', 'ProxyPreserveHost On\nProxyPass /api http://127.0.0.1:3000/api\nProxyPassReverse /api http://127.0.0.1:3000/api'],
  ['WebSocket vekili', '/ws bağlantılarını 127.0.0.1:3000 adresine yönlendir', 'ProxyPass /ws ws://127.0.0.1:3000/ws\nProxyPassReverse /ws ws://127.0.0.1:3000/ws'],
  ['Klasör takma adı', 'Proje dışındaki bir klasörü /dosyalar adresinde aç', 'Alias /dosyalar "D:/paylasim"\n<Directory "D:/paylasim">\n    Options Indexes\n    Require all granted\n</Directory>'],
  ['Ortam değişkeni', 'PHP\'de getenv() / $_SERVER ile okunur', 'SetEnv APP_ENV local'],
  ['Tarayıcı önbelleği kapalı', 'Geliştirirken eski dosya görmeyin', 'Header set Cache-Control "no-store, no-cache, must-revalidate"'],
  ['Klasör listesini kapat', 'index dosyası olmayan klasörler listelenmesin', '<Directory "{{DOCROOT}}">\n    Options -Indexes\n</Directory>'],
  ['Kalıcı yönlendirme', '/eski adresini /yeni adresine yönlendir', 'Redirect permanent /eski /yeni'],
];

const truthy = v => /^(1|on|true|yes)$/i.test(String(v || '').trim());
function formGetSet() {
  if (ED.kind === 'php') return {
    get: (f, t) => iniGet(t, f.k),
    set: (f, v) => { ED.text = iniSet(ED.text, f.k, v ?? f.def); if (f.also) ED.text = iniSet(ED.text, f.also, v ?? f.def); },
  };
  if (ED.kind === 'mariadb') return {
    get: (f, t) => iniGet(t, f.k, 'mysqld'),
    set: (f, v) => { ED.text = iniSet(ED.text, f.k, v, 'mysqld', '='); },
  };
  return {
    get: (f, t) => f.define ? (confScan(t.split('\n'), defRe(f.define)).length ? 'Off' : 'On') : confGet(t, f.k),
    set: (f, v) => { ED.text = f.define ? confSetLine(ED.text, defRe(f.define), v === 'Off' ? 'Define ' + f.define : null) : confSetLine(ED.text, dirRe(f.k), v == null ? null : f.k + ' ' + v); },
  };
}

function sfield(f, gs) {
  const cur = gs.get(f, ED.text), orig = gs.get(f, ED.original);
  const changed = cur !== orig;
  const commit = v => { gs.set(f, v); edStatus(); };
  let ctl;
  if (f.type === 'bool') {
    const isOnNow = cur == null ? (f.define ? true : f.def != null && truthy(f.def)) : truthy(cur);
    const lbl = el('span', { class: 'muted small' }, isOnNow ? 'Açık' : 'Kapalı');
    ctl = el('label', { class: 'switch' }, el('input', { type: 'checkbox', checked: isOnNow, onchange: e => {
      const on = e.target.checked; lbl.textContent = on ? 'Açık' : 'Kapalı';
      commit(on ? (f.on || 'On') : (f.def === null && !f.define ? null : (f.off || 'Off')));
    } }), el('span', { class: 'track' }), lbl);
  } else if (f.type === 'select') {
    const opts = f.opts.map(o => Array.isArray(o) ? o : [o, o]);
    if (cur != null && !opts.some(o => o[0] === cur)) opts.push([cur, cur + ' (özel)']);
    const selVal = cur ?? f.def ?? null;
    ctl = el('select', { onchange: e => commit(e.target.value === '' ? null : e.target.value) },
      opts.map(([v, l]) => el('option', { value: v ?? '', selected: (v ?? '') === (selVal ?? '') }, l)));
  } else {
    const id = 'dl-' + f.k.replace(/\W/g, '');
    ctl = [el('input', { type: 'text', value: cur ?? '', list: id, placeholder: (f.def ?? f.ph) ? 'varsayılan: ' + (f.def ?? f.ph) : '',
      onchange: e => commit(e.target.value.trim() || null) }), el('datalist', { id }, (f.opts || []).map(o => el('option', { value: o })))];
  }
  const resetVal = ED.kind === 'php' ? f.def : null;
  const canReset = !f.define && cur != null && cur !== resetVal;
  return el('div', { class: 'field' },
    el('label', {}, f.label, f.unit ? el('span', { class: 'muted small', style: 'font-weight:400' }, '(' + f.unit + ')') : null, changed ? pill('değişti', 'accent') : null),
    el('div', { class: 'ctl' }, ctl, canReset ? btn('', { cls: 'ghost icon sm', title: ED.kind === 'php' ? 'Varsayılana dön (' + f.def + ')' : 'Satırı kaldır (varsayılan kullanılır)',
      onclick: () => { gs.set(f, resetVal); edRender(); } }, 'undo') : null),
    f.hint ? el('span', { class: 'hint' }, f.hint) : null);
}

function edForm() {
  if (ED.form === 'site') {
    const s = S.sites.find(x => x.name === ED.site) || {};
    const docroot = (s.docroot || '').replace(/\\/g, '/');
    return el('div', { class: 'sform' },
      el('p', { class: 'muted small', style: 'grid-column:1/-1;margin:0' }, 'Bir örneğe tıklayınca dosyanın sonuna eklenir ve Dosya sekmesi açılır; adresleri kendinize göre düzenleyip kaydedin. Ayarlar sadece ' + siteDomain(ED.site) + ' için geçerlidir.'),
      el('div', { class: 'snips' }, SITE_SNIPS.map(([t, d, code]) => el('button', { type: 'button', onclick: () => {
        ED.text = ED.text.replace(/\n*$/, '\n') + '\n# ' + t + '\n' + code.replace('{{DOCROOT}}', docroot) + '\n';
        ED.tab = 'file'; edRender();
        toast('Örnek eklendi; düzenleyip kaydedin', 'info');
      } }, el('b', {}, t), el('small', {}, d)))));
  }
  const gs = formGetSet();
  const def = ED.kind === 'php' ? PHP_FORM : ED.kind === 'mariadb' ? DB_FORM : APACHE_FORM;
  const out = [];
  for (const f of def) {
    if (f.sec) { out.push(el('div', { class: 'sform-sec' }, f.sec)); if (f.mods) out.push(modGrid()); continue; }
    out.push(sfield(f, gs));
  }
  if (ED.kind === 'php' && ED.exts && ED.exts.length) {
    out.push(el('div', { class: 'sform-sec' }, 'Eklentiler'), el('p', { class: 'muted small', style: 'grid-column:1/-1;margin:-8px 0 0' }, 'Açık eklentiler vurgulanır. Xdebug, PHP sayfasındaki anahtarla yönetilir.'));
    out.push(el('div', { class: 'ext-grid' }, ED.exts.map(n => {
      const on = extOn(ED.text, n), was = extOn(ED.original, n);
      const lab = el('label', { class: on ? 'on' : '', title: 'extension=' + n }, el('input', { type: 'checkbox', checked: on, onchange: e => {
        ED.text = extSet(ED.text, n, e.target.checked); lab.classList.toggle('on', e.target.checked); edStatus();
      } }), n, on !== was ? el('small', {}, 'değişti') : null);
      return lab;
    })));
  }
  if (ED.kind === 'mariadb') out.unshift(el('p', { class: 'muted small', style: 'grid-column:1/-1;margin:0' }, 'Boş bırakılan ayarlar için phpserver ya da MariaDB varsayılanı kullanılır. Değişiklikler kaydedildiğinde ' + (ED.branch === S.mariadb.active ? 'MariaDB yeniden başlatılır.' : 'bu sürüme geçtiğinizde geçerli olur.')));
  return el('div', { class: 'sform' }, out);
}
function modGrid() {
  const avail = new Set(ED.mods || []);
  const list = APACHE_MODS.filter(([n]) => avail.has('mod_' + n));
  return el('div', { class: 'ext-grid' }, list.map(([n, d]) => {
    const re = modRe(n), on = confScan(ED.text.split('\n'), re).length > 0;
    const lab = el('label', { class: on ? 'on' : '', title: 'mod_' + n + ': ' + d }, el('input', { type: 'checkbox', checked: on, onchange: e => {
      ED.text = confSetLine(ED.text, re, e.target.checked ? 'LoadModule ' + n + '_module modules/mod_' + n + '.so' : null);
      lab.classList.toggle('on', e.target.checked); edStatus();
    } }), el('span', {}, el('b', { style: 'font-weight:500' }, 'mod_' + n), el('br'), el('small', { style: 'margin:0' }, d)));
    return lab;
  }));
}

// ---------------------------------------------------------- olaylar
document.addEventListener('click', e => {
  const b = e.target.closest('[data-svc]');
  if (b) run('service', { cmd: b.dataset.svc, target: b.dataset.target }, { ok: 'Servisler yeniden başlatıldı', msg: 'Servisler yeniden başlatılıyor…' });
});
q('#logout').addEventListener('click', logout);
// hamburger: genis ekranda menuyu simgelere daraltir/genisletir (tercih saklanir),
// dar ekranda menuyu icerigin uzerine acar/kapatir
const narrowMq = matchMedia('(max-width: 820px)');
function syncBurger() {
  const b = q('#side-toggle');
  const open = narrowMq.matches ? document.body.classList.contains('side-open') : !document.body.classList.contains('side-collapsed');
  const label = narrowMq.matches ? (open ? 'Menüyü kapat' : 'Menüyü aç') : (open ? 'Menüyü daralt' : 'Menüyü genişlet');
  b.title = label; b.setAttribute('aria-label', label); b.setAttribute('aria-expanded', String(open));
}
function closeOverlay() { document.body.classList.remove('side-open'); syncBurger(); }
q('#side-toggle').addEventListener('click', () => {
  if (narrowMq.matches) { document.body.classList.toggle('side-open'); syncBurger(); return; }
  const c = !document.body.classList.contains('side-collapsed');
  document.body.classList.toggle('side-collapsed', c);
  try { localStorage.setItem('phpserver.side', c ? '1' : '0'); } catch (e) {}
  syncBurger();
});
q('#backdrop').addEventListener('click', closeOverlay);
q('#nav').addEventListener('click', e => { if (e.target.closest('a') && narrowMq.matches) closeOverlay(); });
document.addEventListener('keydown', e => { if (e.key === 'Escape' && document.body.classList.contains('side-open')) closeOverlay(); });
narrowMq.addEventListener('change', closeOverlay);
syncBurger();
window.addEventListener('hashchange', render);
// servis durumunu arada bir tazele (sekme acikken)
setInterval(() => { if (!busyNow && !document.hidden && !q('#dlg').open) refresh(); }, 20000);
refresh();
