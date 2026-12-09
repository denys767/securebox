import os

import boto3
from botocore.exceptions import ClientError

s3 = boto3.client("s3")
sns = boto3.client("sns")

REQUIRED_SETTINGS = {
    "BlockPublicAcls": True,
    "IgnorePublicAcls": True,
    "BlockPublicPolicy": True,
    "RestrictPublicBuckets": True,
}


def lambda_handler(event, context):
    bucket = os.environ["FILES_BUCKET"]
    detail = event.get("detail") or {}
    request = detail.get("requestParameters") or {}

    if request.get("bucketName") != bucket or detail.get("errorCode"):
        return {"status": "ignored"}

    bucket_args = {
        "Bucket": bucket,
        "ExpectedBucketOwner": os.environ["BUCKET_OWNER"],
    }

    try:
        current = s3.get_public_access_block(**bucket_args)[
            "PublicAccessBlockConfiguration"
        ]
    except ClientError as error:
        if error.response["Error"]["Code"] != "NoSuchPublicAccessBlockConfiguration":
            raise
        current = {}

    if all(current.get(setting) is True for setting in REQUIRED_SETTINGS):
        return {"status": "already-protected", "bucket": bucket}

    s3.put_public_access_block(
        **bucket_args,
        PublicAccessBlockConfiguration=REQUIRED_SETTINGS,
    )
    sns.publish(
        TopicArn=os.environ["ALERTS_TOPIC_ARN"],
        Subject="SecureBox restored S3 Block Public Access",
        Message=f"Restored all four Block Public Access settings on {bucket}.",
    )

    return {"status": "restored", "bucket": bucket}
