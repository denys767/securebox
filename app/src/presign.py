import os

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

# SigV4 is mandatory: S3 rejects SSE-KMS requests signed with SigV2
# ("Requests specifying Server Side Encryption with AWS KMS managed keys require
# AWS Signature Version 4"), and the bucket policy limits s3:signatureAge, which
# only exists for SigV4. Regional virtual-hosted endpoint keeps the signature valid.
s3 = boto3.client(
    's3',
    region_name=os.environ.get('AWS_REGION', 'us-east-1'),
    config=Config(signature_version='s3v4', s3={'addressing_style': 'virtual'}),
)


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
