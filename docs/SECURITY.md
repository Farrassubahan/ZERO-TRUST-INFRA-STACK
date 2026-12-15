# 🔒 Kontrol Keamanan & Kepatuhan (`docs/SECURITY.md`)

Dokumen ini menguraikan standar keamanan yang diterapkan dalam repositori ini:

1. **Zero Open Ports on Host:** Mencegah serangan *port scanning* dan eksploitasi layanan langsung.
2. **Non-Root Container Execution:** Seluruh template Dockerfile wajib menjalankan aplikasi menggunakan user non-root (`appuser`).
3. **Network Segmentation:** Database dan cache terisolasi dalam `internal_net` tanpa akses outbound ke internet.
4. **Nginx Security Hardening:**
   * `server_tokens off;`
   * Rate limiting ketat (`limit_req` & `limit_conn`).
   * Security Headers lengkap (X-Frame-Options, X-Content-Type-Options, X-XSS-Protection, Referrer-Policy).
5. **Resource Quotas:** Pembatasan CPU dan Memory pada setiap kontainer untuk mencegah *Resource Exhaustion / Denial of Service*.
