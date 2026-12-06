; =====================================================================
;  phpserver ayarlari (PHP {{BRANCH}})
;  Bu blok php.ini-development'in sonuna eklenmistir; buradaki degerler
;  yukaridakileri gecersiz kilar. Bu dosyayi serbestce duzenleyebilirsiniz;
;  ayni daldaki yama guncellemelerinde (ornek 8.5.13 -> 8.5.14) korunur.
; =====================================================================
[PHP]
extension_dir = "{{PHPDIR}}/ext"

memory_limit = 512M
max_execution_time = 300
max_input_time = 300
max_input_vars = 5000
upload_max_filesize = 256M
post_max_size = 256M

display_errors = On
display_startup_errors = On
error_reporting = E_ALL
log_errors = On
error_log = "{{ROOT}}/logs/php/php{{BRANCH}}-error.log"

date.timezone = Europe/Istanbul
default_charset = "UTF-8"
cgi.fix_pathinfo = 1

sys_temp_dir = "{{ROOT}}/tmp"
upload_tmp_dir = "{{ROOT}}/tmp"
session.save_path = "{{ROOT}}/tmp/sessions"

; Mozilla CA paketi + phpserver yerel CA (curl ile yerel sitelere de istek atilabilir)
curl.cainfo = "{{ROOT}}/ssl/cacert.pem"
openssl.cafile = "{{ROOT}}/ssl/cacert.pem"

realpath_cache_size = 4096K
realpath_cache_ttl = 600

; Eklentiler
{{EXTENSIONS}}

[opcache]
opcache.enable = 1
opcache.enable_cli = 0
opcache.memory_consumption = 256
opcache.max_accelerated_files = 20000
; Gelistirme: dosya degisikliklerini aninda gor
opcache.validate_timestamps = 1
opcache.revalidate_freq = 0
