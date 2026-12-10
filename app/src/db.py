import uuid
from datetime import datetime, timezone

import boto3
from botocore.exceptions import ClientError
from boto3.dynamodb.conditions import Key

dynamodb = boto3.resource('dynamodb')


def _table(name):
    return dynamodb.Table(name)


def ensure_user(table_name, caller):
    table = _table(table_name)
    try:
        table.put_item(
            Item={
                'PK': f"TENANT#{caller['tenant_id']}",
                'SK': f"USER#{caller['sub']}",
                'email': caller.get('email', ''),
                'role': 'tenant-admin' if 'tenant-admin' in caller.get('groups', []) else 'member',
            },
            ConditionExpression='attribute_not_exists(PK) AND attribute_not_exists(SK)',
        )
    except ClientError as e:
        if e.response['Error']['Code'] != 'ConditionalCheckFailedException':
            raise


def get_user(table_name, tenant_id, user_sub):
    resp = _table(table_name).get_item(
        Key={'PK': f'TENANT#{tenant_id}', 'SK': f'USER#{user_sub}'}
    )
    return resp.get('Item')


def list_tenant_users(table_name, tenant_id):
    # Users appear here after their first authenticated API call (ensure_user).
    resp = _table(table_name).query(
        KeyConditionExpression=Key('PK').eq(f'TENANT#{tenant_id}') & Key('SK').begins_with('USER#'),
    )
    return [
        {'sub': i['SK'][len('USER#'):], 'email': i.get('email', ''), 'role': i.get('role', 'member')}
        for i in resp.get('Items', [])
    ]


def create_file_record(table_name, caller, name, size, content_type):
    file_id = str(uuid.uuid4())
    s3_key = f"tenants/{caller['tenant_id']}/{file_id}"
    now = datetime.now(timezone.utc).isoformat()
    item = {
        'PK': f"TENANT#{caller['tenant_id']}",
        'SK': f"FILE#{file_id}",
        'file_id': file_id,
        'owner_sub': caller['sub'],
        'name': name,
        's3_key': s3_key,
        'size': size,
        'content_type': content_type,
        'status': 'PENDING',
        'created_at': now,
    }
    _table(table_name).put_item(Item=item)
    return item


def get_file(table_name, tenant_id, file_id):
    resp = _table(table_name).get_item(
        Key={'PK': f'TENANT#{tenant_id}', 'SK': f'FILE#{file_id}'}
    )
    return resp.get('Item')


def update_file_status(table_name, tenant_id, file_id, status):
    resp = _table(table_name).update_item(
        Key={'PK': f'TENANT#{tenant_id}', 'SK': f'FILE#{file_id}'},
        UpdateExpression='SET #s = :s',
        ExpressionAttributeNames={'#s': 'status'},
        ExpressionAttributeValues={':s': status},
        ReturnValues='ALL_NEW',
    )
    return _file_view(resp['Attributes'])


def list_tenant_files(table_name, caller):
    resp = _table(table_name).query(
        KeyConditionExpression=Key('PK').eq(f"TENANT#{caller['tenant_id']}") & Key('SK').begins_with('FILE#'),
    )
    files = {}
    grants = {}
    for item in resp.get('Items', []):
        sk = item['SK']
        if '#GRANT#' in sk:
            parts = sk.split('#GRANT#')
            fid = parts[0].replace('FILE#', '')
            uid = parts[1]
            grants.setdefault(fid, {})[uid] = item
        else:
            fid = sk.replace('FILE#', '')
            files[fid] = item

    result = []
    for fid, f in files.items():
        is_owner = f.get('owner_sub') == caller['sub']
        user_grant = grants.get(fid, {}).get(caller['sub'])
        is_admin = 'tenant-admin' in caller.get('groups', [])
        if not (is_owner or user_grant or is_admin):
            continue
        view = _file_view(f)
        if is_owner:
            view['access'] = {'owner': True, 'can_download': True, 'can_share': True}
        elif is_admin:
            view['access'] = {'owner': False, 'can_download': True, 'can_share': True}
        else:
            view['access'] = {
                'owner': False,
                'can_download': bool(user_grant.get('can_download')),
                'can_share': bool(user_grant.get('can_share')),
            }
        result.append(view)
    return result


def get_grant(table_name, tenant_id, file_id, user_sub):
    resp = _table(table_name).get_item(
        Key={'PK': f'TENANT#{tenant_id}', 'SK': f'FILE#{file_id}#GRANT#{user_sub}'}
    )
    return resp.get('Item')


def create_grant_record(table_name, caller, file_id, target_sub, can_download, can_share):
    now = datetime.now(timezone.utc).isoformat()
    item = {
        'PK': f"TENANT#{caller['tenant_id']}",
        'SK': f"FILE#{file_id}#GRANT#{target_sub}",
        'file_id': file_id,
        'user_sub': target_sub,
        'can_download': can_download,
        'can_share': can_share,
        'granted_by': caller['sub'],
        'granted_at': now,
    }
    _table(table_name).put_item(Item=item)
    return _grant_view(item)


def update_grant_record(table_name, caller, file_id, target_sub, updates):
    expr_parts, names, values = [], {}, {}
    for field in ('can_download', 'can_share'):
        if field in updates:
            expr_parts.append(f'#{field} = :{field}')
            names[f'#{field}'] = field
            values[f':{field}'] = updates[field]
    if not expr_parts:
        item = get_grant(table_name, caller['tenant_id'], file_id, target_sub)
        return _grant_view(item) if item else None
    resp = _table(table_name).update_item(
        Key={'PK': f"TENANT#{caller['tenant_id']}", 'SK': f'FILE#{file_id}#GRANT#{target_sub}'},
        UpdateExpression='SET ' + ', '.join(expr_parts),
        ExpressionAttributeNames=names,
        ExpressionAttributeValues=values,
        ReturnValues='ALL_NEW',
    )
    return _grant_view(resp['Attributes'])


def delete_grant_record(table_name, tenant_id, file_id, target_sub):
    _table(table_name).delete_item(
        Key={'PK': f'TENANT#{tenant_id}', 'SK': f'FILE#{file_id}#GRANT#{target_sub}'}
    )


def _file_view(item):
    return {
        'file_id': item.get('file_id'),
        'name': item.get('name'),
        'owner_sub': item.get('owner_sub'),
        'size': item.get('size'),
        'status': item.get('status'),
        'created_at': item.get('created_at'),
    }


def _grant_view(item):
    return {
        'file_id': item.get('file_id'),
        'user_sub': item.get('user_sub'),
        'can_download': item.get('can_download'),
        'can_share': item.get('can_share'),
        'granted_by': item.get('granted_by'),
        'granted_at': item.get('granted_at'),
    }
