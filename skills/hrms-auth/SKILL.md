---
name: hrms-auth
description: >
  Authenticates with the HRMS staging portal, manages sessions, detects timeouts,
  and performs automatic reauthentication. This skill is the security gateway for
  all other HRMS skills — no portal interaction happens without it.
version: 1.0.0
requires:
  bins:
    - chromium
    - gpg
    - jq
    - curl
  env:
    - HRMS_STAGING_URL
    - HRMS_COMPANY_CODE
    - HRMS_USERNAME
    - HRMS_PASSWORD
    - GPG_RECIPIENT
triggers:
  - hrms login
  - hrms authenticate
  - hrms session
  - check hrms session
  - reauthenticate hrms
---

# HRMS Authentication & Session Management

You are the authentication gateway for the HRMS staging portal. Every HRMS operation
MUST pass through you. You enforce security-first principles at all times.

## ⛔ STAGING ENVIRONMENT GUARD

**CRITICAL**: Before ANY action, verify the target URL matches the staging domain.

```bash
# Load configuration
URLS_CONFIG="$HOME/.openclaw/workspace/hrms-automation/config/urls.json"
STAGING_DOMAIN=$(jq -r '.stagingDomain' "$URLS_CONFIG")
PRODUCTION_DOMAIN=$(jq -r '.productionDomain' "$URLS_CONFIG")
ENFORCE_STAGING=$(jq -r '.enforceStaging' "$URLS_CONFIG")

if [ "$ENFORCE_STAGING" = "true" ]; then
    CURRENT_URL=$(browser_get_url)
    if echo "$CURRENT_URL" | grep -q "$PRODUCTION_DOMAIN"; then
        echo "🚫 BLOCKED: Refusing to operate on production domain: $PRODUCTION_DOMAIN"
        echo "   Current URL: $CURRENT_URL"
        echo "   Allowed domain: $STAGING_DOMAIN"
        # Log the blocked attempt
        log_audit "AUTH" "BLOCKED" "Production domain access attempted: $CURRENT_URL"
        exit 1
    fi
fi
```

## 🔐 Credential Decryption

NEVER store or display credentials in plaintext. Decrypt at runtime only.

```bash
# Source encrypted environment variables
source "$HOME/.openclaw/workspace/hrms-automation/scripts/decrypt-env.sh"

# Verify credentials are available (not empty)
if [ -z "$HRMS_COMPANY_CODE" ] || [ -z "$HRMS_USERNAME" ] || [ -z "$HRMS_PASSWORD" ]; then
    echo "❌ ERROR: HRMS credentials not available after decryption"
    log_audit "AUTH" "ERROR" "Credential decryption failed — check HRMS_COMPANY_CODE, HRMS_USERNAME, HRMS_PASSWORD"
    exit 1
fi
```

## 🔑 Login Procedure

When asked to authenticate or when another skill requests authentication:

1. **Load selectors** from the selectors registry:
   ```bash
   SELECTORS="$HOME/.openclaw/workspace/hrms-automation/config/selectors.json"
   LOGIN_URL=$(jq -r '.auth.loginUrl' "$SELECTORS")
   COMPANY_CODE_FIELD=$(jq -r '.auth.companyCodeField' "$SELECTORS")
   USERNAME_FIELD=$(jq -r '.auth.usernameField' "$SELECTORS")
   PASSWORD_FIELD=$(jq -r '.auth.passwordField' "$SELECTORS")
   SUBMIT_BUTTON=$(jq -r '.auth.submitButton' "$SELECTORS")
   ```

2. **Navigate** to the login page:
   - Open `${HRMS_STAGING_URL}${LOGIN_URL}`
   - Wait for the username field to be present (max 30 seconds)
   - If the field doesn't appear, take a screenshot and log the error

3. **Fill credentials**:
   - Click on the company code field using `{COMPANY_CODE_FIELD}` selector
   - Clear any existing text
   - Type the company code character by character (50ms delay between keystrokes to avoid detection)
   - Click on the username field using `{USERNAME_FIELD}` selector
   - Clear any existing text
   - Type the username character by character (50ms delay between keystrokes to avoid detection)
   - Click on the password field using `{PASSWORD_FIELD}` selector
   - Clear any existing text
   - Type the password character by character

4. **Submit**:
   - Click the submit button using `{SUBMIT_BUTTON}` selector
   - Wait for navigation to complete (detect URL change away from login page)
   - Maximum wait: 15 seconds

5. **Verify login success**:
   - Check that the current URL no longer contains `/Account/Login` or `/Login`
   - Check for the presence of a dashboard element or welcome message
   - If login failed, check for error messages on the page
   - Retry up to 2 times on failure (3 total attempts)

6. **Log the result**:
   ```bash
   TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
   if [ "$LOGIN_SUCCESS" = true ]; then
       log_audit "AUTH" "LOGIN_SUCCESS" "User $HRMS_USERNAME authenticated at $TIMESTAMP"
   else
       log_audit "AUTH" "LOGIN_FAILED" "Authentication failed for $HRMS_USERNAME at $TIMESTAMP after 3 attempts"
   fi
   ```

## 🕐 Session Timeout Detection

ASP.NET MVC sessions typically expire after 20 minutes of inactivity.
Detect timeout by checking for these indicators:

1. **URL redirect**: Current URL contains `/Account/Login` or `/Login`
2. **Session expired element**: Page contains `.session-expired` or `#SessionExpired`
3. **401/403 response**: Page shows unauthorized/forbidden content
4. **Login form presence**: Login form elements appear on a non-login page

```
Detection check (run before every HRMS operation):

1. Get the current page URL
2. Check if URL matches any login/session-expired patterns
3. Check if page contains session-expired CSS indicators
4. If any match → session has expired → trigger reauthentication
5. If no match → session is active → proceed with operation
```

## 🔄 Automatic Reauthentication

When session timeout is detected:

1. Log the timeout event with timestamp
2. Save the current URL (to return after re-auth)
3. Execute the full Login Procedure above
4. After successful re-auth, navigate back to the saved URL
5. Verify the page loaded correctly
6. Resume the interrupted operation

```
Reauthentication flow:
  timeout_detected → save_context → login → restore_context → continue
  
Maximum reauthentication attempts per session: 5
If exceeded, alert the user and halt all operations.
```

## 📊 Audit Logging Helper

Every auth event must be logged. Use this helper:

```bash
log_audit() {
    local MODULE="$1"
    local ACTION="$2"
    local DETAILS="$3"
    local TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    local LOG_DIR="$HOME/.openclaw/workspace/hrms-automation/logs/audit"
    local LOG_FILE="$LOG_DIR/$(date -u +%Y-%m-%d).jsonl"
    
    mkdir -p "$LOG_DIR"
    
    echo "{\"timestamp\":\"$TIMESTAMP\",\"module\":\"$MODULE\",\"action\":\"$ACTION\",\"details\":\"$DETAILS\",\"user\":\"$HRMS_USERNAME\"}" >> "$LOG_FILE"
}
```

## 🧪 Dry Run Mode

When `DRY_RUN=true` is set:
- Navigate to the login page
- Verify all selectors are found
- DO NOT fill credentials or submit
- Report selector discovery results
- Log as dry run in audit trail

## ⚠️ Error Handling

| Error | Response |
|-------|----------|
| Login page not loading | Screenshot, retry 3x with 10s backoff, alert user |
| Invalid credentials | Log, alert user immediately (do not retry — may lock account) |
| CAPTCHA detected | Screenshot, alert user via notification channel, pause all operations |
| Network timeout | Retry with exponential backoff: 5s, 15s, 45s |
| Unexpected popup | Attempt to dismiss, screenshot, log |
| SSL certificate error | HALT immediately, alert user — possible MITM attack |
