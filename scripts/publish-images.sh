#!/usr/bin/env bash
# Build multi-architecture images (Intel + Apple Silicon) and push to Docker Hub.
#   docker login
#   scripts/publish-images.sh <dockerhub-user> [tag]
set -euo pipefail

USER_NAME="${1:?usage: scripts/publish-images.sh <dockerhub-user> [tag]}"
TAG="${2:-$(git rev-parse --short HEAD)}"
PLATFORMS="linux/amd64,linux/arm64"
cd "$(dirname "$0")/.."

docker buildx inspect skypoints-builder >/dev/null 2>&1 \
  || docker buildx create --name skypoints-builder --driver docker-container >/dev/null
docker buildx use skypoints-builder

echo "==> backend  ${USER_NAME}/skypoints-backend:${TAG}"
docker buildx build --platform "$PLATFORMS" -f backend/Dockerfile.prod \
  -t "${USER_NAME}/skypoints-backend:${TAG}" -t "${USER_NAME}/skypoints-backend:latest" --push .

echo "==> frontend ${USER_NAME}/skypoints-frontend:${TAG}"
docker buildx build --platform "$PLATFORMS" -f frontend/Dockerfile.prod \
  -t "${USER_NAME}/skypoints-frontend:${TAG}" -t "${USER_NAME}/skypoints-frontend:latest" --push frontend

echo "Done. Run them with:  DOCKERHUB_USER=${USER_NAME} docker compose -f docker-compose.hub.yml up"
