# Zero-Trust Infrastructure Stack - Windows CLI Implementation
$ErrorActionPreference = 'Stop'

$InfraDir = if ($env:ZT_INFRA_DIR) {
    $env:ZT_INFRA_DIR.TrimEnd('\', '/')
} else {
    (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}

$ComposeFile = Join-Path $InfraDir 'docker-compose.yml'
$AppsConfDir = Join-Path $InfraDir 'infra\nginx\conf.d\apps'
$TemplatesDir = Join-Path $InfraDir 'infra\templates'
$EnvFile = Join-Path $InfraDir '.env'
$EnvExampleFile = Join-Path $InfraDir '.env.example'

function Show-Help {
    $inPath = Test-InUserPath
    Write-Host "Zero-Trust Infrastructure Stack CLI (zt)" -ForegroundColor Cyan
    Write-Host "Infra directory: $InfraDir" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "First-time setup:" -ForegroundColor Yellow
    Write-Host "  zt install                        Add 'zt' command to Windows User PATH (run from anywhere)"
    Write-Host "  zt up                             Start core infrastructure (Nginx, Cloudflared, Postgres, Redis, Grafana)"
    Write-Host ""
    Write-Host "Deploy & manage apps (run from inside your app folder, or anywhere for list/logs/remove):" -ForegroundColor Yellow
    Write-Host "  zt deploy --name <app> [--port <p>]  Build & deploy current folder (--port auto-detected if omitted)"
    Write-Host "  zt list                              Show all deployed apps, status, and full public URLs"
    Write-Host "  zt logs [app]                        Stream logs for <app>, or core infra if omitted"
    Write-Host "  zt remove <app>                      Stop, remove container, and unregister Nginx route"
    Write-Host ""
    Write-Host "Infrastructure commands (work from any folder):" -ForegroundColor Yellow
    Write-Host "  zt tunnel-url                        Show active Cloudflare Quick Tunnel & Grafana URLs"
    Write-Host "  zt health                            Check health of all core services"
    Write-Host "  zt backup                            Create PostgreSQL dump in infra/backups/"
    Write-Host "  zt down                              Stop core infrastructure services"
    Write-Host "  zt uninstall                         Remove 'zt' from Windows User PATH"
    if (-not $inPath) {
        Write-Host ""
        Write-Host "[Tip] 'zt' is not in your Windows PATH yet. Run:" -ForegroundColor DarkYellow
        Write-Host "      $InfraDir\zt.bat install" -ForegroundColor White
    }
}

function Test-InUserPath {
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) { return $false }
    $normalizedTarget = $InfraDir.TrimEnd('\').ToLowerInvariant()
    foreach ($entry in ($userPath -split ';')) {
        if ($entry.Trim().TrimEnd('\').ToLowerInvariant() -eq $normalizedTarget) {
            return $true
        }
    }
    return $false
}

function Cmd-Install {
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @()
    if ($userPath) {
        $entries = @($userPath -split ';' | Where-Object { $_.Trim() -ne '' })
    }
    $normalizedTarget = $InfraDir.TrimEnd('\').ToLowerInvariant()
    $exists = $false
    foreach ($entry in $entries) {
        if ($entry.Trim().TrimEnd('\').ToLowerInvariant() -eq $normalizedTarget) {
            $exists = $true
            break
        }
    }

    if ($exists) {
        Write-Host "[+] '$InfraDir' is already registered in your Windows User PATH." -ForegroundColor Green
    } else {
        $newEntries = $entries + @($InfraDir)
        $newPath = ($newEntries -join ';')
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        Write-Host "[+] Added '$InfraDir' to your Windows User PATH." -ForegroundColor Green
    }

    Write-Host "[i] Open a new CMD or PowerShell window, then you can run 'zt <command>' from ANY folder." -ForegroundColor Cyan
    Write-Host "    Example:" -ForegroundColor DarkGray
    Write-Host "      cd `"C:\path\to\your-project`""
    Write-Host "      zt deploy --name my-app"
    Write-Host "      zt list"
}

function Cmd-Uninstall {
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) {
        Write-Host "[i] User PATH is empty; nothing to remove."
        return
    }
    $normalizedTarget = $InfraDir.TrimEnd('\').ToLowerInvariant()
    $filtered = @($userPath -split ';' | Where-Object {
        $_.Trim() -ne '' -and $_.Trim().TrimEnd('\').ToLowerInvariant() -ne $normalizedTarget
    })
    [Environment]::SetEnvironmentVariable('Path', ($filtered -join ';'), 'User')
    Write-Host "[+] Removed '$InfraDir' from your Windows User PATH." -ForegroundColor Green
}

function Test-ContainerRunning([string]$ContainerName) {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $state = & docker inspect -f '{{.State.Running}}' $ContainerName 2>$null
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prevPref
    return ($code -eq 0 -and ($state -join '').Trim() -eq 'true')
}

function Get-TunnelUrl {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $logs = (& docker logs zt-cloudflared 2>&1) -join "`n"
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prevPref
    if ($code -ne 0 -or -not $logs) {
        return $null
    }
    $matches = [regex]::Matches($logs, 'https://[a-zA-Z0-9.-]+\.trycloudflare\.com')
    if ($matches.Count -gt 0) {
        return $matches[$matches.Count - 1].Value
    }
    return $null
}

function Get-InternalNetwork {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $nets = & docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{"\n"}}{{end}}' zt-nginx 2>$null
    $ErrorActionPreference = $prevPref
    if ($nets) {
        foreach ($n in $nets) {
            $trimmed = $n.Trim()
            if ($trimmed -like '*internal_net') {
                return $trimmed
            }
        }
    }

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $netByLabel = (& docker network ls --filter 'label=com.docker.compose.network=internal_net' --format '{{.Name}}' 2>$null) | Select-Object -First 1
    $ErrorActionPreference = $prevPref
    if ($netByLabel) {
        return $netByLabel.Trim()
    }

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $netByName = (& docker network ls --format '{{.Name}}' 2>$null) | Where-Object { $_ -match 'internal_net$' } | Select-Object -First 1
    $ErrorActionPreference = $prevPref
    if ($netByName) {
        return $netByName.Trim()
    }
    return $null
}

function Get-EnvMap([string]$Path) {
    $map = @{}
    if (-not (Test-Path $Path)) { return $map }
    foreach ($line in (Get-Content -Path $Path)) {
        $trimmed = $line.Trim()
        if ($trimmed -eq '' -or $trimmed.StartsWith('#')) { continue }
        $idx = $trimmed.IndexOf('=')
        if ($idx -gt 0) {
            $key = $trimmed.Substring(0, $idx).Trim()
            $val = $trimmed.Substring($idx + 1).Trim()
            $map[$key] = $val
        }
    }
    return $map
}

function Get-DockerfilePort([string]$Path) {
    if (-not (Test-Path $Path)) { return $null }
    $content = Get-Content -Path $Path
    foreach ($line in $content) {
        if ($line -match '^\s*EXPOSE\s+(\d+)') {
            return $Matches[1]
        }
    }
    foreach ($line in $content) {
        if ($line -match '^\s*ENV\s+APP_PORT\s*=?\s*(\d+)') {
            return $Matches[1]
        }
    }
    return $null
}

function Cmd-Up {
    if (-not (Test-Path $EnvFile)) {
        if (Test-Path $EnvExampleFile) {
            Copy-Item -Path $EnvExampleFile -Destination $EnvFile
            Write-Host "[*] Created .env from .env.example in $InfraDir" -ForegroundColor Yellow
        } else {
            Write-Host "[x] Missing .env and .env.example in $InfraDir" -ForegroundColor Red
            exit 1
        }
    }

    Write-Host "[*] Starting core infrastructure services..." -ForegroundColor Cyan
    & docker compose -f $ComposeFile --project-directory $InfraDir up -d
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "[+] Core infrastructure is running." -ForegroundColor Green
    Write-Host "[*] Waiting for Cloudflare Quick Tunnel URL..." -ForegroundColor Cyan
    $tunnelUrl = $null
    for ($i = 0; $i -lt 8; $i++) {
        $tunnelUrl = Get-TunnelUrl
        if ($tunnelUrl) { break }
        Start-Sleep -Seconds 1
    }

    if ($tunnelUrl) {
        Write-Host "[+] Public Gateway URL : $tunnelUrl/" -ForegroundColor Green
        Write-Host "[+] Grafana Monitoring : $tunnelUrl/monitor/" -ForegroundColor Green
    } else {
        Write-Host "[!] Tunnel URL not ready yet. Run 'zt tunnel-url' in a few seconds." -ForegroundColor Yellow
    }

    if (-not (Test-InUserPath)) {
        Write-Host ""
        Write-Host "[Tip] Run '$InfraDir\zt.bat install' once so you can use 'zt' from any folder." -ForegroundColor DarkYellow
    }
}

function Cmd-Down {
    Write-Host "[*] Stopping core infrastructure services..." -ForegroundColor Cyan
    & docker compose -f $ComposeFile --project-directory $InfraDir down
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host "[+] Infrastructure stopped." -ForegroundColor Green
}

function Cmd-TunnelUrl {
    if (-not (Test-ContainerRunning 'zt-cloudflared')) {
        Write-Host "[x] Container 'zt-cloudflared' is not running. Run 'zt up' first." -ForegroundColor Red
        exit 1
    }
    $url = Get-TunnelUrl
    if ($url) {
        Write-Host "[+] Active Cloudflare Tunnel URL:" -ForegroundColor Green
        Write-Host "    Gateway : $url/"
        Write-Host "    Health  : $url/health"
        Write-Host "    Grafana : $url/monitor/"
    } else {
        Write-Host "[!] Tunnel URL not yet available in logs. Wait a few seconds and try 'zt tunnel-url' again." -ForegroundColor Yellow
        exit 1
    }
}

function Cmd-Health {
    $healthBat = Join-Path $InfraDir 'infra\scripts\healthcheck.bat'
    & cmd /c "`"$healthBat`""
    exit $LASTEXITCODE
}

function Cmd-Backup {
    if (-not (Test-ContainerRunning 'zt-postgres')) {
        Write-Host "[x] Container 'zt-postgres' is not running. Run 'zt up' first." -ForegroundColor Red
        exit 1
    }
    $envMap = Get-EnvMap $EnvFile
    $dbUser = if ($envMap.ContainsKey('POSTGRES_USER') -and $envMap['POSTGRES_USER']) { $envMap['POSTGRES_USER'] } else { 'zt_admin' }
    $dbName = if ($envMap.ContainsKey('POSTGRES_DB') -and $envMap['POSTGRES_DB']) { $envMap['POSTGRES_DB'] } else { 'zt_core_db' }

    $backupDir = Join-Path $InfraDir 'backups'
    if (-not (Test-Path $backupDir)) {
        New-Item -ItemType Directory -Path $backupDir | Out-Null
    }

    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $backupFile = Join-Path $backupDir "db_$timestamp.sql"

    Write-Host "[*] Backing up PostgreSQL database '$dbName'..." -ForegroundColor Cyan
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $dump = & docker exec zt-postgres pg_dump -U $dbUser $dbName 2>&1
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prevPref

    if ($code -ne 0) {
        Write-Host "[x] Backup failed:" -ForegroundColor Red
        Write-Host ($dump -join "`n")
        exit 1
    }

    [System.IO.File]::WriteAllText($backupFile, ($dump -join "`n"), [System.Text.UTF8Encoding]::new($false))
    Write-Host "[+] Backup created: $backupFile" -ForegroundColor Green
}

function Cmd-Logs([string[]]$SubArgs) {
    if ($SubArgs.Count -gt 0 -and $SubArgs[0]) {
        $appName = $SubArgs[0]
        $container = "zt-app-$appName"
        & docker logs -f --tail=100 $container
        exit $LASTEXITCODE
    } else {
        & docker compose -f $ComposeFile --project-directory $InfraDir logs -f --tail=100
        exit $LASTEXITCODE
    }
}

function Cmd-Deploy([string[]]$SubArgs) {
    $appName = $null
    $appPort = $null

    $i = 0
    while ($i -lt $SubArgs.Count) {
        $arg = $SubArgs[$i]
        if ($arg -eq '--name') {
            if ($i + 1 -ge $SubArgs.Count) {
                Write-Host "[x] --name requires a value." -ForegroundColor Red
                exit 1
            }
            $appName = $SubArgs[$i + 1]
            $i += 2
        } elseif ($arg -like '--name=*') {
            $appName = $arg.Substring(7)
            $i += 1
        } elseif ($arg -eq '--port') {
            if ($i + 1 -ge $SubArgs.Count) {
                Write-Host "[x] --port requires a value." -ForegroundColor Red
                exit 1
            }
            $appPort = $SubArgs[$i + 1]
            $i += 2
        } elseif ($arg -like '--port=*') {
            $appPort = $arg.Substring(7)
            $i += 1
        } else {
            Write-Host "[x] Unknown option: $arg" -ForegroundColor Red
            Write-Host "Usage: zt deploy --name <app-name> [--port <port>]"
            exit 1
        }
    }

    if (-not $appName) {
        Write-Host "[x] --name is required." -ForegroundColor Red
        Write-Host "Usage: zt deploy --name <app-name> [--port <port>]"
        exit 1
    }

    if ($appName -notmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]*$') {
        Write-Host "[x] Invalid app name '$appName'. Use only letters, numbers, '-' and '_' (must start with a letter or number)." -ForegroundColor Red
        exit 1
    }

    $workDir = (Get-Location).Path
    if ($workDir.TrimEnd('\').ToLowerInvariant() -eq $InfraDir.TrimEnd('\').ToLowerInvariant()) {
        Write-Host "[x] You are currently inside the infrastructure folder ($InfraDir)." -ForegroundColor Red
        Write-Host "    Please 'cd' into your application project folder first, then run 'zt deploy --name $appName'." -ForegroundColor Yellow
        exit 1
    }

    if (-not (Test-ContainerRunning 'zt-nginx')) {
        Write-Host "[x] Core infrastructure (zt-nginx) is not running." -ForegroundColor Red
        Write-Host "    Run 'zt up' first (works from any folder)." -ForegroundColor Yellow
        exit 1
    }

    Write-Host "[*] Project folder : $workDir" -ForegroundColor Cyan

    $dockerfilePath = Join-Path $workDir 'Dockerfile'
    $templateUsed = $null
    $detectedPort = $null

    if (-not (Test-Path $dockerfilePath)) {
        if (Test-Path (Join-Path $workDir 'go.mod')) {
            $templateUsed = 'Dockerfile.go'
            $detectedPort = '8080'
        } elseif (Test-Path (Join-Path $workDir 'composer.json')) {
            $templateUsed = 'Dockerfile.laravel'
            $detectedPort = '8000'
        } elseif (Test-Path (Join-Path $workDir 'package.json')) {
            $templateUsed = 'Dockerfile.node'
            $detectedPort = '3000'
        } elseif (Test-Path (Join-Path $workDir 'index.html')) {
            $templateUsed = 'Dockerfile.static'
            $detectedPort = '8080'
        } else {
            Write-Host "[x] No Dockerfile or supported project file found in: $workDir" -ForegroundColor Red
            Write-Host "    Supported auto-detection: go.mod (Go), composer.json (Laravel), package.json (Node), index.html (Static), or a custom Dockerfile." -ForegroundColor Yellow
            exit 1
        }

        Copy-Item -Path (Join-Path $TemplatesDir $templateUsed) -Destination $dockerfilePath
        Write-Host "[+] Generated Dockerfile from template '$templateUsed' (default port: $detectedPort)." -ForegroundColor Green
    } else {
        $detectedPort = Get-DockerfilePort $dockerfilePath
    }

    if (-not $appPort) {
        if ($detectedPort) {
            $appPort = $detectedPort
            Write-Host "[*] Auto-detected container port: $appPort" -ForegroundColor Cyan
        } else {
            Write-Host "[x] Could not auto-detect port from Dockerfile. Please specify --port <port>." -ForegroundColor Red
            exit 1
        }
    }

    $portNum = 0
    if (-not [int]::TryParse($appPort, [ref]$portNum) -or $portNum -lt 1 -or $portNum -gt 65535) {
        Write-Host "[x] Invalid port '$appPort'. Must be a number between 1 and 65535." -ForegroundColor Red
        exit 1
    }

    if ($templateUsed -eq 'Dockerfile.static' -and $appPort -ne '8080') {
        Write-Host "[!] Warning: Generated Dockerfile.static serves on port 8080 internally, but --port $appPort was given." -ForegroundColor Yellow
        Write-Host "    If the site returns 502 Bad Gateway, re-deploy without --port or use --port 8080." -ForegroundColor Yellow
    }

    $internalNet = Get-InternalNetwork
    if (-not $internalNet) {
        Write-Host "[x] Could not find Docker 'internal_net' network. Make sure 'zt up' was run successfully." -ForegroundColor Red
        exit 1
    }

    $imageTag = "zt-app-${appName}:latest"
    $containerName = "zt-app-$appName"

    Write-Host "[*] Building Docker image '$imageTag'..." -ForegroundColor Cyan
    & docker build -t $imageTag .
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[x] Docker build failed." -ForegroundColor Red
        exit $LASTEXITCODE
    }

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & docker rm -f $containerName 2>$null | Out-Null
    $ErrorActionPreference = $prevPref

    Write-Host "[*] Starting container '$containerName' on network '$internalNet'..." -ForegroundColor Cyan
    & docker run -d `
        --name $containerName `
        --network $internalNet `
        --restart unless-stopped `
        --memory="256m" `
        --cpus="0.5" `
        --label "zt.managed=true" `
        --label "zt.app.name=$appName" `
        --label "zt.app.port=$appPort" `
        $imageTag | Out-Null

    if ($LASTEXITCODE -ne 0) {
        Write-Host "[x] Failed to start container '$containerName'." -ForegroundColor Red
        exit $LASTEXITCODE
    }

    if (-not (Test-Path $AppsConfDir)) {
        New-Item -ItemType Directory -Path $AppsConfDir -Force | Out-Null
    }

    $upstreamVar = $appName -replace '-', '_'
    $appConfFile = Join-Path $AppsConfDir "$appName.conf"
    $nginxConf = @"
location = /apps/$appName {
    absolute_redirect off;
    return 301 /apps/$appName/;
}

location /apps/$appName/ {
    limit_req zone=api_limit burst=20 nodelay;
    limit_conn conn_limit 15;
    set `$upstream_$upstreamVar http://${containerName}:$appPort;
    rewrite ^/apps/$appName/(.*)$ /`$1 break;
    proxy_pass `$upstream_$upstreamVar;
    proxy_http_version 1.1;
    proxy_set_header Host `$host;
    proxy_set_header X-Real-IP `$remote_addr;
    proxy_set_header X-Forwarded-For `$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto `$scheme;
    proxy_set_header Upgrade `$http_upgrade;
    proxy_set_header Connection "upgrade";
}
"@
    [System.IO.File]::WriteAllText($appConfFile, $nginxConf, [System.Text.UTF8Encoding]::new($false))

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $nginxTest = & docker exec zt-nginx nginx -t 2>&1
    $testCode = $LASTEXITCODE
    $ErrorActionPreference = $prevPref

    if ($testCode -ne 0) {
        Remove-Item -Path $appConfFile -Force -ErrorAction SilentlyContinue
        Write-Host "[x] Generated Nginx config failed validation and was reverted:" -ForegroundColor Red
        Write-Host ($nginxTest -join "`n")
        exit 1
    }

    & docker exec zt-nginx nginx -s reload | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[x] Failed to reload zt-nginx." -ForegroundColor Red
        exit $LASTEXITCODE
    }

    $tunnelUrl = Get-TunnelUrl
    Write-Host ""
    Write-Host "[+] Deployed '$appName' successfully!" -ForegroundColor Green
    Write-Host "    Container : $containerName (port $appPort)"
    Write-Host "    Route     : /apps/$appName/"
    if ($tunnelUrl) {
        Write-Host "    Public URL: $tunnelUrl/apps/$appName/" -ForegroundColor Cyan
    } else {
        Write-Host "    Public URL: Run 'zt tunnel-url' to get your trycloudflare.com domain + /apps/$appName/" -ForegroundColor Yellow
    }
}

function Cmd-List {
    $tunnelUrl = Get-TunnelUrl
    $nginxUp = Test-ContainerRunning 'zt-nginx'
    $cfUp = Test-ContainerRunning 'zt-cloudflared'

    Write-Host "Zero-Trust Infrastructure & Deployed Apps" -ForegroundColor Cyan
    Write-Host ("-" * 60) -ForegroundColor DarkGray
    Write-Host ("Core Gateway (zt-nginx) : " + $(if ($nginxUp) { "RUNNING" } else { "STOPPED (run 'zt up')" }))
    Write-Host ("Tunnel (zt-cloudflared) : " + $(if ($cfUp) { "RUNNING" } else { "STOPPED (run 'zt up')" }))
    if ($tunnelUrl) {
        Write-Host "Public Base URL         : $tunnelUrl/" -ForegroundColor Green
        Write-Host "Grafana Monitoring      : $tunnelUrl/monitor/" -ForegroundColor Green
    } else {
        Write-Host "Public Base URL         : (not available yet)" -ForegroundColor Yellow
    }
    Write-Host ""

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $jsonLines = & docker ps -a --filter 'label=zt.managed=true' --format '{{json .}}' 2>$null
    $ErrorActionPreference = $prevPref

    $apps = @()
    foreach ($line in $jsonLines) {
        if (-not $line -or $line.Trim() -eq '') { continue }
        $item = $line | ConvertFrom-Json
        $labelMap = @{}
        if ($item.Labels) {
            foreach ($pair in ($item.Labels -split ',')) {
                $eq = $pair.IndexOf('=')
                if ($eq -gt 0) {
                    $labelMap[$pair.Substring(0, $eq).Trim()] = $pair.Substring($eq + 1).Trim()
                }
            }
        }
        $appName = if ($labelMap.ContainsKey('zt.app.name')) { $labelMap['zt.app.name'] } else { ($item.Names -replace '^zt-app-', '') }
        $appPort = if ($labelMap.ContainsKey('zt.app.port')) { $labelMap['zt.app.port'] } else { '?' }
        $apps += [PSCustomObject]@{
            Name   = $appName
            Port   = $appPort
            Status = $item.Status
        }
    }

    if ($apps.Count -eq 0) {
        Write-Host "Managed Applications: (none deployed yet)" -ForegroundColor Yellow
        Write-Host "Tip: cd into your project folder and run: zt deploy --name my-app" -ForegroundColor DarkGray
        return
    }

    Write-Host "Managed Applications ($($apps.Count)):" -ForegroundColor Cyan
    foreach ($app in $apps) {
        $appUrl = if ($tunnelUrl) { "$tunnelUrl/apps/$($app.Name)/" } else { "/apps/$($app.Name)/" }
        Write-Host "  - $($app.Name)" -ForegroundColor White
        Write-Host "      Port   : $($app.Port)"
        Write-Host "      Status : $($app.Status)"
        Write-Host "      URL    : $appUrl" -ForegroundColor Green
    }
}

function Cmd-Remove([string[]]$SubArgs) {
    if ($SubArgs.Count -eq 0 -or -not $SubArgs[0]) {
        Write-Host "[x] Application name is required." -ForegroundColor Red
        Write-Host "Usage: zt remove <app-name>"
        exit 1
    }
    $appName = $SubArgs[0]
    $containerName = "zt-app-$appName"
    $appConfFile = Join-Path $AppsConfDir "$appName.conf"

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & docker rm -f $containerName 2>$null | Out-Null
    $ErrorActionPreference = $prevPref

    if (Test-Path $appConfFile) {
        Remove-Item -Path $appConfFile -Force
    }

    if (Test-ContainerRunning 'zt-nginx') {
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & docker exec zt-nginx nginx -s reload 2>$null | Out-Null
        $ErrorActionPreference = $prevPref
    }

    Write-Host "[+] Removed '$appName' successfully." -ForegroundColor Green
}

if ($args.Count -eq 0) {
    Show-Help
    exit 0
}

$cmd = $args[0].ToLowerInvariant()
$rest = if ($args.Count -gt 1) { @($args[1..($args.Count - 1)]) } else { @() }

switch ($cmd) {
    'install'     { Cmd-Install }
    'install-cli' { Cmd-Install }
    'uninstall'   { Cmd-Uninstall }
    'up'          { Cmd-Up }
    'down'        { Cmd-Down }
    'tunnel-url'  { Cmd-TunnelUrl }
    'url'         { Cmd-TunnelUrl }
    'health'      { Cmd-Health }
    'backup'      { Cmd-Backup }
    'logs'        { Cmd-Logs $rest }
    'deploy'      { Cmd-Deploy $rest }
    'list'        { Cmd-List }
    'ls'          { Cmd-List }
    'urls'        { Cmd-List }
    'status'      { Cmd-List }
    'remove'      { Cmd-Remove $rest }
    'rm'          { Cmd-Remove $rest }
    'help'        { Show-Help }
    '--help'      { Show-Help }
    '-h'          { Show-Help }
    default {
        Write-Host "[x] Unknown command: $cmd" -ForegroundColor Red
        Write-Host ""
        Show-Help
        exit 1
    }
}
