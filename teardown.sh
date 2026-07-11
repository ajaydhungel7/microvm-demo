#!/usr/bin/env bash
set -euo pipefail

STACK_NAME="microvm-demo"
REGION="us-east-1"
IMAGE_NAME="demo-sandbox"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
IMAGE_ARN="arn:aws:lambda:${REGION}:${ACCOUNT_ID}:microvm-image:${IMAGE_NAME}"

stack_exists() {
  aws cloudformation describe-stacks --stack-name "$1" --region "$REGION" >/dev/null 2>&1
}

image_exists() {
  local state
  state=$(aws lambda-microvms get-microvm-image --image-identifier "$IMAGE_ARN" --region "$REGION" \
    --query 'state' --output text 2>/dev/null || echo "NONE")
  [ "$state" != "NONE" ] && [ "$state" != "DELETING" ]
}

if ! stack_exists "$STACK_NAME" && ! image_exists; then
  echo ">> Nothing to tear down."
  rm -f config.md
  exit 0
fi

echo ">> Checking for running MicroVMs (not CloudFormation-managed —"
echo "   won't be cleaned up by this script)..."
aws lambda-microvms list-microvms --region "$REGION" \
  --query 'items[?state==`RUNNING` || state==`SUSPENDED`]' --output table || true
echo ">> If any are listed above, terminate them first:"
echo "   aws lambda-microvms terminate-microvm --microvm-identifier <id> --region $REGION"
read -p ">> Press Enter once confirmed clear, or Ctrl+C to abort..."

if stack_exists "$STACK_NAME"; then
  BUCKET_NAME=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
    --query "Stacks[0].Outputs[?OutputKey=='BucketName'].OutputValue" --output text)
else
  BUCKET_NAME=""
fi

if image_exists; then
  echo ">> [1/3] Deleting MicroVM image..."
  aws lambda-microvms delete-microvm-image --image-identifier "$IMAGE_ARN" --region "$REGION"
else
  echo ">> [1/3] No image found — skipping."
fi

if [ -n "$BUCKET_NAME" ]; then
  echo ">> [2/3] Emptying S3 bucket ($BUCKET_NAME)..."
  aws s3 rm "s3://${BUCKET_NAME}" --recursive --region "$REGION" || true
else
  echo ">> [2/3] No bucket found — skipping."
fi

if stack_exists "$STACK_NAME"; then
  echo ">> [3/3] Deleting base stack..."
  aws cloudformation delete-stack --stack-name "$STACK_NAME" --region "$REGION"
  aws cloudformation wait stack-delete-complete --stack-name "$STACK_NAME" --region "$REGION"
else
  echo ">> [3/3] Base stack doesn't exist — skipping."
fi

echo ">> Done."
rm -f config.md