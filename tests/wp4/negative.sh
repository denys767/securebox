#!/usr/bin/env bash
# WP4 negative tests for the SecureBox files bucket.
# Each test attempts a FORBIDDEN action and expects it to be DENIED.
# Run in the Learner Lab terminal (AWS CLI already configured).

set -u
REGION="${AWS_REGION:-us-east-1}"
BUCKET="${BUCKET:-$(aws cloudformation list-exports --region "$REGION" \
  --query "Exports[?Name=='securebox-FilesBucketName'].Value | [0]" --output text)}"
TMP="$(mktemp)"; echo "securebox negative test" > "$TMP"

pass() { echo "PASS - $1 (denied as expected)"; }
fail() { echo "FAIL - $1 (was NOT denied!)"; }

echo "== WP4 negative tests against $BUCKET =="

# 1. Upload without SSE-KMS -> must be denied
if aws s3api put-object --bucket "$BUCKET" --key neg/no-kms.txt --body "$TMP" --region "$REGION" 2>/tmp/e1; then
  fail "1. upload without SSE-KMS"
else
  grep -qi "AccessDenied" /tmp/e1 && pass "1. upload without SSE-KMS" || fail "1. upload without SSE-KMS (other error)"
fi

# 2. Upload with AES256 instead of KMS -> must be denied
if aws s3api put-object --bucket "$BUCKET" --key neg/aes.txt --body "$TMP" --server-side-encryption AES256 --region "$REGION" 2>/tmp/e2; then
  fail "2. upload with AES256 (not KMS)"
else
  grep -qi "AccessDenied" /tmp/e2 && pass "2. upload with AES256 (not KMS)" || fail "2. upload with AES256"
fi

# 3. Anonymous (unsigned) request -> must be denied
if aws s3api get-object --bucket "$BUCKET" --key neg/x.txt /tmp/out.txt --no-sign-request --region "$REGION" 2>/tmp/e3; then
  fail "3. unsigned request"
else
  grep -qi -e "AccessDenied" -e "403" /tmp/e3 && pass "3. unsigned request" || fail "3. unsigned request"
fi

# 4. Plain HTTP request (no TLS) -> must be denied (403)
CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://$BUCKET.s3.$REGION.amazonaws.com/neg/x.txt")
[ "$CODE" = "403" ] && pass "4. HTTP without TLS (HTTP $CODE)" || fail "4. HTTP without TLS (HTTP $CODE)"

# 5. Make the bucket public via ACL -> must be blocked
if aws s3api put-bucket-acl --bucket "$BUCKET" --acl public-read --region "$REGION" 2>/tmp/e5; then
  fail "5. public-read ACL"
else
  grep -qi -e "AccessDenied" -e "AccessControlListNotSupported" /tmp/e5 && pass "5. public-read ACL (blocked)" || fail "5. public-read ACL"
fi

rm -f "$TMP"
echo "== done =="
