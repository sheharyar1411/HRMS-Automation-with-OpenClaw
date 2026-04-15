#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════
# HRMS Audit Logger — Sourceable Helper
# ═══════════════════════════════════════════════════════════════════════
# Source this script in other skills/scripts to get audit logging functions.
#
# Usage: source "$HOME/.openclaw/workspace/hrms-automation/skills/hrms-audit-logger/audit.sh"
#        log_audit "MODULE" "ACTION" "STATUS" "Details message" '{"key":"value"}'
# ═══════════════════════════════════════════════════════════════════════

LOG_BASE="${LOG_BASE:-$HOME/.openclaw/workspace/hrms-automation/logs}"
AUDIT_DIR="$LOG_BASE/audit"
ERROR_DIR="$LOG_BASE/errors"
EXEC_DIR="$LOG_BASE/execution"

mkdir -p "$AUDIT_DIR" "$ERROR_DIR" "$EXEC_DIR"

# ── ID Generation ────────────────────────────────────────────────────

_audit_generate_id() {
    local TIMESTAMP=$(date -u +"%Y%m%d-%H%M%S")
    local RANDOM_SUFFIX=""
    if command -v openssl &> /dev/null; then
        RANDOM_SUFFIX=$(openssl rand -hex 3)
    else
        RANDOM_SUFFIX=$(printf '%06x' $((RANDOM * RANDOM)))
    fi
    echo "AUD-${TIMESTAMP}-${RANDOM_SUFFIX}"
}

# ── Data Hashing ─────────────────────────────────────────────────────

_audit_hash_data() {
    local DATA="$1"
    if command -v sha256sum &> /dev/null; then
        echo -n "$DATA" | sha256sum | cut -d' ' -f1
    elif command -v shasum &> /dev/null; then
        echo -n "$DATA" | shasum -a 256 | cut -d' ' -f1
    else
        echo "hash-unavailable"
    fi
}

# ── Core Logging Function ────────────────────────────────────────────

log_audit() {
    local MODULE="${1:-UNKNOWN}"
    local ACTION="${2:-UNKNOWN}"
    local STATUS="${3:-INFO}"
    local DETAILS="${4:-}"
    local METADATA="${5:-{}}"

    local TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%S.%3NZ" 2>/dev/null || date -u +"%Y-%m-%dT%H:%M:%SZ")
    local LOG_DATE=$(date -u +"%Y-%m-%d")
    local LOG_FILE="$AUDIT_DIR/${LOG_DATE}.jsonl"
    local ENTRY_ID=$(_audit_generate_id)
    local DATA_HASH=$(_audit_hash_data "$DETAILS")

    # Escape special characters in details for JSON
    local ESCAPED_DETAILS=$(echo "$DETAILS" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\t/\\t/g' | tr '\n' ' ')

    # Build JSON entry
    local ENTRY=""
    if command -v jq &> /dev/null; then
        ENTRY=$(jq -nc \
            --arg id "$ENTRY_ID" \
            --arg ts "$TIMESTAMP" \
            --arg mod "$MODULE" \
            --arg act "$ACTION" \
            --arg st "$STATUS" \
            --arg usr "${HRMS_USERNAME:-unknown}" \
            --arg det "$ESCAPED_DETAILS" \
            --arg hash "sha256:$DATA_HASH" \
            --argjson meta "$METADATA" \
            '{
                id: $id,
                timestamp: $ts,
                module: $mod,
                action: $act,
                status: $st,
                user: $usr,
                details: $det,
                dataHash: $hash,
                metadata: $meta
            }' 2>/dev/null)
    fi

    # Fallback to manual JSON if jq fails
    if [ -z "$ENTRY" ]; then
        ENTRY="{\"id\":\"$ENTRY_ID\",\"timestamp\":\"$TIMESTAMP\",\"module\":\"$MODULE\",\"action\":\"$ACTION\",\"status\":\"$STATUS\",\"user\":\"${HRMS_USERNAME:-unknown}\",\"details\":\"$ESCAPED_DETAILS\",\"dataHash\":\"sha256:$DATA_HASH\",\"metadata\":$METADATA}"
    fi

    # Append to log file
    echo "$ENTRY" >> "$LOG_FILE"

    # Duplicate errors to error directory
    if [ "$STATUS" = "ERROR" ] || [ "$STATUS" = "CRITICAL" ] || [ "$STATUS" = "BLOCKED" ]; then
        local ERROR_FILE="$ERROR_DIR/${LOG_DATE}_errors.jsonl"
        echo "$ENTRY" >> "$ERROR_FILE"
    fi

    # Print to stderr for visibility (won't interfere with stdout data)
    echo "[AUDIT] $TIMESTAMP | $MODULE | $ACTION | $STATUS" >&2

    return 0
}

# ── Convenience Wrappers ─────────────────────────────────────────────

log_audit_success() {
    log_audit "$1" "$2" "SUCCESS" "$3" "${4:-{}}"
}

log_audit_error() {
    log_audit "$1" "$2" "ERROR" "$3" "${4:-{}}"
}

log_audit_critical() {
    log_audit "$1" "$2" "CRITICAL" "$3" "${4:-{}}"
}

log_audit_info() {
    log_audit "$1" "$2" "INFO" "$3" "${4:-{}}"
}

log_audit_blocked() {
    log_audit "$1" "$2" "BLOCKED" "$3" "${4:-{}}"
}

# ── Duration Tracking ────────────────────────────────────────────────

# Call at the start of an operation — returns a start timestamp
log_audit_start() {
    local MODULE="$1"
    local ACTION="$2"
    local DETAILS="${3:-Operation started}"
    log_audit "$MODULE" "${ACTION}_STARTED" "IN_PROGRESS" "$DETAILS"
    # Return epoch nanoseconds for duration calculation
    date +%s%N
}

# Call at the end of an operation — calculates and logs duration
log_audit_end() {
    local MODULE="$1"
    local ACTION="$2"
    local STATUS="$3"
    local DETAILS="$4"
    local START_NS="$5"
    local EXTRA_META="${6:-{}}"

    local END_NS=$(date +%s%N)
    local DURATION_MS=$(( (END_NS - START_NS) / 1000000 ))

    # Merge duration into metadata
    local METADATA=""
    if command -v jq &> /dev/null; then
        METADATA=$(echo "$EXTRA_META" | jq -c --argjson dur "$DURATION_MS" '. + {duration_ms: $dur}')
    else
        METADATA="{\"duration_ms\":$DURATION_MS}"
    fi

    log_audit "$MODULE" "${ACTION}_COMPLETED" "$STATUS" "$DETAILS" "$METADATA"
}

# ── Log Encryption ───────────────────────────────────────────────────

encrypt_audit_logs() {
    local TARGET_DATE="${1:-$(date -u -d 'yesterday' +%Y-%m-%d 2>/dev/null || date -u -v-1d +%Y-%m-%d)}"
    local LOG_FILE="$AUDIT_DIR/${TARGET_DATE}.jsonl"
    local ENCRYPTED_FILE="${LOG_FILE}.gpg"

    if [ ! -f "$LOG_FILE" ]; then
        echo "[audit] No log file for $TARGET_DATE"
        return 0
    fi

    if [ -z "${GPG_RECIPIENT:-}" ]; then
        echo "[audit] GPG_RECIPIENT not set — using symmetric encryption"
        gpg --yes --batch --symmetric --cipher-algo AES256 \
            --output "$ENCRYPTED_FILE" "$LOG_FILE"
    else
        gpg --yes --batch --trust-model always \
            --encrypt --recipient "$GPG_RECIPIENT" \
            --output "$ENCRYPTED_FILE" "$LOG_FILE"
    fi

    if [ $? -eq 0 ] && [ -f "$ENCRYPTED_FILE" ]; then
        shred -u "$LOG_FILE" 2>/dev/null || rm -f "$LOG_FILE"
        echo "[audit] ✅ Encrypted: $TARGET_DATE"

        # Also encrypt error log
        local ERROR_FILE="$ERROR_DIR/${TARGET_DATE}_errors.jsonl"
        if [ -f "$ERROR_FILE" ]; then
            if [ -z "${GPG_RECIPIENT:-}" ]; then
                gpg --yes --batch --symmetric --cipher-algo AES256 \
                    --output "${ERROR_FILE}.gpg" "$ERROR_FILE"
            else
                gpg --yes --batch --trust-model always \
                    --encrypt --recipient "$GPG_RECIPIENT" \
                    --output "${ERROR_FILE}.gpg" "$ERROR_FILE"
            fi
            shred -u "$ERROR_FILE" 2>/dev/null || rm -f "$ERROR_FILE"
        fi
    else
        echo "[audit] ❌ Encryption failed for $TARGET_DATE"
        return 1
    fi
}

# ── Log Statistics ───────────────────────────────────────────────────

audit_stats() {
    local TARGET_DATE="${1:-$(date -u +%Y-%m-%d)}"
    local LOG_FILE="$AUDIT_DIR/${TARGET_DATE}.jsonl"

    if [ ! -f "$LOG_FILE" ]; then
        echo "[audit] No log file for $TARGET_DATE"
        return 0
    fi

    local TOTAL=$(wc -l < "$LOG_FILE")
    local SUCCESS=$(grep -c '"SUCCESS"' "$LOG_FILE" 2>/dev/null || echo 0)
    local ERRORS=$(grep -c '"ERROR"' "$LOG_FILE" 2>/dev/null || echo 0)
    local CRITICAL=$(grep -c '"CRITICAL"' "$LOG_FILE" 2>/dev/null || echo 0)
    local BLOCKED=$(grep -c '"BLOCKED"' "$LOG_FILE" 2>/dev/null || echo 0)

    echo "═══════════════════════════════════════════"
    echo "  Audit Log Statistics — $TARGET_DATE"
    echo "═══════════════════════════════════════════"
    echo "  Total entries:    $TOTAL"
    echo "  Successful:       $SUCCESS"
    echo "  Errors:           $ERRORS"
    echo "  Critical:         $CRITICAL"
    echo "  Blocked:          $BLOCKED"
    echo "═══════════════════════════════════════════"
}
