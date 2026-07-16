#!/usr/bin/env bash
# Exit immediately on error, treat unset variables as errors, fail on pipe errors
set -euo pipefail

# Name of the CloudFormation stack that creates the S3 bucket and IAM roles
STACK_NAME="microvm-demo"
# AWS region where everything is deployed
REGION="us-east-1"
# Name of the MicroVM image to build (used as both the image name and log stream name)
IMAGE_NAME="demo-sandbox"
# Unique suffix for the S3 bucket name — required as the first argument to this script
BUCKET_SUFFIX="${1:?Usage: ./setup.sh <bucket-suffix>}"

echo ">> [1/5] Deploying base stack (bucket, build role, execution role)..."
# Deploy (or update) the CloudFormation stack that provisions:
#   - An S3 bucket to hold the Docker build context zip
#   - MicrovmBuildRole: assumed by the image build process to pull from S3 and write logs
#   - MicrovmExecutionRole: assumed by the running MicroVM instance
# CAPABILITY_NAMED_IAM is required because the template creates named IAM roles
aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name "$STACK_NAME" \
  --parameter-overrides BucketSuffix="$BUCKET_SUFFIX" \
  --capabilities CAPABILITY_NAMED_IAM \
  --region "$REGION"

# Read the stack outputs to get the resource names/ARNs created above
BUCKET_NAME=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='BucketName'].OutputValue" --output text)
BUILD_ROLE_ARN=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='BuildRoleArn'].OutputValue" --output text)
EXEC_ROLE_ARN=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='ExecutionRoleArn'].OutputValue" --output text)
# Get the AWS account ID — needed to construct the image ARN
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

echo ">> [2/5] Packaging and uploading the Dockerfile..."
# Zip the Dockerfile and server.py together as the Docker build context
# -j strips directory paths so both files land at the root of the zip
zip -j /tmp/docker-context.zip Dockerfile server.py
# Upload the zip to S3 so the MicroVM image builder can pull it during the build
aws s3 cp /tmp/docker-context.zip "s3://${BUCKET_NAME}/docker-context.zip" --region "$REGION"

# Construct the full ARN for the MicroVM image we're about to create
IMAGE_ARN="arn:aws:lambda:${REGION}:${ACCOUNT_ID}:microvm-image:${IMAGE_NAME}"

echo ">> [3/5] Building the MicroVM image (2-3 minutes)..."
# Check if an image with this name already exists (e.g. from a previous run)
# Falls back to "NONE" if the image doesn't exist or the call fails
CURRENT_STATE=$(aws lambda-microvms get-microvm-image --image-identifier "$IMAGE_ARN" --region "$REGION" \
  --query 'state' --output text 2>/dev/null || echo "NONE")

# If a previous teardown is still in progress, wait for it to finish before creating a new image
if [ "$CURRENT_STATE" == "DELETING" ]; then
  echo "   Image is still deleting from a previous run — waiting for that to finish first..."
  while [ "$CURRENT_STATE" == "DELETING" ]; do
    sleep 10
    CURRENT_STATE=$(aws lambda-microvms get-microvm-image --image-identifier "$IMAGE_ARN" --region "$REGION" \
      --query 'state' --output text 2>/dev/null || echo "NONE")
    echo "   state=$CURRENT_STATE"
  done
fi

if [ "$CURRENT_STATE" == "CREATED" ]; then
  # Image already exists and is ready — skip the build to save time
  echo "   Image already exists — skipping creation."
else
  # Kick off the image build:
  #   --code-artifact: the S3 zip containing the Dockerfile and server.py
  #   --base-image-arn: the AWS-managed AL2023 base image to build on top of
  #   --build-role-arn: IAM role the builder assumes to access S3 and write logs
  aws lambda-microvms create-microvm-image \
    --name "$IMAGE_NAME" \
    --code-artifact "uri=s3://${BUCKET_NAME}/docker-context.zip" \
    --base-image-arn "arn:aws:lambda:${REGION}:aws:microvm-image:al2023-1" \
    --build-role-arn "$BUILD_ROLE_ARN" \
    --region "$REGION"
fi

echo ">> [4/5] Waiting for image to reach CREATED..."
# Poll every 10 seconds until the image build completes or fails
# Build logs are streamed to CloudWatch at /aws/lambda-microvms/<image-name>
while true; do
  STATE=$(aws lambda-microvms get-microvm-image \
    --image-identifier "$IMAGE_ARN" --region "$REGION" \
    --query 'state' --output text)
  echo "   state=$STATE"
  case "$STATE" in
    CREATED) break ;;  # Build succeeded — continue to next step
    CREATE_FAILED)
      # Build failed — print the log group path and exit with error
      echo "!! Build failed. Check CloudWatch logs: /aws/lambda-microvms/$IMAGE_NAME"
      exit 1 ;;
    *) sleep 10 ;;  # Still building — keep polling
  esac
done

echo ">> [5/5] Writing config.md..."
# Write the key resource identifiers to config.md so Claude Code (or a human)
# can reference them when launching MicroVMs without re-querying AWS
cat > config.md << CONF
Execution role: $EXEC_ROLE_ARN
Image ARN: $IMAGE_ARN
Region: $REGION
CONF

echo ">> Done. config.md:"
cat config.md
