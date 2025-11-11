#!/bin/bash

################################################################################
# LLM Server Setup Script for Apple Silicon Macs
#
# Purpose: Automated installation of local LLM server using MLX and Open WebUI
# Requirements: macOS 14+ (Sonoma/Sequoia), Apple Silicon (M1/M2/M3/M4)
#
# This script:
# - Installs dependencies (Homebrew, Python 3.11+, Docker)
# - Sets up Python virtual environment
# - Downloads and configures MLX-optimized Llama 3.1 model
# - Configures launchd for auto-start on boot
# - Sets up Open WebUI via Docker
################################################################################

set -euo pipefail

# Color codes for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m' # No Color

# Configuration
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly INSTALL_DIR="$HOME/.llm-server"
readonly VENV_DIR="$HOME/.llm-server-env"
readonly MODEL_NAME="mlx-community/Meta-Llama-3.1-8B-Instruct-4bit"
readonly MODEL_DIR="$INSTALL_DIR/models/Meta-Llama-3.1-8B-Instruct-4bit"
readonly LOG_DIR="$HOME/Library/Logs"
readonly LOG_FILE="$LOG_DIR/llm-server.log"
readonly PLIST_NAME="com.llm.server.plist"
readonly PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_NAME"
readonly API_PORT=8080
readonly WEBUI_PORT=3000
readonly MIN_DISK_SPACE_GB=20
readonly MIN_RAM_GB=8

# Cleanup on exit
cleanup() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        echo -e "${RED}Setup failed. Check errors above.${NC}"
    fi
}
trap cleanup EXIT

################################################################################
# Utility Functions
################################################################################

print_step() {
    echo -e "${BLUE}==>${NC} ${GREEN}$1${NC}"
}

print_warning() {
    echo -e "${YELLOW}Warning:${NC} $1"
}

print_error() {
    echo -e "${RED}Error:${NC} $1" >&2
}

print_success() {
    echo -e "${GREEN}✓${NC} $1"
}

check_macos_version() {
    print_step "Checking macOS version..."
    local macos_version
    macos_version=$(sw_vers -productVersion)
    local major_version
    major_version=$(echo "$macos_version" | cut -d. -f1)

    if [ "$major_version" -lt 14 ]; then
        print_error "macOS 14 (Sonoma) or later required. Current version: $macos_version"
        exit 1
    fi
    print_success "macOS $macos_version detected"
}

check_apple_silicon() {
    print_step "Checking for Apple Silicon..."
    local arch
    arch=$(uname -m)

    if [ "$arch" != "arm64" ]; then
        print_error "Apple Silicon (M1/M2/M3/M4) required. Detected: $arch"
        exit 1
    fi
    print_success "Apple Silicon detected"
}

check_disk_space() {
    print_step "Checking disk space..."
    local available_kb
    available_kb=$(df -k "$HOME" | tail -1 | awk '{print $4}')
    local available_gb=$((available_kb / 1024 / 1024))

    if [ "$available_gb" -lt "$MIN_DISK_SPACE_GB" ]; then
        print_error "Insufficient disk space. Need ${MIN_DISK_SPACE_GB}GB, have ${available_gb}GB"
        exit 1
    fi
    print_success "${available_gb}GB available (${MIN_DISK_SPACE_GB}GB required)"
}

check_memory() {
    print_step "Checking system memory..."
    local total_mem_bytes
    total_mem_bytes=$(sysctl -n hw.memsize)
    local total_mem_gb=$((total_mem_bytes / 1024 / 1024 / 1024))

    if [ "$total_mem_gb" -lt "$MIN_RAM_GB" ]; then
        print_warning "Low memory detected (${total_mem_gb}GB). Performance may be degraded."
        print_warning "Recommended: ${MIN_RAM_GB}GB+ for optimal performance"
    else
        print_success "${total_mem_gb}GB RAM available"
    fi
}

check_port_availability() {
    local port=$1
    local service_name=$2

    if lsof -Pi ":$port" -sTCP:LISTEN -t >/dev/null 2>&1; then
        print_warning "Port $port is already in use (needed for $service_name)"
        read -p "Stop existing service on port $port? [y/N] " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            local pid
            pid=$(lsof -ti ":$port")
            kill "$pid" 2>/dev/null || true
            sleep 2
            print_success "Stopped process on port $port"
        else
            print_error "Cannot continue with port $port occupied"
            exit 1
        fi
    fi
}

################################################################################
# Installation Functions
################################################################################

install_homebrew() {
    if command -v brew >/dev/null 2>&1; then
        print_success "Homebrew already installed"
        return 0
    fi

    print_step "Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

    # Add Homebrew to PATH for Apple Silicon
    if [ -f "/opt/homebrew/bin/brew" ]; then
        eval "$(/opt/homebrew/bin/brew shellenv)"
    fi

    print_success "Homebrew installed"
}

install_python() {
    # Redirect all output to stderr except the final echo
    {
        print_step "Checking Python installation..."

        # Check if Python 3.11+ is available
        local python_cmd=""
        for cmd in python3.13 python3.12 python3.11 python3 python; do
            if command -v "$cmd" >/dev/null 2>&1; then
                local version
                version=$("$cmd" --version 2>&1 | awk '{print $2}')
                local major
                major=$(echo "$version" | cut -d. -f1)
                local minor
                minor=$(echo "$version" | cut -d. -f2)

                if [ "$major" -eq 3 ] && [ "$minor" -ge 11 ]; then
                    python_cmd="$cmd"
                    print_success "Python $version found ($cmd)"
                    break
                fi
            fi
        done

        if [ -z "$python_cmd" ]; then
            print_step "Installing Python 3.11..."
            brew install python@3.11
            # After installation, find the command again
            for cmd in python3.11 python3 python; do
                if command -v "$cmd" >/dev/null 2>&1; then
                    python_cmd="$cmd"
                    break
                fi
            done
        fi
    } >&2

    # Only this goes to stdout for capture
    echo "$python_cmd"
}

install_docker() {
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        print_success "Docker already installed and running"
        return 0
    fi

    if command -v docker >/dev/null 2>&1; then
        print_warning "Docker installed but not running"
        print_step "Please start Docker Desktop and press Enter to continue..."
        read -r

        # Wait for Docker to start
        local timeout=60
        local elapsed=0
        while ! docker info >/dev/null 2>&1; do
            if [ $elapsed -ge $timeout ]; then
                print_error "Docker failed to start within ${timeout}s"
                exit 1
            fi
            sleep 2
            elapsed=$((elapsed + 2))
        done
        print_success "Docker is now running"
        return 0
    fi

    print_step "Installing Docker Desktop..."
    brew install --cask docker

    print_step "Please start Docker Desktop from Applications and press Enter to continue..."
    read -r

    # Wait for Docker to start
    local timeout=60
    local elapsed=0
    while ! docker info >/dev/null 2>&1; do
        if [ $elapsed -ge $timeout ]; then
            print_error "Docker failed to start. Please start Docker Desktop manually."
            exit 1
        fi
        sleep 2
        elapsed=$((elapsed + 2))
    done

    print_success "Docker installed and running"
}

setup_virtual_environment() {
    local python_cmd=$1

    print_step "Setting up Python virtual environment..."

    if [ -d "$VENV_DIR" ]; then
        print_warning "Virtual environment already exists at $VENV_DIR"
        read -p "Recreate it? [y/N] " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            rm -rf "$VENV_DIR"
        else
            print_success "Using existing virtual environment"
            return 0
        fi
    fi

    "$python_cmd" -m venv "$VENV_DIR"
    print_success "Virtual environment created at $VENV_DIR"
}

install_python_packages() {
    print_step "Installing Python packages (mlx, mlx-lm, fastapi, uvicorn)..."

    # Activate virtual environment
    source "$VENV_DIR/bin/activate"

    # Upgrade pip
    echo "Upgrading pip..."
    pip install --upgrade pip >/dev/null 2>&1

    # Install packages with progress
    echo "Installing mlx..."
    pip install mlx >/dev/null 2>&1 || {
        print_error "Failed to install mlx"
        exit 1
    }

    echo "Installing mlx-lm..."
    pip install mlx-lm >/dev/null 2>&1 || {
        print_error "Failed to install mlx-lm"
        exit 1
    }

    echo "Installing fastapi and uvicorn..."
    pip install "fastapi>=0.104.0" "uvicorn[standard]>=0.24.0" >/dev/null 2>&1 || {
        print_error "Failed to install fastapi/uvicorn"
        exit 1
    }

    echo "Installing additional dependencies..."
    pip install "huggingface-hub>=0.19.0" "pydantic>=2.5.0" >/dev/null 2>&1 || {
        print_error "Failed to install additional dependencies"
        exit 1
    }

    print_success "Python packages installed"
}

download_model() {
    print_step "Downloading MLX-optimized Llama 3.1 model..."

    if [ -d "$MODEL_DIR" ] && [ -f "$MODEL_DIR/config.json" ]; then
        print_success "Model already exists at $MODEL_DIR"
        return 0
    fi

    mkdir -p "$MODEL_DIR"

    # Activate virtual environment
    source "$VENV_DIR/bin/activate"

    echo "This may take several minutes depending on your connection..."
    echo "Downloading $MODEL_NAME..."

    # Use Python to download with huggingface_hub (venv is activated, so 'python' works)
    python - <<EOF
from huggingface_hub import snapshot_download
import os

model_path = snapshot_download(
    repo_id="$MODEL_NAME",
    local_dir="$MODEL_DIR",
    local_dir_use_symlinks=False
)
print(f"Model downloaded to: {model_path}")
EOF

    if [ $? -ne 0 ]; then
        print_error "Model download failed"
        print_error "Please check your internet connection and try again"
        exit 1
    fi

    print_success "Model downloaded successfully"
}

create_env_file() {
    print_step "Creating .env configuration file..."

    cat > "$SCRIPT_DIR/.env" <<EOF
# LLM Server Configuration
MODEL_PATH=$MODEL_DIR
API_PORT=$API_PORT
WEBUI_PORT=$WEBUI_PORT
MAX_TOKENS=2048
CONTEXT_LENGTH=8192
LOG_FILE=$LOG_FILE
EOF

    print_success ".env file created"
}

create_server_script() {
    print_step "Setting up server script..."

    # The server.py should already exist in the script directory
    if [ ! -f "$SCRIPT_DIR/server.py" ]; then
        print_error "server.py not found in $SCRIPT_DIR"
        print_error "Please ensure server.py is in the same directory as setup.sh"
        exit 1
    fi

    # Copy server files to install directory
    mkdir -p "$INSTALL_DIR"
    cp "$SCRIPT_DIR/server.py" "$INSTALL_DIR/"
    cp "$SCRIPT_DIR/.env" "$INSTALL_DIR/"

    print_success "Server script installed to $INSTALL_DIR"
}

setup_launchd() {
    print_step "Setting up launchd service for auto-start..."

    # Create LaunchAgents directory if it doesn't exist
    mkdir -p "$HOME/Library/LaunchAgents"

    # Stop existing service if running
    if launchctl list | grep -q "com.llm.server"; then
        launchctl unload "$PLIST_PATH" 2>/dev/null || true
    fi

    # Create plist file
    cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.llm.server</string>

    <key>ProgramArguments</key>
    <array>
        <string>$VENV_DIR/bin/python</string>
        <string>$INSTALL_DIR/server.py</string>
    </array>

    <key>WorkingDirectory</key>
    <string>$INSTALL_DIR</string>

    <key>RunAtLoad</key>
    <true/>

    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>

    <key>ThrottleInterval</key>
    <integer>30</integer>

    <key>StandardOutPath</key>
    <string>$LOG_FILE</string>

    <key>StandardErrorPath</key>
    <string>$LOG_FILE</string>

    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    </dict>

    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
EOF

    # Load the service
    launchctl load "$PLIST_PATH"

    print_success "launchd service configured and started"
}

setup_docker_compose() {
    print_step "Setting up Open WebUI with Docker..."

    # Create docker-compose.yml
    cat > "$SCRIPT_DIR/docker-compose.yml" <<EOF
version: '3.8'

services:
  open-webui:
    image: ghcr.io/open-webui/open-webui:latest
    container_name: open-webui
    ports:
      - "${WEBUI_PORT}:8080"
    volumes:
      - $INSTALL_DIR/data:/app/backend/data
    environment:
      - OPENAI_API_BASE_URL=http://host.docker.internal:${API_PORT}/v1
      - OPENAI_API_KEY=sk-no-key-required
      - WEBUI_AUTH=false
    restart: unless-stopped
    extra_hosts:
      - "host.docker.internal:host-gateway"
EOF

    # Create data directory
    mkdir -p "$INSTALL_DIR/data"

    # Start Docker Compose
    cd "$SCRIPT_DIR"
    docker-compose up -d

    print_success "Open WebUI started"
}

wait_for_server() {
    print_step "Waiting for MLX server to start..."

    local timeout=60
    local elapsed=0

    while ! curl -s "http://localhost:$API_PORT/health" >/dev/null 2>&1; do
        if [ $elapsed -ge $timeout ]; then
            print_error "Server failed to start within ${timeout}s"
            print_error "Check logs: tail -f $LOG_FILE"
            exit 1
        fi
        sleep 2
        elapsed=$((elapsed + 2))
        echo -n "."
    done
    echo ""

    print_success "MLX server is running"
}

verify_installation() {
    print_step "Verifying installation..."

    # Check if server is responding
    if ! curl -s "http://localhost:$API_PORT/v1/models" >/dev/null 2>&1; then
        print_error "Server API not responding"
        return 1
    fi
    print_success "API server responding"

    # Check if Docker container is running
    if ! docker ps | grep -q "open-webui"; then
        print_error "Open WebUI container not running"
        return 1
    fi
    print_success "Open WebUI container running"

    # Check if WebUI is accessible
    local webui_timeout=30
    local webui_elapsed=0
    while ! curl -s "http://localhost:$WEBUI_PORT" >/dev/null 2>&1; do
        if [ $webui_elapsed -ge $webui_timeout ]; then
            print_warning "WebUI not responding yet, but may still be starting"
            break
        fi
        sleep 2
        webui_elapsed=$((webui_elapsed + 2))
    done

    if curl -s "http://localhost:$WEBUI_PORT" >/dev/null 2>&1; then
        print_success "Open WebUI responding"
    fi

    return 0
}

print_final_instructions() {
    echo ""
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}  Setup Complete!${NC}"
    echo -e "${GREEN}========================================${NC}"
    echo ""
    echo -e "MLX Server: ${BLUE}http://localhost:$API_PORT${NC}"
    echo -e "Open WebUI: ${BLUE}http://localhost:$WEBUI_PORT${NC}"
    echo ""
    echo -e "${YELLOW}Next Steps:${NC}"
    echo "1. Open browser to: http://localhost:$WEBUI_PORT"
    echo "2. Start chatting with your local LLM!"
    echo ""
    echo -e "${YELLOW}Useful Commands:${NC}"
    echo "  Check server status:  launchctl list | grep llm"
    echo "  View logs:            tail -f $LOG_FILE"
    echo "  Stop server:          launchctl unload $PLIST_PATH"
    echo "  Start server:         launchctl load $PLIST_PATH"
    echo "  Stop WebUI:           docker-compose down"
    echo "  Start WebUI:          docker-compose up -d"
    echo ""
    echo -e "${YELLOW}Testing:${NC}"
    echo "  curl http://localhost:$API_PORT/v1/models"
    echo ""
}

open_browser() {
    print_step "Opening browser..."
    sleep 3  # Give WebUI a moment to fully start
    open "http://localhost:$WEBUI_PORT" 2>/dev/null || true
}

################################################################################
# Main Installation Flow
################################################################################

main() {
    echo ""
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}  LLM Server Setup${NC}"
    echo -e "${BLUE}  Apple Silicon Mac${NC}"
    echo -e "${BLUE}========================================${NC}"
    echo ""

    # Pre-flight checks
    check_macos_version
    check_apple_silicon
    check_disk_space
    check_memory
    check_port_availability "$API_PORT" "MLX Server"
    check_port_availability "$WEBUI_PORT" "Open WebUI"

    # Install dependencies
    install_homebrew
    local python_cmd
    python_cmd=$(install_python)
    install_docker

    # Setup Python environment
    setup_virtual_environment "$python_cmd"
    install_python_packages

    # Download model
    download_model

    # Configure services
    create_env_file
    create_server_script
    setup_launchd

    # Wait for server to start
    wait_for_server

    # Setup Web UI
    setup_docker_compose

    # Verify everything works
    verify_installation

    # Show final instructions
    print_final_instructions

    # Open browser
    open_browser

    echo -e "${GREEN}Enjoy your local LLM server!${NC}"
    echo ""
}

# Run main installation
main "$@"
