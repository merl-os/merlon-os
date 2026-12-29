# shellcheck shell=sh

# What MerlOS uses by default. It goes first; what each user chooses is in their own folder and takes priority.
XDG_CONFIG_DIRS="/usr/share/merlos/xdg:${XDG_CONFIG_DIRS:-/etc/xdg}"
export XDG_CONFIG_DIRS
