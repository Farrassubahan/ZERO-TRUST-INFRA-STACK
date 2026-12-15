# 🛡️ Zero-Trust Self-Hosted Infrastructure Stack

Stack Docker *self-hosted* untuk mempublikasikan aplikasi web / API dari laptop atau server ke internet lewat **Cloudflare Quick Tunnel (`trycloudflare.com`)** tanpa membuka port host sama sekali (*zero open ports*).

Di dalamnya sudah tersedia:
- **Nginx Reverse Proxy** (`zt-nginx`) — gateway utama + rate limiting + security headers
- **Cloudflare Tunnel** (`zt-cloudflared`) — URL HTTPS publik otomatis tanpa akun/domain
- **PostgreSQL 16** (`zt-postgres`) & **Redis 7** (`zt-redis`) — terisolasi di jaringan internal (`internal_net`)
- **Grafana + Prometheus + cAdvisor** — dashboard monitoring di `/monitor/`

---

## 🧭 Alur Kerja (Singkat & Jelas)

1. **Setup sekali saja** di folder `zero-trust-infra-stack`: daftarkan perintah global `zt` dan nyalakan infrastruktur inti.
2. **Deploy dari folder proyek aplikasi kamu**: `cd` ke folder aplikasi yang ingin dijalankan (misalnya folder HTML, Node.js, Go, atau Laravel), lalu jalankan `zt deploy --name <nama-app>`.
3. **Kelola & cek URL dari mana saja**: jalankan `zt list`, `zt tunnel-url`, `zt logs`, `zt remove`, bahkan `zt up`/`zt down` dari folder mana pun **tanpa harus masuk lagi ke folder `zero-trust-infra-stack`**.

---

## 🪟 Panduan Lengkap Windows (CMD / PowerShell)

### 1. Setup Awal (Sekali Saja)
Buka CMD atau PowerShell di folder repo infrastruktur ini (`zero-trust-infra-stack`), lalu jalankan:

```cmd
.\zt.bat install
.\zt.bat up
```

Apa yang dilakukan dua perintah di atas?
- `.\zt.bat install` menambahkan folder repo ini ke **User PATH** Windows (`HKEY_CURRENT_USER\Environment`), **tanpa meng-copy file ke folder Windows**, sehingga perintah `zt` bisa dipanggil dari folder mana saja. (Untuk menghapusnya dari PATH, jalankan `zt uninstall`.)
- `.\zt.bat up` otomatis membuat `.env` (jika belum ada), menyalakan seluruh container inti, dan menampilkan URL Cloudflare Tunnel kamu.

> **Penting:** Setelah menjalankan `.\zt.bat install`, **buka jendela CMD/PowerShell baru** agar perintah `zt` langsung dikenali di mana saja.
> *(Tanpa `install` pun tetap bisa jalan dari folder mana saja dengan memanggil path lengkap `C:\path\to\zero-trust-infra-stack\zt.bat ...`.)*

---

### 2. Deploy Aplikasi dari Folder Proyek Kamu
Pindah ke folder proyek yang mau di-deploy (gunakan tanda kutip jika nama folder mengandung spasi):

```cmd
cd "C:\path\to\your-project"
zt deploy --name my-app
```

Atau jika proyek pakai port khusus / `Dockerfile` custom:

```cmd
zt deploy --name my-api --port 4000
```

CLI akan otomatis:
1. Membaca `Dockerfile` di folder proyek tersebut (atau membuatkannya otomatis dari template jika belum ada).
2. Mem-build Docker image dan menjalankan container di jaringan internal (`internal_net`).
3. Mendaftarkan route Nginx di `zero-trust-infra-stack\infra\nginx\conf.d\apps\<nama-app>.conf`.
4. Langsung menampilkan **URL publik lengkap** untuk aplikasi kamu:
   `https://<subdomain-acak>.trycloudflare.com/apps/my-app/`

---

### 3. Cek Daftar Project, URL Publik, & Kelola Aplikasi (Dari Mana Saja)
Semua perintah ini bisa dijalankan dari **folder mana saja** tanpa perlu `cd` kembali ke `zero-trust-infra-stack`:

```cmd
zt list                  :: Lihat semua app aktif, port, status, dan URL publik lengkapnya
zt tunnel-url            :: Lihat URL Cloudflare Tunnel utama & link Grafana (/monitor/)
zt logs my-app           :: Lihat log container aplikasi 'my-app'
zt remove my-app         :: Hapus container & route Nginx milik 'my-app'
```

Kontrol infrastruktur inti (juga bisa dari mana saja):

```cmd
zt up                    :: Nyalakan infrastruktur inti
zt down                  :: Matikan infrastruktur inti (image & data tetap disimpan)
zt health                :: Cek status kesehatan semua container inti & Nginx
zt backup                :: Backup database PostgreSQL ke zero-trust-infra-stack\backups\
zt logs                  :: Lihat log seluruh container inti
zt uninstall             :: Hapus 'zt' dari Windows User PATH
```

---

## 🐧 Panduan Linux / macOS / WSL2

### 1. Setup Awal (Sekali Saja)
```bash
cd /path/to/zero-trust-infra-stack
cp .env.example .env
make install-cli
zt-deploy up
```

### 2. Deploy & Kelola dari Folder Proyek Mana Saja
```bash
cd /path/to/your-app
zt-deploy deploy --name my-app
zt-deploy list
zt-deploy logs my-app
zt-deploy remove my-app
```

Perintah infrastruktur (`zt-deploy up`, `down`, `tunnel-url`, `health`, `backup`) juga bisa dijalankan langsung dari folder mana saja.

---

## 🧹 Mematikan & Membersihkan Container + Image

Gunakan perintah berikut jika ingin membersihkan container dan image tanpa mengganggu container project lain yang ada di Docker kamu:

### 1. Hapus 1 Aplikasi + Image-nya
```cmd
zt remove my-app
docker rmi zt-app-my-app:latest
```

### 2. Hapus Semua Aplikasi (`zt-app-*`) + Image-nya
**Windows CMD:**
```cmd
for /f "tokens=*" %i in ('docker ps -aq --filter "label=zt.managed=true"') do docker rm -f %i
del /q "C:\path\to\zero-trust-infra-stack\infra\nginx\conf.d\apps\*.conf"
docker exec zt-nginx nginx -s reload
for /f "tokens=*" %i in ('docker images --format "{{.Repository}}:{{.Tag}}" ^| findstr /B "zt-app-"') do docker rmi -f %i
```

**Linux / macOS / WSL2:**
```bash
docker ps -aq --filter "label=zt.managed=true" | xargs -r docker rm -f
rm -f /path/to/zero-trust-infra-stack/infra/nginx/conf.d/apps/*.conf
docker exec zt-nginx nginx -s reload || true
docker images --format "{{.Repository}}:{{.Tag}}" | grep '^zt-app-' | xargs -r docker rmi -f
```

### 3. Matikan & Hapus Container + Image Infrastruktur Inti
Jalankan dari dalam folder `zero-trust-infra-stack`:

- **Data database Postgres/Redis/Grafana tetap aman:**
  ```cmd
  docker compose down --rmi all
  ```
- **Hapus TOTAL termasuk volume data (reset database & Grafana ke awal):**
  ```cmd
  docker compose down --rmi all --volumes
  ```
- **Bersihkan sisa build cache & dangling image (opsional):**
  ```cmd
  docker builder prune -f
  docker image prune -f
  ```

> **Catatan:** Hindari `docker system prune -a` jika masih ada container/image dari project lain yang sedang berhenti agar tidak ikut terhapus.

---

## ⚙️ Deteksi Stack & Port Otomatis

Jika di folder proyek **belum ada `Dockerfile`**, CLI akan mendeteksi stack secara otomatis dan menyalin template *non-root* (`appuser`):

| File Penanda di Folder Proyek | Stack | Port Default |
| :--- | :--- | :--- |
| `index.html` | Website Statis (HTML/CSS/JS via Nginx) | `8080` |
| `package.json` | Node.js | `3000` |
| `go.mod` | Go | `8080` |
| `composer.json` | Laravel / PHP | `8000` |
| `Dockerfile` (sudah ada) | Custom | Otomatis baca `EXPOSE` (atau pakai `--port`) |

> **Tips:** Kamu tidak wajib menulis `--port` saat deploy jika menggunakan template otomatis atau jika `Dockerfile` sudah mencantumkan `EXPOSE <port>`.

---

## ⚠️ Catatan Penting Saat Deploy

1. **Path Relatif untuk Web Statis / Frontend (`/apps/<nama-app>/`)**
   Aplikasi diakses melalui sub-path `/apps/<nama-app>/`. Di file HTML/JS kamu, gunakan path relatif seperti:
   - Benar: `<link rel="stylesheet" href="style.css">` atau `<img src="logo.png">`
   - Hindari: `href="/style.css"` (karena browser akan mencari ke root domain `https://...trycloudflare.com/style.css` dan menghasilkan 404).
2. **Akses Database & Redis dari Aplikasi**
   Semua container app berada di jaringan internal yang sama dengan PostgreSQL dan Redis. Aplikasi kamu bisa terhubung menggunakan hostname container:
   - PostgreSQL host: `zt-postgres`, port: `5432` (user/db/password lihat `.env`)
   - Redis host: `zt-redis`, port: `6379` (password lihat `.env`)
3. **Monitoring Grafana**
   Buka `https://<tunnel-url>/monitor/` (login default ada di `.env`, segera ubah password default jika dipakai jangka panjang).
4. **URL Quick Tunnel Berubah Saat Restart**
   Karena memakai Cloudflare Quick Tunnel gratis tanpa akun, subdomain `*.trycloudflare.com` akan berganti setiap kali container `zt-cloudflared` di-restart (`zt down` lalu `zt up`). Jalankan `zt list` atau `zt tunnel-url` untuk melihat URL terbaru.

---

## 📂 Struktur Direktori

```text
zero-trust-infra-stack/
├── zt.bat                            # Entry point CLI Windows (CMD & PowerShell)
├── cli/zt-deploy                     # CLI Linux / macOS / WSL2
├── docker-compose.yml                # Orkestrasi infra inti (Nginx, Cloudflared, Postgres, Redis, Grafana)
├── Makefile                          # Shortcut Linux / macOS
├── .env.example                      # Template variabel environment
└── infra/
    ├── scripts/
    │   ├── zt.ps1                    # Implementasi CLI Windows (path-independent)
    │   ├── healthcheck.bat / .sh     # Pengecekan kesehatan layanan inti
    │   └── backup-db.sh              # Skrip backup PostgreSQL (Linux/macOS)
    ├── nginx/
    │   ├── nginx.conf                # Konfigurasi global Nginx (rate limit, gzip)
    │   └── conf.d/
    │       ├── default.conf          # Routing /, /health, /monitor/, dan include apps/*.conf
    │       └── apps/                 # Konfigurasi route per aplikasi (otomatis dibuat CLI)
    ├── templates/                    # Template Dockerfile (static, node, go, laravel)
    ├── prometheus/                   # Konfigurasi scraping metrik
    └── grafana/                      # Provisioning datasource & dashboard
```
