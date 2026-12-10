"""SecureBox architecture diagram (AWS icons).

Same engine as the AWS Diagram MCP server (awslabs.aws-diagram-mcp-server): the Python
`diagrams` package + Graphviz.

    pip install diagrams && sudo dnf install -y graphviz   # CloudShell / Amazon Linux
    python3 docs/architecture/diagram.py                   # -> docs/architecture/securebox-architecture.png
"""
from pathlib import Path

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import Lambda
from diagrams.aws.database import Dynamodb
from diagrams.aws.general import Users
from diagrams.aws.integration import Eventbridge, SNS
from diagrams.aws.management import Cloudtrail, Cloudwatch, CloudwatchAlarm, Config, ParameterStore
from diagrams.aws.network import APIGateway, Endpoint
from diagrams.aws.security import Cognito, KMS, SecretsManager
from diagrams.aws.storage import Backup, S3

KSE_BLUE = "#05006B"
OUT = Path(__file__).with_name("securebox-architecture")

graph_attr = {
    "fontsize": "22",
    "fontname": "Helvetica",
    "bgcolor": "white",
    "pad": "0.4",
    "nodesep": "0.6",
    "ranksep": "1.0",
    "splines": "spline",
    "labeljust": "l",
}
node_attr = {"fontname": "Helvetica", "fontsize": "12"}
edge_attr = {"fontname": "Helvetica", "fontsize": "11", "color": "#4B5563"}


def blue(label=""):
    return Edge(label=label, color=KSE_BLUE, penwidth="2")


def dashed(label=""):
    return Edge(label=label, style="dashed", color="#6B7280")


with Diagram(
    "SecureBox — multi-tenant secure file sharing (us-east-1)",
    filename=str(OUT),
    outformat="png",
    show=False,
    direction="LR",
    graph_attr=graph_attr,
    node_attr=node_attr,
    edge_attr=edge_attr,
):
    users = Users("Users\norg-a / org-b")

    with Cluster("Identity (WP3)"):
        cognito = Cognito("Cognito User Pool\nTOTP MFA, groups\ncustom:tenant_id")

    with Cluster("Application (WP2)"):
        api = APIGateway("API Gateway\nCognito authorizer\nthrottling, access logs")

        with Cluster("VPC 10.20.0.0/16 · 2 AZ · no IGW / NAT (WP1)"):
            with Cluster("Private subnets a / b"):
                fn = Lambda("securebox-api\ntenant + grant checks\npresigned URL 300 s")
            ep_ddb = Endpoint("Gateway endpoint\nDynamoDB")
            ep_s3 = Endpoint("Gateway endpoint\nS3")

    with Cluster("Data protection (WP4)"):
        table = Dynamodb("DynamoDB\nPK TENANT#id · PITR")
        files = S3("S3 files\nSSE-KMS · BPA · TLS-only\nversioning")
        kms = KMS("KMS CMK\nrotation")
        backup = Backup("AWS Backup\ndaily")
        ssm = ParameterStore("Parameter Store\nURL TTL = 300")
        secret = SecretsManager("Secrets Manager\nalerts webhook")
        logs_bucket = S3("S3 logs\ncloudtrail/ s3-access/")

    with Cluster("Monitoring & automation (WP5)"):
        audit = Cloudwatch("CloudWatch Logs\n/aws/lambda/securebox-api")
        alarm = CloudwatchAlarm("Metric filter → alarm\nresult = DENY")
        sns = SNS("SNS alerts\nemail")
        trail = Cloudtrail("CloudTrail\nmgmt + S3 data events")
        events = Eventbridge("EventBridge\nPutBucketPolicy / ACL / BPA")
        remediate = Lambda("remediate-bpa\nrestores Block Public Access")
        config = Config("AWS Config rules\npublic / SSE / SSL / trail")

    # main request path (drives the left-to-right layout)
    users >> blue("1. sign in + TOTP") >> cognito
    cognito >> blue("JWT") >> api
    api >> blue("2. HTTPS + JWT") >> fn
    fn >> ep_ddb >> table
    fn >> Edge(label="HeadObject") >> ep_s3 >> files
    users >> Edge(label="3–4. presigned PUT / GET, TLS", color=KSE_BLUE, penwidth="2", constraint="false") >> files

    # data protection
    kms >> dashed("encrypts") >> files
    kms >> dashed() >> table
    backup >> dashed("daily") >> table
    ssm >> Edge(style="dashed", color="#6B7280", constraint="false") >> fn
    files >> dashed("access logs") >> logs_bucket

    # monitoring & automation
    fn >> Edge(label="audit JSON", constraint="false") >> audit
    audit >> alarm >> sns
    files >> Edge(style="dotted", color="#6B7280") >> trail
    trail >> events >> remediate >> sns
    remediate >> Edge(label="restore BPA", color="#B91C1C", constraint="false") >> files
    trail >> Edge(style="dashed", color="#6B7280", constraint="false") >> logs_bucket
    files >> Edge(style="dotted", color="#6B7280") >> config
    secret >> Edge(style="dashed", color="#6B7280", constraint="false") >> sns
