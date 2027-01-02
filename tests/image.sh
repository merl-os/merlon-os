#!/usr/bin/env bash
# Checks the image without booting it; runs inside a container made from it.
set -uo pipefail
failed=0
check() { # check <what> <expected> <actual>
  if [[ "$2" == "$3" ]]; then echo "ok     $1"; else printf 'FAIL   %s: expected "%s", got:\n%s\n' "$1" "$2" "$3" && failed=1; fi
}

ours=(aegis aegis-admin aegis-defaults plasmacenter plasmacenter-desktop plasmacenter-defaults plasmacenter-sharing merlos-setup selawik-fonts
  taskmanager merlonterminal appstore aerro-theme aerro-theme-defaults)
check "all the packages are there" "" "$(rpm -q "${ours[@]}" | grep 'not installed')"
check "and their files have not changed" "" "$(rpm -V "${ours[@]}")"
check "no dependency is missing" "" "$(rpm -Va --nofiles --nodigest 2>&1)"
# A missing library, or a function that this version of Plasma no longer has.
check "their programs and plugins load" "" "$(rpm -ql "${ours[@]}" | grep -E '^/usr/(bin|libexec)/|\.so$' | while read -r file; do
  ldd -r "${file}" 2>&1 | grep -E 'not found|undefined symbol' | sed "s|^|${file}: |"
done)"
check "it is called MerlOS" MerlOS "$(. /usr/lib/os-release && echo "${NAME}")"
check "programs still treat it as Kinoite" "fedora kinoite" "$(. /usr/lib/os-release && echo "${ID} ${VARIANT_ID}")"
check "the revision of each component is known" 6 "$(grep -cE '^merlon-[a-z-]+ [0-9a-f]{40}' /usr/share/merlos/components)"
check "the Merlon Defender watchdog is enabled for every account" enabled "$(systemctl --global is-enabled aegis-watchd.service)"
check "Flatpak automatic updates are enabled for every account" enabled "$(systemctl --global is-enabled flatpak-auto-update.timer)"
check "the terminal is ours" merlonterminal.desktop "$(sh -c '. /etc/xdg/plasma-workspace/env/merlos-defaults.sh; kreadconfig6 --file kdeglobals --group General --key TerminalService')"
check "and there is only one in the menu" "" "$(desktop-file-validate --no-hints /usr/share/applications/org.kde.konsole.desktop 2>&1 | grep error; grep -L '^NoDisplay=true' /usr/share/applications/org.kde.konsole.desktop)"
check "updates are enabled" enabled "$(systemctl is-enabled rpm-ostreed-automatic.timer)"
check "nothing opens on top of the assistant of the first session" "" "$(rpm -qa plasma-welcome plasma-welcome-fedora)"
check "and it opens" yes "$([[ -e /etc/xdg/autostart/io.aegis.Setup.desktop ]] && echo yes || echo no)"
# The first boot assistant applies a theme by its name, and the new account inherits the result: its taskbar and its
# widgets come from there. This opens the assistant itself, with one more page that moves its "Dark Theme" switch.
chosen_in_setup() { # chosen_in_setup <values given to the switch, one after another>
  timeout 60 runuser -u plasma-setup -- env -i PATH=/usr/bin LANG=C.UTF-8 USER=plasma-setup XDG_CONFIG_DIRS=/etc/xdg \
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software sh -c '
    export HOME="$(mktemp -d -p /tmp)"
    page="${HOME}/.local/share/plasma/packages/org.merlos.test"
    mkdir -p "${page}/contents/ui"
    cat >"${page}/metadata.json" <<JSON
{"KPackageStructure": "KDE/PlasmaSetup", "KPlugin": {"Id": "org.merlos.test", "Name": "Test"}, "X-KDE-Weight": -1}
JSON
    cat >"${page}/contents/ui/main.qml" <<QML
import QtQuick
import org.kde.plasmasetup.components
import org.kde.plasmasetup.prepareutil
SetupModule {
    Component.onCompleted: {
        for (const dark of [$0]) PrepareUtil.usingDarkTheme = dark;
        Qt.callLater(Qt.exit, 0);
    }
}
QML
    for file in /etc/xdg/plasma-workspace/env/*.sh; do . "${file}"; done
    timeout 25 /usr/libexec/plasma-setup
    sed -n "s/^LookAndFeelPackage=//p" "${HOME}/.config/kdeglobals"' "$1" 2>/dev/null
}
check "the dark theme of the first boot assistant is ours" org.aerro.dark "$(chosen_in_setup true)"
check "and the light one" org.aerro.light "$(chosen_in_setup true,false)"
check "the one that opens is that of MerlOS" /usr/libexec/merlos-setup-session "$(sed -n 's/^Exec=//p' /usr/share/plasma-setup/plasma-setup.desktop)"
# What the session runs, with nobody to answer: it has to stay open. 124 is that it was ended by timeout.
# Without a terminal Qt would write what is wrong in the journal, and nobody would see it here.
opens() { # opens <program>
  runuser -u plasma-setup -- env -i PATH=/usr/bin USER=plasma-setup LANG=C.UTF-8 XDG_CONFIG_DIRS=/etc/xdg XDG_CURRENT_DESKTOP=KDE \
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 sh -c '
    export HOME="$(mktemp -d -p /tmp)" XDG_RUNTIME_DIR="$(mktemp -d -p /tmp)"
    timeout 15 "$0"
    echo $?' "$1" 2>/tmp/opens.log | tail -1
}
check "it opens, and does not end by itself" 124 "$(opens /usr/libexec/merlos-setup)"
check "without anything wrong in its pages" "" "$(grep -F 'org/merlos/setup/' /tmp/opens.log)"
systemd-tmpfiles --create --prefix=/run/plasma-setup 2>/dev/null
check "and the assistant of Security does not open on top of it" false "$(runuser -u plasma-setup -- env HOME=/run/plasma-setup \
  kreadconfig6 --file aegis-setuprc --group General --key Pending --default true)"
check "nor does it ask about connections" /dev/null "$(readlink /run/plasma-setup/.config/systemd/user/aegis-watchd.service)"
check "the store takes the place of Discover in the menu" yes "$(grep -q '^NoDisplay=true$' /usr/share/applications/org.kde.discover.desktop && echo yes || echo no)"
check "and announces the updates" "no yes" "$([[ -e /etc/xdg/autostart/org.kde.discover.notifier.desktop ]] && echo yes || echo no) $(
  [[ -e /usr/share/systemd/user/graphical-session.target.wants/appstore-updates.timer ]] && echo yes || echo no)"
check "Settings announces those of the system" yes "$([[ -e /usr/share/systemd/user/graphical-session.target.wants/plasmacenter-updates.timer ]] && echo yes || echo no)"
for type in x-scheme-handler/appstream application/vnd.flatpak.ref; do
  check "it opens ${type}" appstore.desktop "$(HOME=/tmp XDG_CURRENT_DESKTOP=KDE XDG_CONFIG_DIRS=/etc/xdg gio mime "${type}" 2>/dev/null | sed -n '1s/.*: //p')"
done
check "the firewall of the programs is enabled" enabled "$(systemctl is-enabled opensnitch.service)"
check "it lets everything through until then" allow "$(python3 -c 'import json; print(json.load(open("/etc/opensnitchd/default-config.json"))["DefaultAction"])')"
check "Merlon Defender asks, and not its own window" "" "$(rpm -qa opensnitch-ui)"
check "its programs load, and that of WARP" "" "$(for program in opensnitchd wgcf; do ldd -r "/usr/bin/${program}" 2>&1 | grep -E 'not found|undefined symbol|No such file'; done)"
check "the memory of the programs that crash is not saved" none "$(systemd-analyze cat-config systemd/coredump.conf | sed -n 's/^Storage=//p' | tail -1)"
# The first boot assistant tells what protects the computer from the first day, and leaves out what it does not find.
says() { grep -qxF -- "$2" "$1" 2>/dev/null && echo yes || echo no; } # says <file> <line>
check "the kernel is hardened" yes "$(says /etc/sysctl.d/99-aegis-hardening.conf "kernel.yama.ptrace_scope = 2")"
check "each Wi-Fi network sees a different address" yes "$(NetworkManager --print-config | grep -qxF wifi.cloned-mac-address=stable && echo yes || echo no)"
check "new accounts clear the clipboard and turn Bluetooth off by themselves" "30 10" "$(sed -n 's/.* = //p' /etc/skel/.config/aegis/privacy.toml | xargs)"
check "new versions are downloaded by themselves" yes "$(says /etc/rpm-ostreed.conf "AutomaticUpdatePolicy=stage")"
check "the incoming firewall defaults to drop" yes "$(says /etc/firewalld/firewalld.conf "DefaultZone=drop")"
check "the clock uses NTS servers" yes "$(grep -qE '^\s*server\s+.*\bnts\b' /etc/chrony.conf && echo yes || echo no)"
check "boot memory hardening kargs are declared" "yes yes" "$(grep -q 'init_on_alloc=1' /usr/lib/bootc/kargs.d/10-merlos-hardening.toml && echo yes || echo no) $(grep -q 'slab_nomerge' /usr/lib/bootc/kargs.d/10-merlos-hardening.toml && echo yes || echo no)"
check "browser WebRTC privacy policies are installed" "yes yes" "$([[ -e /etc/chromium/policies/managed/10-privacy-webrtc.json ]] && echo yes || echo no) $([[ -e /etc/firefox/policies/policies.json ]] && echo yes || echo no)"
check "the game sandbox helper is installed" yes "$([[ -x /usr/bin/juego-aislado ]] && echo yes || echo no)"
check "the sign-in is as authselect left it" yes "$(authselect check >/dev/null && echo yes || echo no)"
check "it tells the password to the service that shares folders" "2 1" "$(grep -c pam_plasmacenter_sharing.so /etc/pam.d/postlogin) $(grep -c 'include *postlogin' /etc/pam.d/polkit-1)"
check "and SELinux lets it" 1 "$(semodule --list-modules=full | grep -c '^200 plasmacenter_sharing ')"
check "nothing is shared until somebody asks" "disabled disabled disabled" "$(systemctl is-enabled smb.service wsdd.service plasmacenter-sharing.service | xargs)"
check "there is only one way to share folders" "" "$(rpm -qa kdenetwork-filesharing)"
check "a single kernel, with its initramfs" 1 "$(find /usr/lib/modules -name initramfs.img | wc -l)"
check "our packages are for this version of Fedora" "" "$(rpm -q --qf '%{NAME} %{RELEASE}\n' "${ours[@]}" | grep -v "\.fc$(rpm -E %fedora)$")"
cat /usr/share/merlos/components
exit "${failed}"
