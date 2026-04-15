#!/usr/bin/env python3
"""
HRMS Data Validator — Standalone validation script.
Validates employee, leave, payroll, and attendance data against JSON Schema
definitions, company calendar blackout periods, and business policy rules.

Usage:
    python3 validate.py <module> [data_file]
    echo '<json>' | python3 validate.py <module>

Modules: employee, onboarding, leave, payroll, attendance

Exit codes:
    0 = validation passed
    1 = validation failed
    2 = usage error
"""

import json
import sys
import os
import re
from datetime import datetime, date, timedelta
from pathlib import Path


# ── Configuration ────────────────────────────────────────────────────

SCHEMA_DIR = Path.home() / ".openclaw/workspace/hrms-automation/data/schemas"
CALENDAR_FILE = Path.home() / ".openclaw/workspace/hrms-automation/data/calendars/company-calendar.json"
POLICIES_FILE = Path.home() / ".openclaw/workspace/hrms-automation/config/policies.json"

# Fall back to local paths if workspace paths don't exist
if not SCHEMA_DIR.exists():
    SCRIPT_DIR = Path(__file__).parent.parent
    SCHEMA_DIR = SCRIPT_DIR / "data" / "schemas"
    CALENDAR_FILE = SCRIPT_DIR / "data" / "calendars" / "company-calendar.json"
    POLICIES_FILE = SCRIPT_DIR / "config" / "policies.json"

# Try importing jsonschema; use fallback if unavailable
try:
    from jsonschema import Draft7Validator
    HAS_JSONSCHEMA = True
except ImportError:
    HAS_JSONSCHEMA = False


# ── Utility Functions ────────────────────────────────────────────────

def load_json(filepath):
    """Load and parse a JSON file."""
    with open(filepath, "r") as f:
        return json.load(f)


def make_error(field, message, value=None):
    """Create a standardized error dict."""
    return {"field": field, "message": message, "value": value}


# ── Schema Validation ────────────────────────────────────────────────

def validate_against_schema(data, schema_name):
    """Validate data against a JSON Schema file."""
    schema_path = SCHEMA_DIR / schema_name
    if not schema_path.exists():
        return [make_error("_schema", f"Schema not found: {schema_name}")]

    schema = load_json(schema_path)
    errors = []

    if HAS_JSONSCHEMA:
        validator = Draft7Validator(schema)
        for error in sorted(validator.iter_errors(data), key=lambda e: list(e.path)):
            field_path = ".".join(str(p) for p in error.path) or "(root)"
            val = error.instance if not isinstance(error.instance, (dict, list)) else "<complex>"
            errors.append(make_error(field_path, error.message, val))
    else:
        errors = _fallback_validate(data, schema)

    return errors


def _fallback_validate(data, schema):
    """Minimal fallback validation when jsonschema is not installed."""
    errors = []
    required = schema.get("required", [])
    properties = schema.get("properties", {})

    # Check required fields
    for field in required:
        if field not in data or data[field] is None or data[field] == "":
            errors.append(make_error(field, f"Required field '{field}' is missing or empty"))

    # Check types and formats
    for field, value in data.items():
        if field not in properties:
            continue

        prop = properties[field]
        expected_type = prop.get("type")

        # Type checks
        type_map = {
            "string": str,
            "number": (int, float),
            "integer": int,
            "boolean": bool,
            "array": list,
            "object": dict,
        }
        if expected_type in type_map and not isinstance(value, type_map[expected_type]):
            errors.append(make_error(field, f"Expected {expected_type}, got {type(value).__name__}", value))
            continue

        if not isinstance(value, str):
            continue

        # String format checks
        fmt = prop.get("format")
        if fmt == "email":
            if not re.match(r"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$", value):
                errors.append(make_error(field, "Invalid email format", value))
        elif fmt == "date":
            try:
                datetime.strptime(value, "%Y-%m-%d")
            except ValueError:
                errors.append(make_error(field, "Invalid date format (expected YYYY-MM-DD)", value))

        # Pattern checks
        pattern = prop.get("pattern")
        if pattern and not re.match(pattern, value):
            errors.append(make_error(field, f"Value does not match pattern: {pattern}", value))

        # Length checks
        if "minLength" in prop and len(value) < prop["minLength"]:
            errors.append(make_error(field, f"Minimum length is {prop['minLength']}", value))
        if "maxLength" in prop and len(value) > prop["maxLength"]:
            errors.append(make_error(field, f"Maximum length is {prop['maxLength']}", value[:50] + "..."))

        # Enum checks
        if "enum" in prop and value not in prop["enum"]:
            errors.append(make_error(field, f"Must be one of: {prop['enum']}", value))

    return errors


# ── Business Rule Validation ─────────────────────────────────────────

def validate_leave_dates(data):
    """Cross-reference leave dates against company calendar blackout periods."""
    errors = []

    if not CALENDAR_FILE.exists():
        errors.append(make_error("_calendar", "Company calendar not found — cannot validate blackout periods"))
        return errors

    calendar = load_json(CALENDAR_FILE)
    blackout_dates = set(calendar.get("blackoutDates", []))
    holidays = set(calendar.get("holidays", {}).keys())

    start_str = data.get("startDate", "")
    end_str = data.get("endDate", "")
    if not start_str or not end_str:
        return errors

    try:
        start = datetime.strptime(start_str, "%Y-%m-%d").date()
        end = datetime.strptime(end_str, "%Y-%m-%d").date()
    except ValueError:
        return errors  # Date format errors caught by schema validation

    # Date ordering
    if end < start:
        errors.append(make_error("endDate", "End date must be on or after start date", end_str))

    # Blackout period check
    current = start
    while current <= end:
        date_str = current.strftime("%Y-%m-%d")
        if date_str in blackout_dates:
            errors.append(make_error("dateRange", f"Date {date_str} falls in a blackout period", date_str))
        current += timedelta(days=1)

    return errors


def validate_leave_policy(data):
    """Validate leave request against company policies."""
    errors = []

    if not POLICIES_FILE.exists():
        errors.append(make_error("_policy", "Policies file not found"))
        return errors

    policies = load_json(POLICIES_FILE)
    leave_policies = policies.get("leavePolicies", {})
    leave_type = data.get("leaveType", "")

    if leave_type not in leave_policies:
        errors.append(make_error("leaveType", f"Unknown leave type: {leave_type}", leave_type))
        return errors

    policy = leave_policies[leave_type]
    start_str = data.get("startDate", "")
    end_str = data.get("endDate", "")

    try:
        start = datetime.strptime(start_str, "%Y-%m-%d").date()
        end = datetime.strptime(end_str, "%Y-%m-%d").date()
        duration = (end - start).days + 1

        min_days = policy.get("minDays", 1)
        max_days = policy.get("maxDays", 365)

        if duration < min_days:
            errors.append(make_error("duration", f"Minimum duration for {leave_type} is {min_days} day(s)", duration))
        if duration > max_days:
            errors.append(make_error("duration", f"Maximum duration for {leave_type} is {max_days} day(s)", duration))

        # Advance notice
        advance_days = policy.get("advanceNoticeDays", 0)
        if advance_days > 0:
            today = date.today()
            notice = (start - today).days
            if notice < advance_days:
                errors.append(make_error(
                    "startDate",
                    f"{leave_type} requires {advance_days} days advance notice (you gave {notice} days)",
                    start_str
                ))

    except ValueError:
        pass

    # Document requirement check
    doc_required = policy.get("documentsRequired", False)
    docs_required_after = policy.get("documentsRequiredAfterDays")
    attachments = data.get("attachments", [])

    if doc_required and len(attachments) == 0:
        doc_type = policy.get("documentType", "supporting document")
        errors.append(make_error("attachments", f"{leave_type} requires: {doc_type}"))
    elif docs_required_after is not None:
        try:
            start = datetime.strptime(start_str, "%Y-%m-%d").date()
            end = datetime.strptime(end_str, "%Y-%m-%d").date()
            duration = (end - start).days + 1
            if duration > docs_required_after and len(attachments) == 0:
                doc_type = policy.get("documentType", "supporting document")
                errors.append(make_error(
                    "attachments",
                    f"{leave_type} > {docs_required_after} days requires: {doc_type}",
                ))
        except ValueError:
            pass

    return errors


def validate_document_filename(filename):
    """Validate document filename for upload safety."""
    errors = []

    # Dangerous characters
    if re.search(r'[<>:"/\\|?*\x00-\x1f]', filename):
        errors.append(make_error("filename", "Filename contains invalid characters", filename))

    # Extension whitelist
    allowed = {".pdf", ".doc", ".docx", ".jpg", ".jpeg", ".png", ".xlsx", ".xls", ".csv"}
    ext = os.path.splitext(filename)[1].lower()
    if ext not in allowed:
        errors.append(make_error("filename", f"Extension '{ext}' not allowed. Allowed: {', '.join(sorted(allowed))}", filename))

    # Length
    if len(filename) > 255:
        errors.append(make_error("filename", "Filename exceeds 255 characters", filename[:50] + "..."))

    return errors


def validate_employee_business_rules(data):
    """Additional business rule checks for employee data."""
    errors = []

    # Age check (must be >= 18)
    dob_str = data.get("dateOfBirth", "")
    if dob_str:
        try:
            dob = datetime.strptime(dob_str, "%Y-%m-%d").date()
            today = date.today()
            age = (today - dob).days / 365.25
            if age < 18:
                errors.append(make_error("dateOfBirth", "Employee must be at least 18 years old", dob_str))
            if age > 80:
                errors.append(make_error("dateOfBirth", "Date of birth indicates age > 80 — please verify", dob_str))
        except ValueError:
            pass

    # Joining date check (not too far in past or future)
    join_str = data.get("joiningDate", "")
    if join_str:
        try:
            join_date = datetime.strptime(join_str, "%Y-%m-%d").date()
            today = date.today()
            days_diff = (join_date - today).days
            if days_diff < -90:
                errors.append(make_error("joiningDate", "Joining date is more than 90 days in the past", join_str))
            if days_diff > 60:
                errors.append(make_error("joiningDate", "Joining date is more than 60 days in the future", join_str))
        except ValueError:
            pass

    return errors


def validate_attendance_business_rules(data):
    """Additional business rule checks for attendance data."""
    errors = []

    check_in = data.get("checkInTime", "")
    check_out = data.get("checkOutTime", "")
    status = data.get("status", "")
    shift = data.get("shiftType", "general")

    # Verify check-out is after check-in (unless night shift)
    if check_in and check_out and shift != "night":
        try:
            cin = datetime.strptime(check_in, "%H:%M")
            cout = datetime.strptime(check_out, "%H:%M")
            if cout <= cin:
                errors.append(make_error("checkOutTime", "Check-out must be after check-in (non-night shift)", check_out))

            # Check for unreasonably long hours
            hours = (cout - cin).seconds / 3600
            if hours > 16:
                errors.append(make_error("checkOutTime", f"Work duration ({hours:.1f}h) exceeds 16 hours — please verify", check_out))
            if hours < 1 and status == "present":
                errors.append(make_error("checkOutTime", f"Work duration ({hours:.1f}h) is less than 1 hour for 'present' status", check_out))
        except ValueError:
            pass

    # Future date check
    date_str = data.get("date", "")
    if date_str:
        try:
            record_date = datetime.strptime(date_str, "%Y-%m-%d").date()
            if record_date > date.today():
                errors.append(make_error("date", "Attendance date is in the future", date_str))
        except ValueError:
            pass

    return errors


# ── Main Entry Point ─────────────────────────────────────────────────

def main():
    if len(sys.argv) < 2:
        print(json.dumps({
            "valid": False,
            "errors": [make_error("_usage", "Usage: validate.py <module> [data_file]")]
        }, indent=2))
        sys.exit(2)

    module = sys.argv[1].lower()

    # Read input data
    try:
        if len(sys.argv) >= 3:
            data = load_json(sys.argv[2])
        else:
            raw = sys.stdin.read().strip()
            if not raw:
                print(json.dumps({
                    "valid": False,
                    "errors": [make_error("_input", "No input data provided")]
                }, indent=2))
                sys.exit(2)
            data = json.loads(raw)
    except json.JSONDecodeError as e:
        print(json.dumps({
            "valid": False,
            "errors": [make_error("_input", f"Invalid JSON input: {e}")]
        }, indent=2))
        sys.exit(2)
    except FileNotFoundError as e:
        print(json.dumps({
            "valid": False,
            "errors": [make_error("_input", f"File not found: {e}")]
        }, indent=2))
        sys.exit(2)

    # Map module to schema
    schema_map = {
        "employee": "employee.schema.json",
        "onboarding": "employee.schema.json",
        "leave": "leave.schema.json",
        "payroll": "payroll.schema.json",
        "attendance": "attendance.schema.json",
    }

    schema_name = schema_map.get(module)
    if not schema_name:
        print(json.dumps({
            "valid": False,
            "errors": [make_error("_module", f"Unknown module: {module}. Valid: {', '.join(schema_map.keys())}")]
        }, indent=2))
        sys.exit(2)

    # Collect all errors
    all_errors = []

    # 1. Schema validation
    all_errors.extend(validate_against_schema(data, schema_name))

    # 2. Module-specific business rules
    if module in ("employee", "onboarding"):
        all_errors.extend(validate_employee_business_rules(data))
    elif module == "leave":
        all_errors.extend(validate_leave_dates(data))
        all_errors.extend(validate_leave_policy(data))
    elif module == "attendance":
        all_errors.extend(validate_attendance_business_rules(data))

    # 3. Document filename validation (any module)
    documents = data.get("documents", data.get("attachments", []))
    for doc in documents:
        if isinstance(doc, str):
            all_errors.extend(validate_document_filename(doc))
        elif isinstance(doc, dict):
            fn = doc.get("filename", "")
            if fn:
                all_errors.extend(validate_document_filename(fn))

    # Build result
    result = {
        "valid": len(all_errors) == 0,
        "module": module,
        "schema": schema_name,
        "errorCount": len(all_errors),
        "errors": all_errors,
        "timestamp": datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ"),
    }

    print(json.dumps(result, indent=2))
    sys.exit(0 if result["valid"] else 1)


if __name__ == "__main__":
    main()
