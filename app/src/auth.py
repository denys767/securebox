import re


def get_caller(event):
    claims = event.get('requestContext', {}).get('authorizer', {}).get('claims', {})
    groups_raw = claims.get('cognito:groups', '')
    groups_raw = re.sub(r'[\[\]\s]', '', groups_raw)
    groups = [g for g in groups_raw.split(',') if g]

    return {
        'sub': claims.get('sub'),
        'email': claims.get('email'),
        'tenant_id': claims.get('custom:tenant_id'),
        'groups': groups,
        'source_ip': event.get('requestContext', {}).get('identity', {}).get('sourceIp'),
        'request_id': event.get('requestContext', {}).get('requestId', ''),
    }
