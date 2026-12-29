# MerlOS

[![Image](https://github.com/merl-os/merlon-os/actions/workflows/image.yml/badge.svg)](https://github.com/merl-os/merlon-os/actions/workflows/image.yml)

A desktop Linux distribution with the look of Windows 11 and a focus on security, built on
[Fedora Kinoite](https://fedoraproject.org/atomic-desktops/kinoite/) and KDE Plasma. It is an image: it is updated whole, in one go, and if
something goes wrong you go back to the previous one.

![The MerlOS desktop](docs/screenshot.png)

> MerlOS is at an early stage. There is no installer yet, and it is not ready for a computer you depend on.

| Component | What it brings |
| --- | --- |
| [merlon-defender](https://github.com/merl-os/merlon-defender) | Security centre, program isolation, encrypted vaults and a hardened kernel |
| [merlon-control-panel](https://github.com/merl-os/merlon-control-panel) | Settings, Start menu, taskbar, windows, icons and fonts |
| [merlon-taskmanager](https://github.com/merl-os/merlon-taskmanager) | Task manager |
| [merlon-store](https://github.com/merl-os/merlon-store) | App store: Flathub, FlatPark and the packages of the system |
| [merlon-terminal](https://github.com/merl-os/merlon-terminal) | Terminal, with its tabs in the title bar |
| [merlon-theme](https://github.com/merl-os/merlon-theme) | The style of the apps and of Plasma |

The first time that it starts, an assistant asks for the language, the keyboard, the network, your account and its picture, the look, and how to
protect the computer: DNS, VPN, firewall and sensors. Each protection can be left out, and changed later. It is `distro/setup` of merlon-control-panel, and
it opens in the session of that of Plasma, `plasma-setup`, which stays for whenever ours fails or somebody chooses it. In the accounts that are created
afterwards, Security asks about the protections the first time that they sign in.
For this the image also has [OpenSnitch](https://github.com/evilsocket/opensnitch), the firewall that knows which program connects, and
[wgcf](https://github.com/ViRb3/wgcf), which registers the computer in Cloudflare WARP if that is the VPN you choose. Fedora does not have them:
`scripts/install.sh` downloads one exact version of each and checks it.

Folders are shared from their menu, or with `sharectl`, and are opened from other computers with the accounts and the passwords of this one. How that works, and
what it means for security, is explained in [merlon-control-panel](https://github.com/merl-os/merlon-control-panel/blob/main/distro/sharing/README.md).

## How it is released

By hand for now, with `gh workflow run image.yml`: neither changes nor the calendar start it. [CI](.github/workflows/image.yml) takes the latest Kinoite
and the `main` branch of the six components, and:

1. packages each component, which has to pass its own tests;
2. builds the image and checks it without booting it (`tests/image.sh`);
3. installs it on a virtual disk, as on a computer;
4. boots it and tests the desktop from inside (`tests/session.sh`): services, SELinux, theme, taskbar, Merlon Defender, and that each app opens its
   window;
5. **only if everything passes**, signs it and publishes it to `ghcr.io/merl-os/merlon-os`.

The image that is tested is the same one that is published: what the test needs goes in through the firmware of the virtual machine and does not stay in
it. The screenshots of each boot are kept for 14 days in the run, in the `boot-test` artifact.

Computers download the new version by themselves and use it after a reboot. They only accept images signed by the distribution
(`rootfs/etc/pki/containers/merl-os.pub`).

| Tag | What it is |
| --- | --- |
| `45` | The latest one that has passed the tests. This is the one computers follow |
| `45.YYYYMMDD.n-m` | Each of the published ones |

Inside the system, `/usr/share/merlos/components` says which revision of each repository it is made from.

## Build it yourself

You need Podman, QEMU with KVM and `bcvk` (it is in Fedora), and the six components in sibling folders. It does not need root.

```sh
for repo in os defender control-panel taskmanager terminal theme store; do git clone https://github.com/merl-os/merlon-$repo.git; done
cd merlon-os
scripts/dev.sh packages   # packages the main branch of the components (REF=<branch> for another one)
scripts/dev.sh image      # builds the image
scripts/dev.sh check      # checks it without booting it
scripts/dev.sh disk       # installs it in build/disk.raw; takes about ten minutes
scripts/dev.sh test       # boots it and tests it; screenshots in build/vm
scripts/dev.sh run        # opens it in a window, to try it by hand
```

To add something to the image: a file goes in `rootfs/`; a package or any other change, in `scripts/install.sh`. Its check goes in `tests/image.sh` if it can
be seen without booting, or in `tests/session.sh` otherwise.

## What is missing

- An installer (ISO).
- Testing the update from the previously published version, and not only a new installation.
- Removing the Fedora logos from the boot.

## Licence

GPL-3.0-or-later. MerlOS is not related to Microsoft, Fedora or KDE.
