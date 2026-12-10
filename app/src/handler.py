import json
import os
import traceback
from decimal import Decimal

from auth import get_caller
from db import (
    ensure_user, create_file_record, get_file, list_tenant_files,
    get_grant, get_user, create_grant_record, update_grant_record,
    delete_grant_record, update_file_status, list_tenant_users,
)
from presign import generate_upload_url, generate_download_url, head_object
from audit import audit

TABLE = os.environ['TABLE_NAME']
BUCKET = os.environ['BUCKET_NAME']
KMS_KEY = os.environ['KMS_KEY_ARN']
TTL = int(os.environ.get('URL_TTL_SECONDS', '300'))

ROUTES = {
    ('POST', '/files'): 'create_file',
    ('GET', '/files'): 'list_files',
    ('POST', '/files/{id}/confirm'): 'confirm_upload',
    ('GET', '/files/{id}/download'): 'download',
    ('POST', '/files/{id}/grants'): 'create_grant',
    ('PATCH', '/files/{id}/grants/{user}'): 'update_grant',
    ('DELETE', '/files/{id}/grants/{user}'): 'delete_grant',
    ('GET', '/users'): 'list_users',
}


def lambda_handler(event, context):
    try:
        caller = get_caller(event)
        if not caller['sub'] or not caller['tenant_id']:
            return _resp(401, {'error': 'MISSING_IDENTITY'})

        ensure_user(TABLE, caller)

        key = (event['httpMethod'], event['resource'])
        route = ROUTES.get(key)
        if not route:
            return _resp(404, {'error': 'NOT_FOUND'})

        handler_fn = globals()[f'_handle_{route}']
        return handler_fn(event, caller)
    except Exception:
        traceback.print_exc()
        return _resp(500, {'error': 'INTERNAL_ERROR'})


# --------------- route handlers ---------------

def _handle_create_file(event, caller):
    body = _body(event)
    if body is None:
        return _resp(400, {'error': 'INVALID_JSON'})

    name = (body.get('name') or '').strip()
    size = body.get('size')
    content_type = body.get('content_type', 'application/octet-stream')

    if not name or len(name) > 255:
        return _resp(400, {'error': 'INVALID_INPUT'})
    if not isinstance(size, int) or size < 1 or size > 104857600:
        return _resp(400, {'error': 'INVALID_INPUT'})

    rec = create_file_record(TABLE, caller, name, size, content_type)
    url, headers = generate_upload_url(BUCKET, rec['s3_key'], content_type, KMS_KEY, TTL)

    audit(caller, 'UPLOAD', rec['file_id'], result='ALLOW')

    return _resp(201, {
        'file_id': rec['file_id'],
        'upload_url': url,
        'expires_in': TTL,
        'required_headers': headers,
    })


def _handle_list_files(event, caller):
    files = list_tenant_files(TABLE, caller)
    return _resp(200, {'files': files})


def _handle_list_users(event, caller):
    # Colleagues of the caller's own tenant only: the tenant comes from the JWT, never from the request.
    users = [u for u in list_tenant_users(TABLE, caller['tenant_id']) if u['sub'] != caller['sub']]
    return _resp(200, {'users': users})


def _handle_confirm_upload(event, caller):
    file_id = event['pathParameters']['id']
    f = get_file(TABLE, caller['tenant_id'], file_id)

    if not f:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NOT_FOUND_IN_TENANT')
        return _resp(404, {'error': 'NOT_FOUND'})

    if f['owner_sub'] != caller['sub']:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NOT_OWNER')
        return _resp(403, {'error': 'FORBIDDEN'})

    if not head_object(BUCKET, f['s3_key']):
        return _resp(409, {'error': 'OBJECT_NOT_UPLOADED'})

    updated = update_file_status(TABLE, caller['tenant_id'], file_id, 'ACTIVE')
    return _resp(200, updated)


def _handle_download(event, caller):
    file_id = event['pathParameters']['id']
    f = get_file(TABLE, caller['tenant_id'], file_id)

    if not f:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NOT_FOUND_IN_TENANT')
        return _resp(404, {'error': 'NOT_FOUND'})

    if f['owner_sub'] != caller['sub']:
        grant = get_grant(TABLE, caller['tenant_id'], file_id, caller['sub'])
        if not grant:
            audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_GRANT')
            return _resp(404, {'error': 'NOT_FOUND'})
        if not grant.get('can_download'):
            audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_DOWNLOAD_RIGHT')
            return _resp(403, {'error': 'FORBIDDEN'})

    url = generate_download_url(BUCKET, f['s3_key'], f['name'], TTL)
    audit(caller, 'DOWNLOAD_URL_ISSUED', file_id, result='ALLOW')

    return _resp(200, {'download_url': url, 'expires_in': TTL})


def _handle_create_grant(event, caller):
    file_id = event['pathParameters']['id']
    body = _body(event)
    if body is None:
        return _resp(400, {'error': 'INVALID_JSON'})

    target_sub = (body.get('user_sub') or '').strip()
    can_download = body.get('can_download', True)
    can_share = body.get('can_share', False)

    if not target_sub:
        return _resp(400, {'error': 'INVALID_INPUT'})
    if target_sub == caller['sub']:
        return _resp(400, {'error': 'INVALID_INPUT'})

    f = get_file(TABLE, caller['tenant_id'], file_id)
    if not f:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NOT_FOUND_IN_TENANT', target_user=target_sub)
        return _resp(404, {'error': 'NOT_FOUND'})

    if not _visible(f, caller):
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_GRANT', target_user=target_sub)
        return _resp(404, {'error': 'NOT_FOUND'})

    actor_can_share, actor_can_download = _actor_permissions(f, caller)

    if not actor_can_share:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_SHARE_RIGHT', target_user=target_sub)
        return _resp(403, {'error': 'FORBIDDEN'})

    if (can_download and not actor_can_download) or (can_share and not actor_can_share):
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='PRIVILEGE_ESCALATION', target_user=target_sub)
        return _resp(403, {'error': 'FORBIDDEN'})

    target = get_user(TABLE, caller['tenant_id'], target_sub)
    if not target:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='CROSS_TENANT_SHARE', target_user=target_sub)
        return _resp(403, {'error': 'FORBIDDEN'})

    grant = create_grant_record(TABLE, caller, file_id, target_sub, can_download, can_share)
    audit(caller, 'SHARE_GRANTED', file_id, result='ALLOW', target_user=target_sub)
    return _resp(201, grant)


def _handle_update_grant(event, caller):
    file_id = event['pathParameters']['id']
    target_sub = event['pathParameters']['user']
    body = _body(event)
    if body is None or not body:
        return _resp(400, {'error': 'INVALID_INPUT'})

    f = get_file(TABLE, caller['tenant_id'], file_id)
    if not f:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NOT_FOUND_IN_TENANT', target_user=target_sub)
        return _resp(404, {'error': 'NOT_FOUND'})

    if not _visible(f, caller):
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_GRANT', target_user=target_sub)
        return _resp(404, {'error': 'NOT_FOUND'})

    actor_can_share, _ = _actor_permissions(f, caller)
    if not actor_can_share:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_SHARE_RIGHT', target_user=target_sub)
        return _resp(403, {'error': 'FORBIDDEN'})

    existing = get_grant(TABLE, caller['tenant_id'], file_id, target_sub)
    if not existing:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NOT_FOUND_IN_TENANT', target_user=target_sub)
        return _resp(404, {'error': 'NOT_FOUND'})

    # Contract: access granted is never wider than the actor's own rights.
    _, actor_can_download = _actor_permissions(f, caller)
    if body.get('can_download') and not actor_can_download:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='PRIVILEGE_ESCALATION', target_user=target_sub)
        return _resp(403, {'error': 'FORBIDDEN'})

    updated = update_grant_record(TABLE, caller, file_id, target_sub, body)
    audit(caller, 'PERMISSION_CHANGED', file_id, result='ALLOW', target_user=target_sub)
    return _resp(200, updated)


def _handle_delete_grant(event, caller):
    file_id = event['pathParameters']['id']
    target_sub = event['pathParameters']['user']

    f = get_file(TABLE, caller['tenant_id'], file_id)
    if not f:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NOT_FOUND_IN_TENANT', target_user=target_sub)
        return _resp(404, {'error': 'NOT_FOUND'})

    if not _visible(f, caller):
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_GRANT', target_user=target_sub)
        return _resp(404, {'error': 'NOT_FOUND'})

    actor_can_share, _ = _actor_permissions(f, caller)
    if not actor_can_share:
        audit(caller, 'ACCESS_DENIED', file_id, result='DENY', reason='NO_SHARE_RIGHT', target_user=target_sub)
        return _resp(403, {'error': 'FORBIDDEN'})

    existing = get_grant(TABLE, caller['tenant_id'], file_id, target_sub)
    if not existing:
        return _resp(404, {'error': 'NOT_FOUND'})

    delete_grant_record(TABLE, caller['tenant_id'], file_id, target_sub)
    audit(caller, 'SHARE_REVOKED', file_id, result='ALLOW', target_user=target_sub)
    return _resp(204, None)


# --------------- helpers ---------------

def _visible(file_record, caller):
    # Contract: a file is visible to its owner, a grantee, or a tenant-admin of the same tenant.
    if file_record['owner_sub'] == caller['sub'] or 'tenant-admin' in caller['groups']:
        return True
    return get_grant(TABLE, caller['tenant_id'], file_record['file_id'], caller['sub']) is not None


def _actor_permissions(file_record, caller):
    if file_record['owner_sub'] == caller['sub']:
        return True, True
    if 'tenant-admin' in caller['groups']:
        return True, True
    grant = get_grant(TABLE, caller['tenant_id'], file_record['file_id'], caller['sub'])
    if grant and grant.get('can_share'):
        return True, bool(grant.get('can_download'))
    return False, False


def _body(event):
    try:
        return json.loads(event.get('body') or '{}')
    except (json.JSONDecodeError, TypeError):
        return None


def _json_serial(obj):
    if isinstance(obj, Decimal):
        return int(obj) if obj % 1 == 0 else float(obj)
    return str(obj)


def _resp(code, body):
    return {
        'statusCode': code,
        'headers': {
            'Content-Type': 'application/json',
            'Access-Control-Allow-Origin': '*',
            'Access-Control-Allow-Headers': 'Content-Type,Authorization',
            'Access-Control-Allow-Methods': 'GET,POST,PATCH,DELETE,OPTIONS',
        },
        'body': json.dumps(body, default=_json_serial) if body else '',
    }
