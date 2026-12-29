#!/usr/bin/env bash
# Builds the MerlOS image and tests it in a virtual machine. It needs no root and does not touch the
# computer: everything stays in build/ and in the Podman storage.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# In CI, PODMAN="sudo podman": installing to disk is much faster as root.
read -ra PODMAN <<<"${PODMAN:-podman}"
IMAGE="${MERLOS_IMAGE:-localhost/merlon-os:dev}"
BASE_IMAGE="${BASE_IMAGE:-quay.io/fedora-ostree-desktops/kinoite:45}"
COMPONENTS=(merlon-defender merlon-control-panel merlon-taskmanager merlon-terminal merlon-theme merlon-store)
BUILD="${ROOT}/build"
DISK="${BUILD}/disk.raw"

SOURCES="${SOURCES:-${ROOT}/..}"
REF="${REF:-main}"

# Builds the packages of a component in its own container and leaves them in build/rpms/<component>.
# It starts from a copy of its main branch: unfinished work in its folder is neither used nor touched.
package() {
  local name="$1" origin="${SOURCES}/$1" source="${BUILD}/src/$1" log="${BUILD}/log/$1.log" out="${BUILD}/rpms/$1"
  [[ -d "${origin}/.git" ]] || { echo "${origin} is missing: git clone https://github.com/merl-os/$1.git" >&2; return 1; }
  mkdir -p "${BUILD}/log"
  [[ -d "${source}/.git" ]] || git clone -q --no-checkout "${origin}" "${source}"
  git -C "${source}" fetch -q "${origin}" "${REF}"
  git -C "${source}" checkout -q --force --detach FETCH_HEAD
  local produced="${source}/build/rpm/RPMS" command=("${source}/scripts/dev.sh" rpm)
  [[ "${name}" != merlon-defender ]] || { produced="${source}/target/rpm" command=("${source}/scripts/dev-container.sh" rpm); }
  if ! "${command[@]}" >"${log}" 2>&1; then
    echo "FAIL   ${name}: ${log}" >&2
    tail -20 "${log}" >&2
    return 1
  fi
  rm -rf "${out}" && mkdir -p "${out}"
  find "${produced}" -name '*.rpm' ! -name '*-debug*' ! -name '*.src.rpm' -exec cp {} "${out}/" \;
  echo "${name} $(git -C "${source}" rev-parse HEAD)" >"${out}/revision"
  echo "ok     ${name}: $(find "${out}" -name '*.rpm' | wc -l) packages from $(git -C "${source}" log -1 --format='%h, %s')"
}

cmd="${1:-help}"
shift || true
case "${cmd}" in
  packages)
    # All of them, or those given, from their main branch (or REF=<branch>). Each one runs its own tests.
    failed=0
    for name in "${@:-${COMPONENTS[@]}}"; do package "${name}" & pids+=($!); done
    for pid in "${pids[@]}"; do wait "${pid}" || failed=1; done
    exit "${failed}" ;;
  image)
    for name in "${COMPONENTS[@]}"; do
      compgen -G "${BUILD}/rpms/${name}/*.rpm" >/dev/null || { echo "The packages of ${name} are missing: scripts/dev.sh packages" >&2; exit 1; }
    done
    "${PODMAN[@]}" pull -q "${BASE_IMAGE}" >/dev/null
    base="$("${PODMAN[@]}" image inspect "${BASE_IMAGE}" --format '{{index .Labels "org.opencontainers.image.version"}}')"
    "${PODMAN[@]}" build --pull=never --layers=false -t "${IMAGE}" --build-arg BASE_IMAGE="${BASE_IMAGE}" \
      --build-arg VERSION="${VERSION:-${base}}" --build-arg REVISION="$(git -C "${ROOT}" rev-parse HEAD 2>/dev/null || echo dev)" "${ROOT}" ;;
  check)
    "${PODMAN[@]}" run --rm -i --network=none --tmpfs /tmp "${IMAGE}" bash -s <"${ROOT}/tests/image.sh" ;;
  disk) PODMAN="${PODMAN[*]}" "${ROOT}/scripts/disk.sh" "${IMAGE}" "${DISK}" ;;
  test) "${ROOT}/tests/vm.py" "${DISK}" "${BUILD}/vm" "$@" ;;
  run)
    # A machine to try it by hand, with a window. Whatever is done inside is kept in build/run.qcow2.
    # It draws with the graphics card of the computer. The window is SDL because that of GTK opens at 640x480.
    [[ -e "${BUILD}/run.qcow2" ]] || qemu-img create -q -f qcow2 -F raw -b "${DISK}" "${BUILD}/run.qcow2"
    [[ -e "${BUILD}/run-vars.fd" ]] || cp /usr/share/edk2/ovmf/OVMF_VARS.fd "${BUILD}/run-vars.fd"
    exec qemu-system-x86_64 -machine q35,accel=kvm -cpu host -smp 4 -m 6144 \
      -drive if=pflash,format=raw,readonly=on,file=/usr/share/edk2/ovmf/OVMF_CODE.fd \
      -drive "if=pflash,format=raw,file=${BUILD}/run-vars.fd" -drive "if=virtio,format=qcow2,file=${BUILD}/run.qcow2" \
      -device virtio-vga-gl,xres=1920,yres=1080 -display sdl,gl=on -device virtio-tablet-pci -device virtio-keyboard-pci \
      -nic user,model=virtio-net-pci "$@" ;;
  *)
    cat <<'HELP'
scripts/dev.sh packages [repo…]  package the components, which are in sibling folders
scripts/dev.sh image             build the image with those packages
scripts/dev.sh check             check the image without booting it
scripts/dev.sh disk              install it on a virtual disk, build/disk.raw
scripts/dev.sh test              boot the disk and test the desktop; screenshots in build/vm
scripts/dev.sh run               boot the disk in a window, to try it by hand
HELP
    ;;
esac
