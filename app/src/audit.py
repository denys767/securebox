import json
from datetime import datetime, timezone


def audit(caller, action, file_id=None, result='ALLOW', reason=None, target_user=None):
    if result == 'DENY':
        action = 'ACCESS_DENIED'

    event = {
        'type': 'AUDIT',
        'ts': datetime.now(timezone.utc).isoformat(),
        'request_id': caller.get('request_id', ''),
        'actor_sub': caller.get('sub'),
        'actor_tenant': caller.get('tenant_id'),
        'action': action,
        'file_id': file_id,
        'target_user': target_user,
        'result': result,
        'reason': reason,
        'source_ip': caller.get('source_ip'),
    }
    print(json.dumps(event, default=str), flush=True)
