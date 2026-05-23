# VPS Setup Runbook — world-partner.com.np

One-time setup for `160.16.132.98` (Sakura VPS v5 4G TK02, Ubuntu 24.04).  
Run these steps **in order** before pushing to `main` for the first time.

---

## 1. SSH in as root

```bash
ssh root@160.16.132.98
```

---

## 2. Create the deploy user

```bash
adduser deploy                         # set a password you keep offline
usermod -aG sudo deploy
```

Copy your **deploy SSH public key** into place:

```bash
mkdir -p /home/deploy/.ssh
# Paste the public half of the deploy keypair (generate on your local machine first):
#   ssh-keygen -t ed25519 -f ~/.ssh/world-partners-deploy -C "gh-actions-deploy"
echo "ssh-ed25519 AAAA..." >> /home/deploy/.ssh/authorized_keys
chmod 700 /home/deploy/.ssh
chmod 600 /home/deploy/.ssh/authorized_keys
chown -R deploy:deploy /home/deploy/.ssh
```

Disable root SSH and password auth:

```bash
sed -i 's/^PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config
sed -i 's/^PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
systemctl reload sshd
```

Verify you can still SSH as deploy **before closing the root session**:

```bash
# from your local machine
ssh -i ~/.ssh/world-partners-deploy deploy@160.16.132.98
```

---

## 3. Firewall (UFW)

```bash
ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable
ufw status
```

---

## 4. Install Docker Engine

```bash
apt-get update
apt-get install -y ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
  https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  > /etc/apt/sources.list.d/docker.list
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

Add deploy user to the docker group so it can run Docker without sudo:

```bash
usermod -aG docker deploy
```

> Log out and back in as `deploy` for the group to take effect.

---

## 5. Install Nginx + Certbot

```bash
apt-get install -y nginx certbot python3-certbot-nginx
systemctl enable nginx
```

---

## 6. Create the app directory

```bash
mkdir -p /opt/apps/world-partners
chown deploy:deploy /opt/apps/world-partners
```

---

## 7. Configure Nginx (HTTP only first)

Paste the config directly on the VPS (the repo is not cloned here):

```bash
sudo tee /etc/nginx/sites-available/world-partner.com.np << 'EOF'
server {
    listen 80;
    server_name world-partner.com.np;

    location /.well-known/acme-challenge/ {
        root /var/www/html;
    }

    location / {
        return 301 https://$host$request_uri;
    }
}

server {
    listen 443 ssl;
    server_name world-partner.com.np;

    ssl_certificate     /etc/letsencrypt/live/world-partner.com.np/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/world-partner.com.np/privkey.pem;
    include             /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam         /etc/letsencrypt/ssl-dhparams.pem;

    client_max_body_size 50m;

    location / {
        proxy_pass         http://127.0.0.1:3001;
        proxy_http_version 1.1;
        proxy_set_header   Upgrade $http_upgrade;
        proxy_set_header   Connection 'upgrade';
        proxy_set_header   Host $host;
        proxy_set_header   X-Real-IP $remote_addr;
        proxy_set_header   X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header   X-Forwarded-Proto $scheme;
        proxy_cache_bypass $http_upgrade;
    }
}
EOF
```

Enable and verify:

```bash
sudo ln -s /etc/nginx/sites-available/world-partner.com.np \
           /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
```

At this point Nginx serves HTTP only. Certbot will add the SSL block in the next step.

---

## 8. Point DNS and get a TLS certificate

1. At your domain registrar, set the **A record** for `world-partner.com.np` → `160.16.132.98`  
   (Set TTL low beforehand, e.g. 300 s, so the cutover is fast.)
2. Wait for propagation — verify with `dig world-partner.com.np +short`.
3. Obtain the certificate:

```bash
certbot --nginx -d world-partner.com.np
```

Certbot will edit the Nginx config to add SSL and set up auto-renewal. Verify:

```bash
certbot renew --dry-run
```

---

## 9. Add GitHub Secrets

Go to **GitHub → repo → Settings → Secrets and variables → Actions → New repository secret** and add each of the following.

| Secret name | Value |
|---|---|
| `SSH_HOST` | `160.16.132.98` |
| `SSH_USER` | `deploy` |
| `SSH_PRIVATE_KEY` | Contents of `~/.ssh/world-partners-deploy` (the **private** key) |
| `DB_USER` | MySQL app username (e.g. `wpuser`) |
| `DB_PASSWORD` | MySQL app password |
| `DB_NAME` | Database name (e.g. `world_partners`) |
| `MYSQL_ROOT_PASSWORD` | MySQL root password (for container init) |
| `JWT_SECRET` | Random string, 64+ chars |
| `NEXTAUTH_SECRET` | Random string — run `openssl rand -base64 32` |
| `NEXTAUTH_URL` | `https://world-partner.com.np` |
| `R2_ACCESS_KEY_ID` | Cloudflare R2 access key |
| `R2_SECRET_ACCESS_KEY` | Cloudflare R2 secret key |
| `R2_ENDPOINT` | e.g. `https://<account-id>.r2.cloudflarestorage.com` |
| `R2_BUCKET_NAME` | Your R2 bucket name |
| `R2_PUBLIC_URL` | Public R2 URL prefix (e.g. `https://pub-xxx.r2.dev`) |
| `GOOGLE_CLIENT_EMAIL` | Service account email from Google Cloud |
| `GOOGLE_PRIVATE_KEY` | Service account private key — **store as a single line with literal `\n`**, e.g. `-----BEGIN PRIVATE KEY-----\nMIIE...\n-----END PRIVATE KEY-----\n` |
| `GOOGLE_DRIVE_FOLDER_ID` | Google Drive folder ID for resume uploads |
| `SPREADSHEET_ID` | Google Sheets spreadsheet ID |

---

## 10. First deploy

Push to `main` (or re-run the workflow manually). Watch the Actions run:

- **build** job: lints, builds Docker image, uploads artifact
- **deploy** job: SCPs files to VPS, runs `deploy.sh`

Check it came up:

```bash
ssh deploy@160.16.132.98
docker compose -p world-partners ps
docker logs world-partners-app --tail 50
```

---

## 11. Import the SQL dump (one-time)

```bash
# From your local machine
scp -i ~/.ssh/world-partners-deploy Dump20251221.sql deploy@160.16.132.98:/tmp/

# On the VPS
docker compose -p world-partners exec -T mysql \
  mysql -uroot -p"$MYSQL_ROOT_PASSWORD" world_partners < /tmp/Dump20251221.sql

rm /tmp/Dump20251221.sql
```

Replace `world_partners` with whatever `DB_NAME` you set.  
Replace `$MYSQL_ROOT_PASSWORD` with the actual value (or export it first).

---

## 12. Verify the site

Open `https://world-partner.com.np` in a browser.  
Check the health endpoint: `curl https://world-partner.com.np/health`

---

## Rollback

1. Find the prior successful workflow run on GitHub.
2. Click **Re-run jobs** → **Re-run deploy job only**.  
   The artifact is retained for 90 days; the deploy job re-ships that image.

---

## Adding a second app (future)

- App directory: `/opt/apps/<other-app>/`
- Nginx: new file in `sites-available/<other-domain>` → symlink into `sites-enabled/`
- Docker: its own `docker compose -p <other-app>` project, port `127.0.0.1:3002:3002`
- Certbot: `certbot --nginx -d <other-domain>`
- CI: lives in the other app's own repo and workflow
