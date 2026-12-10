"""Check recorded WP5 download-denial evidence for scenarios 01 and 02."""

import argparse
import json
import sys
from pathlib import Path


SCENARIOS = (
    ("01", "carol", "org-b"),
    ("02", "bob", "org-a"),
)


def object_field(record, name):
    value = record.get(name)
    if not isinstance(value, dict):
        raise ValueError(f"{name} must be a JSON object")
    return value


def text_field(record, name):
    value = record.get(name)
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{name} must be a non-empty string")
    return value


def check_case(case, file_id, actor_sub, tenant, seen_request_ids):
    request_id = text_field(case, "request_id")
    if request_id in seen_request_ids:
        raise ValueError("request_id must identify a distinct request")
    seen_request_ids.add(request_id)

    audit = object_field(case, "audit")
    expected_audit = {
        "type": "AUDIT",
        "action": "ACCESS_DENIED",
        "result": "DENY",
        "request_id": request_id,
        "file_id": file_id,
        "actor_sub": actor_sub,
        "actor_tenant": tenant,
    }

    errors = []
    if type(case.get("http_status")) is not int or case["http_status"] != 404:
        errors.append("expected HTTP 404")
    if case.get("download_url_issued") is not False:
        errors.append("expected download_url_issued to be false")
    for key, expected in expected_audit.items():
        if audit.get(key) != expected:
            errors.append(f"audit.{key} does not match the recorded case")
    text_field(audit, "reason")
    if errors:
        raise ValueError(", ".join(errors))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidence", type=Path, help="JSON with recorded HTTP and audit evidence")
    args = parser.parse_args()

    try:
        evidence = json.loads(args.evidence.read_text(encoding="utf-8-sig"))
        if not isinstance(evidence, dict):
            raise ValueError("evidence must be a JSON object")
        owner = object_field(evidence, "owner_control")
        file_id = text_field(owner, "file_id")
        if type(owner.get("http_status")) is not int or owner["http_status"] != 200:
            raise ValueError("owner control must return HTTP 200 for the same file")
        if owner.get("download_url_issued") is not True:
            raise ValueError("owner control must receive a download URL")
        actors = object_field(evidence, "actor_subs")
        actors = {name: text_field(actors, name) for name in ("alice", "bob", "carol")}
        if len(set(actors.values())) != len(actors):
            raise ValueError("owner and test actors must have distinct subject IDs")
        cases = object_field(evidence, "cases")
    except (OSError, UnicodeError, ValueError) as error:
        print(f"BLOCKED {error}", file=sys.stderr)
        return 2

    seen_request_ids = set()
    status = 0
    for case_id, actor, tenant in SCENARIOS:
        try:
            check_case(object_field(cases, case_id), file_id, actors[actor], tenant, seen_request_ids)
        except ValueError as error:
            print(f"FAIL WP5 #{case_id} ({actor}) — {error}")
            status = 1
        else:
            print(f"PASS WP5 #{case_id} ({actor})")
    return status


if __name__ == "__main__":
    sys.exit(main())
