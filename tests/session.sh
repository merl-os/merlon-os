#!/usr/bin/env bash
# Checks inside the virtual machine of tests/vm.py. It is not part of the image.
set -uo pipefail

OUT=/dev/virtio-ports/merlon.test
USER_NAME=demo

say() { printf '%s\n' "$*" >"${OUT}"; }

finish() {
  journalctl -b --no-pager -o short-monotonic >/dev/virtio-ports/merlon.journal 2>/dev/null
  say done
  sleep 1
  systemctl poweroff --force
}
trap finish EXIT

check() { # check <what> <expected> <actual>
  if [[ "$2" == "$3" ]]; then say "ok     $1"; else say "FAIL   $1: expected \"$2\", got \"${3//$'\n'/ | }\""; fi
}
wait_for() { # wait_for <seconds> <command...>
  local end=$((SECONDS + $1)); shift
  until "$@" >/dev/null 2>&1; do ((SECONDS < end)) || return 1; sleep 1; done
}
as_user() { # with the environment of their session, as if opened from the desktop
  systemd-run --user --machine="${USER_NAME}@" --quiet --pipe --wait --collect "$@" 2>/dev/null
}
yes() { "$@" >/dev/null 2>&1 && echo yes || echo no; }
window() { # window <class or title>
  as_user gdbus call --session --dest org.kde.KWin --object-path /WindowsRunner --method org.kde.krunner1.Match "$1" | grep -q "'"
}

# --- The first boot: nobody has an account yet, and only the assistant can be on screen
say "booted $(. /usr/lib/os-release && echo "${PRETTY_NAME}")"
USER_NAME=plasma-setup
check "the first boot assistant opens its window" yes "$(yes wait_for 120 window merlos-setup)"
sleep 12 # what opens by itself with the session takes a while
say "screenshot firstboot"
sleep 1
check "it is still open" yes "$(yes pgrep -u plasma-setup -x merlos-setup)"
check "without anything wrong in its pages" "" "$(journalctl -b --no-pager -o cat _COMM=merlos-setup | grep -F org/merlos/setup/)"
check "and nothing opens on top of it" "no no" "$(yes window aegis) $(yes window plasma-setup)"
check "Security does not ask about connections in the meantime" "inactive no" \
  "$(systemctl --user --machine="${USER_NAME}@" is-active aegis-watchd.service) $(yes test -e /tmp/osui.sock)"
# There is nobody here to answer it: this is what it does with the answers, and with its permissions. The protections are
# left for the assistant of Security, which is tested later.
USER_NAME=demo
answers='{"locale": ["LANG=en_US.UTF-8"], "keyboard": {"layout": "es", "variant": ""}, "timeZone": "Europe/Madrid", "hostName": "torre",
  "account": {"name": "'"${USER_NAME}"'", "fullName": "Demo", "password": "mirlo-1234", "avatar": "/usr/share/plasma/avatars/MerlOS/Fox.png"},
  "look": {"dark": false, "accent": "", "wallpaper": "PlasmaCenter"}}'
told="$(runuser -u plasma-setup -- pkexec --disable-internal-agent /usr/libexec/merlos-setup-helper <<<"${answers}" 2>&1)"
say "       first boot assistant: ${told//$'\n'/ | }"
# To share folders below: polkit has nobody to ask.
useradd -m sharer
useradd -m friend
printf 'sharer:Blue-House-77\nfriend:Green-Sea-88\n' | chpasswd
printf 'polkit.addRule(function(action, subject) { if (action.id == "org.plasmacenter.sharing.share" && subject.user == "sharer") return "yes"; });\n' \
  >/etc/polkit-1/rules.d/10-test.rules
# When it ends, it logs out. Cutting its session instead leaves programs of Plasma waiting, and systemd ends them as if they had crashed.
systemctl --user --machine=plasma-setup@ stop 'app-plasma\x2dsetup@autostart.service'
USER_NAME=plasma-setup as_user gdbus call --session --dest org.kde.Shutdown --object-path /Shutdown --method org.kde.Shutdown.logout
check "its session ends" yes "$(yes wait_for 60 bash -c '[[ "$(systemctl is-active user@"$(id -u plasma-setup)".service)" == inactive ]]')"
# That of the new account starts by itself.
mkdir -p /etc/plasmalogin.conf.d
printf '[Autologin]\nUser=%s\nSession=plasma\n' "${USER_NAME}" >/etc/plasmalogin.conf.d/test.conf
systemctl restart display-manager

# --- The system
state="$(timeout 120 systemctl is-system-running --wait)"
check "the system boots without failed services" "" "$(systemctl list-units --failed --plain --no-legend | awk '{print $1}')"
say "       state: ${state}, $(systemd-analyze 2>/dev/null | head -1)"
check "SELinux is enforcing" Enforcing "$(getenforce)"
check "the firewall is active" active "$(systemctl is-active firewalld)"
check "its default zone is drop" drop "$(firewall-cmd --get-default-zone)"
check "and that of the programs" active "$(systemctl is-active opensnitch)"
check "it is a bootc image" yes "$(yes bootc status --json)"
fedora="$(. /usr/lib/os-release && echo "${VERSION_ID}")"
check "updates follow the published image" "ghcr.io/merl-os/merlon-os:${fedora}" \
  "$(bootc status --json | python3 -c 'import json, sys; print((json.load(sys.stdin).get("spec") or {}).get("image", {}).get("image", ""))')"
check "new versions are downloaded by themselves" "enabled stage" "$(systemctl is-enabled rpm-ostreed-automatic.timer) $(sed -n 's/^AutomaticUpdatePolicy=//p' /etc/rpm-ostreed.conf)"

# --- What the first boot assistant has done
check "it has created the account, which manages the computer" yes "$([[ " $(id -nG "${USER_NAME}") " == *" wheel "* ]] && echo yes || echo no)"
check "with a password" P "$(passwd -S "${USER_NAME}" | awk '{print substr($2, 1, 1)}')"
check "its picture" yes "$(yes grep -q '^Icon=.' "/var/lib/AccountsService/users/${USER_NAME}")"
check "the name of the computer" torre "$(hostnamectl --static)"
check "the time zone" Europe/Madrid "$(timedatectl show --property Timezone --value)"
check "the keyboard" es "$(localectl status | sed -n 's/^ *X11 Layout: //p')"
check "it does not open again" yes "$(yes test -e /etc/plasma-setup-done)"

# --- The session
session() { pgrep -u "${USER_NAME}" -x plasmashell; }
check "the desktop starts" yes "$(yes wait_for 90 session)"
wait_for 60 as_user gdbus call --session --dest org.kde.plasmashell --object-path /PlasmaShell --method org.kde.PlasmaShell.evaluateScript 'print(panels().length)'
sleep 5
say "screenshot desktop"
sleep 1
config() { as_user kreadconfig6 --file kdeglobals --group KDE --key "$1"; }
check "the default theme is ours" org.aerro.light "$(config LookAndFeelPackage)"
check "and so is its style" aerro "$(config unionStyle)"
check "what was left for the first session is done only once" "" "$(ls "/var/home/${USER_NAME}/.config/autostart" 2>/dev/null)"
widgets() {
  as_user gdbus call --session --dest org.kde.plasmashell --object-path /PlasmaShell --method org.kde.PlasmaShell.evaluateScript \
    'print(panels().map(p => p.widgets().map(w => w.type).join(" ")).join(" "))'
}
check_taskbar() { # check_taskbar <which one>
  local widget found; found="$(widgets)"
  for widget in startmenu tray clipboard quicksettings notifications; do
    check "$1 has org.plasmacenter.${widget}" yes "$([[ "${found}" == *"org.plasmacenter.${widget}"* ]] && echo yes || echo "no: ${found}")"
  done
}
check_taskbar "the taskbar"
check "no failed user services" "" "$(systemctl --user --machine="${USER_NAME}@" list-units --failed --plain --no-legend | awk '{print $1}')"

# --- Merlon Defender
check "the watchdog is active in a new account" active "$(systemctl --user --machine="${USER_NAME}@" is-active aegis-watchd.service)"
check "Flatpak automatic updates are active in a new account" active "$(systemctl --user --machine="${USER_NAME}@" is-active flatpak-auto-update.timer)"
check "it does not ask about connections before the assistant ends" no "$(yes test -e /tmp/osui.sock)"
check "the kernel is hardened" "2 2 1 1 2 2" "$(sysctl -n kernel.yama.ptrace_scope kernel.kptr_restrict kernel.dmesg_restrict \
  kernel.unprivileged_bpf_disabled net.core.bpf_jit_harden kernel.io_uring_disabled | xargs)"
check "boot memory hardening kargs are active" "yes yes" "$(grep -qw 'init_on_alloc=1' /proc/cmdline && echo yes || echo no) $(grep -qw 'slab_nomerge' /proc/cmdline && echo yes || echo no)"
check "programs that change their privileges leave no memory dump" 0 "$(sysctl -n fs.suid_dumpable)"
status="$(as_user aegisctl status | sed 's/\x1b\[[0-9;]*m//g')"
check "aegisctl checks the system and recognises it" yes "$([[ "${status}" == *"Fedora Kinoite"*"(0 unknown, 0 errors"* ]] && echo yes || echo "no: ${status:0:300}")"
say "       $(grep -o 'Overall Health.*' <<<"${status}")"
probe='exec 3<>/dev/tcp/127.0.0.1/631'
check "a normal connection works" yes "$(yes as_user bash -c "${probe}")"
check "the same one inside aegis-run does not" no "$(yes as_user aegis-run --profile strict -- bash -c "${probe}")"

# --- Shared folders, with SELinux and the password of the system
sharer() { runuser -u sharer -- env LC_ALL=C.UTF-8 "$@" 2>&1; }
opens() { yes smbclient -U "$1%$2" //127.0.0.1/Pictures -c "$3"; }
sharer mkdir /home/sharer/Pictures
check "a folder is shared" "" "$(sharer sharectl add Pictures /home/sharer/Pictures)"
check "and somebody else is given access" "" "$(sharer sharectl grant Pictures friend --read)"
check "without knowing their password, nobody enters" no "$(opens friend Green-Sea-88 ls)"
printf 'sharer:Blue-House-78\nfriend:Green-Sea-89\n' | chpasswd
sleep 3
check "with the password of the system, they do" yes "$(opens friend Green-Sea-89 ls)"
check "but cannot write" no "$(opens friend Green-Sea-89 'put /etc/hostname a')"
check "who shares it can" yes "$(opens sharer Blue-House-78 'put /etc/hostname b')"
check "with another password, nobody enters" no "$(opens friend wrong ls)"
check "the homes are not shared" no "$(yes smbclient -U sharer%Blue-House-78 //127.0.0.1/sharer -c ls)"
# Nobody has to do anything for the accounts of a new installation, nor for those that are created later: they sign in, and that is all.
signs_in() { # signs_in <account> <password>, typing them in a console, which has the permissions of a real one
  systemctl restart getty@tty3.service
  sleep 2
  type_in "$1" && wait_for 10 pgrep -t tty3 -x login && sleep 1 && type_in "$2" && wait_for 20 pgrep -t tty3 -u "$1" -x bash || return 1
  sleep 1
  type_in exit
  wait_for 10 bash -c '! pgrep -t tty3 -x bash'
}
type_in() { # type_in <line>
  python3 -c 'import fcntl, sys, termios
with open("/dev/tty3", "wb", buffering=0) as console:
    for key in sys.argv[1].encode() + b"\n":
        fcntl.ioctl(console, termios.TIOCSTI, bytes([key]))' "$1"
}
useradd -m newcomer
printf 'newcomer:Red-Boat-55\n' | chpasswd
sleep 1
check "accounts that never had access are given it" "" "$(sharer sharectl grant Pictures newcomer --read)$(sharer sharectl grant Pictures "${USER_NAME}" --read)"
check "one created later signs in" yes "$(yes signs_in newcomer Red-Boat-55)"
check "and so does that of the first boot assistant" yes "$(yes signs_in "${USER_NAME}" mirlo-1234)"
sleep 3
check "with that alone, both open the folder" "yes yes" "$(opens newcomer Red-Boat-55 ls) $(opens "${USER_NAME}" mirlo-1234 ls)"
rules="$(firewall-cmd --list-rich-rules)" services=" $(firewall-cmd --list-services) "
check "the firewall is only open to the local network" yes \
  "$([[ "${rules}" == *'source address='*'port="445"'* && "${services}" != *" samba "* ]] && echo yes || echo "no: ${rules};${services}")"
sharer sharectl remove Pictures
check "without shared folders, Samba stops and forgets them" "inactive 0" "$(systemctl is-active smb.service) $(pdbedit -L | wc -l)"
check "SELinux has not stopped anything of it" "" "$(journalctl -b --no-pager -o cat -g 'avc: +denied.*(plasmacenter|smbd|samba)' | head -3)"

# --- The apps: they must open their window, and not just stay alive
open_app() { # open_app <program> <window> <screenshot name>
  systemd-run --user --machine="${USER_NAME}@" --quiet --collect --unit="test-$3" "$1" 2>/dev/null
  check "$1 opens its window" yes "$(yes wait_for 40 window "$2")"
  sleep 4
  say "screenshot $3"
  sleep 1
  check "$1 is still open" active "$(systemctl --user --machine="${USER_NAME}@" is-active "test-$3.service")"
  systemctl --user --machine="${USER_NAME}@" stop "test-$3.service"
}
open_app plasmacenter plasmacenter settings
open_app taskmanager taskmanager tasks
open_app appstore appstore store
open_app merlonterminal merlonterminal terminal
# The assistant of the first session is already open, and it is the same program, which never runs twice: with it open,
# Security would only bring its window to the front and end.
assistant=app-io.aegis.Setup@autostart.service
check "the assistant of the first session opens its window" yes "$(yes wait_for 40 window aegis)"
check "and it is still open" active "$(systemctl --user --machine="${USER_NAME}@" is-active "${assistant}")"
say "screenshot assistant"
sleep 1
systemctl --user --machine="${USER_NAME}@" stop "${assistant}"
check "it closes" no "$(yes window aegis)"
open_app aegis-ui aegis security

# The taskbar of an account that chose the dark theme in the first boot assistant; tests/image.sh checks that it gets this theme.
as_user plasma-apply-lookandfeel --apply org.aerro.dark --resetLayout >/dev/null
sleep 8
check "the dark theme is applied" org.aerro.dark "$(config LookAndFeelPackage)"
check_taskbar "its taskbar"
say "screenshot dark"
sleep 1

# --- The end: with something that is not saved, it has to wait, and then it has to turn the computer off
mkdir -p /etc/systemd/logind.conf.d
printf '[Login]\nInhibitDelayMaxSec=60\n' >/etc/systemd/logind.conf.d/test.conf
systemctl reload systemd-logind
# It only delays it, to have time to look: it does not count as something that does not let the computer be turned off.
systemd-inhibit --what=shutdown --mode=delay --who=test --why=test sleep infinity &
systemd-run --user --machine="${USER_NAME}@" --quiet --collect --unit=test-unsaved bash -c 'echo Shopping | exec kwrite --stdin' 2>/dev/null
check "a document that is not saved is open" yes "$(yes wait_for 40 window kwrite)"
sleep 4
as_user gdbus call --session --dest org.kde.Shutdown --object-path /Shutdown --method org.kde.Shutdown.logoutAndShutdown
sleep 10
say "screenshot ending"
sleep 1
check "what is on screen while the session ends is ours" yes "$(yes pgrep -u "${USER_NAME}" -x merlos-shutdown)"
check "and it waits for that document" yes "$(yes pgrep -u "${USER_NAME}" -x kwrite)"
pkill -KILL -u "${USER_NAME}" -x kwrite # with a signal that it can catch, it asks whether to save
turning_off() { [[ "$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager PreparingForShutdown)" == "b true" ]]; }
check "without it, the computer is turned off" yes "$(yes wait_for 40 turning_off)"
check "with the session closed" no "$(yes pgrep -u "${USER_NAME}" -x plasmashell)"

check "no program has crashed" "" "$(coredumpctl list --no-pager --no-legend 2>/dev/null | awk '{print $(NF-1)}' | sort -u | xargs)"
