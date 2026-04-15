#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════
# HRMS Automation — Environment Variable Encryption Script
# ═══════════════════════════════════════════════════════════════════════
# Encrypts the plaintext .env file to .env.gpg using GPG symmetric
# encryption, then securely deletes the plaintext file.
#
# Usage: ./encrypt-env.sh [path/to/.env]
# ═══════════════════════════════════════════════════════════════════════

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENV_FILE="${1:-$PROJECT_ROOT/.env}"
ENCRYPTED_FILE="${ENV_FILE}.gpg"

# ── Color Output ─────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ── Pre-flight Checks ───────────────────────────────────────────────

# Check GPG is installed
if ! command -v gpg &> /dev/null; then
    log_error "GPG is not installed. Install with: sudo apt-get install gnupg"
    exit 1
fi

# Check shred is available (for secure deletion)
if ! command -v shred &> /dev/null; then
    log_warn "shred not available — will use rm (less secure deletion)"
    SECURE_DELETE="rm -f"
else
    SECURE_DELETE="shred -vfzu -n 3"
fi

# Check .env file exists
if [ ! -f "$ENV_FILE" ]; then
    log_error "Environment file not found: $ENV_FILE"
    log_info "Copy .env.example to .env and fill in your values first:"
    log_info "  cp $PROJECT_ROOT/.env.example $PROJECT_ROOT/.env"
    exit 1
fi

# Check .env is not empty
if [ ! -s "$ENV_FILE" ]; then
    log_error "Environment file is empty: $ENV_FILE"
    exit 1
fi

# Warn if encrypted file already exists
if [ -f "$ENCRYPTED_FILE" ]; then
    log_warn "Encrypted file already exists: $ENCRYPTED_FILE"
    read -p "Overwrite? (y/N): " OVERWRITE
    if [ "$OVERWRITE" != "y" ] && [ "$OVERWRITE" != "Y" ]; then
        log_info "Aborted."
        exit 0
    fi
fi

# ── Validate .env Content ───────────────────────────────────────────

log_info "Validating .env file..."

# Check for required variables
REQUIRED_VARS=(
    "HRMS_STAGING_URL"
    "HRMS_USERNAME"
    "HRMS_PASSWORD"
    "OLLAMA_API_KEY"
    "OPENCLAW_AUTH_TOKEN"
    "GPG_RECIPIENT"
)

MISSING_COUNT=0
for VAR in "${REQUIRED_VARS[@]}"; do
    if ! grep -q "^${VAR}=" "$ENV_FILE"; then
        log_warn "Missing required variable: $VAR"
        MISSING_COUNT=$((MISSING_COUNT + 1))
    else
        VALUE=$(grep "^${VAR}=" "$ENV_FILE" | cut -d'=' -f2-)
        if [ -z "$VALUE" ] || echo "$VALUE" | grep -q "your_"; then
            log_warn "Variable $VAR appears to have a placeholder value"
        fi
    fi
done

if [ "$MISSING_COUNT" -gt 0 ]; then
    log_warn "$MISSING_COUNT required variable(s) missing. Continuing anyway..."
fi

# ── Encrypt ──────────────────────────────────────────────────────────

log_info "Encrypting $ENV_FILE..."

# Get GPG recipient from .env if available
GPG_RECIPIENT=$(grep "^GPG_RECIPIENT=" "$ENV_FILE" | cut -d'=' -f2- || echo "")

if [ -n "$GPG_RECIPIENT" ]; then
    # Asymmetric encryption with recipient's public key
    log_info "Using GPG recipient: $GPG_RECIPIENT"
    gpg --yes --batch --trust-model always \
        --encrypt \
        --recipient "$GPG_RECIPIENT" \
        --output "$ENCRYPTED_FILE" \
        "$ENV_FILE"
else
    # Fallback to symmetric (passphrase-based) encryption
    log_warn "No GPG_RECIPIENT found — using symmetric encryption (passphrase required)"
    gpg --yes --batch --symmetric \
        --cipher-algo AES256 \
        --output "$ENCRYPTED_FILE" \
        "$ENV_FILE"
fi

# ── Verify Encryption ───────────────────────────────────────────────

if [ ! -f "$ENCRYPTED_FILE" ]; then
    log_error "Encryption failed — encrypted file not created"
    exit 1
fi

ENCRYPTED_SIZE=$(stat --format="%s" "$ENCRYPTED_FILE" 2>/dev/null || stat -f "%z" "$ENCRYPTED_FILE")
if [ "$ENCRYPTED_SIZE" -eq 0 ]; then
    log_error "Encryption failed — encrypted file is empty"
    rm -f "$ENCRYPTED_FILE"
    exit 1
fi

log_info "Encrypted file created: $ENCRYPTED_FILE ($ENCRYPTED_SIZE bytes)"

# ── Secure Delete Plaintext ──────────────────────────────────────────

log_info "Securely deleting plaintext .env file..."
$SECURE_DELETE "$ENV_FILE"

if [ -f "$ENV_FILE" ]; then
    log_error "Failed to delete plaintext file. Please delete manually: $ENV_FILE"
    exit 1
fi

log_info "✅ Encryption complete. Plaintext file securely deleted."

# ── Set Permissions ──────────────────────────────────────────────────

chmod 600 "$ENCRYPTED_FILE"
log_info "File permissions set to 600 (owner read/write only)"

# ── Summary ──────────────────────────────────────────────────────────

echo ""
echo "═══════════════════════════════════════════════════════════"
echo "  Encryption Summary"
echo "═══════════════════════════════════════════════════════════"
echo "  Source:    $ENV_FILE (DELETED)"
echo "  Encrypted: $ENCRYPTED_FILE"
echo "  Size:      $ENCRYPTED_SIZE bytes"
echo "  Method:    $([ -n "$GPG_RECIPIENT" ] && echo "Asymmetric (GPG key: $GPG_RECIPIENT)" || echo "Symmetric (AES-256)")"
echo "  Timestamp: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
echo "═══════════════════════════════════════════════════════════"
echo ""
echo "To decrypt at runtime: source ./scripts/decrypt-env.sh"
echo ""
