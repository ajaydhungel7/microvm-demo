#!/usr/bin/env bash
set -euo pipefail

STACK_NAME="microvm-demo"
REGION="us-east-1"
IMAGE_NAME="demo-sandbox"
BUCKET_SUFFIX="${1:?Usage: ./setup.sh <bucket-suffix>}"

echo ">> [1/5] Deploying base stack (bucket, build role, execution role)..."
aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name "$STACK_NAME" \
  --parameter-overrides BucketSuffix="$BUCKET_SUFFIX" \
  --capabilities CAPABILITY_NAMED_IAM \
  --region "$REGION"

BUCKET_NAME=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='BucketName'].OutputValue" --output text)
BUILD_ROLE_ARN=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='BuildRoleArn'].OutputValue" --output text)
EXEC_ROLE_ARN=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='ExecutionRoleArn'].OutputValue" --output text)
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

echo ">> [2/5] Packaging and uploading the Dockerfile..."
zip -j /tmp/docker-context.zip Dockerfile server.py
aws s3 cp /tmp/docker-context.zip "s3://${BUCKET_NAME}/docker-context.zip" --region "$REGION"

IMAGE_ARN="arn:aws:lambda:${REGION}:${ACCOUNT_ID}:microvm-image:${IMAGE_NAME}"

echo ">> [3/5] Building the MicroVM image (2-3 minutes)..."
CURRENT_STATE=$(aws lambda-microvms get-microvm-image --image-identifier "$IMAGE_ARN" --region "$REGION" \
  --query 'state' --output text 2>/dev/null || echo "NONE")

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
  echo "   Image already exists and is CREATED — skipping creation."
else
  aws lambda-microvms create-microvm-image \
    --name "$IMAGE_NAME" \
    --code-artifact "uri=s3://${BUCKET_NAME}/docker-context.zip" \
    --base-image-arn "arn:aws:lambda:${REGION}:aws:microvm-image:al2023-1" \
    --build-role-arn "$BUILD_ROLE_ARN" \
    --region "$REGION"
fi

echo ">> [4/5] Waiting for image to reach CREATED..."
while true; do
  STATE=$(aws lambda-microvms get-microvm-image \
    --image-identifier "$IMAGE_ARN" --region "$REGION" \
    --query 'state' --output text)
  echo "   state=$STATE"
  case "$STATE" in
    CREATED) break ;;
    CREATE_FAILED)
      echo "!! Build failed. Check CloudWatch logs: /aws/lambda/microvms/$IMAGE_NAME"
      exit 1 ;;
    *) sleep 10 ;;
  esac
done

echo ">> [5/5] Writing config.md..."
cat > config.md << CONF
Execution role: $EXEC_ROLE_ARN
Image ARN: $IMAGE_ARN
Region: $REGION
CONF

echo ">> Done. config.md:"
cat config.md