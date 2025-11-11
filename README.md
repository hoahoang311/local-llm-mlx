# Local LLM Server for Apple Silicon

A complete, production-ready local LLM server setup using MLX-optimized Llama 3.1 on Apple Silicon Macs. Features OpenAI-compatible API, web interface, and auto-start on boot.

## Features

- **Apple Silicon Optimized**: Uses MLX framework for maximum performance on M1/M2/M3/M4 chips
- **OpenAI-Compatible API**: Drop-in replacement for OpenAI API endpoints
- **Web Interface**: Modern chat UI via Open WebUI
- **Auto-Start**: Runs on boot via launchd
- **Streaming Support**: Real-time token streaming
- **Zero Configuration**: One command installation
- **Offline Capable**: Works without internet after initial setup
- **No API Keys**: Completely private and local

## System Requirements

- **Hardware**: Apple Silicon Mac (M1/M2/M3/M4)
- **OS**: macOS 14+ (Sonoma/Sequoia)
- **RAM**: 8GB minimum (16GB+ recommended)
- **Disk**: 20GB+ free space
- **Connection**: Internet for initial setup

## Quick Start

### One-Command Installation

```bash
git clone <repository-url>
cd llama-3.1
bash setup.sh
```

The script will:
1. Install dependencies (Homebrew, Python, Docker)
2. Download MLX-optimized Llama 3.1 model (~5GB)
3. Configure auto-start services
4. Launch Open WebUI in your browser

**Total setup time**: ~15 minutes on 100Mbps connection

### Manual Installation

If you prefer step-by-step control:

```bash
# 1. Install Homebrew (if not installed)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# 2. Install Python 3.11+
brew install python@3.11

# 3. Install Docker Desktop
brew install --cask docker
# Start Docker Desktop from Applications

# 4. Create virtual environment
python3.11 -m venv ~/.llm-server-env
source ~/.llm-server-env/bin/activate

# 5. Install MLX packages
pip install mlx mlx-lm fastapi uvicorn

# 6. Download model
python3 -c "
from huggingface_hub import snapshot_download
snapshot_download(
    repo_id='mlx-community/Meta-Llama-3.1-8B-Instruct-4bit',
    local_dir='~/.llm-server/models/Meta-Llama-3.1-8B-Instruct-4bit'
)
"

# 7. Run setup script to configure services
bash setup.sh
```

## Usage

### Accessing the Services

- **Web Interface**: http://localhost:3000
- **API Endpoint**: http://localhost:8080/v1
- **Health Check**: http://localhost:8080/health

### Testing the API

#### List Available Models

```bash
curl http://localhost:8080/v1/models
```

#### Chat Completion (Non-Streaming)

```bash
curl http://localhost:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "llama",
    "messages": [
      {"role": "user", "content": "Explain quantum computing in simple terms"}
    ],
    "temperature": 0.7,
    "max_tokens": 500
  }'
```

#### Chat Completion (Streaming)

```bash
curl http://localhost:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "llama",
    "messages": [
      {"role": "user", "content": "Write a haiku about programming"}
    ],
    "stream": true
  }'
```

#### Multi-Turn Conversation

```bash
curl http://localhost:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "llama",
    "messages": [
      {"role": "system", "content": "You are a helpful coding assistant."},
      {"role": "user", "content": "How do I reverse a string in Python?"},
      {"role": "assistant", "content": "You can reverse a string using slicing: reversed_str = my_str[::-1]"},
      {"role": "user", "content": "Can you show me with an example?"}
    ]
  }'
```

## Service Management

### MLX Server

The MLX server runs as a launchd service and starts automatically on boot.

```bash
# Check server status
launchctl list | grep com.llm.server

# View logs
tail -f ~/Library/Logs/llm-server.log

# Stop server
launchctl unload ~/Library/LaunchAgents/com.llm.server.plist

# Start server
launchctl load ~/Library/LaunchAgents/com.llm.server.plist

# Restart server
launchctl unload ~/Library/LaunchAgents/com.llm.server.plist
launchctl load ~/Library/LaunchAgents/com.llm.server.plist
```

### Open WebUI

The web interface runs as a Docker container.

```bash
# Check container status
docker ps | grep open-webui

# View logs
docker logs open-webui -f

# Stop WebUI
docker-compose down

# Start WebUI
docker-compose up -d

# Restart WebUI
docker-compose restart

# Update to latest version
docker-compose pull
docker-compose up -d
```

## Configuration

### Environment Variables

Edit `~/.llm-server/.env` to customize settings:

```bash
# Model path
MODEL_PATH=~/.llm-server/models/Meta-Llama-3.1-8B-Instruct-4bit

# Server ports
API_PORT=8080
WEBUI_PORT=3000

# Generation limits
MAX_TOKENS=2048
CONTEXT_LENGTH=8192

# Logging
LOG_FILE=~/Library/Logs/llm-server.log
```

After editing, restart the server:
```bash
launchctl unload ~/Library/LaunchAgents/com.llm.server.plist
launchctl load ~/Library/LaunchAgents/com.llm.server.plist
```

### API Parameters

Supported parameters in chat completions:

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `model` | string | "llama" | Model identifier |
| `messages` | array | required | Conversation history |
| `temperature` | float | 0.7 | Randomness (0.0-2.0) |
| `top_p` | float | 0.9 | Nucleus sampling (0.0-1.0) |
| `max_tokens` | int | 2048 | Maximum tokens to generate |
| `stream` | boolean | false | Enable streaming |

## Project Structure

```
llama-3.1/
├── setup.sh                 # Automated installation script
├── server.py                # MLX server implementation
├── docker-compose.yml       # Open WebUI configuration
├── .env.template            # Configuration template
├── README.md               # This file
└── ~/.llm-server/          # Runtime directory (created by setup)
    ├── server.py           # Server copy
    ├── .env               # Active configuration
    ├── models/            # Model storage
    │   └── Meta-Llama-3.1-8B-Instruct-4bit/
    └── data/              # Open WebUI data (chat history, etc.)
```

## Troubleshooting

### Server Won't Start

```bash
# Check if port 8080 is in use
lsof -i :8080

# View error logs
tail -50 ~/Library/Logs/llm-server.log

# Check Python environment
~/.llm-server-env/bin/python --version

# Verify model files exist
ls -lh ~/.llm-server/models/Meta-Llama-3.1-8B-Instruct-4bit/
```

### Docker Container Issues

```bash
# Check Docker is running
docker info

# View container logs
docker logs open-webui

# Recreate container
docker-compose down
docker-compose up -d --force-recreate

# Check port conflicts
lsof -i :3000
```

### Model Download Failed

```bash
# Manually download with progress
source ~/.llm-server-env/bin/activate
python3 -c "
from huggingface_hub import snapshot_download
from tqdm import tqdm

snapshot_download(
    repo_id='mlx-community/Meta-Llama-3.1-8B-Instruct-4bit',
    local_dir='$HOME/.llm-server/models/Meta-Llama-3.1-8B-Instruct-4bit',
    local_dir_use_symlinks=False
)
"
```

### Performance Issues

**Slow Generation**:
- Close other applications to free memory
- Check Activity Monitor for CPU/RAM usage
- Reduce `max_tokens` in requests

**High Memory Usage**:
- Normal: 6-8GB during inference
- If swapping occurs, close background apps
- Consider upgrading to 16GB+ RAM

**Timeouts**:
- Increase timeout in client applications
- First request is slower (model loading)
- Check for thermal throttling

### Permission Errors

```bash
# Fix log file permissions
touch ~/Library/Logs/llm-server.log
chmod 644 ~/Library/Logs/llm-server.log

# Fix launchd plist permissions
chmod 644 ~/Library/LaunchAgents/com.llm.server.plist

# Fix install directory permissions
chmod -R 755 ~/.llm-server
```

## Advanced Usage

### Using with Python

```python
import requests

url = "http://localhost:8080/v1/chat/completions"

response = requests.post(url, json={
    "model": "llama",
    "messages": [
        {"role": "user", "content": "Hello, how are you?"}
    ],
    "temperature": 0.7,
    "max_tokens": 500
})

print(response.json()['choices'][0]['message']['content'])
```

### Using with OpenAI Python Library

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://localhost:8080/v1",
    api_key="sk-no-key-required"  # Not validated
)

response = client.chat.completions.create(
    model="llama",
    messages=[
        {"role": "user", "content": "Explain machine learning"}
    ]
)

print(response.choices[0].message.content)
```

### Streaming in Python

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://localhost:8080/v1",
    api_key="sk-no-key-required"
)

stream = client.chat.completions.create(
    model="llama",
    messages=[{"role": "user", "content": "Write a story"}],
    stream=True
)

for chunk in stream:
    if chunk.choices[0].delta.content:
        print(chunk.choices[0].delta.content, end="")
```

## Uninstallation

To completely remove the installation:

```bash
# Stop and remove services
launchctl unload ~/Library/LaunchAgents/com.llm.server.plist
rm ~/Library/LaunchAgents/com.llm.server.plist

# Stop and remove Docker container
docker-compose down
docker rmi ghcr.io/open-webui/open-webui:latest

# Remove installation files
rm -rf ~/.llm-server
rm -rf ~/.llm-server-env
rm ~/Library/Logs/llm-server.log

# Optional: Remove this repository
cd ..
rm -rf llama-3.1
```

## Performance Benchmarks

Typical performance on different Apple Silicon chips:

| Chip | RAM | Tokens/sec | First Token | Notes |
|------|-----|------------|-------------|-------|
| M1 | 8GB | 15-20 | ~2s | Works well, may swap under load |
| M1 Pro | 16GB | 20-25 | ~1.5s | Recommended minimum |
| M2 | 16GB | 25-30 | ~1.2s | Excellent performance |
| M3 | 24GB | 30-40 | ~1s | Very fast |
| M4 | 32GB | 40-50 | ~0.8s | Optimal performance |

*Benchmarks with max_tokens=500, temperature=0.7*

## Security Considerations

This setup is designed for **local, personal use only**:

- No authentication by default
- Binds to 0.0.0.0 (accessible on local network)
- No rate limiting
- No data encryption

**For production use**:
1. Enable authentication in Open WebUI
2. Configure reverse proxy with HTTPS
3. Add API key validation in server.py
4. Implement rate limiting
5. Use firewall rules to restrict access

## FAQ

**Q: Can I use a different model?**
A: Yes, download any MLX-compatible model and update `MODEL_PATH` in `.env`

**Q: Does this work offline?**
A: Yes, after initial setup, no internet required

**Q: Can I access this from other devices?**
A: Yes, use your Mac's IP address (e.g., http://192.168.1.100:3000)

**Q: How much does this cost?**
A: Free! No API charges, runs entirely on your Mac

**Q: Is my data private?**
A: Yes, everything runs locally. No data leaves your machine

**Q: Can I run multiple models?**
A: Currently supports one model at a time. For multiple models, run separate servers on different ports

**Q: What's the context window?**
A: 8192 tokens (configurable via `CONTEXT_LENGTH`)

## Contributing

Contributions welcome! Please submit issues and pull requests.

## License

MIT License - See LICENSE file for details

## Credits

- **MLX**: Apple's ML framework for Apple Silicon
- **MLX-LM**: Language model support for MLX
- **Open WebUI**: Modern web interface for LLMs
- **Meta**: Llama 3.1 model

## Support

- **Issues**: https://github.com/your-repo/issues
- **Discussions**: https://github.com/your-repo/discussions
- **MLX Docs**: https://ml-explore.github.io/mlx/

---

**Enjoy your local LLM server!** 🚀
# local-llm-mlx
