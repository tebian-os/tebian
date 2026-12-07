#!/bin/bash
# ==============================================================================
# TEBIAN REMOTE INSTALLER
# Usage: curl -fsSL https://tebian.org/install | bash
# Local: bash install.sh --local
# Fleet: curl -fsSL https://tebian.org/install | bash -s -- --repo https://git.company.com/org/tebian.git \
#            [--ref <signed-tag-or-branch>] --signers /path/to/allowed_signers
#        The cloned commit (or --ref tag) must carry an SSH signature from a key
#        in the allowed_signers file (or the Tebian release key); otherwise
#        nothing is installed.
# Works on: Debian 13 (trixie) or newer, and trixie-based Raspberry Pi OS / Armbian
#
# Run again on a machine that has Tebian, it updates it (tebian-update) or,
# if you choose Repair, re-runs the desktop setup. Either way the choices
# made in Settings (~/.config/tebian/machine.conf) are kept.
#
# Unattended: TEBIAN_MODE=desktop|server skips the menu (needed when there's
# no terminal to ask on). TEBIAN_CHANNEL=main installs the unreleased
# development branch (unsigned) instead of the latest signed release;
# TEBIAN_RELEASE_TAG=vX.Y.Z installs that signed release instead of the latest.
#
# Verify-first instead of curl | bash: see "Verify before you run" in README.md.
# ==============================================================================

set -euo pipefail
# Let failures inside $(...) abort too (bash otherwise drops -e there)
shopt -s inherit_errexit

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

TEBIAN_DIR="$HOME/Tebian"
TEBIAN_GH="https://github.com/tebian-os/tebian"
STATE_DIR="$HOME/.local/share/tebian"
MACHINE_CONF="$HOME/.config/tebian/machine.conf"
# An existing install keeps the channel it was set to
if [ -z "${TEBIAN_CHANNEL:-}" ]; then
    TEBIAN_CHANNEL=$(cat "$TEBIAN_DIR/tebian.conf" "$MACHINE_CONF" 2>/dev/null |
        sed -n 's/^TEBIAN_CHANNEL="\{0,1\}\([a-z]*\)"\{0,1\}.*/\1/p' | tail -1) || true
fi
TEBIAN_CHANNEL="${TEBIAN_CHANNEL:-stable}"
USE_GIT=""
TEBIAN_REPO=""
TEBIAN_REF=""
SIGNER_FILES=()
USE_LOCAL=""
LOCAL_SRC=""

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --local)
            USE_LOCAL="yes"
            # Check if next arg is a path (not another flag)
            if [[ $# -gt 1 && ! "$2" =~ ^-- ]]; then
                LOCAL_SRC="$2"
                shift 2
            else
                shift
            fi
            ;;
        --repo)
            USE_GIT="yes"
            TEBIAN_REPO="$2"
            shift 2
            ;;
        --ref)
            TEBIAN_REF="$2"
            shift 2
            ;;
        --signers)
            SIGNER_FILES+=("$2")
            shift 2
            ;;
        *)
            shift
            ;;
    esac
done

echo ""
echo "  ┌───────────────┐"
echo "  │  T E B I A N  │"
echo "  └───────────────┘"
echo ""

# --- Supported system check ---------------------------------------------------
# Tebian depends on trixie-era packages (sway 1.10, nwg-hello, gtklock). On
# bookworm or Ubuntu the package install fails halfway through, after system
# files have already been changed — so refuse up front instead.
check_supported_os() {
    if [ ! -f /etc/os-release ] || [ ! -f /etc/debian_version ]; then
        echo -e "${RED}  Error: Tebian requires Debian 13 (trixie) or newer.${NC}"
        exit 1
    fi
    local id ver code pretty
    id=$(. /etc/os-release && echo "${ID:-}")
    ver=$(. /etc/os-release && echo "${VERSION_ID:-}")
    code=$(. /etc/os-release && echo "${VERSION_CODENAME:-}")
    pretty=$(. /etc/os-release && echo "${PRETTY_NAME:-unknown}")

    local ok=""
    case "$id" in
        # raspbian = 32-bit Raspberry Pi OS; 64-bit Pi OS and Armbian report debian
        debian|raspbian)
            if [[ "$ver" =~ ^[0-9]+$ ]] && [ "$ver" -ge 13 ]; then
                ok=1
            fi
            # testing/unstable carry no VERSION_ID
            case "$code" in trixie|forky|duke|sid) ok=1 ;; esac
            ;;
    esac

    if [ -z "$ok" ]; then
        if [ "${TEBIAN_FORCE:-}" = 1 ]; then
            echo -e "${YELLOW}  ⚠ $pretty is not supported — continuing because TEBIAN_FORCE=1.${NC}"
            echo ""
            return
        fi
        echo -e "${RED}  Error: $pretty is not supported.${NC}"
        echo ""
        echo "  Tebian needs Debian 13 (trixie) or newer, or a trixie-based"
        echo "  Raspberry Pi OS / Armbian. Older releases and Ubuntu lack packages"
        echo "  Tebian depends on (sway 1.10, nwg-hello, gtklock)."
        echo ""
        echo "  To try anyway: curl -fsSL https://tebian.org/install | TEBIAN_FORCE=1 bash"
        exit 1
    fi
}
check_supported_os

echo -e "  ${GREEN}Detected:${NC} $(. /etc/os-release && echo "$PRETTY_NAME")"
echo -e "  ${GREEN}Architecture:${NC} $(uname -m)"
if [ -f /sys/firmware/devicetree/base/model ]; then
    echo -e "  ${GREEN}Hardware:${NC} $(tr -d '\0' < /sys/firmware/devicetree/base/model)"
fi
echo ""

# --- Terminal for prompts -----------------------------------------------------
# Under `curl ... | bash` stdin is the script itself, so a plain `read` gets
# EOF (and `read -p` doesn't even show its prompt). Prompts read /dev/tty.
HAVE_TTY=""
if ( : </dev/tty ) 2>/dev/null; then
    HAVE_TTY=1
elif [ -z "${TEBIAN_MODE:-}" ]; then
    echo -e "${RED}  Error: no terminal available to ask questions on.${NC}"
    echo ""
    echo "  Run this from an interactive terminal (over SSH, use ssh -t), or"
    echo "  choose the mode up front for an unattended install:"
    echo "    curl -fsSL https://tebian.org/install | TEBIAN_MODE=desktop bash"
    exit 1
fi

# ask <prompt> <default> — echoes the answer, or the default when unattended
ask() {
    local reply=""
    if [ -n "$HAVE_TTY" ]; then
        read -r -p "$1" reply </dev/tty || true
    fi
    echo "${reply:-$2}"
}

# --- Verified download --------------------------------------------------------
# >>> tebian-release-verify ----------------------------------------------------
# Kept identical in install.sh and scripts/tebian-update (tests/run.sh checks):
# install.sh runs via curl | bash and can't source a library.
#
# Every release's SHA256SUMS is signed twice, offline, and BOTH must verify:
#   Ed25519    ssh-keygen -Y verify (openssh-client)      always required
#   ML-DSA-65  openssl pkeyutl -verify (OpenSSL >= 3.5)   required wherever
#              OpenSSL can check it, which is every release Tebian supports
#              (Debian 13 trixie ships OpenSSL 3.5). Only an older system
#              forced through with TEBIAN_FORCE=1 falls back to Ed25519 alone,
#              and says so.
# The public keys below are copies of keys/ in the repo. Anything unsigned,
# badly signed or missing a signature is refused — there is no fallback.
TEBIAN_SIG_NS="tebian-release"
TEBIAN_SIG_PRINCIPAL="release@tebian.org"
TEBIAN_ED25519_PUB="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFyC1E318naqEVXSqDSnk1Jmcp0fgaKumwvzib4kUZKV"
TEBIAN_MLDSA65_PUB="-----BEGIN PUBLIC KEY-----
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
ahBLkRxE
-----END PUBLIC KEY-----"

tv_fail() { echo -e "${RED:-}  ✗ $*${NC:-}" >&2; return 1; }

# tv_need <command> <package> — a missing verification tool comes from
# Debian's own (apt-signed) archive; without it, nothing is installed
tv_need() {
    command -v "$1" >/dev/null 2>&1 && return 0
    echo "  Installing $2 (needed to check the release signature)..." >&2
    local sudo=""
    [ "$(id -u)" = 0 ] || sudo=sudo
    { $sudo apt-get update -qq && $sudo apt-get install -y -qq "$2"; } >/dev/null || true
    command -v "$1" >/dev/null 2>&1 ||
        tv_fail "$1 is missing and $2 could not be installed — can't verify the release, refusing."
}

# tv_verify_sums <dir> — <dir>/SHA256SUMS against both signatures beside it
tv_verify_sums() {
    local d="$1" f
    for f in SHA256SUMS SHA256SUMS.ed25519.sig SHA256SUMS.mldsa65.sig; do
        [ -s "$d/$f" ] || { tv_fail "$f is missing — this release is not signed. Refusing."; return 1; }
    done
    tv_need ssh-keygen openssh-client || return 1
    printf '%s namespaces="%s" %s\n' "$TEBIAN_SIG_PRINCIPAL" "$TEBIAN_SIG_NS" "$TEBIAN_ED25519_PUB" \
        > "$d/allowed_signers"
    if ! ssh-keygen -Y verify -f "$d/allowed_signers" -I "$TEBIAN_SIG_PRINCIPAL" -n "$TEBIAN_SIG_NS" \
            -s "$d/SHA256SUMS.ed25519.sig" < "$d/SHA256SUMS" >/dev/null 2>&1; then
        tv_fail "The Ed25519 signature on SHA256SUMS is INVALID (tampered, or not signed by Tebian). Refusing."
        return 1
    fi
    tv_need openssl openssl || return 1
    if openssl list -signature-algorithms 2>/dev/null | grep -qi 'ML-DSA-65'; then
        printf '%s\n' "$TEBIAN_MLDSA65_PUB" > "$d/mldsa65.pub.pem"
        if ! openssl pkeyutl -verify -rawin -pubin -inkey "$d/mldsa65.pub.pem" \
                -pkeyopt "context-string:$TEBIAN_SIG_NS" -in "$d/SHA256SUMS" \
                -sigfile "$d/SHA256SUMS.mldsa65.sig" >/dev/null 2>&1; then
            tv_fail "The ML-DSA-65 signature on SHA256SUMS is INVALID (tampered, or not signed by Tebian). Refusing."
            return 1
        fi
        echo -e "${GREEN:-}  ✓ Release signatures verified (Ed25519 + ML-DSA-65)${NC:-}" >&2
    else
        echo -e "${YELLOW:-}  ⚠ $(openssl version 2>/dev/null | cut -d" " -f1,2) can't check ML-DSA (needs 3.5+, as in Debian 13): verified the Ed25519 signature only.${NC:-}" >&2
    fi
}

# tv_check_file <dir> <name> — <dir>/<name> must match its one line in the
# (already verified) <dir>/SHA256SUMS
tv_check_file() {
    local expected
    expected=$(awk -v n="$2" '$2 == n || $2 == "*" n { print $1 }' "$1/SHA256SUMS")
    if [ -z "$expected" ] || [ "$(printf '%s\n' "$expected" | wc -l)" -ne 1 ]; then
        tv_fail "SHA256SUMS has no single entry for $2 — refusing."
        return 1
    fi
    if ! echo "$expected  $1/$2" | sha256sum -c --quiet - >/dev/null 2>&1; then
        tv_fail "$2 does not match the signed SHA256SUMS — corrupted or tampered with. Refusing."
        return 1
    fi
    echo -e "${GREEN:-}  ✓ $2 matches the signed checksum${NC:-}" >&2
}

# tv_git_verify <repo> <rev> <allowed_signers-file> — the commit (or annotated
# tag) <rev> must carry an SSH signature from a key in the file
tv_git_verify() {
    local repo="$1" rev="$2" signers="$3" kind
    tv_need ssh-keygen openssh-client || return 1
    [ -s "$signers" ] || { tv_fail "No allowed signers to check $rev against — refusing."; return 1; }
    kind=$(git -C "$repo" cat-file -t "$rev" 2>/dev/null) || kind=""
    case "$kind" in
        tag)    git -C "$repo" -c gpg.ssh.allowedSignersFile="$signers" verify-tag "$rev" >/dev/null 2>&1 ;;
        commit) git -C "$repo" -c gpg.ssh.allowedSignersFile="$signers" verify-commit "$rev" >/dev/null 2>&1 ;;
        *)      false ;;
    esac || { tv_fail "$rev ($kind) in $repo has no valid signature from an allowed signer. Refusing."; return 1; }
    echo -e "${GREEN:-}  ✓ Signed $kind verified ($rev)${NC:-}" >&2
}
# <<< tebian-release-verify ----------------------------------------------------
# Default channel: the latest GitHub release (or TEBIAN_RELEASE_TAG=vX.Y.Z).
# Its SHA256SUMS must carry valid signatures from both embedded keys, the
# tarball must match it, and the tarball's VERSION must match the tag. Any
# failure stops the install before anything on disk changes.
#
# fetch_tebian <workdir> — prints the path of the extracted source tree
fetch_tebian() {
    local work="$1" tarball="$1/tebian-src.tar.gz" tag top f version

    if [ "$TEBIAN_CHANNEL" = main ]; then
        echo -e "${YELLOW}  ⚠ TEBIAN_CHANNEL=main: installing the development branch, UNSIGNED and unverified.${NC}" >&2
        curl -fsSL -o "$tarball" "$TEBIAN_GH/archive/refs/heads/main.tar.gz"
    else
        tag="${TEBIAN_RELEASE_TAG:-}"
        if [ -z "$tag" ]; then
            # The /releases/latest redirect names the tag without needing the API
            tag=$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$TEBIAN_GH/releases/latest" |
                  sed -n 's|.*/releases/tag/||p')
        fi
        if [ -z "$tag" ]; then
            echo -e "${RED}  ✗ Could not find the latest Tebian release (network down?).${NC}" >&2
            return 1
        fi
        if [[ ! "$tag" =~ ^v[0-9][0-9A-Za-z.~+-]*$ ]]; then
            echo -e "${RED}  ✗ Unexpected release tag '$tag' — refusing.${NC}" >&2
            return 1
        fi
        echo "  Downloading Tebian $tag..." >&2
        # Everything by tag, so a release published mid-download can't pair
        # one release's tarball with another's checksums
        for f in tebian-src.tar.gz SHA256SUMS SHA256SUMS.ed25519.sig SHA256SUMS.mldsa65.sig; do
            if ! curl -fsSL -o "$work/$f" "$TEBIAN_GH/releases/download/$tag/$f"; then
                echo -e "${RED}  ✗ Release $tag has no $f — it can't be verified, so it won't be installed.${NC}" >&2
                return 1
            fi
        done
        tv_verify_sums "$work" || return 1
        tv_check_file "$work" tebian-src.tar.gz || return 1
    fi

    mkdir -p "$work/src"
    tar xzf "$tarball" -C "$work/src"
    # Exactly one top-level directory (tebian/ or tebian-main/)
    top=$(find "$work/src" -mindepth 1 -maxdepth 1 -type d)
    if [ "$(printf '%s\n' "$top" | wc -l)" -ne 1 ] || [ ! -f "$top/bootstrap.sh" ] ||
       [ ! -d "$top/scripts" ] || [ ! -f "$top/VERSION" ]; then
        echo -e "${RED}  ✗ The downloaded archive doesn't look like Tebian.${NC}" >&2
        return 1
    fi
    if [ -n "${tag:-}" ]; then
        # A validly signed OLD release relabelled as the latest one is refused
        version=$(tr -d '[:space:]' < "$top/VERSION")
        if [ "v$version" != "$tag" ]; then
            echo -e "${RED}  ✗ Release $tag contains version $version — refusing a mislabelled release.${NC}" >&2
            return 1
        fi
    fi
    echo "$top"
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Local mode: use the local tebian-os directory
if [[ "$USE_LOCAL" == "yes" ]]; then
    # Auto-detect source directory if not specified
    if [ -z "$LOCAL_SRC" ]; then
        SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        if [ -f "$SCRIPT_PATH/bootstrap.sh" ] && [ -d "$SCRIPT_PATH/scripts" ]; then
            LOCAL_SRC="$SCRIPT_PATH"
        elif [ -d "$HOME/tebian-os/scripts" ]; then
            LOCAL_SRC="$HOME/tebian-os"
        else
            echo -e "${RED}  Error: Could not auto-detect tebian-os directory${NC}"
            echo "  Usage: bash install.sh --local /path/to/tebian-os"
            exit 1
        fi
    fi

    LOCAL_SRC="$(cd "$LOCAL_SRC" && pwd)"

    if [ ! -f "$LOCAL_SRC/bootstrap.sh" ] || [ ! -d "$LOCAL_SRC/scripts" ]; then
        echo -e "${RED}  Error: $LOCAL_SRC doesn't look like a tebian-os directory${NC}"
        echo "  Expected: bootstrap.sh and scripts/ in $LOCAL_SRC"
        exit 1
    fi

    echo -e "${GREEN}  Local mode:${NC} $LOCAL_SRC"

    if [ "$LOCAL_SRC" != "$TEBIAN_DIR" ]; then
        echo "  Linking local source to $TEBIAN_DIR..."
        if [ -L "$TEBIAN_DIR" ]; then
            rm -f "$TEBIAN_DIR"
        elif [ -e "$TEBIAN_DIR" ]; then
            # A real folder may hold someone's commits or tebian.conf edits —
            # set it aside rather than delete it
            aside="$TEBIAN_DIR.before-local-$(date +%Y%m%d-%H%M%S)"
            mv "$TEBIAN_DIR" "$aside"
            echo -e "${YELLOW}  Moved the existing $TEBIAN_DIR to $aside${NC}"
        fi
        ln -s "$LOCAL_SRC" "$TEBIAN_DIR"
        echo -e "${GREEN}  ✓ Symlinked $TEBIAN_DIR -> $LOCAL_SRC${NC}"
    else
        echo -e "${GREEN}  ✓ Source is already at $TEBIAN_DIR${NC}"
    fi

# Already installed: update it the way tebian-update does (backups of local
# edits, files a release dropped removed, settings untouched) instead of
# re-running the whole desktop setup over the user's choices
elif [ -d "$TEBIAN_DIR" ]; then
    echo -e "${YELLOW}  Tebian is already installed at $TEBIAN_DIR${NC}"
    echo ""
    if [ -L "$TEBIAN_DIR" ]; then
        # A --local install links ~/Tebian to a working copy — never pour a
        # release over someone's source tree
        echo -e "${RED}  ✗ $TEBIAN_DIR links to $(readlink -f "$TEBIAN_DIR") (local mode).${NC}"
        echo "    Update that tree yourself, or use: bash install.sh --local"
        exit 1
    fi
    echo "  [1] Update (keeps your settings)"
    echo "  [2] Repair: update, then re-run the desktop setup (settings kept)"
    echo ""
    action=$(ask "  Select [1/2, n to cancel]: " 1)
    case "$action" in
        1|2) ;;
        *) echo "  Cancelled."; exit 0 ;;
    esac
    if command -v git &>/dev/null && [ -d "$TEBIAN_DIR/.git" ] &&
       { git -C "$TEBIAN_DIR" rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1 ||
         [ -n "$(git -C "$TEBIAN_DIR" remote 2>/dev/null)" ]; }; then
        # Fleet or dev clone: tebian-update pulls it (or, with a remote but
        # no upstream, stops and says so rather than replace a pinned fleet)
        bash "$TEBIAN_DIR/scripts/tebian-update" || exit 1
    else
        # The downloaded release's own tebian-update does the work: the
        # installed one may be too old to update this machine at all
        # (installs whose Config Tracking left a remote-less .git in
        # ~/Tebian failed every update)
        NEW=$(fetch_tebian "$WORK")
        TEBIAN_UPDATE_SRC="$NEW" TEBIAN_CHANNEL="$TEBIAN_CHANNEL" \
            bash "$NEW/scripts/tebian-update" || exit 1
    fi
    if [ "$action" != 2 ]; then
        exit 0
    fi
else
    if [[ "$USE_GIT" == "yes" ]]; then
        # Fleet mode: a git checkout for ongoing sync (tebian-update pulls it).
        # Only a signed commit or tag is installed: SSH signatures (git's
        # gpg.format=ssh), checked against the Tebian release key plus the
        # keys in --signers <allowed_signers> files.
        echo -e "${YELLOW}  Fleet mode: $TEBIAN_REPO${TEBIAN_REF:+ @ $TEBIAN_REF}${NC}"
        if ! command -v git &>/dev/null; then
            echo "  Installing git..."
            sudo apt update -qq && sudo apt install -y -qq git
        fi
        FLEET_SIGNERS="$WORK/fleet-allowed-signers"
        printf '%s namespaces="git" %s\n' "$TEBIAN_SIG_PRINCIPAL" "$TEBIAN_ED25519_PUB" > "$FLEET_SIGNERS"
        for f in "${SIGNER_FILES[@]}"; do
            if [ ! -r "$f" ]; then
                echo -e "${RED}  ✗ Can't read the signers file $f${NC}"
                exit 1
            fi
            cat "$f" >> "$FLEET_SIGNERS"
            echo >> "$FLEET_SIGNERS"
        done
        echo "  Cloning config repo..."
        clone_args=(--quiet --depth 1)
        [ -n "$TEBIAN_REF" ] && clone_args+=(--branch "$TEBIAN_REF")
        git -c advice.detachedHead=false clone "${clone_args[@]}" "$TEBIAN_REPO" "$WORK/fleet"
        # A tag is checked as the tag (its signature covers the commit);
        # a branch by the signature on the commit at its tip
        rev=HEAD
        if [ -n "$TEBIAN_REF" ] &&
           [ "$(git -C "$WORK/fleet" cat-file -t "refs/tags/$TEBIAN_REF" 2>/dev/null)" = tag ]; then
            rev="refs/tags/$TEBIAN_REF"
        fi
        if ! tv_git_verify "$WORK/fleet" "$rev" "$FLEET_SIGNERS"; then
            echo "    Nothing was installed. Sign the commit or tag with an SSH key"
            echo "    (git config gpg.format ssh; git commit -S / git tag -s) and pass that"
            echo "    key with --signers <file>, one line per key: <principal> <key-type> <key>"
            exit 1
        fi
        mv "$WORK/fleet" "$TEBIAN_DIR"
        # tebian-update verifies every later pull against the same keys
        mkdir -p "${MACHINE_CONF%/*}"
        cp "$FLEET_SIGNERS" "${MACHINE_CONF%/*}/fleet-allowed-signers"
        git -C "$TEBIAN_DIR" config gpg.ssh.allowedSignersFile "${MACHINE_CONF%/*}/fleet-allowed-signers"
    else
        NEW=$(fetch_tebian "$WORK")
        mv "$NEW" "$TEBIAN_DIR"
        # Seed tebian-update's manifest (as the ISO installer does): without
        # it the first update can't tell which files a later release dropped
        mkdir -p "$STATE_DIR"
        ( cd "$TEBIAN_DIR" && find . -type f ! -path './.git/*' ! -name tebian.conf -printf '%P\0' |
            sort -z | xargs -0 -r sha256sum ) > "$STATE_DIR/manifest.sha256"
        echo -e "${GREEN}  ✓ Tebian $(cat "$TEBIAN_DIR/VERSION") downloaded to $TEBIAN_DIR${NC}"
    fi
fi

# Run bootstrap — on the terminal, not the exhausted curl pipe.
# exec skips the EXIT trap, so clean up the download dir first.
rm -rf "$WORK"
trap - EXIT
echo ""
if [ -n "$HAVE_TTY" ]; then
    exec bash "$TEBIAN_DIR/bootstrap.sh" </dev/tty
else
    exec bash "$TEBIAN_DIR/bootstrap.sh" </dev/null
fi
