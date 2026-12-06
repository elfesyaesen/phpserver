
# {{DOMAIN}} yerel ag paylasimi (HTTPS): https://<bilgisayarin IP'si>:{{LAN_PORT}}
<VirtualHost *:{{LAN_PORT}}>
    ServerName {{DOMAIN}}
    DocumentRoot "{{DOCROOT}}"

    SSLEngine on
    SSLCertificateFile    "{{ROOT}}/ssl/{{DOMAIN}}.pem"
    SSLCertificateKeyFile "{{ROOT}}/ssl/{{DOMAIN}}-key.pem"

    # Adres http:// ile yazilirsa (SSL portuna duz HTTP) https:// adresine yonlendir. Bu durumda istek
    # cozumlenemedigi icin Host bilgisi yoktur; bilgisayarin ag IP'si kullanilir (IP degisince yeniden uretilir).
    ErrorDocument 400 "https://{{LAN_IP}}:{{LAN_PORT}}/"

    <Directory "{{DOCROOT}}">
        Options Indexes FollowSymLinks ExecCGI
        AllowOverride All
        Require all granted
        AddHandler fcgid-script .php
        FcgidWrapper "{{PHP_CGI}}" .php
    </Directory>

    ErrorLog  "{{ROOT}}/logs/sites/{{NAME}}-error.log"
    CustomLog "{{ROOT}}/logs/sites/{{NAME}}-access.log" combined
</VirtualHost>
