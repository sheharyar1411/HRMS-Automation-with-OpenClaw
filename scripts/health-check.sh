#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════
# HRMS Automation — System Health Check & Resource Monitor
# ═══════════════════════════════════════════════════════════════════════
# Monitors CPU, RAM, and disk usage during automation operations.
# Throttles or pauses operations when resource thresholds are exceeded.
#
# Usage:
#   ./scripts/health-check.sh              # One-time check
#   ./scripts/health-check.sh --monitor    # Continuous monitoring
#   ./scripts/health-check.sh --json       # JSON output
#   source ./scripts/health-check.sh       # Source for function access
# ═══════════════════════════════════════════════════════════════════════

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# ── Thresholds ───────────────────────────────────────────────────────

RAM_WARN_PCT="${HEALTH_CHECK_RAM_WARN_PCT:-70}"
RAM_CRIT_PCT="${HEALTH_CHECK_RAM_CRIT_PCT:-85}"
CPU_WARN_PCT="${HEALTH_CHECK_CPU_WARN_PCT:-80}"
DISK_WARN_PCT="${HEALTH_CHECK_DISK_WARN_PCT:-85}"
CHECK_INTERVAL="${HEALTH_CHECK_INTERVAL_SEC:-60}"

# ── Log Directory ────────────────────────────────────────────────────

LOG_DIR="$PROJECT_ROOT/logs/execution"
HEALTH_LOG="$LOG_DIR/health_$(date -u +%Y-%m-%d).jsonl"
mkdir -p "$LOG_DIR"

# ── Color Output ─────────────────────────────────────────────────────

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

# ── Resource Measurement Functions ───────────────────────────────────

get_ram_usage() {
    # Returns: total_mb used_mb free_mb usage_percent
    if command -v free &> /dev/null; then
        free -m | awk '/^Mem:/ {printf "%d %d %d %d", $2, $3, $4+$6+$7, int($3*100/$2)}'
    elif [ -f /proc/meminfo ]; then
        local TOTAL=$(grep MemTotal /proc/meminfo | awk '{print int($2/1024)}')
        local AVAIL=$(grep MemAvailable /proc/meminfo | awk '{print int($2/1024)}')
        local USED=$((TOTAL - AVAIL))
        local PCT=$((USED * 100 / TOTAL))
        echo "$TOTAL $USED $AVAIL $PCT"
    else
        echo "0 0 0 0"
    fi
}

get_cpu_usage() {
    # Returns CPU usage percentage (averaged over 1 second)
    if command -v mpstat &> /dev/null; then
        mpstat 1 1 | awk '/Average/ {printf "%.0f", 100 - $NF}'
    elif [ -f /proc/stat ]; then
        # Sample /proc/stat twice with 1s interval
        local CPU1=($(head -1 /proc/stat | awk '{print $2,$3,$4,$5,$6,$7,$8}'))
        sleep 1
        local CPU2=($(head -1 /proc/stat | awk '{print $2,$3,$4,$5,$6,$7,$8}'))
        
        local IDLE1=${CPU1[3]}
        local IDLE2=${CPU2[3]}
        local TOTAL1=0
        local TOTAL2=0
        
        for v in "${CPU1[@]}"; do TOTAL1=$((TOTAL1 + v)); done
        for v in "${CPU2[@]}"; do TOTAL2=$((TOTAL2 + v)); done
        
        local DIFF_IDLE=$((IDLE2 - IDLE1))
        local DIFF_TOTAL=$((TOTAL2 - TOTAL1))
        
        if [ "$DIFF_TOTAL" -gt 0 ]; then
            echo $(( (DIFF_TOTAL - DIFF_IDLE) * 100 / DIFF_TOTAL ))
        else
            echo "0"
        fi
    else
        echo "0"
    fi
}

get_disk_usage() {
    # Returns: total_gb used_gb avail_gb usage_percent
    local TARGET_PATH="${1:-$PROJECT_ROOT}"
    df -BG "$TARGET_PATH" 2>/dev/null | awk 'NR==2 {
        gsub("G","");
        printf "%d %d %d %d", $2, $3, $4, int($3*100/$2)
    }' || echo "0 0 0 0"
}

get_process_count() {
    # Count chromium/browser processes (our automation)
    pgrep -c -f "chrom" 2>/dev/null || echo "0"
}

get_openclaw_memory() {
    # Memory used by OpenClaw-related processes (MB)
    ps aux 2>/dev/null | grep -i "openclaw\|chromium\|playwright" | grep -v grep | \
        awk '{sum += $6} END {printf "%.0f", sum/1024}' || echo "0"
}

# ── Health Check ─────────────────────────────────────────────────────

perform_health_check() {
    local TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    
    # Gather metrics
    read RAM_TOTAL RAM_USED RAM_FREE RAM_PCT <<< "$(get_ram_usage)"
    local CPU_PCT=$(get_cpu_usage)
    read DISK_TOTAL DISK_USED DISK_AVAIL DISK_PCT <<< "$(get_disk_usage)"
    local BROWSER_PROCS=$(get_process_count)
    local OPENCLAW_MEM=$(get_openclaw_memory)
    
    # Determine overall status
    local STATUS="HEALTHY"
    local ALERTS=()
    
    if [ "$RAM_PCT" -ge "$RAM_CRIT_PCT" ]; then
        STATUS="CRITICAL"
        ALERTS+=("RAM critically high: ${RAM_PCT}% (threshold: ${RAM_CRIT_PCT}%)")
    elif [ "$RAM_PCT" -ge "$RAM_WARN_PCT" ]; then
        STATUS="WARNING"
        ALERTS+=("RAM elevated: ${RAM_PCT}% (threshold: ${RAM_WARN_PCT}%)")
    fi
    
    if [ "$CPU_PCT" -ge "$CPU_WARN_PCT" ]; then
        [ "$STATUS" = "HEALTHY" ] && STATUS="WARNING"
        ALERTS+=("CPU elevated: ${CPU_PCT}% (threshold: ${CPU_WARN_PCT}%)")
    fi
    
    if [ "$DISK_PCT" -ge "$DISK_WARN_PCT" ]; then
        [ "$STATUS" = "HEALTHY" ] && STATUS="WARNING"
        ALERTS+=("Disk elevated: ${DISK_PCT}% (threshold: ${DISK_WARN_PCT}%)")
    fi
    
    # Build JSON output
    local ALERT_JSON="[]"
    if [ ${#ALERTS[@]} -gt 0 ]; then
        ALERT_JSON=$(printf '%s\n' "${ALERTS[@]}" | jq -R . | jq -s .)
    fi
    
    local HEALTH_JSON=$(jq -n \
        --arg ts "$TIMESTAMP" \
        --arg status "$STATUS" \
        --argjson ram_total "$RAM_TOTAL" \
        --argjson ram_used "$RAM_USED" \
        --argjson ram_free "$RAM_FREE" \
        --argjson ram_pct "$RAM_PCT" \
        --argjson cpu_pct "$CPU_PCT" \
        --argjson disk_total "$DISK_TOTAL" \
        --argjson disk_used "$DISK_USED" \
        --argjson disk_avail "$DISK_AVAIL" \
        --argjson disk_pct "$DISK_PCT" \
        --argjson browser_procs "$BROWSER_PROCS" \
        --argjson openclaw_mem "$OPENCLAW_MEM" \
        --argjson alerts "$ALERT_JSON" \
        '{
            timestamp: $ts,
            status: $status,
            resources: {
                ram: {
                    totalMB: $ram_total,
                    usedMB: $ram_used,
                    freeMB: $ram_free,
                    usagePercent: $ram_pct
                },
                cpu: {
                    usagePercent: $cpu_pct
                },
                disk: {
                    totalGB: $disk_total,
                    usedGB: $disk_used,
                    availableGB: $disk_avail,
                    usagePercent: $disk_pct
                }
            },
            automation: {
                browserProcesses: $browser_procs,
                openclawMemoryMB: $openclaw_mem
            },
            alerts: $alerts
        }')
    
    # Log to health log file
    echo "$HEALTH_JSON" >> "$HEALTH_LOG"
    
    # Output based on format
    if [ "${1:-}" = "--json" ]; then
        echo "$HEALTH_JSON"
    else
        _print_health_report "$STATUS" "$RAM_TOTAL" "$RAM_USED" "$RAM_PCT" \
            "$CPU_PCT" "$DISK_TOTAL" "$DISK_USED" "$DISK_PCT" \
            "$BROWSER_PROCS" "$OPENCLAW_MEM" "${ALERTS[@]}"
    fi
    
    # Return status code
    case "$STATUS" in
        HEALTHY)  return 0 ;;
        WARNING)  return 1 ;;
        CRITICAL) return 2 ;;
    esac
}

_print_health_report() {
    local STATUS=$1 RAM_TOTAL=$2 RAM_USED=$3 RAM_PCT=$4
    local CPU_PCT=$5 DISK_TOTAL=$6 DISK_USED=$7 DISK_PCT=$8
    local BROWSER_PROCS=$9
    shift 9
    local OPENCLAW_MEM=$1
    shift
    local ALERTS=("$@")
    
    local STATUS_COLOR=$GREEN
    local STATUS_ICON="✅"
    [ "$STATUS" = "WARNING" ] && STATUS_COLOR=$YELLOW && STATUS_ICON="⚠️"
    [ "$STATUS" = "CRITICAL" ] && STATUS_COLOR=$RED && STATUS_ICON="🚨"
    
    echo ""
    echo "═══════════════════════════════════════════════════════════"
    echo -e "  System Health Check    ${STATUS_COLOR}${STATUS_ICON} ${STATUS}${NC}"
    echo "  $(date -u +"%Y-%m-%d %H:%M:%S UTC")"
    echo "═══════════════════════════════════════════════════════════"
    echo ""
    
    # RAM gauge
    local RAM_BAR=$(printf '%.0s█' $(seq 1 $((RAM_PCT / 5))) 2>/dev/null)
    local RAM_EMPTY=$(printf '%.0s░' $(seq 1 $((20 - RAM_PCT / 5))) 2>/dev/null)
    echo -e "  RAM:    [${STATUS_COLOR}${RAM_BAR}${NC}${RAM_EMPTY}] ${RAM_PCT}%  (${RAM_USED}MB / ${RAM_TOTAL}MB)"
    
    # CPU gauge
    local CPU_BAR=$(printf '%.0s█' $(seq 1 $((CPU_PCT / 5))) 2>/dev/null)
    local CPU_EMPTY=$(printf '%.0s░' $(seq 1 $((20 - CPU_PCT / 5))) 2>/dev/null)
    echo -e "  CPU:    [${GREEN}${CPU_BAR}${NC}${CPU_EMPTY}] ${CPU_PCT}%"
    
    # Disk gauge
    local DISK_BAR=$(printf '%.0s█' $(seq 1 $((DISK_PCT / 5))) 2>/dev/null)
    local DISK_EMPTY=$(printf '%.0s░' $(seq 1 $((20 - DISK_PCT / 5))) 2>/dev/null)
    echo -e "  Disk:   [${GREEN}${DISK_BAR}${NC}${DISK_EMPTY}] ${DISK_PCT}%  (${DISK_USED}GB / ${DISK_TOTAL}GB)"
    
    echo ""
    echo "  Browser processes:     ${BROWSER_PROCS}"
    echo "  OpenClaw memory:       ${OPENCLAW_MEM}MB"
    echo ""
    
    if [ ${#ALERTS[@]} -gt 0 ]; then
        echo -e "  ${RED}Alerts:${NC}"
        for alert in "${ALERTS[@]}"; do
            echo -e "    ${YELLOW}⚠ ${alert}${NC}"
        done
        echo ""
    fi
    
    echo "═══════════════════════════════════════════════════════════"
}

# ── Actionable Functions ─────────────────────────────────────────────

# Check if it's safe to continue automation
should_continue_automation() {
    perform_health_check --json > /dev/null 2>&1
    local EXIT_CODE=$?
    
    case $EXIT_CODE in
        0) echo "true"; return 0 ;;  # Healthy
        1) echo "true"; return 0 ;;  # Warning — continue with caution
        2) echo "false"; return 1 ;; # Critical — halt
    esac
}

# Wait until resources are below thresholds
wait_for_resources() {
    local MAX_WAIT="${1:-300}"  # Max wait in seconds (default 5 min)
    local ELAPSED=0
    
    while [ "$ELAPSED" -lt "$MAX_WAIT" ]; do
        if [ "$(should_continue_automation)" = "true" ]; then
            return 0
        fi
        
        echo "[health-check] Resources exceed threshold. Waiting... (${ELAPSED}s / ${MAX_WAIT}s)"
        sleep 10
        ELAPSED=$((ELAPSED + 10))
    done
    
    echo "[health-check] ❌ Resources did not recover within ${MAX_WAIT}s"
    return 1
}

# ── Continuous Monitoring Mode ───────────────────────────────────────

continuous_monitor() {
    echo "[health-check] Starting continuous monitoring (interval: ${CHECK_INTERVAL}s)"
    echo "[health-check] Press Ctrl+C to stop"
    echo ""
    
    while true; do
        perform_health_check
        sleep "$CHECK_INTERVAL"
    done
}

# ── Entry Point ──────────────────────────────────────────────────────

# Only run if executed directly (not sourced)
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-}" in
        --monitor)   continuous_monitor ;;
        --json)      perform_health_check --json ;;
        --check)     should_continue_automation ;;
        --wait)      wait_for_resources "${2:-300}" ;;
        --help|-h)
            echo "Usage: $0 [option]"
            echo ""
            echo "Options:"
            echo "  (none)      One-time health check with visual report"
            echo "  --json      Output health check as JSON"
            echo "  --monitor   Continuous monitoring mode"
            echo "  --check     Check if automation should continue (true/false)"
            echo "  --wait [s]  Wait until resources are below thresholds (max seconds)"
            echo "  --help      Show this help"
            ;;
        *)           perform_health_check ;;
    esac
fi
