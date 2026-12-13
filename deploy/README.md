# Deploying to the Azure VM

How it works: every push to `main` builds a Docker image (`.github/workflows/build-image.yml`) and pushes it to
`ghcr.io/bobbililokeshwari/production_hybrid_rag:main`. On the VM, Caddy serves HTTPS and forwards to the app.

## One-time VM setup

```bash
# From your laptop: sign in with your Azure account, pick the subscription that has the VM
az login
az account set --subscription "<your-subscription>"
az ssh vm --ip <VM_IP>

# On the VM: install Docker
curl -fsSL https://get.docker.com | sudo sh

# Copy docker-compose.yml and Caddyfile from this folder into /opt/kb, then create the secrets file
sudo mkdir -p /opt/kb && cd /opt/kb
sudo nano app.env          # contents: see app.env.example. DOMAIN = your IP with dashes + .sslip.io
sudo chmod 600 app.env
```

The VM's network security group must allow inbound ports 80 and 443.

If the GitHub package is private, either make it public (GitHub > Packages > production_hybrid_rag >
Package settings > Change visibility) or log in once on the VM:
`echo <token-with-read:packages> | sudo docker login ghcr.io -u BobbiliLokeshwari --password-stdin`

## Deploy / update

```bash
cd /opt/kb
sudo docker compose pull
sudo docker compose up -d
sudo docker compose ps          # app should become "healthy"
curl -s https://<DOMAIN>/healthz  # {"ok":true}
```

Uploaded documents and indexes live in the `kb-data` Docker volume and survive updates.

## Everyday

```bash
sudo docker compose logs -f app     # watch logs
sudo docker compose restart app     # restart (e.g. after editing app.env)
```

## Run it on your own machine (Docker Desktop)

```bash
docker build -t kb .
docker run --rm -p 127.0.0.1:8000:8000 --env-file .env -e KB_LOGIN_USER=me -e KB_LOGIN_PASSWORD=pick-one kb
# open http://localhost:8000
```

**Slow network inside Docker (VPN / office network)?** If `docker build` times out downloading Python packages,
download them on your machine first; the build then installs from `wheels/` instead of the internet:

```bash
python -m pip download -d wheels -r requirements.txt -r requirements-server.txt --only-binary=:all: \
  --platform manylinux_2_28_x86_64 --platform manylinux2014_x86_64 --platform manylinux_2_17_x86_64 \
  --platform linux_x86_64 --python-version 3.12 --implementation cp
docker build -t kb .
```

`wheels/` is in `.gitignore`; GitHub Actions doesn't need it.
