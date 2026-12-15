@echo off
setlocal enabledelayedexpansion

echo [*] Running Zero-Trust Infrastructure Health Check...

for %%c in (zt-cloudflared zt-nginx zt-postgres zt-redis zt-prometheus zt-grafana) do (
    for /f "tokens=*" %%s in ('docker inspect -f "{{.State.Running}}" %%c 2^>nul') do set "running=%%s"
    if "!running!"=="true" (
        echo [+] Container '%%c' is running.
    ) else (
        echo [x] ERROR: Container '%%c' is NOT running!
        exit /b 1
    )
)

echo [*] Testing Nginx health endpoint (/health)...
for /f "tokens=*" %%h in ('docker exec zt-nginx curl -s http://localhost/health 2^>nul') do set "resp=%%h"
echo %resp% | findstr /C:"ok" >nul
if %errorlevel% equ 0 (
    echo [+] Nginx gateway health check passed.
) else (
    echo [x] ERROR: Nginx gateway health check failed!
    exit /b 1
)

echo [+] All core infrastructure components are healthy!
exit /b 0
