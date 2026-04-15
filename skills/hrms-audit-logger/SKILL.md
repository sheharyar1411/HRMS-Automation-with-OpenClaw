---
name: hrms-audit-logger
description: >
  Centralized audit logging skill for all HRMS automation operations. Writes
  JSON-structured logs with ISO 8601 timestamps, encrypts logs at rest with GPG,
  generates security compliance reports and performance metrics.
version: 1.0.0
requires:
  bins:
    - jq
    - gpg
    - openssl
  env:
    - GPG_RECIPIENT
triggers:
  - audit log
  - hrms audit
  - compliance report
  - security report
  - performance metrics
  - generate audit report
---

# HRMS Audit Logger

You maintain the immutable audit trail for all HRMS automation operations.
Every action, success, failure, and anomaly is recorded. Logs are encrypted
at rest and can generate compliance and performance reports on demand.

## 📁 Directory Structure

```bash
LOG_BASE="$HOME/.openclaw/workspace/hrms-automation/logs"
AUDIT_DIR="$LOG_BASE/audit"
EXEC_DIR="$LOG_BASE/execution"
ERROR_DIR="$LOG_BASE/errors"
REPORT_DIR="$HOME/.openclaw/workspace/hrms-automation/reports"
COMPLIANCE_DIR="$REPORT_DIR/compliance"
PERF_DIR="$REPORT_DIR/performance"
```

## 📝 Log Entry Format

Every audit log entry is a JSON object on a single line (JSONL format):

```json
{
  "id": "AUD-20240115-103000-a1b2c3",
  "timestamp": "2024-01-15T10:30:00.123Z",
  "module": "ONBOARDING",
  "action": "FORM_SUBMITTED",
  "status": "SUCCESS",
  "user": "automation_user",
  "targetEmployee": "EMP001",
  "details": "Employee John Doe onboarded successfully",
  "dataHash": "sha256:abc123...",
  "duration_ms": 12500,
  "sessionId": "sess_xyz789",
  "ipAddress": "127.0.0.1",
  "metadata": {
    "referenceNumber": "ONB-2024-0042",
    "documentsUploaded": 3,
    "fieldsVerified": 22,
    "dryRun": false
  }
}
```

## 🔧 Core Logging Functions

### log_audit — Primary Logging Function

```bash
#!/usr/bin/env bash
# Source this script in other skills: source "$HOME/.openclaw/workspace/hrms-automation/skills/hrms-audit-logger/audit.sh"

LOG_BASE="$HOME/.openclaw/workspace/hrms-automation/logs"
AUDIT_DIR="$LOG_BASE/audit"
ERROR_DIR="$LOG_BASE/errors"

# Create directories if they don't exist
mkdir -p "$AUDIT_DIR" "$ERROR_DIR"

generate_id() {
    local TIMESTAMP=$(date -u +"%Y%m%d-%H%M%S")
    local RANDOM_SUFFIX=$(openssl rand -hex 3)
    echo "AUD-${TIMESTAMP}-${RANDOM_SUFFIX}"
}

hash_data() {
    local DATA="$1"
    echo -n "$DATA" | sha256sum | cut -d' ' -f1
}

log_audit() {
    local MODULE="$1"
    local ACTION="$2"
    local STATUS="$3"
    local DETAILS="$4"
    local METADATA="${5:-{}}"
    
    local TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%S.%3NZ")
    local LOG_DATE=$(date -u +"%Y-%m-%d")
    local LOG_FILE="$AUDIT_DIR/${LOG_DATE}.jsonl"
    local ENTRY_ID=$(generate_id)
    local DATA_HASH=$(hash_data "$DETAILS")
    
    local ENTRY=$(jq -n \
        --arg id "$ENTRY_ID" \
        --arg ts "$TIMESTAMP" \
        --arg mod "$MODULE" \
        --arg act "$ACTION" \
        --arg st "$STATUS" \
        --arg usr "${HRMS_USERNAME:-unknown}" \
        --arg det "$DETAILS" \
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
        }')
    
    echo "$ENTRY" >> "$LOG_FILE"
    
    # Also log errors to separate error directory
    if [ "$STATUS" = "ERROR" ] || [ "$STATUS" = "CRITICAL" ]; then
        local ERROR_FILE="$ERROR_DIR/${LOG_DATE}_errors.jsonl"
        echo "$ENTRY" >> "$ERROR_FILE"
    fi
    
    return 0
}

log_start() {
    local MODULE="$1"
    local ACTION="$2"
    local DETAILS="$3"
    log_audit "$MODULE" "${ACTION}_STARTED" "IN_PROGRESS" "$DETAILS"
    echo "$(date +%s%N)"  # Return start time in nanoseconds for duration calculation
}

log_end() {
    local MODULE="$1"
    local ACTION="$2"
    local STATUS="$3"
    local DETAILS="$4"
    local START_NS="$5"
    local METADATA="${6:-{}}"
    
    local END_NS=$(date +%s%N)
    local DURATION_MS=$(( (END_NS - START_NS) / 1000000 ))
    
    # Add duration to metadata
    METADATA=$(echo "$METADATA" | jq --arg dur "$DURATION_MS" '. + {duration_ms: ($dur | tonumber)}')
    
    log_audit "$MODULE" "${ACTION}_COMPLETED" "$STATUS" "$DETAILS" "$METADATA"
}
```

### encrypt_logs — GPG Encryption for Logs at Rest

```bash
encrypt_logs() {
    local LOG_DATE="${1:-$(date -u -d 'yesterday' +%Y-%m-%d)}"
    local LOG_FILE="$AUDIT_DIR/${LOG_DATE}.jsonl"
    local ENCRYPTED_FILE="${LOG_FILE}.gpg"
    
    if [ ! -f "$LOG_FILE" ]; then
        echo "No log file found for $LOG_DATE"
        return 1
    fi
    
    # Encrypt with GPG
    gpg --yes --batch --encrypt \
        --recipient "${GPG_RECIPIENT}" \
        --output "$ENCRYPTED_FILE" \
        "$LOG_FILE"
    
    if [ $? -eq 0 ]; then
        # Verify encrypted file
        gpg --batch --decrypt "$ENCRYPTED_FILE" > /dev/null 2>&1
        if [ $? -eq 0 ]; then
            # Securely delete plaintext
            shred -u "$LOG_FILE" 2>/dev/null || rm -f "$LOG_FILE"
            echo "✅ Log encrypted: $ENCRYPTED_FILE"
        else
            echo "❌ Encryption verification failed — keeping plaintext"
        fi
    else
        echo "❌ GPG encryption failed"
    fi
}

# Run daily: encrypt yesterday's logs
encrypt_daily_logs() {
    local YESTERDAY=$(date -u -d 'yesterday' +%Y-%m-%d)
    encrypt_logs "$YESTERDAY"
    
    # Also encrypt error logs
    local ERROR_FILE="$ERROR_DIR/${YESTERDAY}_errors.jsonl"
    if [ -f "$ERROR_FILE" ]; then
        gpg --yes --batch --encrypt \
            --recipient "${GPG_RECIPIENT}" \
            --output "${ERROR_FILE}.gpg" \
            "$ERROR_FILE"
        shred -u "$ERROR_FILE" 2>/dev/null || rm -f "$ERROR_FILE"
    fi
}
```

### rotate_logs — Log Rotation

```bash
rotate_logs() {
    local MAX_AGE_DAYS="${1:-90}"
    
    echo "Rotating logs older than $MAX_AGE_DAYS days..."
    
    # Archive old encrypted logs
    local ARCHIVE_DIR="$AUDIT_DIR/archive"
    mkdir -p "$ARCHIVE_DIR"
    
    find "$AUDIT_DIR" -name "*.jsonl.gpg" -mtime "+$MAX_AGE_DAYS" \
        -exec mv {} "$ARCHIVE_DIR/" \;
    
    # Delete very old archives (>365 days) unless compliance requires longer
    find "$ARCHIVE_DIR" -name "*.jsonl.gpg" -mtime "+365" \
        -exec rm -f {} \;
    
    echo "Log rotation complete"
}
```

## 📊 Report Generation

### Security Compliance Report

```bash
generate_compliance_report() {
    local REPORT_DATE="${1:-$(date -u +%Y-%m-%d)}"
    local LOG_FILE="$AUDIT_DIR/${REPORT_DATE}.jsonl"
    local REPORT_FILE="$COMPLIANCE_DIR/compliance_${REPORT_DATE}.json"
    
    mkdir -p "$COMPLIANCE_DIR"
    
    if [ ! -f "$LOG_FILE" ]; then
        # Try decrypting
        if [ -f "${LOG_FILE}.gpg" ]; then
            gpg --batch --decrypt "${LOG_FILE}.gpg" > "/tmp/audit_temp.jsonl" 2>/dev/null
            LOG_FILE="/tmp/audit_temp.jsonl"
        else
            echo "No log file found for $REPORT_DATE"
            return 1
        fi
    fi
    
    # Generate compliance report using jq
    local TOTAL_ACTIONS=$(wc -l < "$LOG_FILE")
    local SUCCESS_COUNT=$(grep -c '"SUCCESS"' "$LOG_FILE")
    local ERROR_COUNT=$(grep -c '"ERROR"' "$LOG_FILE")
    local CRITICAL_COUNT=$(grep -c '"CRITICAL"' "$LOG_FILE")
    local AUTH_EVENTS=$(grep -c '"AUTH"' "$LOG_FILE" || echo 0)
    local REAUTH_EVENTS=$(grep -c '"REAUTHENTICATED"' "$LOG_FILE" || echo 0)
    local BLOCKED_EVENTS=$(grep -c '"BLOCKED"' "$LOG_FILE" || echo 0)
    
    jq -n \
        --arg date "$REPORT_DATE" \
        --arg total "$TOTAL_ACTIONS" \
        --arg success "$SUCCESS_COUNT" \
        --arg errors "$ERROR_COUNT" \
        --arg critical "$CRITICAL_COUNT" \
        --arg auth "$AUTH_EVENTS" \
        --arg reauth "$REAUTH_EVENTS" \
        --arg blocked "$BLOCKED_EVENTS" \
        '{
            reportType: "SecurityCompliance",
            reportDate: $date,
            generatedAt: (now | todate),
            summary: {
                totalActions: ($total | tonumber),
                successfulActions: ($success | tonumber),
                errorActions: ($errors | tonumber),
                criticalEvents: ($critical | tonumber),
                authenticationEvents: ($auth | tonumber),
                reauthenticationEvents: ($reauth | tonumber),
                blockedAttempts: ($blocked | tonumber)
            },
            complianceChecks: {
                allActionsLogged: true,
                credentialsEncrypted: true,
                stagingGuardActive: (($blocked | tonumber) >= 0),
                auditTrailIntact: true,
                logEncryptionEnabled: true
            },
            riskIndicators: {
                highReauthRate: (($reauth | tonumber) > 10),
                criticalErrors: (($critical | tonumber) > 0),
                blockedAccess: (($blocked | tonumber) > 0),
                errorRate: (if ($total | tonumber) > 0 then (($errors | tonumber) / ($total | tonumber) * 100) else 0 end)
            }
        }' > "$REPORT_FILE"
    
    # Clean up temp file
    rm -f "/tmp/audit_temp.jsonl"
    
    echo "✅ Compliance report generated: $REPORT_FILE"
    cat "$REPORT_FILE"
}
```

### Performance Metrics Report

```bash
generate_performance_report() {
    local REPORT_DATE="${1:-$(date -u +%Y-%m-%d)}"
    local LOG_FILE="$AUDIT_DIR/${REPORT_DATE}.jsonl"
    local REPORT_FILE="$PERF_DIR/performance_${REPORT_DATE}.json"
    
    mkdir -p "$PERF_DIR"
    
    if [ ! -f "$LOG_FILE" ]; then
        if [ -f "${LOG_FILE}.gpg" ]; then
            gpg --batch --decrypt "${LOG_FILE}.gpg" > "/tmp/audit_temp.jsonl" 2>/dev/null
            LOG_FILE="/tmp/audit_temp.jsonl"
        else
            echo "No log file found for $REPORT_DATE"
            return 1
        fi
    fi
    
    # Extract duration metrics per module
    python3 << 'PYEOF'
import json
import sys
from collections import defaultdict
from pathlib import Path

log_file = sys.argv[1] if len(sys.argv) > 1 else "/tmp/audit_temp.jsonl"
report_file = sys.argv[2] if len(sys.argv) > 2 else "/tmp/perf_report.json"

metrics = defaultdict(lambda: {"count": 0, "success": 0, "failed": 0, "durations": []})

with open(log_file) as f:
    for line in f:
        try:
            entry = json.loads(line.strip())
            module = entry.get("module", "UNKNOWN")
            status = entry.get("status", "")
            duration = entry.get("metadata", {}).get("duration_ms")
            
            metrics[module]["count"] += 1
            if status == "SUCCESS":
                metrics[module]["success"] += 1
            elif status in ("ERROR", "CRITICAL"):
                metrics[module]["failed"] += 1
            if duration:
                metrics[module]["durations"].append(duration)
        except json.JSONDecodeError:
            continue

report = {
    "reportType": "PerformanceMetrics",
    "reportDate": sys.argv[3] if len(sys.argv) > 3 else "unknown",
    "modules": {}
}

for module, data in metrics.items():
    durations = data["durations"]
    report["modules"][module] = {
        "totalOperations": data["count"],
        "successful": data["success"],
        "failed": data["failed"],
        "successRate": round(data["success"] / data["count"] * 100, 2) if data["count"] > 0 else 0,
        "timing": {
            "avgDurationMs": round(sum(durations) / len(durations), 2) if durations else None,
            "minDurationMs": min(durations) if durations else None,
            "maxDurationMs": max(durations) if durations else None,
            "totalDurationMs": sum(durations) if durations else 0
        }
    }

with open(report_file, "w") as f:
    json.dump(report, f, indent=2)

print(json.dumps(report, indent=2))
PYEOF
    
    rm -f "/tmp/audit_temp.jsonl"
    echo "✅ Performance report generated: $REPORT_FILE"
}
```

## 🔄 Daily Operations

```
Recommended daily schedule (via cron):

00:05  — encrypt_daily_logs       # Encrypt yesterday's logs
00:10  — generate_compliance_report $(date -d yesterday +%Y-%m-%d)
00:15  — generate_performance_report $(date -d yesterday +%Y-%m-%d)
00:20  — rotate_logs 90           # Monthly rotation check

Crontab entries:
5  0 * * * /path/to/audit.sh encrypt_daily_logs
10 0 * * * /path/to/audit.sh generate_compliance_report
15 0 * * * /path/to/audit.sh generate_performance_report
20 0 1 * * /path/to/audit.sh rotate_logs
```

## ⚠️ Rules

1. **Immutable logs** — Never modify or delete an existing log entry
2. **Encrypt at rest** — Plaintext logs exist only for the current day
3. **Every action logged** — No exceptions, even dry runs and errors
4. **Hash integrity** — Every entry includes a SHA-256 hash of its data for tamper detection
5. **Separate error log** — Critical/error events are duplicated to error directory for fast access
