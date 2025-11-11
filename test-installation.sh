#!/bin/bash

################################################################################
# Installation Test Script
#
# Purpose: Verify that the LLM server installation is working correctly
# Usage: bash test-installation.sh
################################################################################

set -euo pipefail

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m'

readonly API_PORT=8080
readonly WEBUI_PORT=3000

print_test() {
    echo -e "${BLUE}Testing:${NC} $1"
}

print_pass() {
    echo -e "${GREEN}✓ PASS:${NC} $1"
}

print_fail() {
    echo -e "${RED}✗ FAIL:${NC} $1"
}

print_warn() {
    echo -e "${YELLOW}⚠ WARN:${NC} $1"
}

# Track test results
TESTS_PASSED=0
TESTS_FAILED=0

run_test() {
    local test_name=$1
    local test_command=$2

    print_test "$test_name"

    if eval "$test_command" > /dev/null 2>&1; then
        print_pass "$test_name"
        TESTS_PASSED=$((TESTS_PASSED + 1))
        return 0
    else
        print_fail "$test_name"
        TESTS_FAILED=$((TESTS_FAILED + 1))
        return 1
    fi
}

echo ""
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  LLM Server Installation Test${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

# Test 1: Check if launchd service is loaded
print_test "MLX server launchd service"
if launchctl list | grep -q "com.llm.server"; then
    print_pass "launchd service is loaded"
    TESTS_PASSED=$((TESTS_PASSED + 1))
else
    print_fail "launchd service not found"
    TESTS_FAILED=$((TESTS_FAILED + 1))
fi

# Test 2: Check if API is responding
print_test "MLX server API health check"
if curl -s -f "http://localhost:$API_PORT/health" > /dev/null 2>&1; then
    print_pass "API health check responding"
    TESTS_PASSED=$((TESTS_PASSED + 1))
else
    print_fail "API health check not responding"
    TESTS_FAILED=$((TESTS_FAILED + 1))
fi

# Test 3: Check if models endpoint works
print_test "MLX server models endpoint"
if curl -s -f "http://localhost:$API_PORT/v1/models" > /dev/null 2>&1; then
    print_pass "Models endpoint responding"
    TESTS_PASSED=$((TESTS_PASSED + 1))
else
    print_fail "Models endpoint not responding"
    TESTS_FAILED=$((TESTS_FAILED + 1))
fi

# Test 4: Check if Docker container is running
print_test "Open WebUI Docker container"
if docker ps | grep -q "open-webui"; then
    print_pass "Docker container is running"
    TESTS_PASSED=$((TESTS_PASSED + 1))
else
    print_fail "Docker container not running"
    TESTS_FAILED=$((TESTS_FAILED + 1))
fi

# Test 5: Check if WebUI is accessible
print_test "Open WebUI accessibility"
if curl -s -f "http://localhost:$WEBUI_PORT" > /dev/null 2>&1; then
    print_pass "WebUI is accessible"
    TESTS_PASSED=$((TESTS_PASSED + 1))
else
    print_warn "WebUI not responding (may still be starting)"
fi

# Test 6: Test actual chat completion
print_test "Chat completion API (this may take a few seconds)"
RESPONSE=$(curl -s -f "http://localhost:$API_PORT/v1/chat/completions" \
    -H "Content-Type: application/json" \
    -d '{
        "model": "llama",
        "messages": [{"role": "user", "content": "Say only the word hello"}],
        "max_tokens": 10
    }' 2>&1)

if echo "$RESPONSE" | grep -q '"choices"'; then
    print_pass "Chat completion working"
    TESTS_PASSED=$((TESTS_PASSED + 1))

    # Extract and show the response
    CONTENT=$(echo "$RESPONSE" | python3 -c "import sys, json; print(json.load(sys.stdin)['choices'][0]['message']['content'])" 2>/dev/null || echo "")
    if [ -n "$CONTENT" ]; then
        echo -e "  ${GREEN}Response:${NC} $CONTENT"
    fi
else
    print_fail "Chat completion failed"
    TESTS_FAILED=$((TESTS_FAILED + 1))
    echo -e "  ${RED}Error:${NC} $RESPONSE"
fi

# Test 7: Check file structure
print_test "Installation file structure"
ALL_FILES_EXIST=true

if [ ! -d "$HOME/.llm-server" ]; then
    print_fail "Install directory missing: ~/.llm-server"
    ALL_FILES_EXIST=false
fi

if [ ! -d "$HOME/.llm-server-env" ]; then
    print_fail "Virtual environment missing: ~/.llm-server-env"
    ALL_FILES_EXIST=false
fi

if [ ! -f "$HOME/.llm-server/server.py" ]; then
    print_fail "Server script missing: ~/.llm-server/server.py"
    ALL_FILES_EXIST=false
fi

if [ ! -f "$HOME/Library/LaunchAgents/com.llm.server.plist" ]; then
    print_fail "launchd plist missing"
    ALL_FILES_EXIST=false
fi

if [ "$ALL_FILES_EXIST" = true ]; then
    print_pass "All required files present"
    TESTS_PASSED=$((TESTS_PASSED + 1))
else
    TESTS_FAILED=$((TESTS_FAILED + 1))
fi

# Test 8: Check model files
print_test "Model files"
MODEL_DIR="$HOME/.llm-server/models/Meta-Llama-3.1-8B-Instruct-4bit"
if [ -d "$MODEL_DIR" ] && [ -f "$MODEL_DIR/config.json" ]; then
    print_pass "Model files present"
    TESTS_PASSED=$((TESTS_PASSED + 1))

    # Show model size
    MODEL_SIZE=$(du -sh "$MODEL_DIR" | cut -f1)
    echo -e "  ${BLUE}Model size:${NC} $MODEL_SIZE"
else
    print_fail "Model files missing or incomplete"
    TESTS_FAILED=$((TESTS_FAILED + 1))
fi

# Test 9: Check logs
print_test "Log file"
if [ -f "$HOME/Library/Logs/llm-server.log" ]; then
    print_pass "Log file exists"
    TESTS_PASSED=$((TESTS_PASSED + 1))

    # Show last few log lines
    echo -e "${BLUE}Recent logs:${NC}"
    tail -3 "$HOME/Library/Logs/llm-server.log" | sed 's/^/  /'
else
    print_warn "Log file not found (may not have been created yet)"
fi

# Summary
echo ""
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  Test Summary${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""
echo -e "Tests passed: ${GREEN}$TESTS_PASSED${NC}"
echo -e "Tests failed: ${RED}$TESTS_FAILED${NC}"
echo ""

if [ $TESTS_FAILED -eq 0 ]; then
    echo -e "${GREEN}✓ All tests passed! Installation is working correctly.${NC}"
    echo ""
    echo -e "${BLUE}Next steps:${NC}"
    echo "1. Open browser to: http://localhost:$WEBUI_PORT"
    echo "2. Start chatting with your local LLM!"
    echo ""
    echo -e "${BLUE}Useful commands:${NC}"
    echo "  make logs       - View server logs"
    echo "  make status     - Check service status"
    echo "  make test       - Run API tests"
    echo ""
    exit 0
else
    echo -e "${RED}✗ Some tests failed. Please check the errors above.${NC}"
    echo ""
    echo -e "${BLUE}Troubleshooting:${NC}"
    echo "1. Check logs: tail -f ~/Library/Logs/llm-server.log"
    echo "2. Verify services: make status"
    echo "3. Restart services: make restart"
    echo "4. See README.md for more help"
    echo ""
    exit 1
fi
