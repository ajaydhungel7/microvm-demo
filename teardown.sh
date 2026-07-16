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

image_state() {
  aws lambda-microvms get-microvm-image --image-identifier "$IMAGE_ARN" --region "$REGION" \
    --query 'state' --output text 2>/dev/null || echo "NONE"
}

image_exists() {
  local state
  state=$(image_state)
  [ "$state" != "NONE" ] && [ "$state" != "DELETING" ]
}

if ! stack_exists "$STACK_NAME" && ! image_exists; then
  echo ">> Nothing to tear down."
  rm -f config.md
  exit 0
fi

# Terminate any active MicroVMs automatically
echo ">> Checking for active MicroVMs..."
ACTIVE=$(aws lambda-microvms list-microvms --region "$REGION" \
  --query 'items[?state==`RUNNING` || state==`SUSPENDED` || state==`SUSPENDING`].microvmId' \
  --output text 2>/dev/null || true)

if [ -n "$ACTIVE" ]; then
  for ID in $ACTIVE; do
    echo "   Terminating $ID..."
    aws lambda-microvms terminate-microvm --microvm-identifier "$ID" --region "$REGION" || true
  done
  echo "   Waiting for MicroVMs to terminate..."
  sleep 10
else
  echo "   No active MicroVMs found."
fi

if stack_exists "$STACK_NAME"; then
  BUCKET_NAME=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$REGION" \
    --query "Stacks[0].Outputs[?OutputKey=='BucketName'].OutputValue" --output text)
else
  BUCKET_NAME=""
fi

# Delete image and wait for it to finish deleting
if image_exists; then
  echo ">> [1/3] Deleting MicroVM image..."
  aws lambda-microvms delete-microvm-image --image-identifier "$IMAGE_ARN" --region "$REGION"
  echo "   Waiting for image deletion..."
  while true; do
    STATE=$(image_state)
    [ "$STATE" = "NONE" ] && break
    [ "$STATE" = "DELETING" ] && sleep 10 && continue
    echo "   Unexpected image state: $STATE — stopping wait."
    break
  done
  echo "   Image deleted."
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
