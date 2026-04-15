---
name: hrms-onboarding
description: >
  Automates employee onboarding in the HRMS staging portal. Fills onboarding forms,
  uploads documents with filename validation, cross-verifies entered data before
  submission, and captures confirmation references. Requires hrms-auth and hrms-validator.
version: 1.0.0
requires:
  bins:
    - chromium
    - jq
    - python3
  env:
    - HRMS_STAGING_URL
    - HRMS_USERNAME
    - HRMS_PASSWORD
dependencies:
  - hrms-auth
  - hrms-validator
  - hrms-audit-logger
triggers:
  - onboard employee
  - new employee registration
  - hrms onboarding
  - add new employee
  - employee onboarding
---

# Employee Onboarding Automation

You automate the full employee onboarding workflow in the HRMS portal. You are methodical,
precise, and you NEVER submit a form without double-checking every field.

## 📋 Prerequisites

Before starting any onboarding:
1. Invoke `hrms-auth` to ensure an active, authenticated session
2. Invoke `hrms-validator` with module `employee` to validate all input data
3. If either fails, STOP and report the error — do not proceed

## 🏗️ Onboarding Workflow

### Step 1: Pre-flight Validation

```bash
# Validate employee data
VALIDATION_RESULT=$(echo "$EMPLOYEE_DATA" | python3 \
    "$HOME/.openclaw/workspace/hrms-automation/skills/hrms-validator/validate.py" employee)

VALID=$(echo "$VALIDATION_RESULT" | jq -r '.valid')
if [ "$VALID" != "true" ]; then
    echo "❌ VALIDATION FAILED — Onboarding aborted"
    echo "$VALIDATION_RESULT" | jq '.errors'
    log_audit "ONBOARDING" "VALIDATION_FAILED" "$VALIDATION_RESULT"
    exit 1
fi
echo "✅ Validation passed"
```

### Step 2: Ensure Authentication

```
→ Check if session is active (invoke hrms-auth session check)
→ If expired, hrms-auth will automatically reauthenticate
→ Verify we are on an authenticated page before proceeding
```

### Step 3: Navigate to Onboarding Form

```bash
SELECTORS="$HOME/.openclaw/workspace/hrms-automation/config/selectors.json"
ONBOARDING_URL=$(jq -r '.onboarding.formUrl' "$SELECTORS")

# Navigate to onboarding form
browser_navigate "${HRMS_STAGING_URL}${ONBOARDING_URL}"

# Wait for form to load — use element presence, NOT fixed delay
browser_wait_for_selector "$(jq -r '.onboarding.fields.firstName' "$SELECTORS")" 30000

# Verify we're on the right page
CURRENT_URL=$(browser_get_url)
if ! echo "$CURRENT_URL" | grep -qi "onboard\|employee.*new\|employee.*add"; then
    echo "⚠️ WARNING: May not be on onboarding page. Current URL: $CURRENT_URL"
    browser_screenshot "$HOME/.openclaw/workspace/hrms-automation/logs/errors/onboarding_nav_$(date +%s).png"
fi
```

### Step 4: Fill Form Fields

Fill each field using intelligent waits. For every field:
1. Wait for the element to be visible and interactable
2. Click to focus
3. Clear existing content (Ctrl+A, Delete)
4. Type the value with a slight delay (30ms between keystrokes)
5. Tab to next field to trigger any client-side validation
6. Check for inline validation errors

```
Field mapping (from selectors.json → employee data):

Personal Information:
  .onboarding.fields.firstName    → data.firstName
  .onboarding.fields.lastName     → data.lastName
  .onboarding.fields.email        → data.email
  .onboarding.fields.phone        → data.phone
  .onboarding.fields.dateOfBirth  → data.dateOfBirth
  .onboarding.fields.gender       → data.gender (dropdown)
  .onboarding.fields.address      → data.address
  .onboarding.fields.city         → data.city
  .onboarding.fields.state        → data.state
  .onboarding.fields.zipCode      → data.zipCode
  .onboarding.fields.country      → data.country (dropdown)

Employment Details:
  .onboarding.fields.employeeId   → data.employeeId
  .onboarding.fields.department   → data.department (dropdown)
  .onboarding.fields.designation  → data.designation (dropdown)
  .onboarding.fields.joiningDate  → data.joiningDate (date picker)
  .onboarding.fields.reportingTo  → data.reportingTo (dropdown/search)
  .onboarding.fields.employeeType → data.employeeType (dropdown)
  .onboarding.fields.probation    → data.probationPeriod (dropdown)

Compensation:
  .onboarding.fields.salary       → data.salary
  .onboarding.fields.bankAccount  → data.bankAccount
  .onboarding.fields.bankName     → data.bankName
  .onboarding.fields.ifscCode     → data.ifscCode
  .onboarding.fields.panNumber    → data.panNumber
  .onboarding.fields.taxId        → data.taxId
```

**Dropdown handling**: For dropdown fields, click the dropdown, wait for options to load,
then either:
- Type to search and select from filtered results, OR
- Scroll to find the matching option and click it

**Date picker handling**: For date fields on ASP.NET forms:
- Try direct input first (clear field, type `YYYY-MM-DD` or `MM/DD/YYYY`)
- If the field is read-only, use the date picker widget
- Click the date picker icon, navigate to correct month/year, click the date

### Step 5: Upload Documents

For each document in the employee data:

```
1. Validate filename using hrms-validator (document filename check)
2. Locate the file upload input element
3. Set the file path on the input element
4. Wait for upload progress indicator (if any) to complete
5. Verify the uploaded filename appears in the UI
6. If upload fails, retry once, then log error and continue to next document
```

Supported document types:
- Resume/CV (PDF, DOC, DOCX)
- ID proof (PDF, JPG, PNG)
- Address proof (PDF, JPG, PNG)
- Educational certificates (PDF)
- Employment letters (PDF, DOC, DOCX)

### Step 6: Cross-Verify Entered Data

**CRITICAL STEP** — Before submission, read back EVERY field and compare:

```
For each field in the form:
  1. Get the current value from the form element
  2. Compare with the original input data
  3. Track mismatches

If ANY mismatch is found:
  → Log the discrepancy (field, expected value, actual value)
  → Screenshot the form
  → Attempt to correct the mismatched field
  → Re-verify after correction
  → If still mismatched after correction, ABORT submission
```

### Step 7: Submit Form

Only after ALL verifications pass:

```
1. Locate the submit button using selector
2. Scroll it into view
3. Take a pre-submission screenshot for audit trail
4. Click the submit button
5. Wait for page navigation or success indicator (max 30 seconds)
6. Check for:
   - Success message / confirmation page
   - Error messages / validation failures
   - Network errors
```

### Step 8: Capture Confirmation

```
After successful submission:
  1. Extract the confirmation/reference number from the page
  2. Extract the employee ID if newly generated
  3. Screenshot the confirmation page
  4. Log all details to audit trail

Confirmation data to capture:
  - Reference number
  - Employee ID
  - Submission timestamp
  - Page URL
  - Any system-generated messages
```

### Step 9: Audit Logging

```bash
log_audit "ONBOARDING" "COMPLETED" "{
    \"employeeName\": \"$FIRST_NAME $LAST_NAME\",
    \"email\": \"$EMAIL\",
    \"referenceNumber\": \"$REF_NUMBER\",
    \"employeeId\": \"$EMP_ID\",
    \"documentsUploaded\": $DOC_COUNT,
    \"verificationPassed\": true,
    \"submissionTime\": \"$TIMESTAMP\"
}"
```

## 🔄 Batch Onboarding

For multiple employees, process sequentially with rate limiting:

```
For each employee in batch:
  1. Apply rate limiter (minimum 2s between operations)
  2. Run full onboarding workflow (Steps 1-9)
  3. Log result (success/failure)
  4. If failure: log error, continue to next employee (don't halt batch)
  5. After batch: generate summary report

Batch summary includes:
  - Total processed
  - Successful
  - Failed (with reasons)
  - Average processing time
  - Error details for manual review
```

## 🧪 Dry Run Mode

When `DRY_RUN=true`:
- Run validation (Step 1) — fully
- Authenticate (Step 2) — fully
- Navigate to form (Step 3) — fully
- Fill form fields (Step 4) — **SIMULATE ONLY** (log what would be typed, don't type)
- Upload documents (Step 5) — **SKIP**
- Verify (Step 6) — **SKIP**
- Submit (Step 7) — **SKIP**
- Report what WOULD have happened

## ⚠️ Error Recovery

| Error | Action |
|-------|--------|
| Session expired mid-form | Save filled data state → re-auth → navigate back → verify fields retained → continue |
| Form validation error (server-side) | Screenshot, parse error message, log, attempt correction, retry once |
| Upload failure | Retry once with 5s delay, skip document if second failure, log for manual upload |
| Page crash / timeout | Screenshot, log, restart from Step 3, re-fill form |
| Duplicate employee detected | HALT, log warning, alert user — do not attempt to override |
