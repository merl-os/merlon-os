#!/usr/bin/env bash
# What is done inside the image when building it. Called by the Containerfile.
set -euo pipefail
version="$1" revision="$2"

# Fedora servers fail now and then while they are being updated.
for _ in 1 2 3 4; do dnf makecache --refresh && break || sleep 30; done
dnf install -y --setopt=install_weak_deps=False /run/rpms/*/*.rpm
# Fedora's welcome app: that of Plasma stays.
dnf remove -y --no-autoremove plasma-welcome-fedora

# Which revision of each repository this image is made from.
install -d /usr/share/merlos
cat /run/rpms/*/revision >/usr/share/merlos/components

# The name of the system. ID and VARIANT_ID are still those of Kinoite: some programs, such as Merlon
# Defender or those that add repositories, rely on them.
os_release=/usr/lib/os-release
set_field() { sed -i "s|^$1=.*|$1=\"$2\"|" "${os_release}" && grep -q "^$1=" "${os_release}" || echo "$1=\"$2\"" >>"${os_release}"; }
set_field NAME "MerlOS"
set_field PRETTY_NAME "MerlOS ${version}"
set_field VERSION "${version}"
set_field DEFAULT_HOSTNAME "merlos"
set_field HOME_URL "https://github.com/merl-os"
set_field DOCUMENTATION_URL "https://github.com/merl-os/merlon-os"
set_field SUPPORT_URL "https://github.com/merl-os/merlon-os/issues"
set_field BUG_REPORT_URL "https://github.com/merl-os/merlon-os/issues"
set_field IMAGE_ID "merlon-os"
set_field IMAGE_VERSION "${version}"
set_field BUILD_ID "${revision}"

# New versions are downloaded by themselves and used after a reboot; the previous one is kept to go back.
sed -i 's/^#\?AutomaticUpdatePolicy=.*/AutomaticUpdatePolicy=stage/' /etc/rpm-ostreed.conf
grep -q '^AutomaticUpdatePolicy=stage$' /etc/rpm-ostreed.conf
systemctl enable rpm-ostreed-automatic.timer

# Images of this distribution are only accepted with its signature. Fedora's policy applies to all others.
if [[ -e /etc/pki/containers/merl-os.pub ]]; then
  python3 - <<'PYTHON'
import json
policy = json.load(open("/usr/share/containers/policy.json"))
ours = json.load(open("/run/policy.json"))
policy["transports"]["docker"].update(ours["transports"]["docker"])
json.dump(policy, open("/etc/containers/policy.json", "w"), indent=4)
PYTHON
fi

# In an image, /var is only copied on the first installation: nothing in there would ever be updated.
dnf clean all
rm -rf /var/cache/* /var/log/* /var/lib/dnf /var/tmp/* /run/dnf /run/selinux-policy
