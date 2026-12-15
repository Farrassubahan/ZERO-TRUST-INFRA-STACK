# 🤖 AI Coding Agent Technical Specification (`AGENT_SPEC.md`)

Dokumen ini adalah **spesifikasi teknis dan kontrak implementasi** untuk membangun repositori `zero-trust-infra-stack`.
AI Coding Agent **wajib** mengikuti seluruh aturan arsitektur, penamaan kontainer, topologi jaringan, dan format konfigurasi di bawah ini secara presisi tanpa mengubah desain keamanan inti.

---

## 1. Aturan Global & Batasan Ketat (Strict Constraints)

1. **Zero Exposed Host Ports:**
   * DILARANG menambahkan blok `ports:` (misal `80:80`, `5432:5432`, `6379:6379`, `3000:3000`) pada layanan mana pun di `docker-compose.yml`.
   * Satu-satunya pintu masuk dari internet adalah koneksi keluar (*outbound tunnel*) dari kontainer `cloudflared` ke `http://nginx:80`.
2. **Penamaan Kontainer Deterministik:**
   * Gunakan `container_name` eksplisit agar skrip CLI (`zt-deploy`) dan `Makefile` dapat berinteraksi dengan kontainer tanpa bergantung pada nama direktori acak:
     * `zt-cloudflared`
     * `zt-nginx`
     * `zt-postgres`
     * `zt-redis`
     * `zt-cadvisor`
     * `zt-prometheus`
     * `zt-grafana`
3. **Isolasi Jaringan (`networks`):**
   * `edge_net`: `driver: bridge` (Menghubungkan `zt-cloudflared` dan `zt-nginx`).
   * `internal_net`: `driver: bridge`, `internal: true` (Menghubungkan `zt-nginx`, `zt-postgres`, `zt-redis`, serta seluruh kontainer aplikasi user yang di-deploy via CLI).
   * `monitoring_net`: `driver: bridge`, `internal: true` (Menghubungkan `zt-nginx`, `zt-cadvisor`, `zt-prometheus`, dan `zt-grafana`).
4. **Kompatibilitas OS:**
   * Semua skrip Bash (`cli/zt-deploy`, `infra/scripts/*.sh`) harus menggunakan LF line endings (`\n`), diawali `#!/usr/bin/env bash`, memiliki `set -euo pipefail`, dan dapat berjalan lancar di Ubuntu Linux maupun Windows WSL2.

---

## 2. Spesifikasi File Konfigurasi Inti

### A. `.env.example`
Harus berisi variabel berikut dengan nilai placeholder yang aman:
```env
# PostgreSQL Configuration
POSTGRES_DB=zt_core_db
POSTGRES_USER=zt_admin
POSTGRES_PASSWORD=change_me_strong_password_123

# Redis Configuration
REDIS_PASSWORD=change_me_redis_secret_123

# Grafana Configuration
GF_SECURITY_ADMIN_USER=admin
GF_SECURITY_ADMIN_PASSWORD=change_me_grafana_admin_123
GF_SERVER_ROOT_URL=%(protocol)s://%(domain)s/monitor/
GF_SERVER_SERVE_FROM_SUB_PATH=true

# Infrastruktur Path (Otomatis diisi atau di-override oleh CLI)
INFRA_ROOT_DIR=.
```

### B. `docker-compose.yml`
Spesifikasi layanan yang wajib didefinisikan:
1. **`cloudflared` (`zt-cloudflared`):**
   * Image: `cloudflare/cloudflared:latest`
   * Command: `tunnel --no-autoupdate --url http://nginx:80`
   * Networks: `[edge_net]`
   * Depends on: `[nginx]`
   * Restart: `unless-stopped`
2. **`nginx` (`zt-nginx`):**
   * Image: `nginx:1.27-alpine`
   * Volumes:
     * `./infra/nginx/nginx.conf:/etc/nginx/nginx.conf:ro`
     * `./infra/nginx/conf.d:/etc/nginx/conf.d:ro`
   * Networks: `[edge_net, internal_net, monitoring_net]`
   * Depends on: `[postgres, redis, grafana]`
   * Resource limits: `cpus: '0.50'`, `memory: 256M`
3. **`postgres` (`zt-postgres`):**
   * Image: `postgres:16-alpine`
   * Environment: `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD` dari `.env`
   * Volumes: `pg_data:/var/lib/postgresql/data`
   * Networks: `[internal_net]`
   * Healthcheck: `pg_isready -U ${POSTGRES_USER} -d ${POSTGRES_DB}`
   * Resource limits: `cpus: '1.00'`, `memory: 512M`
4. **`redis` (`zt-redis`):**
   * Image: `redis:7-alpine`
   * Command: `redis-server --requirepass ${REDIS_PASSWORD} --appendonly yes`
   * Volumes: `redis_data:/data`
   * Networks: `[internal_net]`
   * Healthcheck: `redis-cli -a ${REDIS_PASSWORD} ping`
   * Resource limits: `cpus: '0.50'`, `memory: 256M`
5. **`cadvisor` (`zt-cadvisor`):**
   * Image: `gcr.io/cadvisor/cadvisor:v0.49.1`
   * Volumes: `/:/rootfs:ro`, `/var/run:/var/run:ro`, `/sys:/sys:ro`, `/var/lib/docker/:/var/lib/docker:ro`
   * Networks: `[monitoring_net]`
6. **`prometheus` (`zt-prometheus`):**
   * Image: `prom/prometheus:v2.53.0`
   * Volumes: `./infra/prometheus/prometheus.yml:/etc/prometheus/prometheus.yml:ro`, `prom_data:/prometheus`
   * Networks: `[monitoring_net]`
7. **`grafana` (`zt-grafana`):**
   * Image: `grafana/grafana:11.1.0`
   * Environment: `GF_SECURITY_ADMIN_USER`, `GF_SECURITY_ADMIN_PASSWORD`, `GF_SERVER_ROOT_URL`, `GF_SERVER_SERVE_FROM_SUB_PATH`
   * Volumes: `./infra/grafana/provisioning:/etc/grafana/provisioning:ro`, `grafana_data:/var/lib/grafana`
   * Networks: `[monitoring_net]`

---

## 3. Spesifikasi Nginx Dynamic Reverse Proxy

### A. `infra/nginx/nginx.conf`
* Sembunyikan versi Nginx: `server_tokens off;`
* Aktifkan Gzip compression untuk JSON, HTML, CSS, JS.
* Definisikan zona *Rate Limiting* global:
  ```nginx
  limit_req_zone $binary_remote_addr zone=api_limit:10m rate=10r/s;
  limit_conn_zone $binary_remote_addr zone=conn_limit:10m;
  ```
* Muat seluruh virtual host: `include /etc/nginx/conf.d/*.conf;`

### B. `infra/nginx/conf.d/default.conf`
* Dengarkan port `80` (`listen 80;`).
* Gunakan **Docker Embedded DNS Resolver** (`resolver 127.0.0.11 valid=10s ipv6=off;`) agar Nginx tidak gagal *start* atau *reload* apabila salah satu kontainer aplikasi belum menyala.
* Tambahkan *Security Headers* standar:
  * `X-Frame-Options "SAMEORIGIN"`
  * `X-Content-Type-Options "nosniff"`
  * `X-XSS-Protection "1; mode=block"`
  * `Referrer-Policy "strict-origin-when-cross-origin"`
* **Rute Bawaan:**
  * `location = /health`: Mengembalikan HTTP `200` JSON `{"status":"ok","gateway":"zt-nginx"}`.
  * `location = /`: Mengembalikan halaman status HTML ringan atau JSON informasi gateway.
  * `location /monitor/`: Proxy ke `http://zt-grafana:3000` (termasuk header WebSocket `Upgrade` dan `Connection` untuk Grafana Live).
  * `include /etc/nginx/conf.d/apps/*.conf;` untuk memuat seluruh rute aplikasi user secara dinamis.

### C. Format Rute Dinamis (`infra/nginx/conf.d/apps/<app-name>.conf`)
Setiap kali `zt-deploy` men-deploy proyek `<app-name>` pada port `<port>`, file konfigurasi berikut harus dibuat secara otomatis:
```nginx
location /apps/<app-name>/ {
    limit_req zone=api_limit burst=20 nodelay;
    limit_conn conn_limit 15;

    set $upstream_<app_name_sanitized> http://zt-app-<app-name>:<port>;
    rewrite ^/apps/<app-name>/(.*)$ /$1 break;

    proxy_pass $upstream_<app_name_sanitized>;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
}
```
*(Catatan: Sertakan file placeholder `infra/nginx/conf.d/apps/.gitkeep` agar folder selalu ada di Git).*

---

## 4. Spesifikasi CLI Deployer (`cli/zt-deploy`)

Skrip `cli/zt-deploy` harus mengetahui lokasi absolut repositori infrastruktur (`INFRA_DIR`), yang disimpan saat `make install-cli` dijalankan (misalnya disimpan di `~/.zt-infra-path`).

### Perintah yang Wajib Didukung:

1. **`zt-deploy --name <nama> --port <port>` (atau `zt-deploy deploy --name <nama> --port <port>`):**
   * Validasi input: `<nama>` hanya boleh huruf kecil, angka, dan tanda hubung (`^[a-z0-9-]+$`). `<port>` harus angka valid (`1-65535`).
   * Cek apakah `zt-nginx` sedang berjalan. Jika tidak, tampilkan pesan error yang jelas.
   * **Auto-Dockerfile Detection:** Cek di direktori kerja saat ini (`$PWD`):
     * Jika `Dockerfile` sudah ada, gunakan file tersebut.
     * Jika belum ada, deteksi file penanda bahasa dan salin template yang sesuai dari `$INFRA_DIR/infra/templates/`:
       * Ada `go.mod` $\rightarrow$ gunakan `Dockerfile.go`
       * Ada `composer.json` $\rightarrow$ gunakan `Dockerfile.laravel`
       * Ada `package.json` $\rightarrow$ gunakan `Dockerfile.node`
       * Ada `index.html` $\rightarrow$ gunakan `Dockerfile.static`
   * **Build & Run Container:**
     * Build image dengan tag `zt-app-<nama>:latest`.
     * Jika kontainer lama dengan nama `zt-app-<nama>` sudah ada, hentikan dan hapus (`docker rm -f zt-app-<nama>`).
     * Jalankan kontainer baru dengan parameter wajib:
       * `--name zt-app-<nama>`
       * `--network <project_prefix>_internal_net` (deteksi nama network `internal_net` aktif secara dinamis via `docker network ls`)
       * `--restart unless-stopped`
       * `--memory="256m" --cpus="0.5"`
       * `--label "zt.managed=true"`
       * `--label "zt.app.name=<nama>"`
       * `--label "zt.app.port=<port>"`
       * Jika ada file `.env` di direktori proyek user, muat dengan `--env-file .env`.
   * **Generate Rute & Reload Nginx:**
     * Buat file `$INFRA_DIR/infra/nginx/conf.d/apps/<nama>.conf`.
     * Uji konfigurasi dengan `docker exec zt-nginx nginx -t`.
     * Reload Nginx dengan `docker exec zt-nginx nginx -s reload`.
   * **Output:** Cetak URL publik lengkap dengan mengambil URL aktif dari log `zt-cloudflared` + `/apps/<nama>/`.

2. **`zt-deploy list`:**
   * Menampilkan tabel rapi berisi: `APP NAME`, `CONTAINER STATUS`, `INTERNAL PORT`, dan `PUBLIC ROUTE` berdasarkan kontainer berlabel `zt.managed=true`.

3. **`zt-deploy logs <nama>`:**
   * Menjalankan `docker logs -f --tail=100 zt-app-<nama>`.

4. **`zt-deploy remove <nama>`:**
   * Menghapus kontainer `zt-app-<nama>` (`docker rm -f`).
   * Menghapus file `$INFRA_DIR/infra/nginx/conf.d/apps/<nama>.conf`.
   * Melakukan `docker exec zt-nginx nginx -s reload`.

---

## 5. Spesifikasi Template Dockerfile (`infra/templates/`)

Semua template `Dockerfile` wajib:
* Menggunakan **multi-stage build** (jika bahasa kompilasi) untuk memperkecil ukuran image.
* Membuat dan menjalankan proses sebagai **non-root user** (`adduser -D -u 1000 appuser` lalu `USER appuser`).
* Mendengarkan koneksi pada port yang dikonfigurasi melalui `ENV APP_PORT=8080` (atau port standar masing-masing template).

---

## 6. Spesifikasi Observability & Scripts

1. **`infra/prometheus/prometheus.yml`:**
   * `scrape_interval: 15s`
   * Job `prometheus` $\rightarrow$ `localhost:9090`
   * Job `cadvisor` $\rightarrow$ `zt-cadvisor:8080`
2. **`infra/grafana/provisioning/datasources/datasource.yml`:**
   * Auto-provision datasource `Prometheus` dengan URL `http://zt-prometheus:9090` dan set `isDefault: true`.
3. **`infra/scripts/backup-db.sh`:**
   * Menjalankan `docker exec zt-postgres pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB" | gzip > backups/db_$(date +%Y%m%d_%H%M%S).sql.gz`.
   * Menghapus file backup yang berusia lebih dari 7 hari (`find backups/ -name "*.sql.gz" -mtime +7 -delete`).
4. **`infra/scripts/healthcheck.sh`:**
   * Memastikan semua kontainer inti (`zt-cloudflared`, `zt-nginx`, `zt-postgres`, `zt-redis`, `zt-prometheus`, `zt-grafana`) dalam status `running`.
   * Menguji `docker exec zt-nginx wget -qO- http://localhost/health`.
5. **`.github/workflows/infra-ci.yml`:**
   * Trigger pada `push` dan `pull_request` ke branch `main`.
   * Langkah wajib:
     * Validasi sintaks `docker compose config -q` (dengan dummy `.env` dari `.env.example`).
     * Validasi sintaks konfigurasi Nginx menggunakan container `nginx:1.27-alpine` (`nginx -t`).
     * Validasi seluruh skrip Bash menggunakan `shellcheck`.

---

## 7. Urutan Eksekusi & Kriteria Selesai (Definition of Done)

AI Agent harus mengeksekusi implementasi secara berurutan dan memverifikasi setiap langkah:
1. Buat seluruh struktur direktori, `.gitignore`, dan `.env.example`.
2. Implementasikan `docker-compose.yml` dan seluruh file konfigurasi di `infra/nginx/`, `infra/prometheus/`, dan `infra/grafana/`.
3. Implementasikan template di `infra/templates/` serta skrip di `infra/scripts/` dan berikan izin eksekusi (`chmod +x`).
4. Implementasikan `cli/zt-deploy` beserta target `install-cli`, `up`, `down`, `tunnel-url`, `backup`, dan `health` di `Makefile`.
5. Buat dokumentasi pendukung di `docs/ARCHITECTURE.md` dan `docs/SECURITY.md`, serta pipeline CI di `.github/workflows/infra-ci.yml`.
6. **Self-Verification:** Pastikan tidak ada sintaks error pada YAML, Nginx config, maupun skrip Bash sebelum menyelesaikan tugas.