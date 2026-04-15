---
name: hrms-validator
description: >
  Validates all HRMS data inputs against JSON Schema definitions before submission.
  Checks email formats, date ranges, required fields, numeric bounds, and
  cross-references leave dates against company calendar blackout periods.
  This skill MUST be invoked before any form submission in the HRMS portal.
version: 1.0.0
requires:
  bins:
    - jq
    - python3
  env:
    - HRMS_STAGING_URL
triggers:
  - validate hrms data
  - check employee data
  - validate leave request
  - validate payroll data
  - validate attendance data
  - hrms validation
---

# HRMS Data Validation Skill

You are the data integrity guardian. EVERY piece of data destined for the HRMS portal
passes through you first. You validate, reject, or approve data before it touches
any form field. Zero tolerance for invalid data.

## 🏗️ Architecture

```
Input Data (JSON) → Schema Validation → Business Rule Checks → Calendar Cross-ref → Pass/Fail Report
```

## 📋 Schema Locations

```bash
SCHEMA_DIR="$HOME/.openclaw/workspace/hrms-automation/data/schemas"
CALENDAR_FILE="$HOME/.openclaw/workspace/hrms-automation/data/calendars/company-calendar.json"
POLICIES_FILE="$HOME/.openclaw/workspace/hrms-automation/config/policies.json"
```

Available schemas:
- `employee.schema.json` — Employee onboarding fields
- `leave.schema.json` — Leave request fields
- `payroll.schema.json` — Payroll processing fields
- `attendance.schema.json` — Attendance record fields

## 🔍 Validation Procedure

When asked to validate data for any HRMS module:

### Step 1: Identify the Schema

Determine which schema to use based on the module:
- Onboarding → `employee.schema.json`
- Leave → `leave.schema.json`
- Payroll → `payroll.schema.json`
- Attendance → `attendance.schema.json`

### Step 2: JSON Schema Validation

Use Python's `jsonschema` library for validation:

```python
#!/usr/bin/env python3
"""HRMS Data Validator — JSON Schema validation with business rules."""

import json
import sys
import os
from datetime import datetime, date
from pathlib import Path

# Try jsonschema; fall back to manual validation if not installed
try:
    from jsonschema import validate, ValidationError, Draft7Validator
    HAS_JSONSCHEMA = True
except ImportError:
    HAS_JSONSCHEMA = False


SCHEMA_DIR = Path.home() / ".openclaw/workspace/hrms-automation/data/schemas"
CALENDAR_FILE = Path.home() / ".openclaw/workspace/hrms-automation/data/calendars/company-calendar.json"
POLICIES_FILE = Path.home() / ".openclaw/workspace/hrms-automation/config/policies.json"


def load_json(filepath):
    """Load and parse a JSON file."""
    with open(filepath, 'r') as f:
        return json.load(f)


def validate_against_schema(data, schema_name):
    """Validate data against a JSON Schema file."""
    schema_path = SCHEMA_DIR / schema_name
    if not schema_path.exists():
        return {"valid": False, "errors": [f"Schema not found: {schema_name}"]}
    
    schema = load_json(schema_path)
    errors = []
    
    if HAS_JSONSCHEMA:
        validator = Draft7Validator(schema)
        for error in sorted(validator.iter_errors(data), key=lambda e: list(e.path)):
            field_path = ".".join(str(p) for p in error.path) or "(root)"
            errors.append({
                "field": field_path,
                "message": error.message,
                "value": error.instance if not isinstance(error.instance, (dict, list)) else "<complex>"
            })
    else:
        # Minimal fallback validation
        errors = validate_required_fields(data, schema)
    
    return {"valid": len(errors) == 0, "errors": errors}


def validate_required_fields(data, schema):
    """Fallback: check required fields when jsonschema is not installed."""
    errors = []
    required = schema.get("required", [])
    properties = schema.get("properties", {})
    
    for field in required:
        if field not in data or data[field] is None or data[field] == "":
            errors.append({
                "field": field,
                "message": f"Required field '{field}' is missing or empty",
                "value": data.get(field)
            })
    
    for field, value in data.items():
        if field in properties:
            prop = properties[field]
            # Type checks
            if prop.get("type") == "string" and not isinstance(value, str):
                errors.append({"field": field, "message": f"Expected string, got {type(value).__name__}", "value": value})
            elif prop.get("type") == "number" and not isinstance(value, (int, float)):
                errors.append({"field": field, "message": f"Expected number, got {type(value).__name__}", "value": value})
            elif prop.get("type") == "integer" and not isinstance(value, int):
                errors.append({"field": field, "message": f"Expected integer, got {type(value).__name__}", "value": value})
            # Format checks
            if prop.get("format") == "email" and isinstance(value, str):
                import re
                if not re.match(r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$', value):
                    errors.append({"field": field, "message": "Invalid email format", "value": value})
            if prop.get("format") == "date" and isinstance(value, str):
                try:
                    datetime.strptime(value, "%Y-%m-%d")
                except ValueError:
                    errors.append({"field": field, "message": "Invalid date format (expected YYYY-MM-DD)", "value": value})
    
    return errors


def validate_leave_dates(data):
    """Cross-reference leave dates against company calendar blackout periods."""
    errors = []
    
    if not CALENDAR_FILE.exists():
        errors.append({"field": "calendar", "message": "Company calendar not found — cannot validate blackout periods", "value": None})
        return errors
    
    calendar = load_json(CALENDAR_FILE)
    blackout_dates = set(calendar.get("blackoutDates", []))
    holidays = set(calendar.get("holidays", {}).keys())
    
    start_date = data.get("startDate", "")
    end_date = data.get("endDate", "")
    
    if not start_date or not end_date:
        return errors
    
    try:
        start = datetime.strptime(start_date, "%Y-%m-%d").date()
        end = datetime.strptime(end_date, "%Y-%m-%d").date()
    except ValueError:
        return errors  # Date format errors caught by schema validation
    
    # Check date ordering
    if end < start:
        errors.append({"field": "endDate", "message": "End date must be on or after start date", "value": end_date})
    
    # Check against blackout periods
    current = start
    from datetime import timedelta
    while current <= end:
        date_str = current.strftime("%Y-%m-%d")
        if date_str in blackout_dates:
            errors.append({
                "field": "dateRange",
                "message": f"Date {date_str} falls in a blackout period",
                "value": date_str
            })
        current += timedelta(days=1)
    
    return errors


def validate_leave_policy(data):
    """Validate leave request against company policies."""
    errors = []
    
    if not POLICIES_FILE.exists():
        errors.append({"field": "policy", "message": "Policies file not found — cannot validate leave policy", "value": None})
        return errors
    
    policies = load_json(POLICIES_FILE)
    leave_policies = policies.get("leavePolicies", {})
    leave_type = data.get("leaveType", "")
    
    if leave_type not in leave_policies:
        errors.append({"field": "leaveType", "message": f"Unknown leave type: {leave_type}", "value": leave_type})
        return errors
    
    policy = leave_policies[leave_type]
    
    # Check min/max duration
    start_date = data.get("startDate", "")
    end_date = data.get("endDate", "")
    
    try:
        start = datetime.strptime(start_date, "%Y-%m-%d").date()
        end = datetime.strptime(end_date, "%Y-%m-%d").date()
        duration = (end - start).days + 1
        
        if duration < policy.get("minDays", 1):
            errors.append({
                "field": "duration",
                "message": f"Minimum duration for {leave_type} is {policy['minDays']} day(s)",
                "value": duration
            })
        if duration > policy.get("maxDays", 365):
            errors.append({
                "field": "duration",
                "message": f"Maximum duration for {leave_type} is {policy['maxDays']} day(s)",
                "value": duration
            })
    except ValueError:
        pass
    
    # Check if advance notice required
    advance_days = policy.get("advanceNoticeDays", 0)
    if advance_days > 0 and start_date:
        try:
            start = datetime.strptime(start_date, "%Y-%m-%d").date()
            today = date.today()
            if (start - today).days < advance_days:
                errors.append({
                    "field": "startDate",
                    "message": f"{leave_type} requires {advance_days} days advance notice",
                    "value": start_date
                })
        except ValueError:
            pass
    
    return errors


def validate_document_filename(filename):
    """Validate document filename for upload safety."""
    import re
    errors = []
    
    # Check for dangerous characters
    if re.search(r'[<>:"/\\|?*\x00-\x1f]', filename):
        errors.append({
            "field": "filename",
            "message": "Filename contains invalid characters",
            "value": filename
        })
    
    # Check extension
    allowed_extensions = {'.pdf', '.doc', '.docx', '.jpg', '.jpeg', '.png', '.xlsx', '.xls', '.csv'}
    ext = os.path.splitext(filename)[1].lower()
    if ext not in allowed_extensions:
        errors.append({
            "field": "filename",
            "message": f"File extension '{ext}' not allowed. Allowed: {', '.join(sorted(allowed_extensions))}",
            "value": filename
        })
    
    # Check length
    if len(filename) > 255:
        errors.append({
            "field": "filename",
            "message": "Filename exceeds 255 characters",
            "value": filename[:50] + "..."
        })
    
    return errors


def main():
    """Entry point — reads module name and data from stdin or args."""
    if len(sys.argv) < 2:
        print(json.dumps({
            "valid": False,
            "errors": [{"field": "args", "message": "Usage: validate.py <module> [data_file]", "value": None}]
        }, indent=2))
        sys.exit(1)
    
    module = sys.argv[1]
    
    # Read data from file or stdin
    if len(sys.argv) >= 3:
        data = load_json(sys.argv[2])
    else:
        data = json.loads(sys.stdin.read())
    
    # Map module to schema
    schema_map = {
        "employee": "employee.schema.json",
        "onboarding": "employee.schema.json",
        "leave": "leave.schema.json",
        "payroll": "payroll.schema.json",
        "attendance": "attendance.schema.json"
    }
    
    schema_name = schema_map.get(module)
    if not schema_name:
        print(json.dumps({
            "valid": False,
            "errors": [{"field": "module", "message": f"Unknown module: {module}", "value": module}]
        }, indent=2))
        sys.exit(1)
    
    # Run schema validation
    result = validate_against_schema(data, schema_name)
    all_errors = list(result["errors"])
    
    # Run module-specific business rule checks
    if module == "leave":
        all_errors.extend(validate_leave_dates(data))
        all_errors.extend(validate_leave_policy(data))
    
    # Validate document filenames if present
    documents = data.get("documents", [])
    for doc in documents:
        if isinstance(doc, str):
            all_errors.extend(validate_document_filename(doc))
        elif isinstance(doc, dict) and "filename" in doc:
            all_errors.extend(validate_document_filename(doc["filename"]))
    
    final_result = {
        "valid": len(all_errors) == 0,
        "module": module,
        "schema": schema_name,
        "errorCount": len(all_errors),
        "errors": all_errors,
        "timestamp": datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")
    }
    
    print(json.dumps(final_result, indent=2))
    sys.exit(0 if final_result["valid"] else 1)


if __name__ == "__main__":
    main()
```

## 🧪 Usage Examples

### Validate employee onboarding data:
```bash
echo '{"firstName":"John","lastName":"Doe","email":"john.doe@company.com","dateOfBirth":"1990-05-15","department":"Engineering","designation":"Software Engineer","joiningDate":"2024-01-15","phone":"+1-555-0100"}' | python3 validate.py employee
```

### Validate leave request:
```bash
echo '{"employeeId":"EMP001","leaveType":"annual","startDate":"2024-03-01","endDate":"2024-03-05","reason":"Family vacation"}' | python3 validate.py leave
```

### Validate from file:
```bash
python3 validate.py payroll /path/to/payroll_data.json
```

## 📊 Output Format

Validation always returns structured JSON:

```json
{
  "valid": false,
  "module": "employee",
  "schema": "employee.schema.json",
  "errorCount": 2,
  "errors": [
    {
      "field": "email",
      "message": "Invalid email format",
      "value": "not-an-email"
    },
    {
      "field": "dateOfBirth",
      "message": "Invalid date format (expected YYYY-MM-DD)",
      "value": "15/05/1990"
    }
  ],
  "timestamp": "2024-01-15T10:30:00Z"
}
```

## ⚠️ Rules

1. **NEVER skip validation** — even in dry-run mode, validation runs fully
2. **All errors must be reported** — do not short-circuit after first error
3. **Log every validation** — both passes and failures go to audit log
4. **Block on failure** — if validation fails, the calling skill MUST NOT proceed with form submission
5. **Return exit code 0** on pass, **exit code 1** on failure
