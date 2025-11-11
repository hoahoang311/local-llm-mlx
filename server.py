#!/usr/bin/env python3

"""
MLX LLM Server - OpenAI-Compatible API

Purpose: Runs a local LLM server using Apple Silicon-optimized MLX framework
Features:
  - OpenAI-compatible chat completions API
  - Streaming support
  - Token counting
  - Temperature and top_p controls
  - Health check endpoint
  - Graceful shutdown handling
  - PID file management
  - Structured logging with timestamps

Requirements: Python 3.11+, mlx, mlx-lm
Model: mlx-community/Meta-Llama-3.1-8B-Instruct-4bit
"""

import os
import sys
import signal
import json
import logging
import asyncio
from pathlib import Path
from dataclasses import dataclass
from datetime import datetime
from typing import Optional, Dict, Any, List, AsyncIterator
from contextlib import asynccontextmanager

# Third-party imports
try:
    from mlx_lm import load, stream_generate
    from mlx_lm.sample_utils import make_sampler
except ImportError as e:
    print(f"ERROR: mlx-lm not installed. Run: pip install mlx-lm", file=sys.stderr)
    print(f"DEBUG: Import error details: {e}", file=sys.stderr)
    sys.exit(1)

try:
    from fastapi import FastAPI, HTTPException
    from fastapi.responses import StreamingResponse, JSONResponse
    from pydantic import BaseModel, Field
    import uvicorn
except ImportError:
    print("ERROR: fastapi and uvicorn not installed. Run: pip install fastapi uvicorn", file=sys.stderr)
    sys.exit(1)


################################################################################
# Configuration
################################################################################

@dataclass
class ServerConfig:
    """Server configuration loaded from environment variables"""
    model_path: str
    api_port: int
    max_tokens: int
    context_length: int
    log_file: str
    host: str = "0.0.0.0"

    @classmethod
    def from_env(cls) -> "ServerConfig":
        """Load configuration from environment variables and .env file"""
        # Load .env file if it exists
        env_file = Path(__file__).parent / ".env"
        if env_file.exists():
            with open(env_file) as f:
                for line in f:
                    line = line.strip()
                    if line and not line.startswith("#"):
                        key, _, value = line.partition("=")
                        os.environ.setdefault(key.strip(), value.strip())

        return cls(
            model_path=os.getenv("MODEL_PATH", str(Path.home() / ".llm-server/models/Meta-Llama-3.1-8B-Instruct-4bit")),
            api_port=int(os.getenv("API_PORT", "8080")),
            max_tokens=int(os.getenv("MAX_TOKENS", "2048")),
            context_length=int(os.getenv("CONTEXT_LENGTH", "8192")),
            log_file=os.getenv("LOG_FILE", str(Path.home() / "Library/Logs/llm-server.log")),
        )


################################################################################
# Request/Response Models (OpenAI-compatible)
################################################################################

class Message(BaseModel):
    role: str = Field(..., description="Message role: system, user, or assistant")
    content: str = Field(..., description="Message content")


class ChatCompletionRequest(BaseModel):
    model: str = Field(default="llama", description="Model identifier")
    messages: List[Message] = Field(..., description="List of messages in the conversation")
    temperature: float = Field(default=0.7, ge=0.0, le=2.0, description="Sampling temperature")
    top_p: float = Field(default=0.9, ge=0.0, le=1.0, description="Nucleus sampling parameter")
    max_tokens: Optional[int] = Field(default=None, description="Maximum tokens to generate")
    stream: bool = Field(default=False, description="Enable streaming responses")


class ChatCompletionResponse(BaseModel):
    id: str
    object: str = "chat.completion"
    created: int
    model: str
    choices: List[Dict[str, Any]]
    usage: Dict[str, int]


################################################################################
# Logging Setup
################################################################################

class ColoredFormatter(logging.Formatter):
    """Colored log formatter for console output"""

    COLORS = {
        'DEBUG': '\033[36m',    # Cyan
        'INFO': '\033[32m',     # Green
        'WARNING': '\033[33m',  # Yellow
        'ERROR': '\033[31m',    # Red
        'CRITICAL': '\033[35m', # Magenta
    }
    RESET = '\033[0m'

    def format(self, record):
        log_color = self.COLORS.get(record.levelname, self.RESET)
        record.levelname = f"{log_color}{record.levelname:8s}{self.RESET}"
        return super().format(record)


def setup_logging(config: ServerConfig):
    """Configure structured logging with timestamps and colors"""
    # Ensure log directory exists
    log_path = Path(config.log_file)
    log_path.parent.mkdir(parents=True, exist_ok=True)

    # Root logger
    logger = logging.getLogger()
    logger.setLevel(logging.INFO)

    # File handler (JSON format)
    file_handler = logging.FileHandler(config.log_file)
    file_handler.setLevel(logging.INFO)
    file_formatter = logging.Formatter(
        '{"timestamp": "%(asctime)s", "level": "%(levelname)s", "message": "%(message)s"}',
        datefmt='%Y-%m-%d %H:%M:%S'
    )
    file_handler.setFormatter(file_formatter)
    logger.addHandler(file_handler)

    # Console handler (colored)
    console_handler = logging.StreamHandler(sys.stdout)
    console_handler.setLevel(logging.INFO)
    console_formatter = ColoredFormatter(
        '%(asctime)s [%(levelname)s] %(message)s',
        datefmt='%Y-%m-%d %H:%M:%S'
    )
    console_handler.setFormatter(console_formatter)
    logger.addHandler(console_handler)

    return logger


################################################################################
# Model Manager
################################################################################

class ModelManager:
    """Manages MLX model loading and inference"""

    def __init__(self, config: ServerConfig):
        self.config = config
        self.model = None
        self.tokenizer = None
        self.logger = logging.getLogger(__name__)

    def load_model(self):
        """Load MLX model and tokenizer"""
        self.logger.info(f"Loading model from: {self.config.model_path}")

        try:
            self.model, self.tokenizer = load(self.config.model_path)
            self.logger.info("Model loaded successfully")
        except Exception as e:
            self.logger.error(f"Failed to load model: {e}")
            raise

    def format_chat_prompt(self, messages: List[Message]) -> str:
        """Format messages into Llama 3.1 chat format"""
        formatted = ""

        for msg in messages:
            role = msg.role
            content = msg.content

            if role == "system":
                formatted += f"<|start_header_id|>system<|end_header_id|>\n\n{content}<|eot_id|>"
            elif role == "user":
                formatted += f"<|start_header_id|>user<|end_header_id|>\n\n{content}<|eot_id|>"
            elif role == "assistant":
                formatted += f"<|start_header_id|>assistant<|end_header_id|>\n\n{content}<|eot_id|>"

        # Add assistant header for response
        formatted += "<|start_header_id|>assistant<|end_header_id|>\n\n"

        return formatted

    def generate_streaming(
        self,
        prompt: str,
        max_tokens: int,
        temperature: float,
        top_p: float
    ) -> AsyncIterator[str]:
        """Generate streaming response"""
        try:
            # Create sampler with temperature and top_p settings
            sampler = make_sampler(temp=temperature, top_p=top_p)

            response_text = ""
            for response in stream_generate(
                model=self.model,
                tokenizer=self.tokenizer,
                prompt=prompt,
                max_tokens=max_tokens,
                sampler=sampler,
            ):
                # stream_generate yields GenerationResponse objects, get the text
                response_text = response.text
                yield response.text

        except Exception as e:
            self.logger.error(f"Generation error: {e}")
            raise

    def count_tokens(self, text: str) -> int:
        """Count tokens in text"""
        try:
            tokens = self.tokenizer.encode(text)
            return len(tokens)
        except Exception:
            # Approximate if tokenizer fails
            return len(text.split())


################################################################################
# FastAPI Application
################################################################################

# Global state
config = ServerConfig.from_env()
model_manager: Optional[ModelManager] = None
logger: Optional[logging.Logger] = None


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Application lifespan manager"""
    global model_manager, logger

    # Startup
    logger = setup_logging(config)
    logger.info("=" * 60)
    logger.info("MLX LLM Server Starting")
    logger.info("=" * 60)
    logger.info(f"Model: {config.model_path}")
    logger.info(f"Port: {config.api_port}")
    logger.info(f"Max Tokens: {config.max_tokens}")

    model_manager = ModelManager(config)
    model_manager.load_model()

    logger.info("Server ready to accept requests")

    yield

    # Shutdown
    logger.info("Server shutting down")


app = FastAPI(
    title="MLX LLM Server",
    description="OpenAI-compatible API for MLX-optimized models",
    version="1.0.0",
    lifespan=lifespan
)


################################################################################
# API Endpoints
################################################################################

@app.get("/health")
async def health_check():
    """Health check endpoint"""
    return {
        "status": "healthy",
        "model_loaded": model_manager is not None and model_manager.model is not None,
        "timestamp": datetime.utcnow().isoformat()
    }


@app.get("/v1/models")
async def list_models():
    """List available models (OpenAI-compatible)"""
    return {
        "object": "list",
        "data": [
            {
                "id": "llama",
                "object": "model",
                "created": int(datetime.utcnow().timestamp()),
                "owned_by": "mlx-community",
                "permission": [],
                "root": "llama",
                "parent": None,
            }
        ]
    }


@app.post("/v1/chat/completions")
async def chat_completions(request: ChatCompletionRequest):
    """OpenAI-compatible chat completions endpoint"""

    if not model_manager or not model_manager.model:
        raise HTTPException(status_code=503, detail="Model not loaded")

    try:
        # Format prompt
        prompt = model_manager.format_chat_prompt(request.messages)

        # Determine max tokens
        max_tokens = request.max_tokens or config.max_tokens

        # Log request
        logger.info(f"Chat request - Messages: {len(request.messages)}, Max tokens: {max_tokens}, Stream: {request.stream}")

        # Generate completion
        if request.stream:
            return StreamingResponse(
                stream_chat_response(request, prompt, max_tokens),
                media_type="text/event-stream"
            )
        else:
            return await generate_chat_response(request, prompt, max_tokens)

    except Exception as e:
        logger.error(f"Chat completion error: {e}")
        raise HTTPException(status_code=500, detail=str(e))


async def generate_chat_response(
    request: ChatCompletionRequest,
    prompt: str,
    max_tokens: int
) -> JSONResponse:
    """Generate non-streaming chat response"""

    # Generate full response by accumulating tokens
    full_response = ""
    for text in model_manager.generate_streaming(
        prompt=prompt,
        max_tokens=max_tokens,
        temperature=request.temperature,
        top_p=request.top_p
    ):
        full_response += text

    # Count tokens
    prompt_tokens = model_manager.count_tokens(prompt)
    completion_tokens = model_manager.count_tokens(full_response)

    response = {
        "id": f"chatcmpl-{datetime.utcnow().timestamp()}",
        "object": "chat.completion",
        "created": int(datetime.utcnow().timestamp()),
        "model": request.model,
        "choices": [
            {
                "index": 0,
                "message": {
                    "role": "assistant",
                    "content": full_response.strip()
                },
                "finish_reason": "stop"
            }
        ],
        "usage": {
            "prompt_tokens": prompt_tokens,
            "completion_tokens": completion_tokens,
            "total_tokens": prompt_tokens + completion_tokens
        }
    }

    logger.info(f"Generated {completion_tokens} tokens")
    return JSONResponse(content=response)


async def stream_chat_response(
    request: ChatCompletionRequest,
    prompt: str,
    max_tokens: int
) -> AsyncIterator[str]:
    """Generate streaming chat response (Server-Sent Events format)"""

    try:
        completion_id = f"chatcmpl-{datetime.utcnow().timestamp()}"
        created = int(datetime.utcnow().timestamp())
        accumulated_text = ""

        # Each text_chunk from generate_streaming is a single token
        for text_chunk in model_manager.generate_streaming(
            prompt=prompt,
            max_tokens=max_tokens,
            temperature=request.temperature,
            top_p=request.top_p
        ):
            # Accumulate for logging
            accumulated_text += text_chunk

            # Send each token as a delta
            chunk = {
                "id": completion_id,
                "object": "chat.completion.chunk",
                "created": created,
                "model": request.model,
                "choices": [
                    {
                        "index": 0,
                        "delta": {"content": text_chunk},
                        "finish_reason": None
                    }
                ]
            }

            yield f"data: {json.dumps(chunk)}\n\n"

        # Send final chunk
        final_chunk = {
            "id": completion_id,
            "object": "chat.completion.chunk",
            "created": created,
            "model": request.model,
            "choices": [
                {
                    "index": 0,
                    "delta": {},
                    "finish_reason": "stop"
                }
            ]
        }
        yield f"data: {json.dumps(final_chunk)}\n\n"
        yield "data: [DONE]\n\n"

        logger.info(f"Streaming completed - {len(accumulated_text)} chars")

    except Exception as e:
        logger.error(f"Streaming error: {e}")
        error_chunk = {
            "error": {
                "message": str(e),
                "type": "server_error"
            }
        }
        yield f"data: {json.dumps(error_chunk)}\n\n"


################################################################################
# Signal Handlers
################################################################################

def setup_signal_handlers():
    """Setup graceful shutdown on SIGTERM/SIGINT"""

    def signal_handler(signum, frame):
        logger.info(f"Received signal {signum}, shutting down gracefully...")
        sys.exit(0)

    signal.signal(signal.SIGTERM, signal_handler)
    signal.signal(signal.SIGINT, signal_handler)


################################################################################
# Main Entry Point
################################################################################

def main():
    """Main server entry point"""
    setup_signal_handlers()

    # Run server
    uvicorn.run(
        app,
        host=config.host,
        port=config.api_port,
        log_level="info",
        access_log=True
    )


if __name__ == "__main__":
    main()
