# shellcheck shell=sh

# The first boot assistant of Plasma has a "Dark Theme" switch that applies the themes of KDE by their
# name, and the new account inherits them, with their taskbar and widgets. In its session, and only there,
# our plasma-apply-lookandfeel goes first and applies those of the distribution.
if [ "$(id -un)" = plasma-setup ]; then
PATH="/usr/libexec/merlos/plasma-setup:${PATH}"
export PATH
fi
