#!/usr/bin/env bash
# Prints the claims of a JWT. Use: identity/decode-jwt.sh "$TOKEN"
python3 -c '
import base64, json, sys
p = sys.argv[1].split(".")[1]
p += "=" * (-len(p) % 4)
print(json.dumps(json.loads(base64.urlsafe_b64decode(p)), indent=2))
' "$1"
