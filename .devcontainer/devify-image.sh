#!/bin/bash

# SPDX-FileCopyrightText: Copyright (c) 2025 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# This script takes an existing pre-built image from CI and converts it into a development image.
# The resulting image will be tagged with a '-dev' suffix.
# The development image will include tools such as cargo, uv, and maturin for building and managing Rust and Python components.
#
# Usage: ./devify-image.sh [OPTIONS] <ci-image-name>
# Example: ./devify-image.sh gitlab-master.nvidia.com:5005/dl/ai-dynamo/dynamo:66231cf0977716a60dc082c344f7e81a245929f3-32632154-vllm-amd64
# Result: Creates dynamo:latest-vllm-dev

set -euo pipefail

# Validate this script is running outside a container
if [ -e /.dockerenv ]; then
    echo "Error: This script must be run outside a Docker container"
    echo "This script builds dev images and should be run on the host system"
    exit 1
fi

# Validate docker is available
if ! command -v docker &> /dev/null; then
    echo "Error: docker is not installed or not in PATH"
    echo "Please install Docker and ensure it's available in your PATH"
    exit 1
fi

# Help function
show_help() {
    cat << EOF
Usage: $0 [OPTIONS] <ci-image-name>

Convert a CI-built Docker image into a development-ready image.

OPTIONS:
    -h, --help, --h              Show this help message and exit
    --no-latest-tag              Skip tagging the dev image as 'dynamo:latest-vllm-local-dev'
    --pull                       Pull the base image from registry before building


ARGUMENTS:
    ci-image-name                The name of the CI image to convert
                                 (e.g. gitlab-master.nvidia.com:5005/dl/ai-dynamo/dynamo:66231cf0977716a60dc082c344f7e81a245929f3-32632154-vllm-amd64-dev)

EXAMPLES:
    $0 gitlab-master.nvidia.com:5005/dl/ai-dynamo/dynamo:66231cf0977716a60dc082c344f7e81a245929f3-32632154-vllm-amd64-dev
        Creates: dynamo:latest-vllm-dev

DESCRIPTION:
    This script takes an existing pre-built image from CI and converts it into a
    development-ready image by:
    - Installing development tools (git, clang, protobuf-compiler, etc.)
    - Setting up the ubuntu user with sudo access
    - Creating necessary directories for development
    - Configuring the environment for development work

    The resulting image will be tagged with '-dev' suffix and can be used
    in your devcontainer.json configuration.
EOF
}

# Parse command line arguments
LATEST_TAG=true
PULL_IMAGE=false
CI_BASE_IMAGE=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help|--h)
            show_help
            exit 0
            ;;
        --no-latest-tag)
            LATEST_TAG=false
            shift
            ;;
        --pull)
            PULL_IMAGE=true
            shift
            ;;

        -*)
            echo "Unknown option: $1"
            echo "Use '$0 --help' for usage information"
            exit 1
            ;;
        *)
            if [ -z "$CI_BASE_IMAGE" ]; then
                CI_BASE_IMAGE="$1"
            else
                echo "Error: Multiple image names provided"
                echo "Use '$0 --help' for usage information"
                exit 1
            fi
            shift
            ;;
    esac
done

if [ -z "$CI_BASE_IMAGE" ]; then
    echo "Error: No image name provided"
    echo "Use '$0 --help' for usage information"
    exit 1
fi

# Check if the image already has a -dev suffix
if [[ "$CI_BASE_IMAGE" == *"-dev"* ]]; then
    echo "Error: '$CI_BASE_IMAGE' already appears to be a developer image (contains '-dev')"
    echo "This script is for converting runtime CI images (without developer tools) into dev images"
    exit 1
fi

# Pull the base image if requested
if [ "$PULL_IMAGE" = true ]; then
    echo "Pulling base image '$CI_BASE_IMAGE' from registry..."
    docker pull "$CI_BASE_IMAGE"
    echo "Base image pulled successfully"
fi

# Create dev image name by adding -local-dev suffix
DEV_IMAGE="${CI_BASE_IMAGE}-local-dev"

# Extract RUST_VERSION from Dockerfile.vllm to keep in sync
# Get the directory where this script is located (relative to current working directory)
REL_SCRIPT_DIR="$(dirname "${BASH_SOURCE[0]}")"
DOCKERFILE_PATH="$REL_SCRIPT_DIR/../container/Dockerfile.vllm"

if [ ! -f "$DOCKERFILE_PATH" ]; then
    echo "Error: Could not find $DOCKERFILE_PATH"
    exit 1
fi

RUST_VERSION=$(grep -E 'RUST_VERSION=' "$DOCKERFILE_PATH" | head -1 | sed 's/.*RUST_VERSION=//' | tr -d ' \\')
if [ -z "$RUST_VERSION" ]; then
    echo "Error: Could not extract RUST_VERSION from Dockerfile.vllm"
    echo "Make sure the Dockerfile contains: ENV RUST_VERSION=<version>"
    exit 1
fi

echo "Converting '$CI_BASE_IMAGE' to '$DEV_IMAGE' (Rust $RUST_VERSION)"

# Create a temporary Dockerfile from template
TEMP_DOCKERFILE=$(mktemp)
trap 'rm -f $TEMP_DOCKERFILE' EXIT

# Read the template and substitute variables
TEMPLATE_PATH="$REL_SCRIPT_DIR/lib/Dockerfile.devify.template"
if [ ! -f "$TEMPLATE_PATH" ]; then
    echo "Error: Could not find template at $TEMPLATE_PATH"
    exit 1
fi

# Substitute variables in the template
# Use '|' as delimiter to avoid conflicts with slashes in URLs
sed -e "s|\${CI_BASE_IMAGE}|$CI_BASE_IMAGE|g" \
    -e "s|\${SCRIPT_DIR}|$REL_SCRIPT_DIR|g" \
    -e "s|\${RUST_VERSION}|$RUST_VERSION|g" \
    -e "s|\${UID}|$(id -u)|g" \
    -e "s|\${GID}|$(id -g)|g" \
    "$TEMPLATE_PATH" > "$TEMP_DOCKERFILE"

set -x

docker build -f "$TEMP_DOCKERFILE" -t "$DEV_IMAGE" .



# Clean up dangling images
docker image prune -f

{ set +x; } 2>/dev/null

# Tag as latest local dev image (unless --no-latest-tag is specified)
if [ "$LATEST_TAG" = true ]; then
    LATEST_TAG_NAME="dynamo:latest-vllm-local-dev"
    docker tag "$DEV_IMAGE" "$LATEST_TAG_NAME"
    echo "Created: $DEV_IMAGE"
    echo "Created: $LATEST_TAG_NAME  (referred by devcontainer.json)"
else
    echo "Created: $DEV_IMAGE"
fi

echo "Now go to your IDE and go to [Dev Containers: Open Folder in Container]"
