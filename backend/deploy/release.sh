#!/usr/bin/env bash
# Builds the image, pushes it to ECR, and points the Lambda at it. Needs docker
# (colima), the AWS CLI signed in, and docker-credential-helper-ecr registered for the
# registry (see README.md).
set -euo pipefail
cd "$(dirname "$0")/.."

REGION=us-east-2
ACCOUNT=042906007357
REPO=$ACCOUNT.dkr.ecr.$REGION.amazonaws.com/mathdb-backend
FUNCTION=mathdb-api
TAG=$(date +%Y%m%d-%H%M)-$(git rev-parse --short HEAD)

uv run pytest -q
docker build --platform linux/arm64 --provenance=false -t "$REPO:$TAG" .
docker push "$REPO:$TAG"
DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' "$REPO:$TAG")

aws lambda update-function-code --region $REGION --function-name $FUNCTION --image-uri "$DIGEST" >/dev/null
aws lambda wait function-updated-v2 --region $REGION --function-name $FUNCTION
URL=$(aws lambda get-function-url-config --region $REGION --function-name $FUNCTION --query FunctionUrl --output text)
curl -fsS "${URL%/}/readyz" && echo
