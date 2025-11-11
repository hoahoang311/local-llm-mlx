# Quick Start Guide

## Installation (5 minutes)

```bash
bash setup.sh
```

That's it! The script will handle everything automatically.

## Access Your LLM

- **Web Interface**: http://localhost:3000
- **API Endpoint**: http://localhost:8080/v1

## Basic Commands

```bash
# Check status
make status

# View logs
make logs

# Restart services
make restart

# Run tests
make test
```

## Quick API Test

```bash
curl http://localhost:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "llama",
    "messages": [{"role": "user", "content": "Hello!"}]
  }'
```

## Python Example

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://localhost:8080/v1",
    api_key="sk-not-needed"
)

response = client.chat.completions.create(
    model="llama",
    messages=[{"role": "user", "content": "Hi!"}]
)

print(response.choices[0].message.content)
```

## Troubleshooting

**Server not starting?**
```bash
tail -f ~/Library/Logs/llm-server.log
```

**WebUI not loading?**
```bash
docker logs open-webui
```

**Reset everything:**
```bash
make restart
```

## Next Steps

- Read the full [README.md](README.md) for advanced usage
- Run `make help` to see all available commands
- Check `test-installation.sh` to verify your setup

## Need Help?

- See [README.md](README.md) Troubleshooting section
- Check logs: `make logs`
- Run health check: `make health`
