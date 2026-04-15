#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════
# HRMS Automation — Environment Variable Decryption Script
# ═══════════════════════════════════════════════════════════════════════
# Decrypts .env.gpg to environment variables IN-MEMORY ONLY.
# Never writes plaintext to disk.
#
# Usage: source ./scripts/decrypt-env.sh
#        (MUST be sourced, not executed, for env vars to be available)
# ═══════════════════════════════════════════════════════════════════════

# Guard: ensure this script is sourced, not executed
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "ERROR: This script must be SOURCED, not executed."
    echo "Usage: source ${BASH_SOURCE[0]}"
    echo "   or: . ${BASH_SOURCE[0]}"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENCRYPTED_FILE="${PROJECT_ROOT}/.env.gpg"

# ── Color Output ─────────────────────────────────────────────────────
_RED='\033[0;31m'
_GREEN='\033[0;32m'
_YELLOW='\033[1;33m'
_NC='\033[0m'

_log_info() { echo -e "${_GREEN}[decrypt]${_NC} $1"; }
_log_warn() { echo -e "${_YELLOW}[decrypt]${_NC} $1"; }
_log_error() { echo -e "${_RED}[decrypt]${_NC} $1"; }

# ── Pre-flight ───────────────────────────────────────────────────────

if ! command -v gpg &> /dev/null; then
    _log_error "GPG is not installed"
    return 1
fi

if [ ! -f "$ENCRYPTED_FILE" ]; then
    _log_error "Encrypted file not found: $ENCRYPTED_FILE"
    _log_info "Run ./scripts/encrypt-env.sh first"
    return 1
fi

# ── Decrypt in Memory ────────────────────────────────────────────────

_log_info "Decrypting environment variables from $ENCRYPTED_FILE..."

# Decrypt to a variable in memory — NEVER to a temp file
_DECRYPTED_CONTENT=$(gpg --quiet --batch --decrypt "$ENCRYPTED_FILE" 2>/dev/null)

if [ $? -ne 0 ]; then
    _log_error "GPG decryption failed. Check your GPG key or passphrase."
    return 1
fi

if [ -z "$_DECRYPTED_CONTENT" ]; then
    _log_error "Decrypted content is empty"
    return 1
fi

# ── Parse and Export ─────────────────────────────────────────────────

_LOADED_COUNT=0
_SKIPPED_COUNT=0

while IFS= read -r line; do
    # Skip empty lines and comments
    [[ -z "$line" ]] && continue
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    
    # Parse KEY=VALUE (handle values with = in them)
    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
        KEY="${BASH_REMATCH[1]}"
        VALUE="${BASH_REMATCH[2]}"
        
        # Strip surrounding quotes if present
        VALUE="${VALUE#\"}"
        VALUE="${VALUE%\"}"
        VALUE="${VALUE#\'}"
        VALUE="${VALUE%\'}"
        
        # Export the variable
        export "$KEY"="$VALUE"
        _LOADED_COUNT=$((_LOADED_COUNT + 1))
    else
        _SKIPPED_COUNT=$((_SKIPPED_COUNT + 1))
    fi
done <<< "$_DECRYPTED_CONTENT"

# ── Cleanup ──────────────────────────────────────────────────────────

# Clear the decrypted content from memory
unset _DECRYPTED_CONTENT

# Clean up internal variables
unset _RED _GREEN _YELLOW _NC
unset _LOADED_COUNT_DISPLAY

_log_info "✅ Loaded $_LOADED_COUNT environment variables ($_SKIPPED_COUNT lines skipped)"

# Verify critical variables are set
_MISSING=0
for _VAR in HRMS_STAGING_URL HRMS_USERNAME HRMS_PASSWORD OLLAMA_API_KEY; do
    if [ -z "${!_VAR:-}" ]; then
        _log_warn "Critical variable not set: $_VAR"
        _MISSING=$((_MISSING + 1))
    fi
done

if [ "$_MISSING" -gt 0 ]; then
    _log_warn "$_MISSING critical variable(s) not loaded — check your .env file"
else
    _log_info "All critical variables verified ✓"
fi

# Clean up all internal vars
unset _MISSING _VAR _LOADED_COUNT _SKIPPED_COUNT
unset -f _log_info _log_warn _log_error
