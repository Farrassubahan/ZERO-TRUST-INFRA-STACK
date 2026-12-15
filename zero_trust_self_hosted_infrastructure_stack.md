# 🛡️ Zero-Trust Self-Hosted Infrastructure Stack & CLI Deployer

Arsitektur *Infrastructure-as-Code* (IaC) siap produksi untuk menjalankan, mengamankan, memantau, dan mempublikasikan aplikasi web serta REST API dari mesin lokal (atau VPS) ke internet publik tanpa membuka satu pun *port* jaringan (*zero open ports*).

Dilengkapi dengan **CLI Deployer (`zt-deploy`)** yang memungkinkan pengembang men-deploy proyek dari direktori mana pun ke dalam jaringan infrastruktur terisolasi hanya dengan satu perintah terminal.

---

## 📖 Gambaran Umum & Tujuan Proyek

Banyak aplikasi web berjalan mulus di lingkungan lokal (`localhost`), tetapi rentan dan rumit saat harus dipublikasikan karena mengekspos *port* secara langsung, tidak memiliki pembatasan trafik (*rate limiting*), atau tidak terpantau kesehatannya.

**Tujuan utama proyek ini adalah menyediakan fondasi infrastruktur mandiri (*self-hosted*) yang:**
1. **Fleksibel via CLI (`zt-deploy`):** Pengguna dapat membuka terminal di folder proyek mana pun (Laravel, Go, Node.js, dll.) dan menjalankan satu perintah untuk membangun kontainer, menyambungkannya ke jaringan database internal, serta mendaftarkan rute publiknya secara otomatis.
2. **Aman secara Default (*Zero-Trust Network*):** Memisahkan jaringan publik (`edge_net`) dan jaringan internal (`internal_net`) sehingga *database* (PostgreSQL) dan *cache* (Redis) mustahil diakses langsung dari internet maupun mesin *host*.
3. **Publikasi Instan Tanpa VPS / IP Publik:** Menggunakan **Cloudflare Quick Tunnel (`trycloudflare.com`)** secara *default* sehingga layanan langsung mendapatkan URL HTTPS publik tanpa memerlukan akun, domain, atau *port forwarding* router.
4. **Tahan Beban & Spam:** Menggunakan **Nginx** sebagai *dynamic reverse proxy* yang dilengkapi *rate limiting* dan *security headers* sebelum trafik menyentuh kontainer aplikasi.
5. **Terpantau Secara Real-Time (*Observability*):** Menyediakan dasbor metrik **Grafana + Prometheus + cAdvisor** untuk memantau kesehatan seluruh kontainer, beban CPU/RAM, dan latensi trafik.

---

## 🏗️ Arsitektur & Cara Kerja Sistem

Alur permintaan (*request flow*) dari pengguna di internet hingga masuk ke kontainer aplikasi yang di-deploy melalui CLI berjalan sebagai berikut:

```mermaid
flowchart LR
    User((Internet / User)) -->|HTTPS| CF[Cloudflare Edge & Quick Tunnel]
    
    subgraph Docker_Host ["Docker Host (Local / VPS - Zero Open Ports)"]
        CF -->|Encrypted Tunnel| CFD[cloudflared Container]
        
        subgraph Public_Net ["Network: edge_net (Isolated)"]
            CFD -->|HTTP :80| NGINX[Nginx Dynamic Reverse Proxy]
        end
        
        subgraph Internal_Net ["Network: internal_net (No Internet Access)"]
            NGINX -->|/apps/app-a| APP_A[User Project A Container]
            NGINX -->|/apps/app-b| APP_B[User Project B Container]
            APP_A & APP_B -->|TCP :5432| DB[(PostgreSQL)]
            APP_A & APP_B -->|TCP :6379| REDIS[(Redis Cache & Queue)]
        end
        
        subgraph Monitor_Net ["Network: monitoring_net"]
            CAD[cAdvisor] --> PROM[Prometheus]
            NGINX_EXP[Nginx Exporter] --> PROM
            PROM --> GRAF[Grafana Dashboard]
            NGINX -.->|/monitor| GRAF
        end
    end
```

### Penjelasan Alur Kerja:
1. **Pintu Masuk (Cloudflare Quick Tunnel):** Kontainer `cloudflared` melakukan koneksi keluar (*outbound*) terenkripsi ke jaringan Cloudflare dan secara otomatis menghasilkan alamat HTTPS publik (`https://<random-subdomain>.trycloudflare.com`).
2. **Penyaringan & Dynamic Routing (Nginx):** `cloudflared` meneruskan seluruh trafik ke kontainer **Nginx** melalui `edge_net`. Nginx menerapkan *rate limiting* (maksimal 10 req/detik per IP), menyuntikkan *security headers* (HSTS, X-Frame-Options, XSS-Protection), dan membaca konfigurasi rute dinamis yang dihasilkan oleh CLI:
   * `/apps/<nama-proyek>/*` $\rightarrow$ diteruskan ke kontainer proyek yang di-deploy pengguna.
   * `/monitor/*` $\rightarrow$ diteruskan ke dasbor Grafana.
3. **Deployment Proyek via CLI (`zt-deploy`):** Saat pengguna menjalankan `zt-deploy` dari folder proyek eksternal mana pun:
   * CLI mendeteksi `Dockerfile` (atau menyuntikkan template `Dockerfile` otomatis berdasarkan *tech stack* proyek).
   * CLI membangun *image* Docker dan menyalakan kontainer di dalam jaringan tertutup `internal_net`.
   * CLI membuat file rute baru di `infra/nginx/conf.d/apps/<nama-proyek>.conf` dan melakukan *zero-downtime reload* pada Nginx (`nginx -s reload`).
4. **Isolasi Data & Pemantauan:** Kontainer proyek pengguna langsung dapat terhubung ke `postgres:5432` dan `redis:6379` melalui DNS internal Docker tanpa ada satu pun *port* database yang terbuka ke komputer *host*. Sementara itu, **cAdvisor + Prometheus + Grafana** otomatis merekam metrik CPU dan memori dari setiap kontainer baru.

---

## 📂 Struktur Direktori & Spesifikasi File

```text
zero-trust-infra-stack/
├── .github/
│   └── workflows/
│       └── infra-ci.yml            # CI pipeline validasi docker-compose, config Nginx, & shellcheck
├── cli/
│   └── zt-deploy                   # Skrip CLI utama untuk deploy/list/remove proyek dari direktori mana pun
├── infra/
│   ├── nginx/
│   │   ├── nginx.conf              # Konfigurasi global Nginx (worker, gzip, rate-limit zone)
│   │   └── conf.d/
│   │       ├── default.conf        # Virtual host utama, security headers, & routing /monitor
│   │       └── apps/               # Direktori otomatis untuk menyimpan rute proyek hasil zt-deploy
│   ├── templates/                  # Template Dockerfile otomatis jika proyek user belum punya Dockerfile
│   │   ├── Dockerfile.go
│   │   ├── Dockerfile.laravel
│   │   ├── Dockerfile.node
│   │   └── Dockerfile.static
│   ├── prometheus/
│   │   └── prometheus.yml          # Konfigurasi target scraping (cAdvisor, Nginx)
│   ├── grafana/
│   │   └── provisioning/           # Auto-provisioning datasource Prometheus & dashboard bawaan
│   │       ├── datasources/
│   │       │   └── datasource.yml
│   │       └── dashboards/
│   │           └── dashboard.yml
│   └── scripts/
│       ├── backup-db.sh            # Skrip otomatisasi pg_dump terkompresi + rotasi file > 7 hari
│       └── healthcheck.sh          # Skrip verifikasi status seluruh kontainer & endpoint internal
├── docs/
│   ├── ARCHITECTURE.md             # Penjelasan mendalam keputusan arsitektur & topologi jaringan
│   └── SECURITY.md                 # Daftar kontrol keamanan (non-root container, network isolation, secrets)
├── .env.example                    # Template environment variables (DB, Redis, Grafana)
├── .gitignore                      # Pengecualian file sensitif (.env, data volume, rute dinamis lokal)
├── docker-compose.yml              # Orkestrasi infrastruktur inti, isolasi network, & Cloudflare Quick Tunnel
├── Makefile                        # Shortcut operasional (make up, make install-cli, make tunnel-url, dll.)
└── README.md                       # Dokumentasi utama proyek
```

---

## 🛠️ Prasyarat & Kebutuhan Sistem

* **Sistem Operasi:** Linux (Ubuntu 22.04/24.04) atau Windows 10/11 dengan **WSL2** aktif.
* **Container Engine:** Docker Engine v24.0+ dan Docker Compose v2.20+.
* **Build Tool:** `make` (GNU Make).
* **Akun & Domain:** **Tidak diperlukan** untuk penggunaan default (menggunakan Cloudflare Quick Tunnel).

---

## 🚀 Panduan Menjalankan Infrastruktur & Deploy Proyek

### Langkah 1: Nyalakan Infrastruktur Inti (Sekali di Awal)
Kloning repositori ini, siapkan file `.env`, nyalakan seluruh kontainer infrastruktur, dan pasang perintah CLI `zt-deploy`:

```bash
git clone https://github.com/<username>/zero-trust-infra-stack.git
cd zero-trust-infra-stack
cp .env.example .env

make up
make install-cli
```

### Langkah 2: Ambil URL HTTPS Publik dari Cloudflare
Jalankan perintah berikut untuk melihat alamat publik otomatis yang diberikan oleh Cloudflare Quick Tunnel:

```bash
make tunnel-url
```
Contoh output:
```text
Public Tunnel URL: https://crimson-falcon-9921.trycloudflare.com
```

### Langkah 3: Deploy Proyek Anda dari Folder Mana Pun
Sekarang, buka terminal dan pindah ke direktori proyek aplikasi Anda (tidak harus di dalam folder infrastruktur ini):

```bash
cd ~/projects/my-backend-api
zt-deploy --name my-api --port 8080
```
* Jika proyek Anda belum memiliki `Dockerfile`, `zt-deploy` akan mendeteksi bahasa pemrograman proyek secara otomatis dan menggunakan template dari `infra/templates/`.
* Setelah selesai, aplikasi Anda langsung dapat diakses secara publik melalui:
  `https://crimson-falcon-9921.trycloudflare.com/apps/my-api/`

---

## ☁️ Catatan Konfigurasi Cloudflare Tunnel (Kustomisasi Domain)

Secara *default*, layanan `cloudflared` di dalam `docker-compose.yml` dikonfigurasi menggunakan **Cloudflare Quick Tunnel** (`command: tunnel --no-autoupdate --url http://nginx:80`) agar siapa pun dapat langsung menguji infrastruktur ini tanpa perlu mendaftar akun atau membeli domain.

> **Catatan:** URL `*.trycloudflare.com` dari Quick Tunnel bersifat sementara dan akan berubah setiap kali kontainer `cloudflared` di-restart.

### Cara Mengganti ke Domain Permanen (Named Tunnel):
Jika Anda ingin menggunakan domain atau subdomain permanen milik sendiri (misalnya `https://api.domainanda.com`), Anda cukup mengubah bagian konfigurasi `cloudflared` di `docker-compose.yml`:

1. Buat tunnel baru di dasbor **Cloudflare Zero Trust** $\rightarrow$ **Networks** $\rightarrow$ **Tunnels**, arahkan *Public Hostname* ke `http://nginx:80`, dan salin **Tunnel Token**-nya.
2. Tambahkan token tersebut ke file `.env` Anda:
   ```env
   CLOUDFLARE_TUNNEL_TOKEN=eyJhIjoi...token_anda_disini...
   ```
3. Ubah baris `command` pada layanan `cloudflared` di dalam `docker-compose.yml`:
   ```yaml
   cloudflared:
     image: cloudflare/cloudflared:latest
     restart: unless-stopped
     command: tunnel --no-autoupdate run --token ${CLOUDFLARE_TUNNEL_TOKEN}
     networks:
       - edge_net
   ```
4. Jalankan ulang dengan `make up`.

---

## 📋 Daftar Perintah Operasional (`Makefile` & `CLI`)

### Perintah Infrastruktur (`Makefile`)
| Perintah | Fungsi |
| :--- | :--- |
| `make up` | Membangun dan menjalankan seluruh layanan infrastruktur inti di latar belakang. |
| `make down` | Menghentikan dan menghapus seluruh kontainer infrastruktur. |
| `make install-cli` | Memasang perintah `zt-deploy` ke sistem (`/usr/local/bin/zt-deploy`) agar bisa dipanggil dari folder mana pun. |
| `make tunnel-url` | Mengekstrak URL HTTPS publik aktif dari log kontainer `cloudflared`. |
| `make logs` | Menampilkan log *real-time* dari Nginx, Cloudflare Tunnel, dan layanan inti. |
| `make backup` | Menjalankan `backup-db.sh` untuk mencadangkan database PostgreSQL secara manual. |
| `make health` | Memeriksa status kesehatan seluruh kontainer dan menguji *rate limiting* Nginx. |

### Perintah Deployment Proyek (`zt-deploy`)
| Perintah | Fungsi |
| :--- | :--- |
| `zt-deploy --name <nama> --port <port>` | Membangun proyek dari direktori saat ini, menyambungkannya ke `internal_net`, dan mendaftarkan rute `/apps/<nama>` di Nginx. |
| `zt-deploy list` | Menampilkan daftar seluruh kontainer aplikasi user yang sedang aktif beserta rute publiknya. |
| `zt-deploy logs <nama>` | Menampilkan log *real-time* dari kontainer aplikasi tertentu. |
| `zt-deploy remove <nama>` | Menghentikan kontainer aplikasi, menghapus rute Nginx-nya, dan melakukan *reload* proxy otomatis. |

---

## 🔒 Standar Keamanan yang Diterapkan

1. **Zero Exposed Host Ports:** Tidak ada blok `ports:` yang mengekspos layanan ke `0.0.0.0` pada mesin *host*. Seluruh komunikasi eksternal wajib melalui terowongan keluar `cloudflared`.
2. **Strict Network Segmentation:**
   * `edge_net`: Hanya menghubungkan `cloudflared` dan `nginx`.
   * `internal_net` (`internal: true`): Menghubungkan `nginx`, kontainer aplikasi user, `postgres`, dan `redis` tanpa akses internet keluar.
   * `monitoring_net`: Terpisah khusus untuk pengumpulan metrik oleh Prometheus dan Grafana.
3. **Non-Root Container Execution:** Seluruh template `Dockerfile` menjalankan proses aplikasi menggunakan pengguna non-root (`USER appuser`).
4. **Resource Quotas:** Kontainer dibatasi alokasi CPU dan memorinya agar lonjakan beban pada satu proyek tidak melumpuhkan keseluruhan infrastruktur.
5. **HTTP Rate Limiting & Hardening:** Nginx membatasi permintaan berlebih per alamat IP dan menyembunyikan informasi versi server (`server_tokens off`).

---

## 🤖 Instruksi Implementasi untuk AI Coding Agent

Jika repositori ini diinisialisasi menggunakan AI Coding Agent, ikuti urutan implementasi berikut secara bertahap:
1. **Tahap 1 (Core Infrastructure):** Buat `docker-compose.yml` dengan 3 jaringan terisolasi (`edge_net`, `internal_net`, `monitoring_net`), layanan `nginx`, `postgres`, `redis`, dan `cloudflared` menggunakan mode Quick Tunnel (`command: tunnel --no-autoupdate --url http://nginx:80`).
2. **Tahap 2 (Dynamic Reverse Proxy & Security):** Implementasikan `infra/nginx/nginx.conf` dan `infra/nginx/conf.d/default.conf` agar memuat seluruh file konfigurasi dinamis dari `infra/nginx/conf.d/apps/*.conf`, lengkap dengan *rate limiting* (`limit_req_zone`) dan *security headers*.
3. **Tahap 3 (CLI Deployer & Templates):** Buat skrip executable `cli/zt-deploy` (Bash/POSIX compliant) beserta template di `infra/templates/` yang mendukung perintah `deploy` (`--name`, `--port`), `list`, `logs`, dan `remove`, termasuk pembuatan file rute Nginx otomatis dan eksekusi `docker exec <nginx_container> nginx -s reload`.
4. **Tahap 4 (Observability):** Tambahkan layanan `cadvisor`, `prometheus`, dan `grafana` ke dalam `docker-compose.yml` beserta file konfigurasi di `infra/prometheus/` dan `infra/grafana/` sehingga dasbor langsung siap pakai tanpa konfigurasi manual di UI.
5. **Tahap 5 (Automation & CI):** Lengkapi `Makefile` (termasuk target `install-cli` dan `tunnel-url`), skrip `infra/scripts/backup-db.sh`, `infra/scripts/healthcheck.sh`, dokumentasi di `docs/`, dan workflow validasi di `.github/workflows/infra-ci.yml`.