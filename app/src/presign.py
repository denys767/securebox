import boto3
from botocore.exceptions import ClientError

s3 = boto3.client('s3')


def generate_upload_url(bucket, s3_key, content_type, kms_key_arn, ttl):
    required_headers = {
        'x-amz-server-side-encryption': 'aws:kms',
        'x-amz-server-side-encryption-aws-kms-key-id': kms_key_arn,
    }
    url = s3.generate_presigned_url(
        'put_object',
        Params={
            'Bucket': bucket,
            'Key': s3_key,
            'ContentType': content_type,
            'ServerSideEncryption': 'aws:kms',
            'SSEKMSKeyId': kms_key_arn,
        },
        ExpiresIn=ttl,
    )
    return url, required_headers


def generate_download_url(bucket, s3_key, filename, ttl):
    safe_name = filename.replace('"', '\\"')
    url = s3.generate_presigned_url(
        'get_object',
        Params={
            'Bucket': bucket,
            'Key': s3_key,
            'ResponseContentDisposition': f'attachment; filename="{safe_name}"',
        },
        ExpiresIn=ttl,
    )
    return url


def head_object(bucket, s3_key):
    try:
        s3.head_object(Bucket=bucket, Key=s3_key)
        return True
    except ClientError:
        return False
