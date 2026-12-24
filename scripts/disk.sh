#!/usr/bin/env bash
# Installs an image on a virtual disk, as the installer would on a computer.
#
#   scripts/disk.sh <image> <disk>
#
# As root (PODMAN="sudo podman", as CI does) it writes the disk directly. Otherwise it does so inside
# a virtual machine with bcvk, which takes much longer.
set -euo pipefail
image="$1" disk="$2"
read -ra podman <<<"${PODMAN:-podman}"
mkdir -p "$(dirname "${disk}")"
rm -f "${disk}"

if [[ "$("${podman[@]}" info --format '{{.Host.Security.Rootless}}')" == false ]]; then
  truncate -s 20G "${disk}"
  "${podman[@]}" run --rm --privileged --pid=host --security-opt label=type:unconfined_t \
    -e BOOTC_SKIP_SELINUX_HOST_CHECK=1 -v /dev:/dev -v /var/lib/containers:/var/lib/containers \
    -v "$(cd "$(dirname "${disk}")" && pwd):/output" "${image}" \
    bootc install to-disk --via-loopback --generic-image --filesystem btrfs "/output/$(basename "${disk}")"
else
  command -v bcvk >/dev/null || { echo "bcvk is missing; it is in the Fedora repositories" >&2; exit 1; }
  bcvk to-disk --filesystem btrfs --disk-size 20G --memory 6G --vcpus "$(($(nproc) > 8 ? 8 : $(nproc)))" "${image}" "${disk}"
fi
