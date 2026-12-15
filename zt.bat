@echo off
setlocal
set "ZT_INFRA_DIR=%~dp0"
if "%ZT_INFRA_DIR:~-1%"=="\" set "ZT_INFRA_DIR=%ZT_INFRA_DIR:~0,-1%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%ZT_INFRA_DIR%\infra\scripts\zt.ps1" %*
exit /b %errorlevel%
