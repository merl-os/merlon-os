#!/usr/bin/env bash
# Publishes an image that has already been tested, signed with the key of the distribution. Only used by CI.
#
#   SIGNING_KEY=<private key> scripts/publish.sh <local image> <registry repository>
set -euo pipefail
image="$1" target="$2"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -z "${SIGNING_KEY:-}" ]]; then
  echo "::warning::The image passes the tests but is not published: the SIGNING_KEY secret is missing"
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
(umask 077 && printf '%s\n' "${SIGNING_KEY}" >"${work}/key" && : >"${work}/passphrase")
mkdir "${work}/registries.d"
cp "${ROOT}/rootfs/etc/containers/registries.d/merl-os.yaml" "${work}/registries.d/"
registry() { sudo skopeo --registries.d "${work}/registries.d" "$@"; }

version="$(sudo podman image inspect "${image}" --format '{{index .Labels "org.opencontainers.image.version"}}')"
fedora="${version%%.*}" tag="${version}-${GITHUB_RUN_NUMBER:-0}"
registry copy --sign-by-sigstore-private-key "${work}/key" --sign-passphrase-file "${work}/passphrase" \
  --sign-identity "${target}:${fedora}" "containers-storage:${image}" "docker://${target}:${tag}"
# What has just been uploaded has to work for a computer that only accepts images with our signature.
sed "s|/etc/pki/containers/merl-os.pub|${ROOT}/rootfs/etc/pki/containers/merl-os.pub|" "${ROOT}/scripts/policy.json" >"${work}/policy.json"
registry --policy "${work}/policy.json" copy "docker://${target}:${tag}" "dir:$(mktemp -d -p "${work}")"
# The channel that computers follow changes last, and points to the same image.
registry copy --preserve-digests "docker://${target}:${tag}" "docker://${target}:${fedora}"
echo "Published ${target}:${tag}, which is the new ${target}:${fedora}" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
