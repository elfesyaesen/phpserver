# {{DOMAIN}}  ->  phpMyAdmin   (PHP {{PHP}})
# phpserver tarafindan uretildi - elle duzenlemeyin.
# Sadece bu bilgisayardan acilir; yerel ag paylasimina hicbir zaman eklenmez.

<VirtualHost *:{{HTTP_PORT}}>
    ServerName {{DOMAIN}}
    Redirect permanent / https://{{DOMAIN}}{{HTTPS_SUFFIX}}/
</VirtualHost>

<VirtualHost *:{{HTTPS_PORT}}>
    ServerName {{DOMAIN}}
    DocumentRoot "{{PMADIR}}"

    SSLEngine on
    SSLCertificateFile    "{{ROOT}}/ssl/{{DOMAIN}}.pem"
    SSLCertificateKeyFile "{{ROOT}}/ssl/{{DOMAIN}}-key.pem"

    <Directory "{{PMADIR}}">
        Options FollowSymLinks ExecCGI
        AllowOverride None
        Require local
        AddHandler fcgid-script .php
        FcgidWrapper "{{PHP_CGI}}" .php
    </Directory>

    # Tarayicidan acilmamasi gereken klasorler (kurulum sihirbazi dahil: ayarlari phpserver yazar)
    <LocationMatch "^/(setup|libraries|templates|vendor|sql|tmp|examples)(/|$)">
        Require all denied
    </LocationMatch>

    ErrorLog  "{{ROOT}}/logs/apache/phpmyadmin-error.log"
    <IfDefine !PHPSERVER_NO_ACCESS_LOG>
        CustomLog "{{ROOT}}/logs/apache/phpmyadmin-access.log" combined
    </IfDefine>
</VirtualHost>
