# nginx DNS resolver fix

[![CI](https://github.com/maxuver/nginx-dns-resolver-fix/actions/workflows/ci.yml/badge.svg)](https://github.com/maxuver/nginx-dns-resolver-fix/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

A real production incident write-up: a Node.js + nginx service on Kubernetes
stopped responding after the upstream balancer IP was rotated. The fix has
two parts — an immediate one for the running pods, and a permanent one in
the nginx config. **Both parts are needed.**

## The incident in two sentences

The Node.js DNS resolver caches lookups for the lifetime of the process, and
the nginx upstream uses `proxy_pass` with a literal hostname — which resolves
once at start. After the load-balancer IP changed, the running pods kept
hitting the old IP until they were restarted.

## Suspects

```mermaid
flowchart TD
    Q{Where is the stale DNS?}
    Q -->|most likely| NODE[Node.js DNS cache · per-process]
    Q -->|less likely| CORE[CoreDNS · 30-60s TTL]
    Q -->|also| NGINX[nginx upstream resolver]
```

## Step 1 — first aid: rolling restart the pods

This kills every Node.js process and lets DNS resolve fresh on the new pods.
Buys you minutes to ship the permanent fix.

```bash
kubectl -n <namespace> rollout restart deployment <service>
kubectl -n <namespace> rollout status   deployment <service>
```

## Step 2 — permanent fix: nginx with resolver + variable

The two key lines: an explicit `resolver` pointing at the cluster DNS (so
nginx re-resolves through the in-cluster service) and a *variable* in
`proxy_pass`. Without the variable, nginx ignores the resolver and falls
back to start-time resolution.

```nginx
resolver kube-dns.kube-system.svc.cluster.local valid=30s ipv6=off;
resolver_timeout 5s;

server {
    listen 80;

    set $backend "https://${BACK_API}";       # BACK_API comes from k8s env

    location /api/ {
        rewrite ^/api(/.*)$ $1 break;
        proxy_pass         $backend;
        proxy_http_version 1.1;
        proxy_set_header   Host              $host;
        proxy_set_header   X-Real-IP         $remote_addr;
        proxy_set_header   X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header   X-Forwarded-Proto $scheme;

        proxy_connect_timeout 5s;
        proxy_read_timeout    30s;
    }
}
```

## Reproduce locally

```bash
docker compose up -d
./test.sh
```

`test.sh` brings up nginx with the **broken** config first, swaps the
upstream IP, shows the 502, then switches to the **fixed** config and shows
traffic flowing again.

## Files

```
.
├── nginx/
│   ├── before.conf          # broken — DNS cached forever
│   └── after.conf           # fixed — kube-dns resolver + variable
├── docker-compose.yml       # nginx + two fake backends
└── test.sh                  # end-to-end demo
```

## Pre-commit check you can copy

A simple grep that fails the build if a config has `proxy_pass http://name`
without a nearby `resolver`:

```bash
grep -rL "resolver " nginx/ | xargs -I{} grep -l "proxy_pass http://[a-z]" {} \
  | tee /tmp/missing-resolver.txt
test -s /tmp/missing-resolver.txt && { cat /tmp/missing-resolver.txt; exit 1; } || echo OK
```

## License

MIT — see [LICENSE](LICENSE).
