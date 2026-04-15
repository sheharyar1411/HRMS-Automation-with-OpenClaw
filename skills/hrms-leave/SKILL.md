---
name: hrms-leave
description: >
  Automates leave management in the HRMS staging portal. Processes leave applications
  with policy compliance checks, validates dates against company calendar and blackout
  periods, generates approval/rejection notifications, and updates leave balances.
  Requires hrms-auth and hrms-validator.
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
  - process leave
  - leave application
  - hrms leave
  - approve leave
  - reject leave
  - leave balance
  - check leave status
---

# Leave Management Automation

You manage all leave-related operations in the HRMS portal. You enforce company policies,
validate against the calendar, and maintain a complete audit trail. Leave policy compliance
is non-negotiable — you NEVER approve a leave that violates policy.

## 📋 Prerequisites

1. Invoke `hrms-auth` — ensure active session with role-based credentials
2. Invoke `hrms-validator` with module `leave` — validate all leave data
3. Load company policies from `config/policies.json`
4. Load company calendar from `data/calendars/company-calendar.json`

## 🔄 Leave Processing Workflow

### Operation A: Submit a New Leave Application

#### Step 1: Pre-flight Validation

```
1. Validate leave data against leave.schema.json
2. Cross-reference dates against company calendar:
   - Check for blackout periods (no leave allowed)
   - Check for holidays (don't count as leave days)
   - Calculate actual working days in the range
3. Check leave policy compliance:
   - Leave type eligibility for the employee's role/grade
   - Minimum/maximum duration for the leave type
   - Advance notice requirement (e.g., planned leave needs 7 days notice)
   - Remaining balance sufficiency
4. If any check fails → STOP, report detailed reasons
```

#### Step 2: Navigate to Leave Application Form

```bash
SELECTORS="$HOME/.openclaw/workspace/hrms-automation/config/selectors.json"
LEAVE_URL=$(jq -r '.leave.applicationUrl' "$SELECTORS")

browser_navigate "${HRMS_STAGING_URL}${LEAVE_URL}"
browser_wait_for_selector "$(jq -r '.leave.fields.leaveType' "$SELECTORS")" 30000
```

#### Step 3: Fill Leave Application Form

```
Field mapping (selectors.json → leave data):

  .leave.fields.employeeId     → data.employeeId (may be pre-filled if self-service)
  .leave.fields.leaveType      → data.leaveType (dropdown: annual, sick, casual, maternity, etc.)
  .leave.fields.startDate      → data.startDate (date picker)
  .leave.fields.endDate        → data.endDate (date picker)
  .leave.fields.halfDay        → data.halfDay (checkbox, if applicable)
  .leave.fields.reason         → data.reason (textarea)
  .leave.fields.contactNumber  → data.emergencyContact (text)
  .leave.fields.handoverTo     → data.handoverTo (dropdown/search)
  .leave.fields.attachments    → data.attachments (file upload, e.g., medical certificate)

Date picker handling for ASP.NET:
  1. Click the date input field
  2. Clear existing value
  3. Try typing the date in MM/DD/YYYY format (ASP.NET default)
  4. If field is read-only, use the calendar widget:
     - Click calendar icon
     - Navigate to correct month (click prev/next arrows)
     - Click the target date
  5. Verify the displayed date matches the intended date
```

#### Step 4: Attach Supporting Documents (if required)

```
Some leave types require supporting documents:
  - Sick leave > 2 days → Medical certificate required
  - Maternity/Paternity → Medical documentation required
  - Bereavement → Death certificate or announcement

For each required attachment:
  1. Validate filename (invoke hrms-validator document check)
  2. Locate file upload input
  3. Upload the file
  4. Wait for upload confirmation
  5. Verify file appears in attachment list
```

#### Step 5: Cross-Verify and Submit

```
1. Read back all filled form fields
2. Compare against input data
3. If all match:
   - Take pre-submission screenshot
   - Click submit button
   - Wait for confirmation (max 30s)
4. If mismatch found:
   - Log discrepancy
   - Attempt correction
   - Re-verify
   - Abort if still mismatched
```

#### Step 6: Capture Confirmation

```
After submission:
  1. Extract leave application reference number
  2. Extract calculated leave days (working days)
  3. Extract updated leave balance (if shown)
  4. Screenshot confirmation page
  5. Log to audit trail
```

---

### Operation B: Process Leave Approvals/Rejections

When acting as a manager/HR processing pending leave requests:

#### Step 1: Navigate to Pending Approvals

```bash
APPROVAL_URL=$(jq -r '.leave.approvalUrl' "$SELECTORS")
browser_navigate "${HRMS_STAGING_URL}${APPROVAL_URL}"
browser_wait_for_selector "$(jq -r '.leave.pendingList' "$SELECTORS")" 30000
```

#### Step 2: Review Each Pending Application

```
For each leave application in the pending list:

1. Click to open the application details
2. Extract all information:
   - Employee name and ID
   - Leave type
   - Date range
   - Reason
   - Current leave balance
   - Attached documents (download and review if needed)

3. Run policy compliance check:
   - Verify leave balance sufficiency
   - Check for date conflicts (overlapping leaves, blackout periods)
   - Check team coverage (too many team members on leave?)
   - Verify required documents are attached

4. Generate decision:
   If COMPLIANT → Approve with reason: "Policy compliant — approved per [policy name]"
   If NON-COMPLIANT → Reject with specific reason:
     "Rejected: Insufficient leave balance (requested: X, available: Y)"
     "Rejected: Date falls in blackout period [date range]"
     "Rejected: Medical certificate required for sick leave > 2 days"
     "Rejected: Insufficient team coverage — [N] team members already on leave"
```

#### Step 3: Execute Approval/Rejection

```
1. Click the appropriate action button (Approve/Reject)
2. Enter comments with policy-based reasoning
3. Submit the decision
4. Verify the application status changed
5. Log the action with full details
```

---

### Operation C: Check Leave Balances

```
1. Navigate to leave balance page
2. Extract balance for each leave type:
   - Annual leave: entitled, taken, remaining
   - Sick leave: entitled, taken, remaining
   - Casual leave: entitled, taken, remaining
   - Other types as applicable
3. Return structured data
4. Log the query to audit trail
```

---

## 🔄 Batch Leave Processing

```
For processing multiple leave applications:

1. Load all applications from input data
2. Sort by submission date (FIFO)
3. Apply rate limiter (minimum 3s between operations)
4. Process each application:
   - Full validation → submission/approval workflow
   - Log result
   - Continue on individual failure (don't halt batch)
5. Generate batch summary report:
   - Total processed
   - Approved count
   - Rejected count (with reasons)
   - Errors (with remediation suggestions)
   - Processing time metrics
```

## 📊 Leave Balance Update Verification

After any leave is approved:

```
1. Navigate to employee's leave balance page
2. Verify balance decreased by the correct number of days
3. If balance mismatch:
   - Screenshot the discrepancy
   - Log as CRITICAL error
   - Alert user via notification channel
   - Do NOT attempt to correct — this needs manual HR review
```

## 🧪 Dry Run Mode

When `DRY_RUN=true`:
- Full validation runs (schema + policy + calendar)
- Authentication runs
- Navigation runs
- Form fields are READ but NOT FILLED
- Approval decisions are CALCULATED but NOT EXECUTED
- Full report of what WOULD have happened

## ⚠️ Error Handling

| Error | Action |
|-------|--------|
| Leave type not found in dropdown | Screenshot, log available options, abort for this employee |
| Date picker unresponsive | Try direct input method, retry once, abort if still failing |
| Insufficient balance detected mid-form | Abort submission, log, notify user |
| Approval page empty / no pending | Log as info (not error), return empty result |
| Concurrent modification | Detect "record modified" errors, refresh page, re-evaluate |
| Session timeout during approval batch | Re-auth, resume from last unprocessed application |
