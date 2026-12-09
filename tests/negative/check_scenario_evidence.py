"""Validate saved WP5 evidence for scenarios 03 through 13."""

import argparse
from datetime import datetime
import json
from pathlib import Path
import sys

from check_download_denials import check_case


GROUPS = {
    "api": ("03", "04", "05", "06", "13"),
    "s3": ("07", "08", "09", "10", "11"),
    "remediation": ("12",),
}
PUBLIC_ACCESS_BLOCK = {
    "BlockPublicAcls": True,
    "IgnorePublicAcls": True,
    "BlockPublicPolicy": True,
    "RestrictPublicBuckets": True,
}


class MissingEvidence(ValueError):
    """The recorded material is incomplete."""


def field(record, name):
    if name not in record or record[name] is None:
        raise MissingEvidence(f"missing {name}")
    return record[name]


def text_field(record, name):
    value = field(record, name)
    if not isinstance(value, str) or not value.strip():
        raise MissingEvidence(f"{name} must be a non-empty string")
    return value


def object_field(record, name):
    value = field(record, name)
    if not isinstance(value, dict):
        raise MissingEvidence(f"{name} must be a JSON object")
    return value


def expect(record, **expected_fields):
    for name, expected in expected_fields.items():
        actual = field(record, name)
        if type(actual) is not type(expected) or actual != expected:
            raise ValueError(f"{name} must equal {expected!r}")


def check_audit(case, **expected):
    audit = object_field(case, "audit")
    expect(audit, type="AUDIT", request_id=text_field(case, "request_id"), **expected)
    return audit


def check_gateway_rejections(case):
    variants = object_field(case, "variants")
    request_ids = set()
    for name in ("missing", "invalid", "expired"):
        response = object_field(variants, name)
        request_id = text_field(response, "request_id")
        expect(response, http_status=401)
        expect(object_field(response, "gateway_log"), request_id=request_id, http_status=401)
        if request_id in request_ids:
            raise ValueError("gateway variants must identify distinct requests")
        request_ids.add(request_id)


def check_api(case_id, case):
    if case_id in ("03", "04"):
        expect(case, http_status=403)
        audit = check_audit(
            case,
            action="ACCESS_DENIED",
            result="DENY",
            actor_sub=text_field(case, "actor_sub"),
            actor_tenant="org-a",
            file_id=text_field(case, "file_id"),
        )
        text_field(audit, "reason")
    elif case_id == "05":
        claims = object_field(case, "verified_claims")
        tenant = text_field(claims, "tenant_id")
        if text_field(case, "submitted_tenant") == tenant:
            raise ValueError("the submitted tenant must differ from the verified tenant")
        check_audit(case, actor_sub=text_field(claims, "sub"), actor_tenant=tenant)
    elif case_id == "06":
        check_gateway_rejections(case)
    elif case_id == "13":
        file_id = text_field(case, "file_id")
        actor_sub = text_field(case, "actor_sub")
        expect(
            object_field(case, "before_revocation"),
            file_id=file_id,
            actor_sub=actor_sub,
            http_status=200,
            download_url_issued=True,
        )
        expect(
            object_field(case, "revocation"), file_id=file_id, grantee_sub=actor_sub, http_status=204
        )
        for key in ("request_id", "http_status", "download_url_issued"):
            field(case, key)
        audit = object_field(case, "audit")
        for key in ("type", "action", "result", "request_id", "file_id",
                    "actor_sub", "actor_tenant", "reason"):
            field(audit, key)
        check_case(case, file_id, actor_sub, "org-a", set())


def timestamp(record, name):
    value = datetime.fromisoformat(text_field(record, name).replace("Z", "+00:00"))
    if value.utcoffset() is None:
        raise ValueError(f"{name} must include its UTC offset")
    return value


def check_s3_event(case, event_name):
    event = object_field(case, "cloudtrail")
    expect(
        event,
        eventSource="s3.amazonaws.com",
        eventName=event_name,
        errorCode="AccessDenied",
        requestID=text_field(case, "request_id"),
    )
    text_field(event, "eventID")


def check_s3(case_id, case):
    expect(case, http_status=403)
    if case_id != "11":
        text_field(case, "response_evidence")
    if case_id == "07":
        if timestamp(case, "observed_at") <= timestamp(case, "expires_at"):
            raise ValueError("the denial must have been observed after expiration")
    elif case_id == "08":
        expect(case, error_code="SignatureDoesNotMatch")
    elif case_id == "09":
        expect(case, error_code="AccessDenied")
        check_s3_event(case, "GetObject")
    elif case_id == "10":
        expect(case, transport="http")
    elif case_id == "11":
        if text_field(case, "variant") not in ("missing_sse_kms", "other_kms_key"):
            raise ValueError("variant must describe a tested SSE-KMS condition")
        check_s3_event(case, "PutObject")


def check_remediation(case):
    expect(object_field(case, "public_access_block"), **PUBLIC_ACCESS_BLOCK)
    event = object_field(case, "cloudtrail")
    expect(event, eventSource="s3.amazonaws.com", eventName="PutBucketPublicAccessBlock")
    if event.get("errorCode") is not None:
        raise ValueError("the remediation update must succeed")
    text_field(event, "eventID")
    parameters = object_field(event, "requestParameters")
    expect(parameters, bucketName=text_field(case, "bucket"))
    settings_key = "PublicAccessBlockConfiguration"
    if settings_key not in parameters:
        settings_key = "publicAccessBlockConfiguration"
    expect(object_field(parameters, settings_key), **PUBLIC_ACCESS_BLOCK)
    expect(object_field(event, "userIdentity"), arn=text_field(case, "remediator_session_arn"))
    text_field(case, "eventbridge_evidence")
    expect(case, email_received=True)
    text_field(case, "email_evidence")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidence", type=Path, help="JSON with recorded results and proof references")
    parser.add_argument("--group", choices=("all", *GROUPS), default="all")
    args = parser.parse_args()
    try:
        evidence = json.loads(args.evidence.read_text(encoding="utf-8-sig"))
        if not isinstance(evidence, dict):
            raise MissingEvidence("evidence must be a JSON object")
        synthetic = evidence.get("synthetic", False)
        if not isinstance(synthetic, bool):
            raise MissingEvidence("synthetic must be a boolean")
        cases = object_field(evidence, "cases")
    except (OSError, UnicodeError, ValueError) as error:
        print(f"BLOCKED {error}", file=sys.stderr)
        return 2

    selected = GROUPS if args.group == "all" else (args.group,)
    result_prefix = "SYNTHETIC " if synthetic else ""
    failed = blocked = False
    for group in selected:
        for case_id in GROUPS[group]:
            try:
                case = object_field(cases, case_id)
                if group == "api":
                    check_api(case_id, case)
                elif group == "s3":
                    check_s3(case_id, case)
                else:
                    check_remediation(case)
            except MissingEvidence as error:
                print(f"{result_prefix}BLOCKED WP5 #{case_id} — {error}")
                blocked = True
            except ValueError as error:
                print(f"{result_prefix}FAIL WP5 #{case_id} — {error}")
                failed = True
            else:
                print(f"{result_prefix}PASS WP5 #{case_id}")
    if failed:
        return 1
    return 2 if blocked else 0


if __name__ == "__main__":
    sys.exit(main())
