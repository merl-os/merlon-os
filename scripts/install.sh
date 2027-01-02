#!/usr/bin/env bash
# What is done inside the image when building it. Called by the Containerfile.
set -euo pipefail
version="$1" revision="$2"

# Fedora servers fail now and then while they are being updated.
for _ in 1 2 3 4; do dnf makecache --refresh && break || sleep 30; done

# What Fedora does not have, always the same file. To update it, change the version and its checksum.
fetch() { # fetch <url> <sha256> <file>
  curl -fsSL --retry 4 --retry-delay 30 --retry-all-errors -o "$3" "$1"
  sha256sum --check --quiet <<<"$2  $3"
}
# The firewall that knows which program connects. Merlon Defender asks in its place, so its window is not
# installed. It lets everything through until the first boot assistant turns the blocking on.
opensnitch=1.8.0
fetch "https://github.com/evilsocket/opensnitch/releases/download/v${opensnitch}/opensnitch-${opensnitch}-1.x86_64.rpm" \
  e06e9119daf764e56455b61c319e496274c0274bb53bb94a0ff1ab72967fea7d /tmp/opensnitch.rpm
# Registers the computer in Cloudflare WARP, only if it is chosen in that assistant.
wgcf=2.3.1
fetch "https://github.com/ViRb3/wgcf/releases/download/v${wgcf}/wgcf_${wgcf}_linux_amd64" \
  4fb7a136aa470ece11d17949c7db07b040ec9c604742dc8680bcf1889f85d0c8 /tmp/wgcf
fetch "https://raw.githubusercontent.com/ViRb3/wgcf/v${wgcf}/LICENSE" 6f59111d0cb4d443c0cda4b85932c1f93a32137e31903b24877899e44e5d4a07 /tmp/wgcf-license
install -D -m 0755 /tmp/wgcf /usr/bin/wgcf
install -D -m 0644 /tmp/wgcf-license /usr/share/licenses/wgcf/LICENSE

dnf install -y --setopt=install_weak_deps=False /run/rpms/*/*.rpm libnetfilter_queue info appstream-data
# Without its scripts: they start its service, which fails while building an image.
dnf install -y --setopt=tsflags=noscripts /tmp/opensnitch.rpm
systemctl enable opensnitch.service
# The welcome apps would open on top of the assistant of the first session.
dnf remove -y --no-autoremove plasma-welcome plasma-welcome-fedora
# Our first boot assistant opens in the session of that of Plasma, which stays for whenever ours fails.
sed -i 's|^Exec=/usr/libexec/plasma-setup$|Exec=/usr/libexec/merlos-setup-session|' /usr/share/plasma-setup/plasma-setup.desktop
grep -qx 'Exec=/usr/libexec/merlos-setup-session' /usr/share/plasma-setup/plasma-setup.desktop
# Our terminal takes the place of Konsole, its key included. Konsole stays, because Plasma needs it to look into the
# programs that crash, but not in the menu.
rm /usr/share/kglobalaccel/org.kde.konsole.desktop
sed -i -e '/^X-KDE-Shortcuts=/d' -e '0,/^\[Desktop Entry\]$/s//&\nNoDisplay=true/' /usr/share/applications/org.kde.konsole.desktop

# Folders are shared with our window and with sharectl. That of KDE asks for another password, only for Samba.
dnf remove -y --no-autoremove kdenetwork-filesharing
# The passwords of the people who can open a shared folder are those of the system: the sign-in, the lock screen, passwd
# and polkit tell them to the service that shares, which only listens to those it waits for. All of them go through
# postlogin; the rest of the profile are links to that of Fedora, so that it is still updated.
read -ra profile < <(authselect current --raw)
links=()
for file in "/usr/share/authselect/default/${profile[0]}"/*; do
  [[ "${file##*/}" == postlogin ]] || links+=("--symlink=${file##*/}")
done
authselect create-profile merlos --base-on "${profile[0]}" "${links[@]}"
cat >>/etc/authselect/custom/merlos/postlogin <<'PAM'

auth        optional                   pam_plasmacenter_sharing.so
password    optional                   pam_plasmacenter_sharing.so
PAM
authselect select custom/merlos "${profile[@]:1}" --force --nobackup
rm -rf /var/lib/authselect
# polkit ends before it gets to postlogin: with "substack", it goes on.
sed 's/^auth\s\+include\s\+system-auth$/auth       substack     system-auth\nauth       include      postlogin/' /usr/lib/pam.d/polkit-1 >/etc/pam.d/polkit-1
grep -q postlogin /etc/pam.d/polkit-1

# Merlon Store takes the place of Discover, which only stays to open .flatpak files. It is neither in the Start menu nor
# announces updates: Settings does it for the system and the firmware, and the store for the applications.
discover=/usr/share/applications/org.kde.discover.desktop
sed -i '/^NoDisplay=/d; s/^\[Desktop Entry\]$/&\nNoDisplay=true/' "${discover}"
grep -q '^NoDisplay=true$' "${discover}"
rm -f /etc/xdg/autostart/org.kde.discover.notifier.desktop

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

# Default system hardening matching Merlon Defender: drop unsolicited inbound traffic and use NTS time sync.
sed -i 's/^DefaultZone=.*/DefaultZone=drop/' /etc/firewalld/firewalld.conf
grep -qx 'DefaultZone=drop' /etc/firewalld/firewalld.conf
cat >/etc/chrony.conf <<'CHRONY'
# NTS-authenticated time synchronization (no unauthenticated DHCP NTP)
server time.cloudflare.com iburst nts
server ptbtime1.ptb.de iburst nts
server ptbtime2.ptb.de iburst nts
server nts.netnod.se iburst nts

driftfile /var/lib/chrony/drift
makestep 1.0 3
rtcsync
ntsdumpdir /var/lib/chrony
leapseclist /usr/share/zoneinfo/leap-seconds.list
logdir /var/log/chrony
port 0
CHRONY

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
