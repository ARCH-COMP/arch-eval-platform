# Host proxy

One Caddy container (`arch-caddy`) takes ports 80 and 443 and routes by host name to the web
container of each site. The sites join its `comp-proxy` network.

```bash
docker compose -p comp-proxy -f deploy/production/proxy/compose.proxy.yml up -d
docker exec arch-caddy caddy reload --config /etc/caddy/Caddyfile     # after editing the Caddyfile
```

Add a site: add a block to the `Caddyfile` with `reverse_proxy <site>-web:80` and reload.
The access log is `/data/access.log` in the `caddy_data` volume.
