#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════
# HRMS Automation — Deployment Script
# ═══════════════════════════════════════════════════════════════════════
# Deploys the HRMS automation framework to the OpenClaw environment.
# Sets up directories, installs dependencies, validates configuration,
# and registers skills with OpenClaw.
#
# Usage: ./deploy.sh [--check | --install | --uninstall | --update]
# ═══════════════════════════════════════════════════════════════════════

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPENCLAW_DIR="$HOME/.openclaw"
SKILLS_DIR="$OPENCLAW_DIR/skills"
WORKSPACE_DIR="$OPENCLAW_DIR/workspace/hrms-automation"

# ── Color Output ─────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

log_info()    { echo -e "${GREEN}[✓]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[!]${NC} $1"; }
log_error()   { echo -e "${RED}[✗]${NC} $1"; }
log_section() { echo -e "\n${CYAN}${BOLD}═══ $1 ═══${NC}"; }

# ── Banner ───────────────────────────────────────────────────────────

show_banner() {
    echo -e "${CYAN}"
    echo "╔═══════════════════════════════════════════════════════════╗"
    echo "║                                                         ║"
    echo "║   HRMS Portal Automation Framework                      ║"
    echo "║   OpenClaw Skills Deployment                            ║"
    echo "║                                                         ║"
    echo "║   Target: ASP.NET MVC 4.5 HRMS (Staging)               ║"
    echo "║   Skills: Auth, Onboarding, Leave, Payroll, Attendance  ║"
    echo "║                                                         ║"
    echo "╚═══════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
}

# ── Dependency Checks ────────────────────────────────────────────────

check_dependencies() {
    log_section "Checking Dependencies"

    local MISSING=0
    local DEPS=(
        "openclaw:OpenClaw CLI"
        "gpg:GnuPG (for credential encryption)"
        "jq:jq (for JSON processing)"
        "python3:Python 3 (for data validation)"
        "curl:cURL (for HTTP requests)"
        "openssl:OpenSSL (for hashing)"
        "bc:bc (for math in rate limiter)"
    )

    for dep_entry in "${DEPS[@]}"; do
        local CMD="${dep_entry%%:*}"
        local NAME="${dep_entry##*:}"

        if command -v "$CMD" &> /dev/null; then
            local VERSION=$($CMD --version 2>&1 | head -1 || echo "unknown")
            log_info "$NAME — installed ($VERSION)"
        else
            log_error "$NAME — NOT FOUND"
            MISSING=$((MISSING + 1))
        fi
    done

    # Check Python jsonschema module
    if command -v python3 &> /dev/null; then
        if python3 -c "import jsonschema" 2>/dev/null; then
            log_info "Python jsonschema module — installed"
        else
            log_warn "Python jsonschema module — not installed (fallback validation will be used)"
            echo -e "       Install with: ${BOLD}pip3 install jsonschema${NC}"
        fi
    fi

    # Check for Chromium/Chrome
    if command -v chromium &> /dev/null || command -v chromium-browser &> /dev/null || command -v google-chrome &> /dev/null; then
        log_info "Chromium/Chrome — installed"
    else
        log_error "Chromium/Chrome — NOT FOUND (required for browser automation)"
        MISSING=$((MISSING + 1))
    fi

    echo ""
    if [ "$MISSING" -gt 0 ]; then
        log_error "$MISSING required dependency/dependencies missing"
        echo -e "  Install missing dependencies before proceeding."
        echo -e "  On Ubuntu/Debian:"
        echo -e "    ${BOLD}sudo apt-get install gnupg jq python3 python3-pip curl openssl bc chromium-browser${NC}"
        echo -e "    ${BOLD}pip3 install jsonschema${NC}"
        return 1
    else
        log_info "All dependencies satisfied ✓"
        return 0
    fi
}

# ── OpenClaw Environment Check ───────────────────────────────────────

check_openclaw() {
    log_section "Checking OpenClaw Environment"

    if [ ! -d "$OPENCLAW_DIR" ]; then
        log_error "OpenClaw directory not found: $OPENCLAW_DIR"
        log_info "Install OpenClaw first — see https://openclaw.ai/docs/install"
        return 1
    fi
    log_info "OpenClaw directory exists: $OPENCLAW_DIR"

    if [ ! -d "$SKILLS_DIR" ]; then
        log_warn "Skills directory not found — will create: $SKILLS_DIR"
        mkdir -p "$SKILLS_DIR"
    fi
    log_info "Skills directory: $SKILLS_DIR"

    # Check if OpenClaw gateway is running
    if command -v openclaw &> /dev/null; then
        if openclaw status &> /dev/null; then
            log_info "OpenClaw gateway — running"
        else
            log_warn "OpenClaw gateway — not running (start with: openclaw gateway start)"
        fi
    fi

    return 0
}

# ── Install ──────────────────────────────────────────────────────────

install() {
    log_section "Installing HRMS Automation Framework"

    # 1. Create workspace directories
    echo ""
    log_info "Creating workspace directories..."
    local DIRS=(
        "$WORKSPACE_DIR/logs/audit"
        "$WORKSPACE_DIR/logs/execution"
        "$WORKSPACE_DIR/logs/errors"
        "$WORKSPACE_DIR/reports/compliance"
        "$WORKSPACE_DIR/reports/performance"
        "$WORKSPACE_DIR/data/schemas"
        "$WORKSPACE_DIR/data/calendars"
        "$WORKSPACE_DIR/data/templates"
        "$WORKSPACE_DIR/config"
        "$WORKSPACE_DIR/scripts"
    )

    for dir in "${DIRS[@]}"; do
        mkdir -p "$dir"
        log_info "  Created: $dir"
    done

    # 2. Copy skills to OpenClaw skills directory
    echo ""
    log_info "Installing OpenClaw skills..."
    local SKILLS=(
        "hrms-auth"
        "hrms-validator"
        "hrms-onboarding"
        "hrms-leave"
        "hrms-payroll"
        "hrms-attendance"
        "hrms-audit-logger"
    )

    for skill in "${SKILLS[@]}"; do
        local SRC="$SCRIPT_DIR/skills/$skill"
        local DST="$SKILLS_DIR/$skill"

        if [ -d "$SRC" ]; then
            # Remove existing and copy fresh
            rm -rf "$DST"
            cp -r "$SRC" "$DST"
            log_info "  Installed skill: $skill"
        else
            log_warn "  Skill source not found: $SRC"
        fi
    done

    # 3. Copy configuration files
    echo ""
    log_info "Copying configuration files..."

    cp -f "$SCRIPT_DIR/config/selectors.json" "$WORKSPACE_DIR/config/"
    cp -f "$SCRIPT_DIR/config/urls.json" "$WORKSPACE_DIR/config/"
    cp -f "$SCRIPT_DIR/config/policies.json" "$WORKSPACE_DIR/config/"
    log_info "  Copied: selectors.json, urls.json, policies.json"

    # 4. Copy data files
    echo ""
    log_info "Copying data schemas and calendars..."

    cp -f "$SCRIPT_DIR/data/schemas/"*.json "$WORKSPACE_DIR/data/schemas/" 2>/dev/null || true
    cp -f "$SCRIPT_DIR/data/calendars/"*.json "$WORKSPACE_DIR/data/calendars/" 2>/dev/null || true
    log_info "  Copied schemas and calendar data"

    # 5. Copy scripts
    echo ""
    log_info "Installing operational scripts..."

    cp -f "$SCRIPT_DIR/scripts/"*.sh "$WORKSPACE_DIR/scripts/"
    chmod +x "$WORKSPACE_DIR/scripts/"*.sh
    log_info "  Copied and set executable: encrypt-env.sh, decrypt-env.sh, rate-limiter.sh, health-check.sh"

    # 6. Copy OpenClaw config (backup existing first)
    echo ""
    log_info "Configuring OpenClaw..."

    if [ -f "$OPENCLAW_DIR/openclaw.json" ]; then
        local BACKUP="$OPENCLAW_DIR/openclaw.json.bak.$(date +%Y%m%d%H%M%S)"
        cp "$OPENCLAW_DIR/openclaw.json" "$BACKUP"
        log_warn "  Existing config backed up: $BACKUP"
    fi
    cp -f "$SCRIPT_DIR/openclaw.json" "$OPENCLAW_DIR/openclaw.json"
    log_info "  Installed: openclaw.json"

    # 7. Handle .env
    echo ""
    if [ ! -f "$WORKSPACE_DIR/.env.gpg" ] && [ ! -f "$WORKSPACE_DIR/.env" ]; then
        cp "$SCRIPT_DIR/.env.example" "$WORKSPACE_DIR/.env"
        log_warn "  Copied .env.example → .env (EDIT THIS FILE with your credentials)"
        log_warn "  Then encrypt with: $WORKSPACE_DIR/scripts/encrypt-env.sh $WORKSPACE_DIR/.env"
    else
        log_info "  Environment file already exists — skipping"
    fi

    # 8. Set permissions
    echo ""
    log_info "Setting file permissions..."
    chmod 700 "$WORKSPACE_DIR/logs" "$WORKSPACE_DIR/reports"
    chmod 600 "$WORKSPACE_DIR/config/"*.json
    find "$WORKSPACE_DIR" -name "*.gpg" -exec chmod 600 {} \; 2>/dev/null || true
    log_info "  Permissions hardened ✓"

    # 9. Validate installation
    echo ""
    validate_installation

    log_section "Installation Complete"

    echo ""
    echo -e "${GREEN}${BOLD}Next steps:${NC}"
    echo -e "  1. Edit your credentials:  ${BOLD}nano $WORKSPACE_DIR/.env${NC}"
    echo -e "  2. Update staging URL in:  ${BOLD}$WORKSPACE_DIR/config/urls.json${NC}"
    echo -e "  3. Update selectors in:    ${BOLD}$WORKSPACE_DIR/config/selectors.json${NC}"
    echo -e "  4. Encrypt credentials:    ${BOLD}$WORKSPACE_DIR/scripts/encrypt-env.sh $WORKSPACE_DIR/.env${NC}"
    echo -e "  5. Restart OpenClaw:       ${BOLD}openclaw gateway restart${NC}"
    echo -e "  6. Verify skills:          ${BOLD}openclaw skills list --eligible${NC}"
    echo -e "  7. Run dry test:           ${BOLD}DRY_RUN=true openclaw run hrms-auth${NC}"
    echo ""
}

# ── Validate Installation ────────────────────────────────────────────

validate_installation() {
    log_info "Validating installation..."

    local ERRORS=0

    # Check all skills are present
    for skill in hrms-auth hrms-validator hrms-onboarding hrms-leave hrms-payroll hrms-attendance hrms-audit-logger; do
        if [ -f "$SKILLS_DIR/$skill/SKILL.md" ]; then
            log_info "  Skill verified: $skill"
        else
            log_error "  Skill missing: $skill"
            ERRORS=$((ERRORS + 1))
        fi
    done

    # Check config files
    for config in selectors.json urls.json policies.json; do
        if [ -f "$WORKSPACE_DIR/config/$config" ]; then
            # Validate JSON syntax
            if jq empty "$WORKSPACE_DIR/config/$config" 2>/dev/null; then
                log_info "  Config valid: $config"
            else
                log_error "  Config invalid JSON: $config"
                ERRORS=$((ERRORS + 1))
            fi
        else
            log_error "  Config missing: $config"
            ERRORS=$((ERRORS + 1))
        fi
    done

    # Check schemas
    for schema in employee.schema.json leave.schema.json payroll.schema.json attendance.schema.json; do
        if [ -f "$WORKSPACE_DIR/data/schemas/$schema" ]; then
            if jq empty "$WORKSPACE_DIR/data/schemas/$schema" 2>/dev/null; then
                log_info "  Schema valid: $schema"
            else
                log_error "  Schema invalid JSON: $schema"
                ERRORS=$((ERRORS + 1))
            fi
        else
            log_error "  Schema missing: $schema"
            ERRORS=$((ERRORS + 1))
        fi
    done

    # Check scripts are executable
    for script in encrypt-env.sh decrypt-env.sh rate-limiter.sh health-check.sh; do
        if [ -x "$WORKSPACE_DIR/scripts/$script" ]; then
            log_info "  Script executable: $script"
        else
            log_warn "  Script not executable: $script"
        fi
    done

    echo ""
    if [ "$ERRORS" -eq 0 ]; then
        log_info "Validation passed — no errors ✓"
    else
        log_error "Validation found $ERRORS error(s)"
    fi

    return $ERRORS
}

# ── Uninstall ────────────────────────────────────────────────────────

uninstall() {
    log_section "Uninstalling HRMS Automation Framework"

    echo -e "${RED}${BOLD}WARNING: This will remove all HRMS skills and workspace data.${NC}"
    read -p "Are you sure? (type 'yes' to confirm): " CONFIRM

    if [ "$CONFIRM" != "yes" ]; then
        log_info "Uninstall cancelled."
        return 0
    fi

    # Remove skills
    for skill in hrms-auth hrms-validator hrms-onboarding hrms-leave hrms-payroll hrms-attendance hrms-audit-logger; do
        rm -rf "$SKILLS_DIR/$skill"
        log_info "Removed skill: $skill"
    done

    # Keep logs and reports (they may be needed for audit)
    log_warn "Logs and reports preserved at: $WORKSPACE_DIR/logs/ and $WORKSPACE_DIR/reports/"
    log_warn "Delete manually if no longer needed."

    # Remove config and scripts
    rm -rf "$WORKSPACE_DIR/config" "$WORKSPACE_DIR/scripts" "$WORKSPACE_DIR/data"
    log_info "Removed configuration, scripts, and data"

    log_section "Uninstall Complete"
    log_warn "Restart OpenClaw gateway: openclaw gateway restart"
}

# ── Update ───────────────────────────────────────────────────────────

update() {
    log_section "Updating HRMS Automation Framework"
    log_info "This preserves your .env, logs, and reports — only updates skills, config, and scripts."
    echo ""

    # Update skills
    for skill in hrms-auth hrms-validator hrms-onboarding hrms-leave hrms-payroll hrms-attendance hrms-audit-logger; do
        local SRC="$SCRIPT_DIR/skills/$skill"
        local DST="$SKILLS_DIR/$skill"
        if [ -d "$SRC" ]; then
            rm -rf "$DST"
            cp -r "$SRC" "$DST"
            log_info "Updated skill: $skill"
        fi
    done

    # Update schemas
    cp -f "$SCRIPT_DIR/data/schemas/"*.json "$WORKSPACE_DIR/data/schemas/" 2>/dev/null || true
    log_info "Updated data schemas"

    # Update scripts
    cp -f "$SCRIPT_DIR/scripts/"*.sh "$WORKSPACE_DIR/scripts/"
    chmod +x "$WORKSPACE_DIR/scripts/"*.sh
    log_info "Updated operational scripts"

    # DON'T update config — user may have customized selectors/URLs
    log_warn "Config files NOT updated (selectors.json, urls.json, policies.json)"
    log_warn "To update config, copy manually from: $SCRIPT_DIR/config/"

    validate_installation

    log_section "Update Complete"
    log_warn "Restart OpenClaw gateway: openclaw gateway restart"
}

# ── Entry Point ──────────────────────────────────────────────────────

show_banner

case "${1:-}" in
    --check)
        check_dependencies
        check_openclaw
        ;;
    --install)
        check_dependencies || { log_error "Fix dependencies first"; exit 1; }
        check_openclaw || { log_error "Fix OpenClaw setup first"; exit 1; }
        install
        ;;
    --uninstall)
        uninstall
        ;;
    --update)
        update
        ;;
    --validate)
        validate_installation
        ;;
    --help|-h)
        echo "Usage: $0 [option]"
        echo ""
        echo "Options:"
        echo "  --check       Check dependencies and OpenClaw environment"
        echo "  --install     Full installation of HRMS automation framework"
        echo "  --update      Update skills and scripts (preserves config/logs)"
        echo "  --uninstall   Remove HRMS skills and workspace (preserves logs)"
        echo "  --validate    Validate existing installation"
        echo "  --help        Show this help"
        echo ""
        echo "Quick start:"
        echo "  $0 --check      # Verify environment"
        echo "  $0 --install    # Deploy everything"
        ;;
    *)
        echo "Usage: $0 [--check | --install | --update | --uninstall | --validate | --help]"
        echo "Run '$0 --help' for details."
        ;;
esac
