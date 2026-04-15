#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════
# HRMS Automation — Rate Limiter
# ═══════════════════════════════════════════════════════════════════════
# Enforces minimum intervals between HRMS operations to avoid
# overloading the portal or triggering anti-automation detection.
#
# Usage:
#   source ./scripts/rate-limiter.sh
#   rate_limit_wait                  # Wait before next operation
#   rate_limit_check_burst           # Check if burst limit exceeded
#   rate_limit_reset                 # Reset counters
# ═══════════════════════════════════════════════════════════════════════

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# ── Configuration ────────────────────────────────────────────────────

# Minimum interval between requests (milliseconds)
MIN_INTERVAL_MS="${RATE_LIMIT_MIN_INTERVAL_MS:-2000}"

# Maximum operations per minute (burst limit)
MAX_BURST="${RATE_LIMIT_MAX_BURST:-10}"

# Off-peak hours (24-hour format)
OFFPEAK_START="${RATE_LIMIT_OFFPEAK_START:-22:00}"
OFFPEAK_END="${RATE_LIMIT_OFFPEAK_END:-06:00}"

# State file for tracking
STATE_DIR="$PROJECT_ROOT/logs/execution"
RATE_STATE_FILE="$STATE_DIR/.rate_limiter_state"

mkdir -p "$STATE_DIR"

# ── Internal State ───────────────────────────────────────────────────

_LAST_REQUEST_TS=0
_MINUTE_COUNTER=0
_MINUTE_WINDOW_START=0

# Load state from file if it exists
_load_state() {
    if [ -f "$RATE_STATE_FILE" ]; then
        source "$RATE_STATE_FILE" 2>/dev/null || true
    fi
}

# Save state to file
_save_state() {
    cat > "$RATE_STATE_FILE" << EOF
_LAST_REQUEST_TS=$_LAST_REQUEST_TS
_MINUTE_COUNTER=$_MINUTE_COUNTER
_MINUTE_WINDOW_START=$_MINUTE_WINDOW_START
EOF
}

# Get current timestamp in milliseconds
_now_ms() {
    echo $(( $(date +%s%N) / 1000000 ))
}

# Get current hour (0-23)
_current_hour() {
    date +%H
}

# ── Core Functions ───────────────────────────────────────────────────

# Check if currently in off-peak hours
is_offpeak() {
    local HOUR=$(_current_hour)
    local START_HOUR="${OFFPEAK_START%%:*}"
    local END_HOUR="${OFFPEAK_END%%:*}"
    
    # Handle overnight range (e.g., 22:00 to 06:00)
    if [ "$START_HOUR" -gt "$END_HOUR" ]; then
        if [ "$HOUR" -ge "$START_HOUR" ] || [ "$HOUR" -lt "$END_HOUR" ]; then
            echo "true"
            return 0
        fi
    else
        if [ "$HOUR" -ge "$START_HOUR" ] && [ "$HOUR" -lt "$END_HOUR" ]; then
            echo "true"
            return 0
        fi
    fi
    
    echo "false"
    return 1
}

# Wait the minimum interval before the next operation
rate_limit_wait() {
    _load_state
    
    local NOW=$(_now_ms)
    local ELAPSED=$(( NOW - _LAST_REQUEST_TS ))
    
    # Apply different intervals for peak/off-peak
    local INTERVAL=$MIN_INTERVAL_MS
    if [ "$(is_offpeak)" = "true" ]; then
        # Slightly faster during off-peak (75% of normal interval)
        INTERVAL=$(( MIN_INTERVAL_MS * 75 / 100 ))
    fi
    
    if [ "$ELAPSED" -lt "$INTERVAL" ]; then
        local WAIT_MS=$(( INTERVAL - ELAPSED ))
        local WAIT_SEC=$(echo "scale=3; $WAIT_MS / 1000" | bc 2>/dev/null || echo "$(( WAIT_MS / 1000 )).$(( WAIT_MS % 1000 ))")
        echo "[rate-limiter] Waiting ${WAIT_SEC}s before next operation..."
        sleep "$WAIT_SEC"
    fi
    
    # Update last request timestamp
    _LAST_REQUEST_TS=$(_now_ms)
    _save_state
}

# Check if burst limit has been exceeded
rate_limit_check_burst() {
    _load_state
    
    local NOW=$(_now_ms)
    local WINDOW_DURATION_MS=60000  # 1 minute
    
    # Reset counter if window has elapsed
    if [ $(( NOW - _MINUTE_WINDOW_START )) -ge "$WINDOW_DURATION_MS" ]; then
        _MINUTE_COUNTER=0
        _MINUTE_WINDOW_START=$NOW
    fi
    
    _MINUTE_COUNTER=$(( _MINUTE_COUNTER + 1 ))
    _save_state
    
    if [ "$_MINUTE_COUNTER" -gt "$MAX_BURST" ]; then
        local REMAINING_MS=$(( WINDOW_DURATION_MS - (NOW - _MINUTE_WINDOW_START) ))
        local REMAINING_SEC=$(( REMAINING_MS / 1000 ))
        echo "[rate-limiter] ⚠️ Burst limit exceeded ($MAX_BURST ops/min). Cooling down for ${REMAINING_SEC}s..."
        sleep "$REMAINING_SEC"
        
        # Reset after cooldown
        _MINUTE_COUNTER=0
        _MINUTE_WINDOW_START=$(_now_ms)
        _save_state
        return 1
    fi
    
    return 0
}

# Combined rate limiting: wait + burst check
rate_limit() {
    rate_limit_wait
    rate_limit_check_burst
    return $?
}

# Reset all rate limiting counters
rate_limit_reset() {
    _LAST_REQUEST_TS=0
    _MINUTE_COUNTER=0
    _MINUTE_WINDOW_START=0
    _save_state
    echo "[rate-limiter] Counters reset"
}

# Get current rate limiting status
rate_limit_status() {
    _load_state
    
    local NOW=$(_now_ms)
    local ELAPSED=$(( NOW - _LAST_REQUEST_TS ))
    
    echo "═══════════════════════════════════════════"
    echo "  Rate Limiter Status"
    echo "═══════════════════════════════════════════"
    echo "  Min interval:     ${MIN_INTERVAL_MS}ms"
    echo "  Burst limit:      ${MAX_BURST}/min"
    echo "  Current count:    ${_MINUTE_COUNTER}/min"
    echo "  Last request:     ${ELAPSED}ms ago"
    echo "  Off-peak hours:   ${OFFPEAK_START} - ${OFFPEAK_END}"
    echo "  Currently:        $([ "$(is_offpeak)" = "true" ] && echo "OFF-PEAK ✓" || echo "PEAK HOURS")"
    echo "═══════════════════════════════════════════"
}

# Initialize state on load
_load_state
