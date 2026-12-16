# Docker Compose design notes

The active configuration is [docker-compose.yml](docker-compose.yml). This file
holds the reasons for the less obvious settings and historical rollback options;
it does not change the running stack. For deployment, environment variables and
the Angie configuration, see [README.md](README.md) / [README.ru.md](README.ru.md).

## acme-hook

- The DNS-01 hook (issue [#13](https://github.com/nargothrondir/docker-stacks/issues/13))
  is localhost-only. Host networking lets the host-networked Angie reach it at
  `127.0.0.1:9001`. `CF_API_TOKEN` is a secret supplied through Dockhand,
  never committed.
- The deployed image is built from [acme-hook/](acme-hook/) by
  [acme-hook.yml](../.github/workflows/acme-hook.yml). The Go port is a static
  binary with CA certificates rather than the former Python image with its
  interpreter, shell and package manager; this reduces the surface of the
  container holding the Cloudflare token. No bind mount or command is needed.
- The image is pinned by digest. The `:latest` tag in the reference is there
  for Renovate to track; Docker selects the pinned digest, not the rolling
  tag. The publish job prints a new digest for review.
- `ACME_DOMAIN` is the parent zone and single source of truth for `CF_ZONE`.
  When domains are split per node, keep the zone separate from the node name
  (issue [#21](https://github.com/nargothrondir/docker-stacks/issues/21)).
- The Go binary probes itself with `-healthcheck`; the distroless image has no
  shell or interpreter. The probe needs no token, so a missing secret remains
  a startup failure rather than merely an unhealthy container.
- Angie waits for the hook to be healthy before starting.

### Historical Python rollback

The original [acme-hook.py](acme-hook.py) remains in the repository. The exact
pre-Go service is available in [the historical Compose file](https://github.com/nargothrondir/docker-stacks/blob/5471281dc9639da565a357d9070a9c2db913e95b/remnanode/docker-compose.yml).
If a rollback is needed, preserve the current environment, network and service
identity, and replace the image, volumes, command **and** healthcheck together:

```yaml
image: python:3.14-slim@sha256:ce40764625a4ff50df3548277632e7f96c4e77fe75fa848aae9885476e7df5a4
volumes:
  - ./acme-hook.py:/acme-hook.py:ro
command: python3 /acme-hook.py
healthcheck:
  test: ["CMD", "python3", "-c",
         "import urllib.request; urllib.request.urlopen('http://127.0.0.1:9001/healthz', timeout=3)"]
  interval: 30s
  timeout: 5s
  retries: 3
  start_period: 5s
```

The rollback was retained while the Go implementation's certificate renewal
was being proven. A real renewal was subsequently observed ([#18](https://github.com/nargothrondir/docker-stacks/pull/18)).
This historical recipe is not an active deployment configuration.

## remnawave-angie

- The reality fallback proxy migrated from `nginx:1.28` to Angie. Keep
  `/dev/shm/nginx.sock`: Xray's reality configuration references that socket.
  The startup command removes a stale socket before Angie starts.
- Use the `-templated` image: gomplate consumes
  `/etc/angie/templates/http.d/default.conf` (the mounted `angie.conf`) and
  renders it into `/etc/angie/http.d/default.conf` at container startup.
  Gomplate's double-brace delimiters leave Angie's own dollar-prefixed
  variables intact. The former commented-out `1.12.0-minimal` and `1.12.0`
  images were historical alternatives, not the current templated setup.
- `NODE_NAME` plus `ACME_DOMAIN` renders the node's own FQDN, not a fleet-wide
  wildcard. Both are required Dockhand environment variables.
- `XHTTP_PATH` is an optional secret, provisioned per node from OpenBao through
  `dockhand-stack.yml`; empty means the xHTTP location is not rendered.
  `XHTTP_UPSTREAM` selects `grpc` (default, `grpc_pass`) or `http`
  (unbuffered `proxy_pass`) and is set per node via the provisioning
  playbook's `xhttp_upstream` parameter when requested.
- `ANGIE_LOAD_MODULES=headers-more` is a fixed stack setting read by CI and the
  image's main-config template. It enables the response-header directive in
  [angie.conf](angie.conf); see [Server identity](README.md#1-server-identity).
- TLS uses Angie's native ACME client. State (account key and issued
  certificates) lives at `/var/lib/angie/acme` on the persistent external
  volume. Host certbot and its certificate bind mounts were removed in this
  migration; do not clear this volume on redeploy.
- The decoy content is bundled under `www/` rather than a host
  `/var/www/html` bind mount (issue [#57](https://github.com/nargothrondir/docker-stacks/issues/57)).
  Provisioning assigns `CAMO_SITE` per node without overwriting existing
  values; the Dockhand variable may also be set manually. Original choices:
  `10gag`, `downloader`, `speedtest`, `converter`, `YouTube`, `filecloud`,
  `games-site`, `modmanager`, `convertit`, `503-1`, `503-2`. The
  `converter` default only applies when the variable is unset.
  Keep the long-form read-only bind with `create_host_path: false`: a typo
  must fail rather than silently serving an empty directory.

## remnanode

- `SECRET_KEY` is supplied by Dockhand secret env (or an uncommitted `.env`),
  never stored in Git.
- The native `CUSTOM_CORE_URL` loader uses the official Node image. Keep
  `# custom-core-sha256: ...` immediately after the URL in the Compose file:
  [Renovate](../renovate.json) extracts the version and checksum together,
  and [CI](../.github/workflows/remnanode-core.yml) checks the pinned checksum
  and tests the upstream loader. Node 2.8.0 itself does **not** verify this
  checksum at startup. See [native custom Xray](README.md#native-custom-xray-remnawave-node-280)
  for runtime implications and the former digest-pinned fallback.
- Hysteria2 needs real TLS for the node's own name. Angie issues and renews the
  certificate (under the ACME client directory, `certificate.pem` and
  `private.key`). The shared volume is mounted read-only at
  `/etc/xray-tls` on the node. The Xray behavior documented for v26.6.27
  re-reads certificates hourly. Do not mount this path into the panel:
  Remnawave may inline certificate and private key files found on its own
  filesystem, while this design keeps the private key on the node.
  The path is used when the Hysteria2 profile is enabled via
  `enable-hysteria2.yml` in ansible-playbooks.

## Shared volume

Create the external ACME volume only once per host:

```sh
docker volume create angie-acme
```

Keep it across deployments; it contains private ACME state and the current
certificates.
