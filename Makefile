# Makefile for LLM Server Management
# Provides convenient shortcuts for common tasks

.PHONY: help install start stop restart logs test clean status health

# Default target
help:
	@echo "LLM Server Management Commands"
	@echo "=============================="
	@echo ""
	@echo "Setup & Installation:"
	@echo "  make install        - Run complete setup (runs setup.sh)"
	@echo ""
	@echo "Service Management:"
	@echo "  make start          - Start MLX server and WebUI"
	@echo "  make stop           - Stop MLX server and WebUI"
	@echo "  make restart        - Restart all services"
	@echo "  make status         - Show service status"
	@echo ""
	@echo "Monitoring:"
	@echo "  make logs           - View MLX server logs (tail -f)"
	@echo "  make logs-webui     - View Open WebUI logs"
	@echo "  make health         - Check health of all services"
	@echo ""
	@echo "Testing:"
	@echo "  make test           - Run API tests"
	@echo "  make test-chat      - Test chat completion"
	@echo "  make test-stream    - Test streaming completion"
	@echo ""
	@echo "Maintenance:"
	@echo "  make clean          - Remove logs and temp files"
	@echo "  make uninstall      - Complete uninstallation"
	@echo "  make update-webui   - Update Open WebUI to latest"

# Installation
install:
	@echo "Running setup script..."
	@bash setup.sh

# Service Management
start:
	@echo "Starting MLX server..."
	@launchctl load ~/Library/LaunchAgents/com.llm.server.plist 2>/dev/null || echo "Server already running"
	@echo "Starting Open WebUI..."
	@docker-compose up -d
	@echo "Services started. WebUI: http://localhost:3000"

stop:
	@echo "Stopping MLX server..."
	@launchctl unload ~/Library/LaunchAgents/com.llm.server.plist 2>/dev/null || echo "Server not running"
	@echo "Stopping Open WebUI..."
	@docker-compose down
	@echo "Services stopped."

restart:
	@make stop
	@sleep 2
	@make start

status:
	@echo "=== MLX Server Status ==="
	@launchctl list | grep com.llm.server || echo "Not running"
	@echo ""
	@echo "=== Open WebUI Status ==="
	@docker ps | grep open-webui || echo "Not running"
	@echo ""

# Monitoring
logs:
	@echo "Following MLX server logs (Ctrl+C to exit)..."
	@tail -f ~/Library/Logs/llm-server.log

logs-webui:
	@echo "Following Open WebUI logs (Ctrl+C to exit)..."
	@docker logs -f open-webui

health:
	@echo "=== Health Check ==="
	@echo -n "MLX Server API: "
	@curl -s http://localhost:8080/health > /dev/null 2>&1 && echo "✓ OK" || echo "✗ DOWN"
	@echo -n "MLX Server Models: "
	@curl -s http://localhost:8080/v1/models > /dev/null 2>&1 && echo "✓ OK" || echo "✗ DOWN"
	@echo -n "Open WebUI: "
	@curl -s http://localhost:3000 > /dev/null 2>&1 && echo "✓ OK" || echo "✗ DOWN"

# Testing
test: test-chat test-stream

test-chat:
	@echo "Testing chat completion..."
	@curl -s http://localhost:8080/v1/chat/completions \
		-H "Content-Type: application/json" \
		-d '{"model":"llama","messages":[{"role":"user","content":"Say hello!"}],"max_tokens":50}' \
		| python3 -m json.tool

test-stream:
	@echo "Testing streaming completion..."
	@curl -s http://localhost:8080/v1/chat/completions \
		-H "Content-Type: application/json" \
		-d '{"model":"llama","messages":[{"role":"user","content":"Count to 5"}],"stream":true,"max_tokens":50}'

test-models:
	@echo "Listing available models..."
	@curl -s http://localhost:8080/v1/models | python3 -m json.tool

# Maintenance
clean:
	@echo "Cleaning logs and temporary files..."
	@rm -f ~/Library/Logs/llm-server.log
	@docker-compose logs --tail=0 > /dev/null 2>&1 || true
	@echo "Cleaned."

update-webui:
	@echo "Updating Open WebUI..."
	@docker-compose pull
	@docker-compose up -d
	@echo "Open WebUI updated to latest version."

uninstall:
	@echo "WARNING: This will completely remove the LLM server installation."
	@echo "Press Ctrl+C to cancel, or Enter to continue..."
	@read confirm
	@echo "Uninstalling..."
	@launchctl unload ~/Library/LaunchAgents/com.llm.server.plist 2>/dev/null || true
	@rm -f ~/Library/LaunchAgents/com.llm.server.plist
	@docker-compose down 2>/dev/null || true
	@docker rmi ghcr.io/open-webui/open-webui:latest 2>/dev/null || true
	@rm -rf ~/.llm-server
	@rm -rf ~/.llm-server-env
	@rm -f ~/Library/Logs/llm-server.log
	@echo "Uninstallation complete."

# Development helpers
dev-server:
	@echo "Starting server in development mode..."
	@source ~/.llm-server-env/bin/activate && python server.py

dev-test:
	@echo "Running development tests..."
	@source ~/.llm-server-env/bin/activate && python -m pytest tests/ -v

# Quick access
open:
	@open http://localhost:3000

api:
	@open http://localhost:8080/docs
