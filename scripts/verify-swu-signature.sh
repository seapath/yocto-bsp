#!/usr/bin/env bash
#
# Copyright (C) 2026 Savoir-faire Linux, Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Verify the CMS signature of SWUpdate packages against a root CA.
#
# Each package must carry a sw-description.sig that signs its sw-description,
# with a certificate chain ending at the given root CA. The payload hashes
# listed in sw-description are not checked here; SWUpdate verifies them on the
# target before installing.

set -euo pipefail

ROOT_CA=""
PATHS=()
SWUS=()
WORKDIR=""

print_usage() {
    cat 1>&2 <<EOF
Verify the CMS signature of SWUpdate packages.

${0##*/} -c <root-ca.crt> <file.swu|directory>...

Options:
    (-c|--ca)                 <path>     Root CA certificate (required)
    (-h|--help)                          Display this help message

For a directory, every *.swu file it contains is checked (not recursive).
Symlinks found in a directory are skipped, so that each package is checked
once.

The exit status is non-zero if a package fails verification or if no package
is found.

EOF
    exit "${1:-1}"
}

die() {
    echo "!!! Fatal: $*" 1>&2
    exit 1
}

verify_dependencies() {
    local cmd
    for cmd in openssl cpio; do
        command -v "${cmd}" &>/dev/null || die "Missing command: ${cmd}"
    done
}

parse_options() {
    if ! ARGS=$(getopt -o "c:h" -l "ca:,help" -- "$@"); then
        print_usage
    fi

    eval set -- "${ARGS}"

    while true; do
        case "${1}" in
            -c|--ca)
                ROOT_CA="${2}"
                shift 2
                ;;
            -h|--help)
                print_usage 0
                ;;
            --)
                shift
                break
                ;;
            *)
                print_usage
                ;;
        esac
    done

    PATHS=("$@")
}

collect_packages() {
    local path swu
    for path in "${PATHS[@]}"; do
        if [ -d "${path}" ]; then
            for swu in "${path%/}"/*.swu; do
                if [ -f "${swu}" ] && [ ! -L "${swu}" ]; then
                    SWUS+=("${swu}")
                fi
            done
        elif [ -f "${path}" ]; then
            SWUS+=("${path}")
        else
            die "No such file or directory: ${path}"
        fi
    done
}

verify_package() {
    local swu="$1"
    local dir

    dir="$(mktemp -d -p "${WORKDIR}")" || return 1

    # Only extract the signed description and its signature: the payloads are
    # large and are not needed. The redirection is opened before the cd, so a
    # relative package path works.
    if ! (cd "${dir}" && cpio -id --quiet --no-absolute-filenames -H crc \
            sw-description sw-description.sig) < "${swu}"; then
        echo "FAIL: cannot extract the cpio archive" 1>&2
        return 1
    fi

    if [ ! -f "${dir}/sw-description" ]; then
        echo "FAIL: sw-description is missing" 1>&2
        return 1
    fi

    if [ ! -f "${dir}/sw-description.sig" ]; then
        echo "FAIL: sw-description.sig is missing" 1>&2
        return 1
    fi

    if ! openssl cms -verify -binary -inform DER \
            -in "${dir}/sw-description.sig" \
            -content "${dir}/sw-description" \
            -CAfile "${ROOT_CA}" "${TRUST_OPTIONS[@]}" \
            -purpose any -out /dev/null; then
        echo "FAIL: signature verification failed" 1>&2
        return 1
    fi

    echo "OK: signature verified"
}

main() {
    local swu
    local failures=0

    parse_options "$@"

    [ -n "${ROOT_CA}" ] || print_usage
    [ "${#PATHS[@]}" -gt 0 ] || print_usage

    verify_dependencies

    [ -f "${ROOT_CA}" ] || die "Root CA certificate not found: ${ROOT_CA}"

    # Trust the given root CA only, not the certificate stores of this host.
    # -no-CAstore appeared in OpenSSL 3.
    TRUST_OPTIONS=(-no-CApath)
    if openssl cms -help 2>&1 | grep -e '-no-CAstore' >/dev/null; then
        TRUST_OPTIONS+=(-no-CAstore)
    fi

    collect_packages
    [ "${#SWUS[@]}" -gt 0 ] || die "No .swu package found in: ${PATHS[*]}"

    WORKDIR="$(mktemp -d)"
    trap 'rm -rf "${WORKDIR}"' EXIT

    for swu in "${SWUS[@]}"; do
        echo "== Checking ${swu} =="
        verify_package "${swu}" || failures=$((failures + 1))
    done

    if [ "${failures}" -gt 0 ]; then
        die "${failures} of ${#SWUS[@]} package(s) failed verification"
    fi

    echo "All ${#SWUS[@]} package(s) verified"
}

main "$@"
