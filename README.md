# phpserver

XAMPP/WAMP yerine kullandığımız yerel PHP geliştirme ortamı.

| Bileşen | Sürüm |
|---|---|
| Apache | 2.4 (Apache Lounge, mod_fcgid) |
| PHP | 8.6, 8.5 (varsayılan), 8.4 |
| MariaDB | 12.3, 11.8 (varsayılan), 11.4 |
| SSL | mkcert ile her siteye geçerli sertifika |
| phpMyAdmin | 5.2 (`https://phpmyadmin.local`) |
| Mailpit | e-posta test aracı (`https://mail.local`) |

Siteler `https://<ad>.local` adresinde açılır.

## Kurulum

1. XAMPP, WAMP veya Laragon açıksa kapatın.
2. [Son sürümü indirin](https://github.com/elfesyaesen/phpserver/releases/latest) ve `phpserver-setup-<sürüm>.exe` dosyasına çift tıklayın.
3. Windows "Bu uygulamanın cihazınızda değişiklik yapmasına izin vermek istiyor musunuz?" diye sorarsa **Evet** deyin.
4. **İleri → Kur** düğmelerine basın ve 1-3 dakika bekleyin.
5. **Son** düğmesine basın. Panel tarayıcıda açılır.

Masaüstünde **phpserver Panel** kısayolu oluşur. Her şey `C:\phpserver` altına kurulur. Kurulumu tekrar çalıştırmak güvenlidir: veritabanları, siteler ve ayarlar korunur.

**"Windows bilgisayarınızı korudu" mavi ekranı çıkarsa:** **Ek bilgi** yazısına, ardından **Yine de çalıştır** düğmesine tıklayın. Kurulum dosyası dijital olarak imzalanmadığı için Windows bu uyarıyı gösteriyor.

**Site eklerken "Yönetici izni gerekiyor" penceresi çıkarsa:** Antivirüs programınız arka planda hosts dosyasının değiştirilmesine izin vermiyor demektir. **Yönetici izni ver** düğmesine basın; tarayıcı sorarsa **Aç**, Windows sorarsa **Evet**, antivirüs sorarsa **İzin ver** deyin. Bu bir kez yapılır; panel gerisini kendisi tamamlar.

**"Portları başka bir program kullanıyor" uyarısı çıkarsa:** Pencerede yazan programı kapatıp **Yeniden Dene** deyin. Program kapatılamıyorsa (ör. IIS) phpserver'ı farklı portlarla kurabilirsiniz; bkz. [Komut satırıyla kurulum](#komut-satırıyla-kurulum-ileri-düzey). Sonraki güncellemeler seçtiğiniz portları kullanır.

**İnternet bağlantısı:** Kurulum dosyası Apache, PHP ve MariaDB'yi içinde taşır. Bilgisayarda güncel Visual C++ çalışma zamanı yoksa kurulum onu Microsoft'tan indirir; bu durumda internet gerekir.

### Kaldırma

**Ayarlar → Uygulamalar → phpserver → Kaldır.** Kaldırırken veritabanlarının da silinip silinmeyeceği sorulur. **Hayır** derseniz veritabanları ve ayarlar kalır; tekrar kurduğunuzda geri gelir. Her iki durumda da phpserver'ın sertifika otoritesi Windows'un güven listesinden çıkarılır. Bir adım tamamlanamazsa kaldırıcı bunu söyler; ayrıntılar `%TEMP%\phpserver-uninstall.log` dosyasındadır.

### Komut satırıyla kurulum (ileri düzey)

Zip paketinden: yönetici PowerShell'de `powershell -ExecutionPolicy Bypass -File .\install.ps1`. Farklı portlar için: `-HttpPort 8080 -HttpsPort 8443 -DbPort 3307`.

## Panel

**Başlat menüsü → phpserver Panel** ya da `phpserver panel` → http://127.0.0.1:7070

Panel bilgisayardaki sunucu ayarlarını değiştirebildiği için ilk açılışta **Paneli aç** düğmesiyle bir kez yönetici izni ister (Windows sorduğunda **Evet**). Sonra bu tarayıcıda 30 gün boyunca tekrar sorulmaz. Paylaşılan bir bilgisayarda işiniz bitince sol alttaki **Oturumu kapat**'a basın.

Panelden yapabilecekleriniz:

- Varsayılan PHP sürümünü tek tıkla değiştirme
- Her site için ayrı PHP sürümü seçme
- Site ekleme ve silme
- MariaDB sürümü değiştirme
- PHP, MariaDB ve Apache ayarlarını kolayca değiştirme (bkz. [Ayarlar](#ayarlar))
- Xdebug açma/kapama
- Güncelleme ve geri alma
- Logları canlı izleme, arama ve filtreleme (bkz. [Loglar](#loglar))
- Servis durumu, sorun tespiti ve tek tıkla düzeltme

## Ayarlar

Panelde **PHP → Ayarlar**, **MariaDB → Ayarlar**, **Siteler → Apache ayarları** düğmeleri ya da **Araçlar → Yapılandırma** sekmesi.

- **Kolay ayarlar:** En çok değiştirilen ayarlar form olarak gelir: bellek sınırı, yükleme boyutu, çalışma süresi, hata gösterimi, saat dilimi, PHP eklentileri; MariaDB önbelleği, paket boyutu, SQL modu, yavaş sorgu logu; Apache zaman aşımı, log ayrıntısı, ek modüller.
- **Dosya:** Dosyanın tamamı renklendirilmiş bir düzenleyicide açılır (satır numarası, Ctrl+F arama, Ctrl+S kaydet).
- **Kaydetmeden önce** yapılacak değişiklik satır satır gösterilir. Sonra dosya kontrol edilir (Apache: `httpd -t`, PHP: `php -c`, MariaDB: `mariadbd`). Hata varsa dosya **kaydedilmez** ve hatalı satır işaretlenir. Servis yeni ayarla başlamazsa önceki dosyaya otomatik dönülür.
- **Geçmiş:** Her kayıttan önce yedek alınır (son 10). Panelden farkı görüp tek tıkla geri yükleyebilirsiniz.

| Ayar dosyası | Konum |
|---|---|
| Apache (tüm siteler) | `C:\phpserver\config\apache\custom.conf` |
| Apache (tek site) | `C:\phpserver\config\apache\sites\<ad>.conf` (sitenin `<VirtualHost>` bloğuna eklenir) |
| PHP | `C:\phpserver\php\<sürüm>\php.ini` |
| MariaDB | `C:\phpserver\data\mariadb\<sürüm>\my.custom.ini` |

phpserver'ın ürettiği `httpd.conf`, site sanal sunucuları ve `my.ini` her değişiklikte yeniden yazılır; bunları değiştirmeyin, yukarıdaki dosyaları kullanın. Panelde **Araçlar → Yapılandırma**'dan salt okunur olarak görüntüleyebilirsiniz.

Siteye özel Apache ayarları için hazır örnekler vardır: güvenlik başlıkları, CORS, Node/Vite API vekili, WebSocket, klasör takma adı, ortam değişkeni, yönlendirme.

## Loglar

Panelde sol menüde **Loglar**. Apache, MariaDB, Mailpit, phpMyAdmin, her PHP sürümü ve her sitenin hata ve erişim logları tek yerde.

- Satırlar seviyesine göre renklenir (hata, uyarı, bildirim); seviye düğmeleriyle süzülür.
- Arama kutusu eşleşen satırları gösterir ve vurgular.
- **Canlı takip** açıkken yeni satırlar 2 saniyede bir kendiliğinden gelir.
- Erişim logları tablo olarak gösterilir; durum koduna (2xx/3xx/4xx/5xx) göre süzülür.
- **İndir** ile dosyanın tamamını alabilir, **Temizle** ile boşaltabilirsiniz (geri alınamaz).
- Okumadığınız yeni hata kaydı olan loglar menüde işaretlenir. Son 24 saatte PHP hatası varsa Genel Bakış'ta uyarı çıkar.

Erişim loglarını hiç yazdırmak istemiyorsanız (disk tasarrufu) **Apache ayarları → Erişim logları**'nı kapatın.

## phpMyAdmin

Veritabanlarınızı tarayıcıdan yönetmek için **https://phpmyadmin.local** adresini açın (panelde sol menüde **phpMyAdmin**, ya da `phpserver pma`). Giriş otomatiktir, kullanıcı adı ve şifre sorulmaz.

- Sadece bu bilgisayardan açılır. Yerel ağ paylaşımı açık olsa da ağdaki diğer cihazlar phpMyAdmin'e erişemez.
- Varsayılan PHP sürümüyle çalışır ve `phpserver update` ile diğer bileşenler gibi güncellenir. Sorun çıkarsa **Güncellemeler → Geri al** ile önceki sürüme dönebilirsiniz.
- Büyük `.sql` dosyaları için sınır 256 MB'tır (php.ini: `upload_max_filesize`, `post_max_size`).
- `phpmyadmin` adı site adı olarak kullanılamaz.
- Adres açılmıyorsa `phpserver doctor` çalıştırın; kurulum eksikse `phpserver pma install` onarır.

## E-posta testi (Mailpit)

Projelerinizin gönderdiği e-postalar (kayıt onayı, şifre sıfırlama, sipariş bildirimi…) gerçek alıcılara **gitmez**; Mailpit'te toplanır. Gelen e-postaları görmek için **https://mail.local** adresini açın (panelde sol menüde **E-postalar**, ya da `phpserver mail`).

- **PHP `mail()` ve WordPress:** ayar gerekmez, phpserver php.ini'yi buna göre ayarlar.
- **Laravel, Symfony ve SMTP kullanan diğer projeler:** sunucu `127.0.0.1`, port `1025`, şifreleme yok. Laravel `.env`:

  ```ini
  MAIL_MAILER=smtp
  MAIL_HOST=127.0.0.1
  MAIL_PORT=1025
  MAIL_USERNAME=null
  MAIL_PASSWORD=null
  MAIL_ENCRYPTION=null
  ```

  Kullanıcı adı ve şifre girilmişse de kabul edilir.
- Mesajlar bilgisayar yeniden başlasa da saklanır (en fazla 500; eskiler otomatik silinir).
- Sadece bu bilgisayardan erişilir. Mailpit bilgisayar açılınca kendiliğinden başlar; panelde **Araçlar ve Loglar → Servisler**'den durdurup başlatabilirsiniz (`phpserver stop mailpit`).
- 1025 ya da 8025 portunu başka bir program (ör. başka bir Mailpit/MailHog) kullanıyorsa Mailpit başlamaz; `phpserver doctor` hangi program olduğunu söyler.

## Komut satırı

```text
phpserver site add projem                       → https://projem.local  (C:\public_html\projem)
phpserver site add api -path D:\isler\api -php 8.4
phpserver site php projem 8.6                   siteye özel PHP
phpserver site php projem default               varsayılana dön
phpserver site list | remove <ad>

phpserver php use 8.4                           varsayılan PHP
phpserver php list | ini [8.5]                  ini: Not Defteri'nde düzenle, kontrol edip uygula
phpserver php available                         kurulabilecek PHP dalları
phpserver php install 8.7                       yeni PHP dalı kur (mevcutların yanına)
phpserver php remove 8.3                        PHP dalını kaldır (varsayılan/kullanılan dal kaldırılamaz)

phpserver db use 12.3                           aktif MariaDB
phpserver db list | shell
phpserver db conf [11.8]                        MariaDB ayarları (my.custom.ini)
phpserver apache conf [site]                    Apache ayarları (genel ya da siteye özel)
phpserver config list | history <kimlik>        ayar dosyaları ve yedekleri
phpserver config restore <kimlik> <yedek>       yedeği geri yükle (önce kontrol edilir)

phpserver pma                                   phpMyAdmin'i tarayıcıda aç
phpserver pma install                           phpMyAdmin'i kur / onar
phpserver mail                                  gelen e-postaları (Mailpit) aç
phpserver mail install                          Mailpit'i kur / onar

phpserver xdebug on 8.5 | off 8.5 | status

phpserver update check                          yeni sürüm var mı?
phpserver update                                yeni sürümleri kur
phpserver update rollback php 8.5               önceki sürüme dön (mariadb 11.8 / apache)
phpserver versions                              kurulu sürümler ve yedekler

phpserver hosts sync                            hosts kayıtlarını site listesiyle eşitle (yönetici)
phpserver tld local                             alan adı uzantısını değiştir

phpserver status | start | stop | restart [apache|mariadb|mailpit]
phpserver doctor                                sorun tespiti
phpserver site cert <ad>                        sitenin SSL sertifikasını yenile
phpserver info php 8.5 | apache | mariadb       php -i, Apache modülleri, MariaDB değişkenleri
```

Projede `public\index.php` varsa (Laravel, Symfony vb.) belge kökü otomatik olarak `public` seçilir.

## Güncelleme

PHP ve MariaDB yaklaşık ayda bir küçük güncelleme yayınlar (ör. 8.5.13 → 8.5.14). phpMyAdmin ve Mailpit'in yeni sürümleri de aynı yerden kurulur. Bunları kurmak için:

1. Panelde **Güncellemeler → Kontrol et** düğmesine basın.
2. Yeni sürüm varsa **Güncelle** düğmesine basın.

Komut satırından da yapabilirsiniz: `phpserver update`.

- **Eski sürüm silinmez, yedek olarak kalır.** Sorun çıkarsa panelde **Geri al** satırından ya da `phpserver update rollback php 8.5` ile tek adımda önceki sürüme dönebilirsiniz.
- php.ini ayarlarınız ve veritabanlarınız güncellemede de geri almada da korunur.
- Her bileşen için en fazla iki sürüm (güncel + bir önceki) saklanır; daha eskileri otomatik silinir.
- Güncelleme sadece aynı dal içinde yapılır (8.5.x → 8.5.y); siteleriniz kendiliğinden başka bir PHP dalına geçmez.

### Yeni PHP dalı (ör. PHP 8.7)

PHP yeni bir dal yayınladığında **Kontrol et** sonrası Güncellemeler ve PHP sayfalarında **Kurulabilecek PHP sürümleri** kartı çıkar. **Kur** düğmesi dalı mevcut sürümlerin yanına kurar; hiçbir site kendiliğinden değişmez. Sonra istediğiniz siteye (Siteler sayfası) ya da varsayılan sürüme atarsınız. Aynı listede eski projeler için daha eski dallar da bulunur.

Desteği biten bir dal kuruluysa sarı bir uyarı görünür. Siteleri yeni bir sürüme taşıdıktan sonra PHP sayfasındaki çöp kutusu simgesiyle kaldırabilirsiniz (varsayılan sürüm ve bir sitenin seçtiği sürüm kaldırılamaz). Komut satırı: `phpserver php available`, `phpserver php install 8.7`, `phpserver php remove 8.3`.

## Yerel ağda paylaşım (telefon, tablet, başka bilgisayar)

1. Panelde **Siteler** sayfasındaki **Yerel ağda paylaşım** anahtarını açın.
2. Site listesindeki **Yerel ağ** sütunundan paylaşmak istediğiniz sitelerin anahtarını açın. Seçmediğiniz siteler ağa açılmaz; yeni eklenen siteler de siz seçene kadar paylaşılmaz.
3. Paylaşılan sitenin satırında ağ adresi yazar (ör. `http://192.168.1.30:8001`). Diğer cihazda tarayıcıya bu adresi girin.

- **Ağda her zaman HTTP kullanılır.** Diğer cihazlarda sertifika uyarısı çıkmaz, hiçbir kurulum gerekmez. HTTPS (`https://<ad>.local`) sadece bu bilgisayarda kullanılır ve paylaşımdan etkilenmez.
- **Portu kendiniz seçebilirsiniz:** Site satırındaki **Port 8001 · Değiştir** bağlantısına tıklayıp 1024-65535 arasında bir sayı girin. Seçilen port başka bir program, başka bir site ya da phpserver'ın kendisi tarafından kullanılıyorsa panel bunu söyler.
- **Diğer cihaz bağlanamıyorsa:** Windows ağınızı "Genel" olarak işaretlemiş olabilir; panel bunu gösterir. Ev, okul ya da ofis ağındaysanız **Özel ağ yap** düğmesine basın. Kafe gibi ortak ağlarda paylaşımı açmayın.
- Sadece paylaşılan sitelerin portları güvenlik duvarında açılır; **veritabanı ve panel bu bilgisayarda kalır**. Sitelerin portları kalıcıdır, paylaşımı kapatıp açınca değişmez.
- Bilgisayarın IP adresi değişirse paneldeki adresler kendiliğinden güncellenir.
- Komut satırı: `phpserver lan on | off | status | private`, `phpserver site lan <ad> on [port] | off`

## Xdebug (adım adım hata ayıklama)

1. Panelde **Xdebug** satırında, sitenin kullandığı PHP sürümünün düğmesine basıp açın.
2. PhpStorm'da **Start Listening for PHP Debug Connections** (telefon simgesi) seçeneğini açın. VS Code'da PHP Debug eklentisiyle **Listen for Xdebug** başlatın. Port **9003**.
3. Kodda bir satıra durma noktası koyun ve sayfayı yenileyin.

Notlar:

- **İşiniz bitince kapatın.** Xdebug açıkken her istek yavaşlar (IDE dinlemiyorken bile yaklaşık 0,2 sn).
- **PHP 8.6 için henüz kararlı bir Xdebug sürümü yayınlanmadı.** Yayınlandığında aynı düğme çalışır.
- Xdebug sürümleri de `phpserver update` ile güncellenir.

## Bilmeniz gerekenler

- **Veritabanı:** `127.0.0.1:3306`, kullanıcı `root`, şifre boş. Sadece bu bilgisayardan erişilebilir.
- **MariaDB sürümleri birbirinden ayrıdır.** Her sürümün veritabanları ayrı klasörde (`C:\phpserver\data\mariadb\<sürüm>`) tutulur. Sürüm değiştirince o sürümün veritabanlarını görürsünüz. Taşımak için dump alıp yeni sürüme import edin.
- **`.htaccess` içindeki `php_value` / `php_flag` satırları çalışmaz** (500 hatası verir). PHP, mod_php değil FastCGI ile çalışıyor. Bu ayarları proje kökünde bir `.user.ini` dosyasına taşıyın:

  ```ini
  upload_max_filesize = 64M
  ```

  `phpserver doctor` bu durumu tespit eder.
- **Alan adı uzantısı `.local`.** Her site için hosts kaydı ve geçerli SSL sertifikası otomatik oluşturulur; `http://` adresleri `https://`'e yönlendirilir. Uzantıyı değiştirmek için `phpserver tld test` (tüm siteler yeni adla, yeni sertifikayla güncellenir).
- **Ayarlar:** php.ini dosyaları aynı dalın yama güncellemelerinde korunur. Apache ve MariaDB için kendi ayarlarınız ayrı dosyalarda durur ve güncellemelerde korunur; bkz. [Ayarlar](#ayarlar).
- **`curl.exe` uyarısı:** Windows'un `curl.exe` aracı yerel sertifikalarda iptal kontrolü hatası verir; `--ssl-no-revoke` ekleyin. Tarayıcılar ve PHP'nin curl'ü etkilenmez.
- **Loglar:** `C:\phpserver\logs`

## Lisans

[MIT](LICENSE)

Panelde kullanılan üçüncü taraf dosyalar: [Inter](https://rsms.me/inter) yazı tipi (SIL Open Font License, `panel/assets/Inter-LICENSE.txt`) ve [Lucide](https://lucide.dev) simgeleri (ISC, `panel/assets/Lucide-LICENSE.txt`).

## Paketi hazırlayanlar için

```powershell
tools\refresh-manifest.ps1           # resmi kaynaklardan güncel sürümleri manifest'e yazar
tools\build-package.ps1 -Installer   # dist\phpserver-setup-<sürüm>.exe (Inno Setup 6 gerekir)
tools\build-package.ps1 -Offline     # dist\phpserver-<sürüm>-offline.zip (komut satırı kurulumu için)
```

**Sürüm numarası** tek yerden gelir: depodaki `VERSION` dosyası (`büyük.küçük.yama`, ör. `1.0.0`). Yayından önce artırın:

- Hata düzeltmesi → yama: `1.0.0` → `1.0.1`
- Yeni özellik → küçük: `1.0.1` → `1.1.0`
- Eski kurulumla uyumsuz değişiklik → büyük: `1.1.0` → `2.0.0`

Yayınlanmış bir numarayla (GitHub'da `v<sürüm>` etiketi varsa) derleme yapılmaz. Yayın etiketi `v1.0.0` biçimindedir. Kurulu sürüm panelin sol alt köşesinde ve `phpserver version` komutunda görünür.

Inno Setup: `winget install JRSoftware.InnoSetup`. Kurulum sihirbazının kaynağı: `installer\phpserver.iss`.

Komut satırından kaldırma: `uninstall.ps1` (sadece sistem kayıtları), `-RemoveBinaries` (veriler kalır), `-RemoveData` (her şey).

Klasör yapısı:

```text
C:\phpserver\
  apache\<sürüm>\  apache\current → aktif sürüm
  php\<8.5.13>\    php\8.5 → dalın aktif yaması    php\default → varsayılan
  mariadb\<sürüm>\ mariadb\11.8 → ...
  phpmyadmin\<sürüm>\  phpmyadmin\current → aktif sürüm
  mailpit\<sürüm>\     mailpit\current → aktif sürüm
  xdebug\<dal>\<sürüm>\php_xdebug.dll
  data\mariadb\<dal>\     veritabanları
  data\mailpit\           yakalanan e-postalar
  config\stack.json       genel ayarlar
  config\phpmyadmin.inc.php  phpMyAdmin ayarları (üretilir, elle düzenlemeyin)
  config\sites\*.json     site tanımları
  generated\apache\       üretilen Apache config (elle düzenlemeyin)
```
