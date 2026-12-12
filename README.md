# booking-infra

Infrastructure stack for the booking project: PostgreSQL, Redis, nginx,
certbot (Let's Encrypt), db-init, and Jenkins.

The repository has three Compose files: `application/compose.yaml`,
`booking-infra/compose.yaml`, and the separate `booking-infra/jenkins-compose.yaml`.

```text
booking project/
├── application/
│   ├── backend/             # NestJS (own .env.local / .env.production)
│   ├── frontend/            # Next.js (own .env.local / .env.production)
│   ├── compose.yaml         # backend + frontend
│   └── Jenkinsfile          # job: booking-app-ci
├── booking-infra/
│   ├── compose.yaml         # postgres, redis, nginx, certbot, cloudflared, db-init
│   ├── jenkins-compose.yaml # Jenkins only (deploy first)
│   ├── Jenkinsfile          # job: booking-infra-ci
│   ├── certbot/
│   ├── db-init/
│   ├── jenkins/
│   ├── nginx/
│   ├── redis/
│   └── scripts/
```

There is **no `deployment/` folder and no `secrets/` folder in Git**. Runtime
secrets live **outside this repository** under `BOOKING_SECRETS_DIR` (for
example `/srv/booking/secrets`), are created by Jenkins credentials or manually,
and must be mode `700` for directories and `600` for files.

## Two Jenkins pipelines

| Jenkins job | Jenkinsfile | What it does |
|---|---|---|
| `booking-app-ci` | `application/Jenkinsfile` | tests, builds, pushes and deploys backend + frontend, runs migrations, smoke tests, image retention |
| `booking-infra-ci` | `booking-infra/Jenkinsfile` | validates, builds and updates PostgreSQL, Redis, nginx and certbot |

The app pipeline runs both services from `application/compose.yaml`. The infra
pipeline skips its work unless `booking-infra/` changed; use its `FORCE_BUILD`
parameter to run it manually. Jenkins is deployed separately with
`jenkins-compose.yaml` and `deploy-jenkins.sh`; the infra pipeline does not
recreate Jenkins itself.

Both pipelines use the same GitHub webhook token.

## Server layout

Recommended server layout:

```text
/srv/booking/
├── application/
│   ├── backend/
│   ├── frontend/
│   ├── compose.yaml
│   └── Jenkinsfile
├── booking-infra/
│   ├── compose.yaml
│   ├── jenkins-compose.yaml
│   └── Jenkinsfile
└── secrets/                 # BOOKING_SECRETS_DIR (OUTSIDE the repo, mode 700)
    ├── application/
    └── booking-infra/
```

Non-secret configuration is declared in the Compose files. Both
`booking-infra/.env` and `application/.env` contain deployment paths, including
the shared `BOOKING_SECRETS_DIR` location.

## Prerequisites

- Docker Engine + Compose plugin on the host.
- DNS `A` records for `APP_DOMAIN` and `WWW_DOMAIN` pointing at the host.
- Ports `80` and `443` reachable from the internet for certbot HTTP-01.
- The central GitHub repository contains `application/`, `booking-infra/`, and
  the two Jenkinsfiles.
- Jenkins can read/write `BOOKING_SECRETS_DIR` and read `BOOKING_INFRA_DIR`.

If the host is not publicly reachable, certbot HTTP-01 will not work; nginx
keeps the self-signed certificate.

## First-time setup

```bash
cd /srv/booking/booking-infra
cp .env.example .env
chmod 600 .env
# edit .env: domain, certbot email, repo URL, and these paths:
#   BOOKING_SECRETS_DIR=/srv/booking/secrets
#   BOOKING_INFRA_DIR=/srv/booking/booking-infra
```

Both Compose projects use the same `BOOKING_SECRETS_DIR`, outside Git. The
default is `/srv/booking/secrets`; if you change it, set the exact same value
in both `booking-infra/.env` and `application/.env`:

```bash
cd ../application
cp .env.example .env
chmod 600 .env
# BOOKING_SECRETS_DIR=/srv/booking/secrets
```

Create the runtime secrets directory. `deploy-infra.sh` can bootstrap the
infrastructure secret files from environment variables, or you can create them
directly:

```bash
export BOOKING_SECRETS_DIR=/srv/booking/secrets
umask 077
install -d -m 700 "$BOOKING_SECRETS_DIR" \
  "$BOOKING_SECRETS_DIR/booking-infra" "$BOOKING_SECRETS_DIR/application"

# infrastructure secrets
printf '%s' '<postgres-password>' > "$BOOKING_SECRETS_DIR/booking-infra/postgres_password"
printf '%s' '<redis-password>' > "$BOOKING_SECRETS_DIR/booking-infra/redis_password"
printf '%s' '<jenkins-admin-password>' > "$BOOKING_SECRETS_DIR/booking-infra/jenkins_admin_password"
printf '%s' '<webhook-token>' > "$BOOKING_SECRETS_DIR/booking-infra/booking_webhook_token"
printf '%s' '<seed-admin-password>' > "$BOOKING_SECRETS_DIR/booking-infra/seed_admin_password"
printf '%s' '<dockerhub-pat>' > "$BOOKING_SECRETS_DIR/booking-infra/dockerhub_token"

# application secrets (also uploaded as Jenkins credentials)
install -m 600 /path/to/app.env "$BOOKING_SECRETS_DIR/application/app.env"
install -m 600 /path/to/google-service-account.json \
  "$BOOKING_SECRETS_DIR/application/google-service-account.json"

chmod 600 "$BOOKING_SECRETS_DIR/booking-infra"/* "$BOOKING_SECRETS_DIR/application"/*
```

Start Jenkins first, then the infrastructure:

```bash
cd /srv/booking/booking-infra
./scripts/deploy-jenkins.sh
./scripts/deploy-infra.sh
```

`deploy-jenkins.sh`:

- starts Jenkins from `jenkins-compose.yaml`; Docker Compose creates
  `booking_net` when missing,
- bootstraps the Jenkins admin, webhook, and Docker Hub secrets when the
  matching environment variables are present.

`booking_net` is managed by the Jenkins Compose project. The application
and infrastructure stacks keep it `external: true`, so they never create or
delete it. If `docker compose -f jenkins-compose.yaml down` removes the
network, the next `up` (or the app/infra deploy scripts) recreates it.

`deploy-infra.sh`:

- creates `BOOKING_SECRETS_DIR` and the required subdirectories,
- builds the nginx image,
- starts PostgreSQL, Redis, nginx, and certbot,
- waits for the stack to become healthy.

Jenkins is no longer part of `compose.yaml`; it has its own
`jenkins-compose.yaml` so it can exist before the pipelines and before the rest
of the infrastructure.

nginx initially serves a self-signed certificate; certbot obtains the real
certificate and nginx reloads automatically.

```bash
docker compose ps
docker compose -f jenkins-compose.yaml ps
docker compose logs -f nginx certbot
```

## Jenkins setup

### 1. First start

Start Jenkins and complete the setup wizard:

```bash
cd /srv/booking/booking-infra
# First-time setup without secrets/infra mounts:
JENKINS_COMPOSE_FILE=jenkins-bootstrap-compose.yaml ./scripts/deploy-jenkins.sh
```

After setup, switch to the full stack (same volume/network):

```bash
./scripts/deploy-jenkins.sh
```

Open `${JENKINS_BASE_URL}` (default `http://127.0.0.1:8082/`), create the admin
account, and install the suggested plugins.

The Compose file intentionally contains **no secrets**. The pipelines read all
credentials from Jenkins → **Manage Jenkins → Credentials**.

If you want to use the CLI helper scripts (`create-jenkins-job.sh`,
`trigger-jenkins.sh`), copy the admin password to the shared secrets folder:

```bash
printf '%s' '<jenkins-admin-password>' \
  > "$BOOKING_SECRETS_DIR/booking-infra/jenkins_admin_password"
chmod 600 "$BOOKING_SECRETS_DIR/booking-infra/jenkins_admin_password"
```

### 2. Create Jenkins credentials

In Jenkins: **Manage Jenkins → Credentials → System → Global credentials**.

| ID | Type | Used by |
|---|---|---|
| `dockerhub-token` | Secret text | app + infra pipelines |
| `booking-backend-env` | Secret file | app pipeline (`app.env`) |
| `booking-google-service-account` | Secret file | app pipeline (Google JSON) |
| `booking-webhook-token` | Secret text | app + infra pipelines |
| `booking-postgres-password` | Secret text | infra pipeline |
| `booking-redis-password` | Secret text | infra pipeline |
| `booking-jenkins-admin-password` | Secret text | infra pipeline |
| `booking-seed-admin-password` | Secret text | infra pipeline |
| `booking-cloudflare-tunnel-token` | Secret text | infra pipeline (cloudflared) |

The app pipeline writes `application/app.env` and the Google JSON into
`$BOOKING_SECRETS_DIR/application/` before migrating and deploying. The infra
pipeline writes the `booking-infra/*` secret files into
`$BOOKING_SECRETS_DIR/booking-infra/` before validating and deploying.
`deploy-infra.sh` can still bootstrap them manually for a first-time setup.

### Local credentials.txt

The local file `booking-infra/credentials.txt` is gitignored and mode `600`.
It contains one section per Jenkins credential with `CHANGE_ME` placeholders.

1. Fill the secret-text values.
2. Copy each value into the matching Jenkins credential.
3. For the two Secret file credentials, upload these files instead:
   - `booking-backend-env` → `application/backend/.env.production` (or the filled `app.env`)
   - `booking-google-service-account` → `application/backend/google-service-account.json`
4. Delete the local file after uploading:

```bash
rm -rf booking-infra/credentials.txt
```

Never commit or push `credentials.txt`.

### 3. Create both jobs

```bash
cd /srv/booking/booking-infra
./scripts/create-jenkins-job.sh
```

This creates/updates:

- `booking-app-ci` → `bookingapplication` repository, root `Jenkinsfile`
- `booking-infra-ci` → `booking-infra` repository, root `Jenkinsfile`

Run them once to activate the webhook trigger:

```bash
./scripts/trigger-jenkins.sh
# or one job:
./scripts/trigger-jenkins.sh booking-app-ci
```

### Seed the database (first deployment only)

The infrastructure pipeline deploys containers but does not seed by default.
Run `booking-infra-ci` once with `SEED_DATA=true`:

```bash
jenkins-cli build booking-infra-ci -p SEED_DATA=true
```

Or in Jenkins: **Build with Parameters** → tick `SEED_DATA` → **Build**.

The `Seed database` stage builds `booking-db-init:local` from the application
Prisma schema/migrations plus `db-init/prisma/seed-infra.ts`, then runs
`prisma migrate deploy` and `prisma db seed`. It is safe to rerun for master
data.

The seed sets the `admin@booking.local` password from the
`booking-seed-admin-password` Jenkins credential on every run, including when
the admin already exists. Re-running with `SEED_DATA=true` therefore resets
the admin password to that credential value. If `SEED_ADMIN_PASSWORD` is not
provided, the local default is `admin123`.

For a local run outside Jenkins:

```bash
./scripts/seed-db.sh
```

### 3. Create the GitHub webhook

```bash
./scripts/create-github-webhook.sh --dry-run
./scripts/create-github-webhook.sh
```

The GitHub token can come from `BOOKING_SECRETS_DIR/booking-infra/github_token`
or the `GITHUB_TOKEN` environment variable. The webhook URL is:

```text
https://<APP_DOMAIN>/generic-webhook-trigger/invoke?token=<booking_webhook_token>
```

## Cloudflare Tunnel (cloudflared)

`cloudflared` runs in `booking-infra/compose.yaml`. It mounts this runtime
token file read-only:

```text
BOOKING_SECRETS_DIR/booking-infra/cloudflare_tunnel_token
```

It joins `booking_net`, so the tunnel can reach nginx internally as
`https://nginx:443`.

1. Create a tunnel in **Cloudflare Zero Trust → Networks → Tunnels**.
2. Copy its token into the Jenkins credential:
   ```text
   booking-cloudflare-tunnel-token
   ```
   The infra pipeline writes it to
   `BOOKING_SECRETS_DIR/booking-infra/cloudflare_tunnel_token`.
3. In the tunnel configuration, point public hostnames to:
   - `quocnhu.online` → `https://nginx:443`
   - `www.quocnhu.online` → `https://nginx:443`

   Use **No TLS Verify** for the self-signed nginx certificate, or install a
   Cloudflare Origin Certificate in nginx.
4. Stop the old systemd tunnel so only Docker runs it:
   ```bash
   sudo systemctl disable --now cloudflared.service
   ```
5. Start nginx and the tunnel:
   ```bash
   cd booking-infra
   docker compose up -d nginx cloudflared
   docker compose logs -f cloudflared
   ```

Do not use `http://nginx:80` unless nginx is changed to serve content without
redirecting to HTTPS; port 80 currently redirects everything except
ACME/health.

### Admin tunnel: SSH and Jenkins

A second, separate tunnel named `booking-admin` exposes internal host services:

```text
ssh.quocnhu.online      -> ssh://localhost:22
jenkins.quocnhu.online  -> http://localhost:8082
```

It runs in its own container:

```text
cloudflared-admin
```

using the runtime token file:

```text
BOOKING_SECRETS_DIR/booking-infra/cloudflare_admin_tunnel_token
```

The container uses host networking because SSH runs on the host and Jenkins is
published on the host at `127.0.0.1:8082`.

Jenkins is available at:

```text
https://jenkins.quocnhu.online
```

For SSH, install `cloudflared` on your laptop and add to `~/.ssh/config`:

```sshconfig
Host ssh.quocnhu.online
  ProxyCommand cloudflared access ssh --hostname %h
```

Then connect normally:

```bash
ssh your-user@ssh.quocnhu.online
```

The old systemd SSH tunnel is no longer needed:

```bash
sudo systemctl disable --now cloudflared-ssh.service
```

**Security:** this exposes Jenkins and SSH to the internet. Put both hostnames
behind a **Cloudflare Access** application (email OTP, SSO, or service token)
before using them in production. Without Access, anyone can reach the Jenkins
login page and SSH port.

### CORS note

If Cloudflare returns `530`, the tunnel/origin is unreachable. The browser then
reports a CORS error because the failed response has no
`Access-Control-Allow-Origin` header. Fix the tunnel first, then check:

```env
CORS_ORIGINS=https://quocnhu.online,https://www.quocnhu.online
```

The frontend API URL must use the same origin shown in the browser. Cloudflare
Access or “Always Use HTTPS” must not block `OPTIONS` preflight requests to
`/api/*`.

## Daily deployment

Push to `main` on the central repository. Jenkins checks out the repo and:

**Application pipeline (`booking-app-ci`)**
1. runs backend Jest tests,
2. compiles the frontend (production build) as its test,
3. builds and pushes both images,
4. writes runtime secrets from Jenkins credentials,
5. runs `prisma migrate deploy`,
6. deploys backend + frontend from `application/compose.yaml`,
7. smoke tests both services and prunes old images.

**Infrastructure pipeline (`booking-infra-ci`)**
1. writes the infrastructure secret files from Jenkins credentials,
2. validates both Compose files and the shell scripts,
3. builds the nginx image,
4. updates PostgreSQL, Redis, nginx, certbot and cloudflared,
5. runs infrastructure health checks.

It does not recreate Jenkins. Run `deploy-jenkins.sh` manually when the Jenkins
image or Jenkins service configuration changes. Neither pipeline recreates
Jenkins from the app pipeline.

## Local development

Local development does not use the deployment stack:

```bash
cd application/backend
npm run start:dev

cd application/frontend
npm run dev
```

Each app keeps its own `.env.local` / `.env.production` under its own folder.
These are gitignored.

To run the app containers locally, the infra stack must already be up and the
runtime secrets must exist **outside the repository**:

```bash
# application/.env already points at the same BOOKING_SECRETS_DIR.
# Exporting it is also fine and overrides the .env value.
export BOOKING_SECRETS_DIR=/path/outside/the/repository/secrets
cd application
docker compose -f compose.yaml config
docker compose -f compose.yaml pull backend frontend
docker compose -f compose.yaml up -d --wait backend frontend
```

Do not run `docker compose down -v`; it deletes PostgreSQL, Redis, uploads,
certificates, and Jenkins data.

## Images and retention

Application CI scripts live under `application/scripts/ci/`. Infrastructure CI
scripts live under `booking-infra/scripts/ci/`; the two pipelines no longer
share app deployment/build scripts.

The app pipeline builds `latest` and `build-<N>` but deploys `build-<N>`.
Retention keeps the newest `KEEP_IMAGE_VERSIONS` application build tags locally
and on Docker Hub (default `3`), plus `latest`. Infrastructure images are not
part of this retention.

## Backups

```bash
cd booking-infra
./scripts/backup-db.sh
./scripts/restore-db.sh backups/booking_project-YYYYmmdd-HHMMSS.dump
```

Test a restore before trusting the backup. Uploaded files live in the
`booking_uploads` volume and need a separate backup.

## Updating infrastructure

```bash
cd /srv/booking/booking-infra
git pull
./scripts/deploy-jenkins.sh   # Jenkins image/config changes
./scripts/deploy-infra.sh     # postgres/redis/nginx/certbot changes
```

Do not run `docker compose down -v`: it deletes PostgreSQL, Redis, uploads,
certificates, and Jenkins data.

## Security

- Keep `booking-infra/.env` at mode `600`.
- Keep `BOOKING_SECRETS_DIR` and its subdirectories at mode `700`; files at
  mode `600`.
- Jenkins runs as UID `1000` inside its container. Make sure it can write
  `$BOOKING_SECRETS_DIR` (use `chown` or ACLs when the host user differs). It
  only needs to read `$BOOKING_INFRA_DIR`.
- Jenkins has the host Docker socket and is therefore root-equivalent; keep it
  LAN-only or behind a VPN.
- Docker Hub authentication comes from the Jenkins `dockerhub-token`
  credential, not from a mounted host Docker config.
- Keep `BOOKING_SECRETS_DIR` outside the repository. Never commit `.env` files
  or secrets.

## Migrating from the old layout

The old `booking-app/` and `deployment/` folders are gone. The application
Compose file is now `application/compose.yaml`. The old root `Jenkinsfile` and
single `booking-ci` job are replaced by `application/Jenkinsfile`
(`booking-app-ci`) and `booking-infra/Jenkinsfile` (`booking-infra-ci`).

On an existing server, move the runtime secrets **outside** the repository,
switch Jenkins to its own Compose project, and remove the old app containers:

```bash
# one-time: move secrets outside the repo
if [ -d /srv/booking/secrets ]; then
  install -d -m 700 /srv/booking/secrets
  mv /srv/booking/secrets/* /srv/booking/secrets/
  rmdir /srv/booking/secrets
fi

# set BOOKING_SECRETS_DIR=/srv/booking/secrets in booking-infra/.env

cd /srv/booking/booking-infra
./scripts/deploy-jenkins.sh   # removes the old Jenkins container, keeps its volume
./scripts/remove-legacy-app.sh
```

`deploy-jenkins.sh` reuses the existing `booking_jenkins_home` volume, so the
Jenkins jobs and build history are preserved. `remove-legacy-app.sh` removes
only the old `booking-app` project containers. Neither deletes volumes or the
database.
