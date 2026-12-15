# 🏛️ Arsitektur & Topologi Jaringan (`docs/ARCHITECTURE.md`)

Dokumen ini menjelaskan keputusan arsitektur di balik **Zero-Trust Self-Hosted Infrastructure Stack**.

## 1. Topologi Jaringan & Isolasi
Sistem menggunakan tiga jaringan Docker bridge terisolasi:
* **`edge_net`**: Jaringan publik antara kontainer `cloudflared` dan `zt-nginx`.
* **`internal_net` (`internal: true`):** Jaringan tertutup mutlak tanpa akses internet keluar. Menghubungkan `zt-nginx`, kontainer aplikasi user (`zt-app-*`), `zt-postgres`, dan `zt-redis`.
* **`monitoring_net` (`internal: true`):** Jaringan khusus metrik yang menghubungkan `zt-nginx`, `zt-cadvisor`, `zt-prometheus`, dan `zt-grafana`.

## 2. Zero Exposed Host Ports
Tidak ada layanan yang mendeklarasikan blok `ports:` ke `0.0.0.0` pada mesin *host*. Semua trafik masuk melalui terowongan terenkripsi *outbound* milik `cloudflared`.
