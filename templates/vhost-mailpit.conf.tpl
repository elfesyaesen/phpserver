# {{DOMAIN}}  ->  Mailpit (127.0.0.1:{{UI_PORT}})
# phpserver tarafindan uretildi - elle duzenlemeyin.
# Sadece bu bilgisayardan acilir; yerel ag paylasimina hicbir zaman eklenmez.

<VirtualHost *:{{HTTP_PORT}}>
    ServerName {{DOMAIN}}
    Redirect permanent / https://{{DOMAIN}}{{HTTPS_SUFFIX}}/
</VirtualHost>

<VirtualHost *:{{HTTPS_PORT}}>
    ServerName {{DOMAIN}}

    SSLEngine on
    SSLCertificateFile    "{{ROOT}}/ssl/{{DOMAIN}}.pem"
    SSLCertificateKeyFile "{{ROOT}}/ssl/{{DOMAIN}}-key.pem"

    ProxyRequests Off
    ProxyPreserveHost On
    <Location />
        Require local
    </Location>
    # Canli guncelleme (websocket) once gelmeli
    ProxyPass        /api/events ws://127.0.0.1:{{UI_PORT}}/api/events
    ProxyPass        /           http://127.0.0.1:{{UI_PORT}}/
    ProxyPassReverse /           http://127.0.0.1:{{UI_PORT}}/

    ErrorLog  "{{ROOT}}/logs/apache/mail-error.log"
    <IfDefine !PHPSERVER_NO_ACCESS_LOG>
        CustomLog "{{ROOT}}/logs/apache/mail-access.log" combined
    </IfDefine>
</VirtualHost>
