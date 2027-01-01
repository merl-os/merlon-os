#!/usr/bin/env bash
# Installs an image on a virtual disk, as the installer would on a computer.
#
#   scripts/disk.sh <image> <disk> [target image]
#
# Updates follow the published channel (ghcr.io/merl-os/merlon-os:<fedora>) instead of localhost,
# unless a third argument (or TARGET_IMAGE) overrides it.
# As root (PODMAN="sudo podman", as CI does) it writes the disk directly. Otherwise it does so inside
# a virtual machine with bcvk, which takes much longer.
set -euo pipefail
image="$1" disk="$2"
read -ra podman <<<"${PODMAN:-podman}"
version="$("${podman[@]}" image inspect "${image}" --format '{{index .Labels "org.opencontainers.image.version"}}')"
fedora="${version%%.*}"
[[ "${fedora}" =~ ^[0-9]+$ ]] || { echo "Unexpected image version label: ${version}" >&2; exit 1; }
target="${3:-${TARGET_IMAGE:-ghcr.io/merl-os/merlon-os:${fedora}}}"
mkdir -p "$(dirname "${disk}")"
rm -f "${disk}"

# Both bootc and bcvk derive the system's update reference from the image name installed from local storage.
if [[ "${image}" != "${target}" ]]; then
  previous="$("${podman[@]}" image inspect "${target}" --format '{{.Id}}' 2>/dev/null || true)"
  cleanup() {
    if [[ -n "${previous}" ]]; then
      "${podman[@]}" tag "${previous}" "${target}" >/dev/null 2>&1 || true
    else
      "${podman[@]}" untag "${image}" "${target}" >/dev/null 2>&1 || true
    fi
  }
  trap cleanup EXIT
  "${podman[@]}" tag "${image}" "${target}"
fi

if [[ "$("${podman[@]}" info --format '{{.Host.Security.Rootless}}')" == false ]]; then
  truncate -s 20G "${disk}"
  "${podman[@]}" run --rm --pull=never --privileged --pid=host --security-opt label=type:unconfined_t \
    -e BOOTC_SKIP_SELINUX_HOST_CHECK=1 -v /dev:/dev -v /var/lib/containers:/var/lib/containers \
    -v "$(cd "$(dirname "${disk}")" && pwd):/output" "${target}" \
    bootc install to-disk --via-loopback --generic-image --skip-fetch-check --filesystem btrfs "/output/$(basename "${disk}")"
else
  command -v bcvk >/dev/null || { echo "bcvk is missing; it is in the Fedora repositories" >&2; exit 1; }
  bcvk to-disk --filesystem btrfs --disk-size 20G --memory 6G --vcpus "$(($(nproc) > 8 ? 8 : $(nproc)))" "${target}" "${disk}"
fi
