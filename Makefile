.PHONY: help up down install-cli tunnel-url logs backup health

help:
	@echo "Zero-Trust Infrastructure Stack Makefile"
	@echo ""
	@echo "Usage:"
	@echo "  make up               Start core infrastructure services"
	@echo "  make down             Stop core infrastructure services"
	@echo "  make install-cli      Install zt-deploy CLI to /usr/local/bin (or user bin)"
	@echo "  make tunnel-url       Extract active Cloudflare Quick Tunnel URL"
	@echo "  make logs             Show real-time logs of core infrastructure"
	@echo "  make backup           Trigger manual PostgreSQL backup"
	@echo "  make health           Run health checks on all infrastructure services"

up:
	docker compose up -d
	@echo "[+] Infrastructure up and running."

down:
	docker compose down
	@echo "[+] Infrastructure stopped."

install-cli:
	@echo "$(shell pwd)" > ~/.zt-infra-path
	@chmod +x cli/zt-deploy
	@if [ -d "/usr/local/bin" ] && [ -w "/usr/local/bin" ]; then \
		ln -sf "$(shell pwd)/cli/zt-deploy" /usr/local/bin/zt-deploy; \
		echo "[+] zt-deploy successfully installed to /usr/local/bin/zt-deploy"; \
	else \
		mkdir -p ~/bin; \
		ln -sf "$(shell pwd)/cli/zt-deploy" ~/bin/zt-deploy; \
		echo "[+] zt-deploy successfully installed to ~/bin/zt-deploy (ensure ~/bin is in your PATH)"; \
	fi

tunnel-url:
	@echo "[*] Fetching Cloudflare Quick Tunnel URL..."
	@sleep 2
	@docker logs zt-cloudflared 2>&1 | grep -oE "https://[a-zA-Z0-9.-]+\.trycloudflare\.com" | tail -n 1 || echo "Tunnel URL not yet available. Please wait a few seconds and try again."

logs:
	docker compose logs -f --tail=100

backup:
	@bash infra/scripts/backup-db.sh

health:
	@bash infra/scripts/healthcheck.sh
