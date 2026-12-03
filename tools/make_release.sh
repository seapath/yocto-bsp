#!/usr/bin/env bash

set -e

VERSION=""
FULL_BUILD=false
SWUPDATE_KEYS_DIR=""

print_usage() {
    cat 1>&2 <<EOF
Usage: $0 [--tag <tag>] [--full-build] [--swupdate-keys-dir <path>]

Options:
    --tag <tag>                  Release version (default: latest git tag)
    --full-build                 Also build the minimal, debug and cockpit images
    --swupdate-keys-dir <path>   SWUpdate signing key directory. Must be an
                                 absolute path inside the repository, because
                                 the build container only mounts the
                                 repository (default: keys/swupdate-keys)

The key directory must contain signer.key, signer.crt, ca/root-ca.crt and
ca/intermediate-ca.crt (see keys/README.adoc). Keys are never generated here.
EOF
}

die() {
    echo "Error: $*" 1>&2
    exit 1
}

while [ $# -gt 0 ]; do
    case "$1" in
        --tag)
            VERSION="$2"
            shift 2
            ;;
        --full-build)
            FULL_BUILD=true
            shift
            ;;
        --swupdate-keys-dir)
            [ -n "${2:-}" ] || die "--swupdate-keys-dir requires a path"
            SWUPDATE_KEYS_DIR="$2"
            shift 2
            ;;
        *)
            print_usage
            exit 1
            ;;
    esac
done

cd "$(dirname "$0")/.."
REPO_ROOT="$(pwd -P)"

# Check the signing keys before spending hours building.
if [ -n "$SWUPDATE_KEYS_DIR" ]; then
    [[ "$SWUPDATE_KEYS_DIR" = /* ]] ||
        die "--swupdate-keys-dir must be an absolute path: $SWUPDATE_KEYS_DIR"
    KEYS_DIR="$(realpath -e -- "$SWUPDATE_KEYS_DIR")" ||
        die "SWUpdate key directory not found: $SWUPDATE_KEYS_DIR"
    [ -d "$KEYS_DIR" ] ||
        die "--swupdate-keys-dir is not a directory: $KEYS_DIR"
    [[ "$KEYS_DIR" = "$REPO_ROOT"/* ]] ||
        die "SWUpdate key directory must be inside $REPO_ROOT: $KEYS_DIR"
    # build.sh splits the seapath.conf values on whitespace
    [[ "$KEYS_DIR" =~ ^[A-Za-z0-9._/+-]+$ ]] ||
        die "Unsupported character in SWUpdate key directory: $KEYS_DIR"
else
    KEYS_DIR="$REPO_ROOT/keys/swupdate-keys"
    [ -f "$KEYS_DIR/signer.key" ] ||
        die "No SWUpdate signing key: use --swupdate-keys-dir or provide" \
            "keys/swupdate-keys/ (see keys/README.adoc)"
fi

for key_file in signer.key signer.crt ca/root-ca.crt ca/intermediate-ca.crt; do
    [ -s "$KEYS_DIR/$key_file" ] ||
        die "Missing or empty SWUpdate key file: $KEYS_DIR/$key_file"
done

# The CA certificates are published with the release.
for key_file in ca/root-ca.crt ca/intermediate-ca.crt; do
    if grep -q "PRIVATE KEY" "$KEYS_DIR/$key_file"; then
        die "Private key found in a certificate file: $KEYS_DIR/$key_file"
    fi
done

# Try to the version release from git
if [ -z "$VERSION" ]; then
    VERSION=$(git describe --tags --abbrev=0)
    if [ -z "$VERSION" ]; then
        echo "Could not determine version from git tags, using X.Y.Z"
        VERSION="vX.Y.Z"
    fi
fi

echo "Preparing release for version ${VERSION}"

# Prepare release directory
mkdir -p release-files
.repo/repo/repo manifest -r > release-files/"${VERSION}".xml
cp .cqfd/docker/seapath-release-key release-files/seapath-"${VERSION}"-artifacts-key
cp .cqfd/docker/seapath-release-key.pub release-files/seapath-"${VERSION}"-artifacts-key.pub
install -m 0644 "$KEYS_DIR"/ca/root-ca.crt \
    release-files/seapath-"${VERSION}"-swupdate-root-ca.crt
install -m 0644 "$KEYS_DIR"/ca/intermediate-ca.crt \
    release-files/seapath-"${VERSION}"-swupdate-intermediate-ca.crt

# Prepare build environment
cp .cqfd/docker/seapath-release-key.pub keys/ansible_public_ssh_key.pub
cp -f seapath.conf.sample seapath.conf
if [ -n "$SWUPDATE_KEYS_DIR" ]; then
    printf '\nSEAPATH_SWUPDATE_KEYS_DIR="%s"\n' "$KEYS_DIR" >> seapath.conf
fi

# Build seapath-flasher image
./build.sh -v -i seapath-flasher --distro seapath-flash --machine seapath-installer
cp build/tmp/deploy/images/seapath-installer/seapath-flasher-seapath-installer.rootfs.wic.gz \
    release-files/seapath-"${VERSION}"-flasher-image.rootfs.wic.gz
cp build/tmp/deploy/images/seapath-installer/seapath-flasher-seapath-installer.rootfs.wic.bmap \
    release-files/seapath-"${VERSION}"-flasher-image.rootfs.wic.bmap

# Build seapath-host-cluster image
./build.sh -v -i seapath-host-efi-swu-image --distro seapath-host
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-image-seapath-hypervisor.rootfs.wic.gz \
    release-files/seapath-"${VERSION}"-host-cluster-efi-image.rootfs.wic.gz
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-image-seapath-hypervisor.rootfs.wic.bmap \
        release-files/seapath-"${VERSION}"-host-cluster-efi-image.rootfs.wic.bmap
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-swu-image-seapath-hypervisor.rootfs.swu \
    release-files/seapath-"${VERSION}"-host-cluster-efi-image.rootfs.swu
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-image-seapath-hypervisor.rootfs.spdx.json \
    release-files/seapath-"${VERSION}"-host-cluster-efi-image.rootfs.spdx.json

# Build seapath-guest image
./build.sh -v -i seapath-guest-efi-image --distro seapath-guest --machine seapath-vm
cp build/tmp/deploy/images/seapath-vm/seapath-guest-efi-image-seapath-vm.rootfs.wic.qcow2 \
    release-files/seapath-"${VERSION}"-guest-efi-image.rootfs.wic.qcow2
cp build/tmp/deploy/images/seapath-vm/seapath-guest-efi-image-seapath-vm.rootfs.spdx.json \
    release-files/seapath-"${VERSION}"-guest-efi-image.rootfs.spdx.json

# Build seapath-host standalone image
./build.sh -v -i seapath-host-efi-swu-image --distro seapath-standalone-host
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-image-seapath-hypervisor.rootfs.wic.gz \
    release-files/seapath-"${VERSION}"-host-standalone-efi-image.rootfs.wic.gz
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-image-seapath-hypervisor.rootfs.wic.bmap \
    release-files/seapath-"${VERSION}"-host-standalone-efi-image.rootfs.wic.bmap
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-swu-image-seapath-hypervisor.rootfs.swu \
    release-files/seapath-"${VERSION}"-host-standalone-efi-image.rootfs.swu
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-image-seapath-hypervisor.rootfs.spdx.json \
    release-files/seapath-"${VERSION}"-host-standalone-efi-image.rootfs.spdx.json

# Build seapath-observer image
./build.sh -v -i seapath-observer-efi-swu-image --machine seapath-observer --distro seapath-host
cp build/tmp/deploy/images/seapath-observer/seapath-observer-efi-image-seapath-observer.rootfs.wic.gz \
    release-files/seapath-"${VERSION}"-observer-efi-image.rootfs.wic.gz
cp build/tmp/deploy/images/seapath-observer/seapath-observer-efi-image-seapath-observer.rootfs.wic.bmap \
    release-files/seapath-"${VERSION}"-observer-efi-image.rootfs.wic.bmap
cp build/tmp/deploy/images/seapath-observer/seapath-observer-efi-swu-image-seapath-observer.rootfs.swu \
    release-files/seapath-"${VERSION}"-observer-efi-image.rootfs.swu
cp build/tmp/deploy/images/seapath-observer/seapath-observer-efi-image-seapath-observer.rootfs.spdx.json \
    release-files/seapath-"${VERSION}"-observer-efi-image.rootfs.spdx.json

# Build seapath-standalone test image
./build.sh -v -i seapath-host-efi-test-swu-image --distro seapath-standalone-host
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-test-image-seapath-hypervisor.rootfs.wic.gz \
    release-files/seapath-"${VERSION}"-host-standalone-efi-test-image.rootfs.wic.gz
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-test-image-seapath-hypervisor.rootfs.wic.bmap \
    release-files/seapath-"${VERSION}"-host-standalone-efi-test-image.rootfs.wic.bmap
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-test-swu-image-seapath-hypervisor.rootfs.swu \
    release-files/seapath-"${VERSION}"-host-standalone-efi-test-image.rootfs.swu
cp build/tmp/deploy/images/seapath-hypervisor/seapath-host-efi-test-image-seapath-hypervisor.rootfs.spdx.json \
    release-files/seapath-"${VERSION}"-host-standalone-efi-test-image.rootfs.spdx.json


if [ "$FULL_BUILD" = true ]; then
    # Build seapath-host minimal image
    ./build.sh -v -i seapath-host-efi-image --distro seapath-host-minimal

    # Build seapath-host debug image
    ./build.sh -v -i seapath-host-efi-dbg-image --distro seapath-host

    # Build seapath-host standalone debug image
    ./build.sh -v -i seapath-host-efi-dbg-image --distro seapath-standalone-host

    # Build seapath-guest debug image
    ./build.sh -v -i seapath-guest-efi-dbg-image --distro seapath-guest --machine seapath-vm

    # Build host image with cockpit enabled
    sed -i "s/SEAPATH_COCKPIT='false'/SEAPATH_COCKPIT='true'/" seapath.conf
    ./build.sh -v -i seapath-host-efi-image --distro seapath-host
fi
