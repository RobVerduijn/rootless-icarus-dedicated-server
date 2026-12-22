#!/usr/bin/env bash
set -euo pipefail

# Your registry: set IMAGE_NAME in the environment, or change the default here
IMAGE_NAME="${IMAGE_NAME:-registry.example.com:5000/library/icarus-dedicated-server}"
IMAGE_TAG="1.33"

# Determine the container engine to use (prefer podman for rootless, fallback to docker)
if command -v podman &> /dev/null; then
    ENGINE="podman"
elif command -v docker &> /dev/null; then
    ENGINE="docker"
else
    echo "Error: Neither podman nor docker is installed." >&2
    exit 1
fi

echo "Using container engine: ${ENGINE}"

# --no-cache: a rebuild gets the current Debian packages and the newest Wine
"${ENGINE}" build --no-cache --tag "${IMAGE_NAME}:${IMAGE_TAG}" .