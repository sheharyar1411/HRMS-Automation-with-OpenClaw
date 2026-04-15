# HRMS Portal Automation Framework

> Automate ASP.NET MVC 4.5 HRMS portal interactions through OpenClaw with security-first design.

## Overview

This framework provides modular, security-hardened automation for HR operations on a staging HRMS portal. It runs as a set of OpenClaw skills that control a headless browser to perform employee onboarding, leave management, payroll processing, and attendance tracking — with full audit trails, data validation, and error recovery.

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                    OpenClaw Gateway                         │
│                  (localhost:18789)                           │
├─────────────┬──────────────────────────────────┬────────────┤
│   Channel   │           Brain (LLM)            │    Body    │
│  (Messaging)│      (Ollama Cloud API)          │  (Skills)  │
└──────┬──────┴───────────────┬──────────────────┴─────┬──────┘
       │                      │                         │
       │              ┌───────▼────────┐         ┌──────▼──────┐
       │              │  Skill Router  │         │  Headless   │
       │              └───────┬────────┘         │  Browser    │
       │                      │                  │ (Chromium)  │
       │    ┌─────────────────┼──────────────┐   └──────┬──────┘
       │    │                 │              │          │
  ┌────▼────▼──┐  ┌──────────▼──┐  ┌────────▼───┐     │
  │ hrms-auth  │  │hrms-validator│  │hrms-audit  │     │
  │ (Session)  │  │  (Schemas)   │  │ (Logging)  │     │
  └─────┬──────┘  └──────┬──────┘  └────────────┘     │
        │                │                              │
  ┌─────▼──────────────────────────────────────────────▼──┐
  │                   HRMS Skills                          │
  │  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐  │
  │  │Onboarding│ │  Leave   │ │ Payroll  │ │Attendance│  │
  │  └──────────┘ └──────────┘ └──────────┘ └──────────┘  │
  └────────────────────────┬───────────────────────────────┘
                           │
                  ┌────────▼────────┐
                  │  HRMS Staging   │
                  │  Portal (Web)   │
                  │ ASP.NET MVC 4.5 │
                  └─────────────────┘
```

## Quick Start

### 1. Prerequisites

| Requirement | Version | Purpose |
|-------------|---------|---------|
| Linux (Ubuntu/Debian) | 20.04+ | Runtime environment |
| OpenClaw | Latest | Automation framework |
| Chromium | 120+ | Headless browser |
| GPG | 2.x | Credential encryption |
| Python 3 | 3.8+ | Data validation |
| jq | 1.6+ | JSON processing |
| Ollama API Key | — | LLM access |

### 2. Install Dependencies

```bash
# System packages
sudo apt-get update
sudo apt-get install -y gnupg jq python3 python3-pip curl openssl bc chromium-browser

# Python validation library
pip3 install jsonschema
```

### 3. Deploy

```bash
# Clone/copy this project to your Linux machine
# Then run the deployment script:

chmod +x deploy.sh
./deploy.sh --check      # Verify all dependencies
./deploy.sh --install    # Deploy skills, config, and scripts
```

### 4. Configure

```bash
# 1. Edit credentials
nano ~/.openclaw/workspace/hrms-automation/.env

# 2. Update your staging URL
nano ~/.openclaw/workspace/hrms-automation/config/urls.json

# 3. Update CSS selectors for your portal
nano ~/.openclaw/workspace/hrms-automation/config/selectors.json

# 4. Encrypt credentials (deletes plaintext)
~/.openclaw/workspace/hrms-automation/scripts/encrypt-env.sh \
    ~/.openclaw/workspace/hrms-automation/.env

# 5. Restart OpenClaw
openclaw gateway restart

# 6. Verify skills are registered
openclaw skills list --eligible
```

### 5. Test (Dry Run)

```bash
# Test authentication (navigates to login, verifies selectors, does NOT submit)
DRY_RUN=true openclaw run hrms-auth

# Test data validation
echo '{"firstName":"John","lastName":"Doe","email":"john@company.com","dateOfBirth":"1990-05-15","department":"Engineering","designation":"Developer","joiningDate":"2025-01-15"}' \
    | python3 ~/.openclaw/workspace/hrms-automation/skills/hrms-validator/validate.py employee
```

## Project Structure

```
hrms-automation/
├── openclaw.json                     # OpenClaw global configuration
├── .env.example                      # Environment variable template
├── .gitignore                        # Git exclusions
├── deploy.sh                         # Deployment & management script
├── README.md                         # This file
│
├── skills/                           # OpenClaw skills (deployed to ~/.openclaw/skills/)
│   ├── hrms-auth/                    # 🔐 Authentication & session management
│   │   └── SKILL.md
│   ├── hrms-validator/               # ✅ Data validation engine
│   │   ├── SKILL.md
│   │   └── validate.py              # Standalone validation script
│   ├── hrms-onboarding/              # 👤 Employee onboarding
│   │   └── SKILL.md
│   ├── hrms-leave/                   # 📅 Leave management
│   │   └── SKILL.md
│   ├── hrms-payroll/                 # 💰 Payroll processing
│   │   └── SKILL.md
│   ├── hrms-attendance/              # ⏰ Attendance tracking
│   │   └── SKILL.md
│   └── hrms-audit-logger/            # 📊 Audit logging & reports
│       ├── SKILL.md
│       └── audit.sh                  # Sourceable audit helper
│
├── scripts/                          # Operational scripts
│   ├── encrypt-env.sh                # Encrypt .env → .env.gpg
│   ├── decrypt-env.sh                # Decrypt .env.gpg in-memory
│   ├── rate-limiter.sh               # Request rate limiting
│   └── health-check.sh               # System resource monitor
│
├── config/                           # Configuration files
│   ├── selectors.json                # CSS selector registry (per-module)
│   ├── urls.json                     # URL registry & staging guard
│   └── policies.json                 # Business rules & leave policies
│
└── data/                             # Data files
    ├── schemas/                      # JSON Schema definitions
    │   ├── employee.schema.json
    │   ├── leave.schema.json
    │   ├── payroll.schema.json
    │   └── attendance.schema.json
    └── calendars/
        └── company-calendar.json     # Holidays & blackout periods
```

## Skills Reference

### hrms-auth — Authentication & Session Management
- Secure credential decryption at runtime (GPG-encrypted env vars)
- Login with intelligent waits (element detection, not fixed delays)
- Session timeout detection via URL redirect patterns and DOM checks
- Automatic reauthentication with context preservation
- **Hard staging guard** — refuses to operate on production URLs
- CAPTCHA detection → pauses and alerts user

### hrms-validator — Data Validation Engine
- JSON Schema (Draft 7) validation for all modules
- Business rule enforcement (age checks, date ranges, policy compliance)
- Company calendar cross-referencing for leave blackout periods
- Document filename sanitization (extension whitelist, character checks)
- Fallback validation when `jsonschema` Python module is unavailable

### hrms-onboarding — Employee Onboarding
- Full form automation: personal info, employment details, compensation
- Document upload with filename validation
- Dropdown and date picker handling for ASP.NET MVC forms
- Pre-submission cross-verification (reads back all fields)
- Batch onboarding with rate limiting
- Confirmation capture (reference number, employee ID)

### hrms-leave — Leave Management
- Leave application submission with policy compliance checks
- Calendar blackout period enforcement
- Document requirement enforcement per leave type
- Leave approval/rejection processing for managers
- Leave balance tracking and verification
- Batch leave processing

### hrms-payroll — Payroll Processing
- Individual and batch payroll processing
- Payroll component verification (gross/net salary arithmetic)
- Off-peak hour preference for batch operations
- System resource monitoring during batch runs
- Pay slip generation and download
- Calculation mismatch detection (±0.01 tolerance)

### hrms-attendance — Attendance Tracking
- Check-in/check-out recording
- Bulk attendance upload (CSV or form-based)
- Attendance regularization workflow
- Anomaly detection (unreasonable hours, missing punch-out)
- Attendance reports (daily, monthly, overtime, late arrivals)

### hrms-audit-logger — Audit & Compliance
- JSONL-format logs with ISO 8601 timestamps
- SHA-256 data hashing for tamper detection
- GPG encryption of logs at rest (daily rotation)
- Security compliance report generation
- Performance metrics (execution time, success rate per module)
- Sourceable `audit.sh` helper for all skills

## Security Model

| Layer | Mechanism |
|-------|-----------|
| **Credentials** | GPG-encrypted `.env.gpg`, decrypted in-memory only |
| **Staging Guard** | URL whitelist in `urls.json`, hard block on production domains |
| **Session** | Timeout detection + auto-reauthentication (max 5 per session) |
| **Rate Limiting** | Min interval (2s), burst limit (10/min), off-peak awareness |
| **Audit Trail** | Every action logged, SHA-256 hashed, GPG-encrypted at rest |
| **File Permissions** | 600 for configs/GPG files, 700 for log directories |
| **Network** | Gateway bound to localhost only, no external exposure |
| **Validation** | All data validated against JSON Schema before portal submission |
| **CAPTCHA** | Detected and paused — alerts user, never bypassed |

## Configuration Guide

### Updating CSS Selectors

The `config/selectors.json` file contains CSS selectors for every HRMS portal element. Each selector field supports comma-separated alternatives for resilience:

```json
"usernameField": "#Username, input[name='Username'], #login-username"
```

The automation tries each selector in order until one matches. Update these to match your specific HRMS portal.

### Updating Business Policies

The `config/policies.json` file defines:
- **Leave policies**: entitlements, min/max days, advance notice, document requirements
- **Attendance policies**: shift definitions, grace periods, overtime limits
- **Payroll policies**: component structure, calculation methods
- **General policies**: file upload limits, date formats, fiscal year

### Company Calendar

Update `data/calendars/company-calendar.json` annually with:
- Public and company holidays
- Blackout periods (no-leave dates)
- Mandatory company events
- Special working days

## Operational Commands

```bash
# Health check
~/.openclaw/workspace/hrms-automation/scripts/health-check.sh             # One-time
~/.openclaw/workspace/hrms-automation/scripts/health-check.sh --monitor   # Continuous
~/.openclaw/workspace/hrms-automation/scripts/health-check.sh --json      # JSON output

# Rate limiter status
source ~/.openclaw/workspace/hrms-automation/scripts/rate-limiter.sh
rate_limit_status

# Audit log stats
source ~/.openclaw/workspace/hrms-automation/skills/hrms-audit-logger/audit.sh
audit_stats                    # Today's stats
audit_stats 2025-01-15         # Specific date

# Encrypt yesterday's logs
encrypt_audit_logs

# Data validation (standalone)
echo '<json>' | python3 ~/.openclaw/workspace/hrms-automation/skills/hrms-validator/validate.py employee
echo '<json>' | python3 ~/.openclaw/workspace/hrms-automation/skills/hrms-validator/validate.py leave
echo '<json>' | python3 ~/.openclaw/workspace/hrms-automation/skills/hrms-validator/validate.py payroll
echo '<json>' | python3 ~/.openclaw/workspace/hrms-automation/skills/hrms-validator/validate.py attendance

# Update framework (preserves config/logs)
./deploy.sh --update

# Uninstall (preserves logs for audit)
./deploy.sh --uninstall
```

## Recommended Cron Jobs

```cron
# Encrypt yesterday's audit logs at 00:05 daily
5 0 * * * source ~/.openclaw/workspace/hrms-automation/skills/hrms-audit-logger/audit.sh && encrypt_audit_logs

# Health check every 5 minutes during business hours
*/5 9-18 * * 1-5 ~/.openclaw/workspace/hrms-automation/scripts/health-check.sh --json >> ~/.openclaw/workspace/hrms-automation/logs/execution/health.jsonl
```

## Troubleshooting

| Problem | Solution |
|---------|----------|
| Skills not appearing in `openclaw skills list` | Verify SKILL.md exists in `~/.openclaw/skills/hrms-*/`. Run `openclaw gateway restart`. |
| GPG decryption failing | Check `gpg --list-keys` has your key. For symmetric encryption, ensure passphrase is available. |
| Session timeout loops | Increase `sessionTimeoutMinutes` in `urls.json`. Check if HRMS idle timeout changed. |
| Selectors not finding elements | Use browser DevTools on the staging portal to verify selectors. Update `selectors.json`. |
| High memory usage during batch operations | Reduce batch size. Adjust thresholds in `health-check.sh`. Run during off-peak hours. |
| Validation rejecting valid data | Check schema constraints (patterns, enums). Update schemas to match actual HRMS field requirements. |

## Hardware Optimization (16GB RAM / i7-8th gen)

- **Headless mode** saves ~300-500MB vs headed browser
- **Batch size 25** keeps peak memory under 2GB
- **Off-peak processing** prevents contention with other workloads
- **Health check** auto-pauses if RAM > 85%
- **Rate limiting** prevents CPU spikes from rapid navigation

## License

Internal use only. Not for distribution.
