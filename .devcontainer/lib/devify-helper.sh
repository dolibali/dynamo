#!/bin/bash

# SPDX-FileCopyrightText: Copyright (c) 2025 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# Helper script for devify-image.sh that sets up Rust, Cargo, maturin, and fixes file ownership.
# Called during Docker build with UID, GID, RUST_VERSION environment variables.

set -euo pipefail

# Print current user information
echo "Current user: $(whoami) (uid: $(id -u), gid: $(id -g))"
echo "Home directory: $HOME"
echo "Working directory: $(pwd)"

# Set DYNAMO_HOME variable with default
DYNAMO_HOME=${DYNAMO_HOME:-/home/ubuntu/dynamo}

# Validate UID and GID are set
if [ -z "$UID" ] || [ -z "$GID" ]; then
    echo "Error: UID and GID environment variables must be set"
    echo "This script should be called with UID=<user_id> GID=<group_id>"
    exit 1
fi

# Find and fix ownership for all dynamo-related paths. On a pre-built image, all the site-packages
# are owned by root, which will create pip issues for the ubuntu user.
echo "Finding dynamo-related paths and fixing ownership to UID:$UID GID:$GID"
# Find the correct Python site-packages path
PYTHON_SITE_PACKAGES=$(find /opt/dynamo/venv/lib/ -name "site-packages" -type d 2>/dev/null | head -1)
if [ -n "$PYTHON_SITE_PACKAGES" ]; then
    echo "Found site-packages at: $PYTHON_SITE_PACKAGES"
    chown $UID:$GID $PYTHON_SITE_PACKAGES
    find "$PYTHON_SITE_PACKAGES" -name "*dynamo*" -type d -exec chown -R $UID:$GID {} \; 2>/dev/null || true
    echo "Ownership fixed for dynamo-related paths"
else
    echo "No site-packages directory found"
fi

# Function to add PATH to .bashrc if not already in PATH
add_to_bashrc() {
    local path_entry="$1"

    # Add to .bashrc if not already present
    echo "export PATH=\"$path_entry:\$PATH\"" >> /home/ubuntu/.bashrc
    echo "Added $path_entry to .bashrc"
}

# Function to install Rust and Cargo
install_rust() {
    local rust_version="$1"
    echo "Installing Rust and Cargo..."

    # Set up Rust environment variables
    export RUSTUP_HOME=/usr/local/rustup
    export CARGO_HOME=/usr/local/cargo
    export PATH=/usr/local/cargo/bin:$PATH
    export RUST_VERSION=${rust_version:-1.87.0}
    export RUSTARCH=x86_64-unknown-linux-gnu

    # Download and verify rustup-init
    wget --tries=3 --waitretry=5 "https://static.rust-lang.org/rustup/archive/1.28.1/${RUSTARCH}/rustup-init"
    chmod +x rustup-init

    # Install Rust with specific version
    ./rustup-init -y --no-modify-path --profile default --default-toolchain $RUST_VERSION --default-host ${RUSTARCH}
    rm rustup-init

    echo "Rust and Cargo installed successfully"
}

export CARGO_TARGET_DIR=$HOME/dynamo/.build/target
mkdir -p $CARGO_TARGET_DIR
echo "export CARGO_TARGET_DIR=$CARGO_TARGET_DIR" >> ~/.bashrc

# Check for existing cargo installation
if command -v cargo &> /dev/null; then
    echo "Found existing cargo installation on PATH"
elif [ -d "$DYNAMO_HOME/.build/.cargo" ]; then
    echo "Found existing cargo installation in $DYNAMO_HOME/.build/.cargo"
    add_to_bashrc "$DYNAMO_HOME/.build/.cargo/bin"
elif [ -f "/usr/local/cargo/bin/cargo" ]; then
    echo "Found existing cargo installation in /usr/local/cargo/bin"
    # Only add to .bashrc if it's not already in PATH
    if ! echo "$PATH" | grep -q "/usr/local/cargo/bin"; then
        add_to_bashrc "/usr/local/cargo/bin"
    else
        echo "/usr/local/cargo/bin is already in PATH"
    fi
else
    echo "No existing cargo installation found, installing Rust and Cargo..."

    # Check if RUST_VERSION is provided (only needed for installation)
    if [ -z "$RUST_VERSION" ]; then
        echo "Error: RUST_VERSION environment variable is not set"
        echo "This script should be called with RUST_VERSION=<version>"
        echo "You can find the RUST_VERSION in container/Dockerfile.vllm"
        exit 1
    fi

    echo "Using Rust version: $RUST_VERSION"

    # Install Rust if not present
    if ! command -v cargo &> /dev/null; then
        install_rust "$RUST_VERSION"
    else
        echo "Rust and Cargo are already installed."
    fi

    add_to_bashrc "/usr/local/cargo/bin"
fi

# Install Rust development tools
echo "Installing Rust development tools..."
cargo install --locked cargo-deny cargo-audit

# Check for existing maturin installation
if command -v maturin &> /dev/null || [ -f "/opt/dynamo/venv/bin/maturin" ]; then
    echo "Found existing maturin installation"
else
    echo "No existing maturin installation found, installing maturin..."
    # maturin: Tool for building Python packages with Rust code
    # patchelf: Dependency for handling shared library dependencies
    uv pip install maturin[patchelf]
fi
# Always add /opt/dynamo/venv/bin to .bashrc
add_to_bashrc "/opt/dynamo/venv/bin"
