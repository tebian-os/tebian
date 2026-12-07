#!/usr/bin/env bash
# ==============================================================================
# TEBIAN RELEASE SIGNING (maintainers only — not installed on users' machines)
#
# Usage: scripts/sign-release.sh --keys <file> [--keys <file>] [--src <git-ref>]
#                                [--resign] [--pubdir <dir>] <release-dir>
#
# Writes into <release-dir>:
#   SHA256SUMS               sha256 of every release file in the directory
#   SHA256SUMS.ed25519.sig   ssh-keygen -Y sign, namespace "tebian-release"
#   SHA256SUMS.mldsa65.sig   ML-DSA-65 (FIPS 204), context "tebian-release"
# then checks both signatures against the PUBLIC keys in keys/ (the same
# keys install.sh and tebian-update embed), so a wrong or stale private key
# can't produce a release that every install would reject.
#
#   --keys <file>   File holding the private keys: the OpenSSH Ed25519 block
#                   and the PKCS#8 ML-DSA-65 block, as stored in Bitwarden.
#                   Give it twice if the two keys live in separate files, e.g.
#                     --keys <(bw get notes "Release Signing – Tebian (Ed25519, 2026-12)") \
#                     --keys <(bw get notes "Release Signing – Tebian (ML-DSA-65, 2026-12)")
#                   Keys are copied to a private temp dir and wiped on exit.
#   --src <ref>     Also build tebian-src.tar.gz from that commit or tag, the
#                   way releases have always been made:
#                     git archive --format=tar.gz --prefix=tebian/ <ref>
#   --resign        Keep an existing SHA256SUMS (e.g. one already published
#                   with the ISO) and only sign it. Files listed there that are
#                   present in the directory are re-checked first; missing ones
#                   (the 1 GB ISO you didn't download again) are skipped.
#   --pubdir <dir>  Public keys to self-check against (default: repo keys/).
#                   Only the tests use this.
#
# Needs: ssh-keygen (OpenSSH >= 8.1) and OpenSSL >= 3.5 (ML-DSA). On macOS
# the system LibreSSL can't do ML-DSA: brew install openssl (set OPENSSL=…
# to pick a binary).
# ==============================================================================

set -euo pipefail
# (no inherit_errexit: this also runs under macOS bash 3.2)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NS="tebian-release"
PRINCIPAL="release@tebian.org"
PUBDIR="$ROOT/keys"
KEYFILES=()
SRC_REF=""
RESIGN=""
DIR=""

die() { echo "sign-release: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --keys) [[ $# -ge 2 ]] || die "--keys needs a file"; KEYFILES+=("$2"); shift 2 ;;
        --src) [[ $# -ge 2 ]] || die "--src needs a git ref"; SRC_REF="$2"; shift 2 ;;
        --resign) RESIGN=1; shift ;;
        --pubdir) [[ $# -ge 2 ]] || die "--pubdir needs a dir"; PUBDIR="$2"; shift 2 ;;
        -h|--help) sed -n '3,33p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option $1 (see --help)" ;;
        *) [ -z "$DIR" ] || die "only one release dir"; DIR="$1"; shift ;;
    esac
done
[ -n "$DIR" ] || die "usage: sign-release.sh --keys <file> [--src <ref>] [--resign] <release-dir>"
[ ${#KEYFILES[@]} -gt 0 ] || die "--keys <file> is required (the private keys are never stored in the repo)"
mkdir -p "$DIR"
DIR="$(cd "$DIR" && pwd)"

# --- Tools --------------------------------------------------------------------
pick_openssl() {
    local c
    for c in "${OPENSSL:-}" openssl "$(brew --prefix openssl 2>/dev/null)/bin/openssl" \
             "$(brew --prefix openssl@3 2>/dev/null)/bin/openssl"; do
        [ -n "$c" ] && command -v "$c" >/dev/null 2>&1 || continue
        if "$c" list -signature-algorithms 2>/dev/null | grep -qi 'ML-DSA-65'; then
            echo "$c"; return 0
        fi
    done
    return 1
}
OSSL=$(pick_openssl) || die "no OpenSSL with ML-DSA-65 found (need >= 3.5; macOS: brew install openssl, or set OPENSSL=)"
command -v ssh-keygen >/dev/null || die "ssh-keygen not found"
if command -v sha256sum >/dev/null; then SHA=(sha256sum); else SHA=(shasum -a 256); fi
for f in "$PUBDIR/tebian-release-ed25519.pub" "$PUBDIR/tebian-release-mldsa65.pub.pem"; do
    [ -f "$f" ] || die "public key missing: $f"
done

# --- Private keys into a private temp dir --------------------------------------
umask 077
KTMP=$(mktemp -d)
wipe() {
    # Overwrite before unlinking where the platform can (rm -P on macOS, shred on Linux)
    if command -v shred >/dev/null; then find "$KTMP" -type f -exec shred -u {} + 2>/dev/null || true
    else find "$KTMP" -type f -exec rm -P {} + 2>/dev/null || true; fi
    rm -rf "$KTMP"
}
trap wipe EXIT

extract_block() {  # <begin-line> <end-line> <out>
    local f
    for f in "${KEYFILES[@]}"; do
        awk -v b="$1" -v e="$2" '$0 == b { on = 1 } on { print } $0 == e && on { exit }' "$f"
    done | awk -v e="$2" '{ print } $0 == e { exit }' > "$3"
    [ -s "$3" ]
}
# Read each --keys file once (process substitution can't be re-read)
for i in "${!KEYFILES[@]}"; do
    cp "${KEYFILES[$i]}" "$KTMP/in$i" || die "can't read ${KEYFILES[$i]}"
    KEYFILES[i]="$KTMP/in$i"
done
extract_block "-----BEGIN OPENSSH PRIVATE KEY-----" "-----END OPENSSH PRIVATE KEY-----" "$KTMP/ed25519" ||
    die "no OpenSSH (Ed25519) private key block in --keys"
extract_block "-----BEGIN PRIVATE KEY-----" "-----END PRIVATE KEY-----" "$KTMP/mldsa65.pem" ||
    die "no PKCS#8 (ML-DSA-65) private key block in --keys"
chmod 600 "$KTMP/ed25519" "$KTMP/mldsa65.pem"
# Release files are public: normal permissions from here on
umask 022

# The private keys must be the halves of the committed public keys
[ "$(ssh-keygen -y -f "$KTMP/ed25519" | awk '{ print $1, $2 }')" = \
  "$(awk '{ print $1, $2 }' "$PUBDIR/tebian-release-ed25519.pub")" ] ||
    die "the Ed25519 private key does not match $PUBDIR/tebian-release-ed25519.pub"
[ "$("$OSSL" pkey -in "$KTMP/mldsa65.pem" -pubout 2>/dev/null)" = "$(cat "$PUBDIR/tebian-release-mldsa65.pub.pem")" ] ||
    die "the ML-DSA-65 private key does not match $PUBDIR/tebian-release-mldsa65.pub.pem"

# --- SHA256SUMS ---------------------------------------------------------------
cd "$DIR"
if [ -n "$SRC_REF" ]; then
    git -C "$ROOT" rev-parse --verify -q "$SRC_REF^{commit}" >/dev/null || die "unknown git ref: $SRC_REF"
    git -C "$ROOT" archive --format=tar.gz --prefix=tebian/ "$SRC_REF" > tebian-src.tar.gz
    echo "Built tebian-src.tar.gz from $SRC_REF ($(git -C "$ROOT" rev-parse --short "$SRC_REF^{commit}"))"
fi

rm -f SHA256SUMS.ed25519.sig SHA256SUMS.mldsa65.sig
if [ -n "$RESIGN" ]; then
    [ -f SHA256SUMS ] || die "--resign: no SHA256SUMS in $DIR"
    checked=0
    while read -r sum name; do
        name="${name#\*}"
        [ -f "$name" ] || { echo "  (not here, not re-checked: $name)"; continue; }
        [ "$("${SHA[@]}" "$name" | awk '{ print $1 }')" = "$sum" ] || die "$name does not match SHA256SUMS"
        checked=$((checked + 1))
    done < SHA256SUMS
    echo "Kept SHA256SUMS ($checked file(s) present and re-checked)"
else
    files=()
    while IFS= read -r -d '' f; do
        f="${f#./}"
        case "$f" in SHA256SUMS|SHA256SUMS.*|.*) continue ;; esac
        files+=("$f")
    done < <(find . -maxdepth 1 -type f -print0 | sort -z)
    [ ${#files[@]} -gt 0 ] || die "no release files in $DIR"
    "${SHA[@]}" "${files[@]}" > SHA256SUMS.tmp
    mv SHA256SUMS.tmp SHA256SUMS
    echo "Wrote SHA256SUMS (${#files[@]} file(s))"
fi

# --- Sign ---------------------------------------------------------------------
ssh-keygen -q -Y sign -f "$KTMP/ed25519" -n "$NS" SHA256SUMS >/dev/null
mv SHA256SUMS.sig SHA256SUMS.ed25519.sig
"$OSSL" pkeyutl -sign -rawin -inkey "$KTMP/mldsa65.pem" -pkeyopt "context-string:$NS" \
    -in SHA256SUMS -out SHA256SUMS.mldsa65.sig

# --- Self-check with the public keys, exactly as installs verify ----------------
printf '%s namespaces="%s" %s\n' "$PRINCIPAL" "$NS" \
    "$(awk '{ print $1, $2 }' "$PUBDIR/tebian-release-ed25519.pub")" > "$KTMP/allowed_signers"
ssh-keygen -Y verify -f "$KTMP/allowed_signers" -I "$PRINCIPAL" -n "$NS" \
    -s SHA256SUMS.ed25519.sig < SHA256SUMS >/dev/null || die "Ed25519 self-check FAILED"
"$OSSL" pkeyutl -verify -rawin -pubin -inkey "$PUBDIR/tebian-release-mldsa65.pub.pem" \
    -pkeyopt "context-string:$NS" -in SHA256SUMS -sigfile SHA256SUMS.mldsa65.sig >/dev/null ||
    die "ML-DSA-65 self-check FAILED"

echo "Signed and self-checked:"
sed 's/^/  /' SHA256SUMS
echo "  + SHA256SUMS.ed25519.sig, SHA256SUMS.mldsa65.sig"
