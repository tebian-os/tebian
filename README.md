# Tebian

A usability layer for Debian. Debian 13 (trixie) underneath, a Sway (Wayland)
desktop on top, and one fuzzel-driven Control Center for everything in
between. Everything is plain, readable bash.

**Website:** [tebian.org](https://tebian.org)
**Version:** see [VERSION](./VERSION) — 3.2.0 at the time of writing
**License:** MIT

## Install

### From the ISO (x86_64 PCs)

Download `tebian.iso`, `SHA256SUMS` and its two signatures from
[GitHub Releases](https://github.com/tebian-os/tebian/releases/latest), check
the signatures (see [Verifying a release](#verifying-a-release)), then the
checksum, and write it to a USB stick (Ventoy, Rufus in DD mode,
balenaEtcher, or `dd` all work):

```bash
sha256sum -c --ignore-missing SHA256SUMS
sudo dd if=tebian.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

The ISO boots on UEFI and legacy BIOS machines. The live session logs in
automatically and starts the text-mode installer, which offers:

- erase a disk, or install alongside Windows / another Linux (dual-boot)
- optional full-disk encryption
- **Desktop** (Sway), **Server with SSH + firewall**, or **bare server** modes
- WiFi set up in the installer carries over to the installed system

Boot menu entries: the default copies the live system into RAM (fast, and the
USB can be removed); **low memory** runs straight from the USB for machines
with around 2 GB of RAM; **safe graphics** adds `nomodeset` for GPUs that show
a black screen.

**Live session login:** user `user`, password `user` (passwordless sudo). You
only need this if you leave the installer — restart it with
`sudo tebian-installer`. `cat /etc/tebian-release` shows which build you are
running.

### On an existing Debian 13 system

```bash
curl -fsSL https://tebian.org/install | bash
```

Needs Debian 13 (trixie) or newer, including Raspberry Pi OS and Armbian
images built on trixie — this is the way to install on ARM boards. It asks
whether to set up the Tebian desktop or a hardened headless server. Run it
again on an installed machine and it updates Tebian (or, with Repair,
re-runs the desktop setup) without resetting your settings.

The installer only installs a release whose `SHA256SUMS` carries valid
signatures from both Tebian release keys (built into `install.sh`), and whose
tarball matches it; anything else stops the install before it changes the
system. `tebian-update` checks every update the same way.
`TEBIAN_CHANNEL=main` (the development branch) is the one exception: it is
unsigned and says so.

#### Verify before you run

`curl | bash` trusts tebian.org and GitHub for the script itself. To check it
first, verify a signed release and run the installer from it:

```bash
v=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/tebian-os/tebian/releases/latest | sed 's|.*/tag/||')
for f in SHA256SUMS SHA256SUMS.ed25519.sig SHA256SUMS.mldsa65.sig tebian-src.tar.gz; do
    curl -fsSLO "https://github.com/tebian-os/tebian/releases/download/$v/$f"
done
# check both signatures as in "Verifying a release" below, then:
sha256sum -c --ignore-missing SHA256SUMS
tar xzf tebian-src.tar.gz && less tebian/install.sh && bash tebian/install.sh
```

#### Fleets

`install.sh --repo <git-url>` installs your own fork as a git checkout that
`tebian-update` keeps pulling. Only SSH-signed commits or tags are accepted:

```bash
echo 'ops@example.com ssh-ed25519 AAAA...' > allowed_signers   # your signing key(s)
curl -fsSL https://tebian.org/install | bash -s -- \
    --repo https://git.example.com/org/tebian.git --ref v1.2.0 --signers ./allowed_signers
```

Sign with `git config gpg.format ssh` + `git tag -s` (or `git commit -S`). The
checkout must be signed by a key in the file (or the Tebian release key);
later pulls are checked against the same keys
(`~/.config/tebian/fleet-allowed-signers`) before the tree moves.

The choices you make in Settings (theme, security profile, Tor, DNS
privacy) are recorded per machine in `~/.config/tebian/machine.conf`, layered
over the defaults in `~/Tebian/tebian.conf`, so updates, **Rebuild System**
and re-installs keep them.

## Using it

| Keys | Action |
|---|---|
| `Super+D` | App launcher |
| `Super+S` | Control Center (settings) |
| `Super+A` | App drawer |
| `Super+Enter` | Terminal |
| `Super+Shift+/` | Keybinding cheat sheet |

The Control Center (`Super+S`) covers WiFi, Bluetooth, audio, displays,
themes, updates and power, with more under **More**, including:

- **Desktop & UI → Bar Style** — *Modern*: a Waybar bar whose icons are
  hover-highlighted buttons (WiFi, Bluetooth, volume, brightness, battery,
  power) opening their menus as drop-downs from the bar, with scroll for
  volume/brightness, a calendar tooltip, and indicators that appear only when
  relevant (updates waiting, USB drive mounted, do-not-disturb, Caps Lock).
  *Classic*: sway's own lean bar. Desktop mode starts on Modern, Base on
  Classic.
- **Desktop & UI → Font Rendering** — hinting and subpixel toggles
  (defaults: medium hinting, RGB subpixel)
- **Software → Graphics Drivers** — switch Mesa between Debian stable and
  trixie-backports for newer GPU drivers
- **Drives** — USB automount, a Windows-style repair offer for drives with
  filesystem errors, safe eject, and formatting a USB drive back into one
  partition (Drive Doctor)
- security profiles, performance tweaks, containers and self-hosting
  templates, backups

11 themes ship in-tree (glass — the default — cyber, dracula, everforest,
gruvbox, material, nord, paper, rose-pine, solid, tokyo-night), each with
matching wallpaper, bar, notification, lock screen and terminal colours.

## Structure

```
bootstrap.sh        # Mode picker (desktop / server) used by install.sh
install.sh          # Remote installer (curl | bash)
tebian.conf         # Default manifest applied by tebian-rebuild (per-machine
                    # choices: ~/.config/tebian/machine.conf)
scripts/            # Control Center, menus, installer, ISO builder, tools
configs/            # sway, kitty, mako, greetd, udev rules, themes
modules/            # core/ (security), hw/ (x86, pi)
config/             # live-build inputs (boot menu)
assets/             # wallpapers, plymouth splash
```

## Building the ISO

On a Debian 13 machine with Podman, from the repo:

```bash
build/build.sh --release   # container build of the committed tree
```

The ISO lands in the folder that contains the repo. Or directly on a Debian
host: `bash scripts/build-iso.sh --release`.
`--release` builds only committed files (`git archive HEAD`) and records the
commit in `/etc/tebian-release`; without it the working tree ships as-is,
which is meant for development. A `.sha256` file is written next to the ISO.
Test boots: `bash tebian-os/scripts/test-vm.sh --boot-only` (add `--bios` or
`--secureboot`).

## Verifying a release

Every release's `SHA256SUMS` is signed twice, with keys kept offline:

| Signature | Key (in [`keys/`](./keys)) | Check with |
|---|---|---|
| `SHA256SUMS.ed25519.sig` | `tebian-release-ed25519.pub` — `SHA256:8/XCshwzOJkBTPHuzjBJidGuSD1DGHkYCrHrrRMo9cA` | `ssh-keygen` (openssh-client) |
| `SHA256SUMS.mldsa65.sig` | `tebian-release-mldsa65.pub.pem` (ML-DSA-65, post-quantum) — DER SHA-256 `33593d3094602536625310e19d7dceac2f8ebff7d43e7742984e0c62e168d4ec` | OpenSSL 3.5+ (Debian 13) |

Get the keys from this repository (and compare the fingerprints above), not
from the release page you are checking:

```bash
echo "release@tebian.org namespaces=\"tebian-release\" $(cut -d' ' -f1,2 tebian-release-ed25519.pub)" > allowed_signers
ssh-keygen -Y verify -f allowed_signers -I release@tebian.org -n tebian-release \
    -s SHA256SUMS.ed25519.sig < SHA256SUMS
openssl pkeyutl -verify -rawin -pubin -inkey tebian-release-mldsa65.pub.pem \
    -pkeyopt context-string:tebian-release -in SHA256SUMS -sigfile SHA256SUMS.mldsa65.sig
sha256sum -c --ignore-missing SHA256SUMS
```

Both must succeed. `install.sh` and `tebian-update` require both too. Only
on a system whose OpenSSL is older than 3.5 (not a supported release; only
reachable with `TEBIAN_FORCE=1`) do they fall back to the Ed25519 signature
alone, with a warning — Ed25519 is required everywhere.

### Signing a release (maintainers)

Put the release files (`tebian.iso`, …) in a folder, then:

```bash
scripts/sign-release.sh --keys <private-key-file> --src v3.8.0 <release-dir>
gh release upload v3.8.0 <release-dir>/{tebian-src.tar.gz,SHA256SUMS,SHA256SUMS.ed25519.sig,SHA256SUMS.mldsa65.sig} …
```

`--src` builds `tebian-src.tar.gz` with `git archive --prefix=tebian/`; the
script writes `SHA256SUMS`, signs it with both keys, and checks the result
against `keys/`. The private keys live in the password manager, never in
this repo (`--keys` may be given twice, e.g. `--keys <(bw get notes …)`).
Upload the signatures before the release is marked latest: installs refuse
an unsigned latest release.

## Uninstall

`bash ~/Tebian/scripts/uninstall.sh` removes Tebian's scripts and configs
and, asking before each step, reverts the system changes it made.

## Manifesto

See [MANIFESTO.md](./MANIFESTO.md).
