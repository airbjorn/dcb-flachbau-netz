# dcb-flachbau-netz

## WireGuard-Proxy umschalten

`proxy-toggle-dcb.org.sh` erkennt das WireGuard-`utun`-Interface anhand der
konfigurierten Tunnel-IP (`WG_IP`). Bei aktivem Tunnel ermittelt es den
Netzwerkdienst der aktiven Standardroute und setzt dort HTTP- und HTTPS-Proxy
auf `PROXY_SERVER:PROXY_PORT`. Wenn die Standardroute selbst über ein `utun`
führt, verwendet es die aktiven physischen Netzwerkdienste. Die
Proxy-Ausnahmen sind `localhost`, `127.0.0.1` und `*.local`.

Wenn WireGuard nicht aktiv ist, sucht das Skript alle macOS-Netzwerkdienste
nach Proxy-Einstellungen ab, die exakt zu `PROXY_SERVER:PROXY_PORT` passen,
und schaltet nur diese HTTP-/HTTPS-Proxys aus. Andere Proxy-Konfigurationen
bleiben unangetastet. Tunnel-IP, Proxy-Server und Port können im Skript oder
über die Umgebungsvariablen `WG_IP`, `PROXY_SERVER` und `PROXY_PORT` angepasst
werden.

```sh
bash proxy-toggle-dcb.org.sh
```

Mit `DRY_RUN=1 bash proxy-toggle-dcb.org.sh` lassen sich Erkennung und
geplante Änderungen anzeigen, ohne macOS-Einstellungen zu ändern. Das Skript
überwacht den VPN-Status nicht fortlaufend; es muss bei einer Statusänderung
erneut ausgeführt werden. Alternativ kann der Webcam-Helper den Proxy nur für
eine einzelne Ausführung über `--proxy` verwenden.
