#!/bin/bash
# ==============================================================================
# Signed releases, end to end: sign a sample release with throwaway keys
# (scripts/sign-release.sh), then run install.sh's own fetch_tebian against
# it from a file:// mirror. The good release must install; every kind of
# tampering must be refused. Also checks fleet mode's signed-git check.
#
# Needs ssh-keygen, OpenSSL >= 3.5 (ML-DSA), git, sha256sum, curl. Run on Debian 13:
#   bash tests/release-verify.sh
# ==============================================================================

# Variables set here are read by install.sh code sourced into subshells
# shellcheck disable=SC2034
set -euo pipefail
shopt -s inherit_errexit

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
PASS=0
FAIL=0
pass() { echo "  ✓ $*"; PASS=$((PASS + 1)); }
fail() { echo "  ✗ $*"; FAIL=$((FAIL + 1)); }

for t in ssh-keygen openssl git sha256sum curl; do
    command -v "$t" >/dev/null || { echo "release-verify: $t missing — skipped"; exit 0; }
done
openssl list -signature-algorithms 2>/dev/null | grep -qi ML-DSA-65 ||
    { echo "release-verify: OpenSSL without ML-DSA (needs 3.5+) — skipped"; exit 0; }

# --- Throwaway keys ---------------------------------------------------------
mk_keys() {  # <dir>
    mkdir -p "$1"
    ssh-keygen -q -t ed25519 -N '' -C test -f "$1/ed25519"
    openssl genpkey -algorithm ML-DSA-65 -out "$1/mldsa65.pem" 2>/dev/null
    cp "$1/ed25519.pub" "$1/tebian-release-ed25519.pub"
    openssl pkey -in "$1/mldsa65.pem" -pubout -out "$1/tebian-release-mldsa65.pub.pem"
    cat "$1/ed25519" "$1/mldsa65.pem" > "$1/keys.txt"
}
mk_keys "$T/good"
mk_keys "$T/evil"

# --- A sample release --------------------------------------------------------
# Each case gets its own correctly signed release whose VERSION matches its
# tag, so a refusal can only come from the tampering under test
mk_release() {  # <tag> <version> <keydir> -> mirror dir for the tag
    local rel="$T/gh/$1/releases/download/$1" src="$T/src-$1"
    mkdir -p "$rel" "$src/tebian/scripts"
    echo "$2" > "$src/tebian/VERSION"
    echo 'echo bootstrap' > "$src/tebian/bootstrap.sh"
    tar czf "$rel/tebian-src.tar.gz" -C "$src" tebian
    bash "$ROOT/scripts/sign-release.sh" --keys "$3/keys.txt" --pubdir "$3" "$rel" >/dev/null
    echo "$rel"
}

# install.sh's own verification code and fetch_tebian, nothing re-implemented
LIB="$T/lib.sh"
sed -n '/^# >>> tebian-release-verify/,/^# <<< tebian-release-verify/p' "$ROOT/install.sh" > "$LIB"
sed -n '/^fetch_tebian() {/,/^}/p' "$ROOT/install.sh" >> "$LIB"
grep -q '^fetch_tebian()' "$LIB" && grep -q '^tv_verify_sums()' "$LIB" ||
    { echo "release-verify: could not extract the verify code from install.sh"; exit 1; }

# fetch <tag> — runs fetch_tebian with the GOOD test keys trusted
fetch() {
    (
        RED='' GREEN='' YELLOW='' NC=''
        # shellcheck source=/dev/null
        source "$LIB"
        TEBIAN_ED25519_PUB=$(cut -d' ' -f1,2 "$T/good/tebian-release-ed25519.pub")
        TEBIAN_MLDSA65_PUB=$(cat "$T/good/tebian-release-mldsa65.pub.pem")
        TEBIAN_GH="file://$T/gh/$1"
        TEBIAN_CHANNEL=stable
        TEBIAN_RELEASE_TAG="$1"
        w=$(mktemp -d "$T/work.XXXX")
        fetch_tebian "$w"
    ) 2>"$T/last.err"
}
expect_ok() {  # <tag> <what>
    local out
    if out=$(fetch "$1") && [ -f "$out/bootstrap.sh" ]; then pass "$2"
    else fail "$2 — was refused: $(tr '\n' ' ' < "$T/last.err")"; fi
}
expect_refused() {  # <tag> <what> <the reason it must be refused for>
    if fetch "$1" >/dev/null; then fail "$2 — was ACCEPTED"
    elif grep -qF -- "$3" "$T/last.err"; then pass "$2 — refused: $3"
    else fail "$2 — refused, but not for \"$3\": $(tr '\n' ' ' < "$T/last.err")"; fi
}
clone_release() {  # <from-tag> <to-tag> — a copy of a release under another tag
    mkdir -p "$T/gh/$2/releases/download"
    cp -r "$T/gh/$1/releases/download/$1" "$T/gh/$2/releases/download/$2"
    echo "$T/gh/$2/releases/download/$2"
}

echo "Signed release:"
good=$(mk_release v9.9.9 9.9.9 "$T/good")
expect_ok v9.9.9 "correctly signed release installs"

echo "Tampering:"
r=$(mk_release v9.9.10 9.9.10 "$T/good"); echo x >> "$r/tebian-src.tar.gz"
expect_refused v9.9.10 "tarball changed after signing" \
    "does not match the signed SHA256SUMS"

r=$(mk_release v9.9.11 9.9.11 "$T/good"); echo x >> "$r/tebian-src.tar.gz"
( cd "$r" && sha256sum tebian-src.tar.gz > SHA256SUMS )
expect_refused v9.9.11 "tarball + SHA256SUMS swapped (old signatures)" \
    "Ed25519 signature on SHA256SUMS is INVALID"

r=$(mk_release v9.9.12 9.9.12 "$T/good"); rm "$r/SHA256SUMS.mldsa65.sig"
expect_refused v9.9.12 "ML-DSA-65 signature missing" \
    "has no SHA256SUMS.mldsa65.sig"

r=$(mk_release v9.9.13 9.9.13 "$T/good"); rm "$r/SHA256SUMS.ed25519.sig"
expect_refused v9.9.13 "Ed25519 signature missing" \
    "has no SHA256SUMS.ed25519.sig"

r=$(mk_release v9.9.14 9.9.14 "$T/good"); rm "$r/SHA256SUMS"
expect_refused v9.9.14 "SHA256SUMS missing" \
    "has no SHA256SUMS —"

mk_release v9.9.15 9.9.15 "$T/evil" >/dev/null
expect_refused v9.9.15 "release signed by another key pair" \
    "Ed25519 signature on SHA256SUMS is INVALID"

r=$(mk_release v9.9.16 9.9.16 "$T/good"); cp "$good/SHA256SUMS.ed25519.sig" "$r/"
# Real key, real signature — but over another release's SHA256SUMS
expect_refused v9.9.16 "good Ed25519 signature from another release" \
    "Ed25519 signature on SHA256SUMS is INVALID"

# Valid Ed25519 from the real key, ML-DSA from the wrong key: both are required
r=$(mk_release v9.9.17 9.9.17 "$T/evil")
( cd "$r" && ssh-keygen -q -Y sign -f "$T/good/ed25519" -n tebian-release SHA256SUMS >/dev/null &&
  mv SHA256SUMS.sig SHA256SUMS.ed25519.sig )
expect_refused v9.9.17 "valid Ed25519 + foreign ML-DSA-65" \
    "ML-DSA-65 signature on SHA256SUMS is INVALID"

r=$(mk_release v9.9.18 9.9.18 "$T/evil")
( cd "$r" && openssl pkeyutl -sign -rawin -inkey "$T/good/mldsa65.pem" \
    -pkeyopt context-string:tebian-release -in SHA256SUMS -out SHA256SUMS.mldsa65.sig )
expect_refused v9.9.18 "valid ML-DSA-65 + foreign Ed25519" \
    "Ed25519 signature on SHA256SUMS is INVALID"

r=$(mk_release v9.9.19 9.9.19 "$T/good")
( cd "$r" && openssl pkeyutl -sign -rawin -inkey "$T/good/mldsa65.pem" \
    -in SHA256SUMS -out SHA256SUMS.mldsa65.sig )
expect_refused v9.9.19 "ML-DSA-65 signed without the tebian-release context" \
    "ML-DSA-65 signature on SHA256SUMS is INVALID"

r=$(mk_release v9.9.20 9.9.20 "$T/good")
( cd "$r" && ssh-keygen -q -Y sign -f "$T/good/ed25519" -n git SHA256SUMS >/dev/null &&
  mv SHA256SUMS.sig SHA256SUMS.ed25519.sig )
expect_refused v9.9.20 "Ed25519 signed for another namespace (git)" \
    "Ed25519 signature on SHA256SUMS is INVALID"

clone_release v9.9.9 v9.10.0 >/dev/null
expect_refused v9.10.0 "old signed release relabelled as a newer tag" \
    "contains version 9.9.9"

# --- Fleet: signed git commits and tags ---------------------------------------
echo "Fleet git signatures:"
(
    RED='' GREEN='' YELLOW='' NC=''
    # shellcheck source=/dev/null
    source "$LIB"
    g="$T/fleet"
    git init -q "$g"
    git -C "$g" config user.email ops@example.com
    git -C "$g" config user.name ops
    git -C "$g" config gpg.format ssh
    echo "ops@example.com namespaces=\"git\" $(cut -d' ' -f1,2 "$T/good/ed25519.pub")" > "$T/signers"
    echo a > "$g/f"; git -C "$g" add f
    git -C "$g" -c user.signingkey="$T/good/ed25519" commit -q -S -m signed
    git -C "$g" -c user.signingkey="$T/good/ed25519" tag -s -m t v1
    if tv_git_verify "$g" HEAD "$T/signers" 2>/dev/null; then echo "  ✓ signed commit accepted"
    else echo "  ✗ signed commit refused"; fi
    if tv_git_verify "$g" refs/tags/v1 "$T/signers" 2>/dev/null; then echo "  ✓ signed tag accepted"
    else echo "  ✗ signed tag refused"; fi
    echo b > "$g/f"; git -C "$g" commit -q -am unsigned
    if tv_git_verify "$g" HEAD "$T/signers" 2>/dev/null; then echo "  ✗ unsigned commit ACCEPTED"
    else echo "  ✓ unsigned commit refused"; fi
    echo c > "$g/f"; git -C "$g" add f
    git -C "$g" -c user.signingkey="$T/evil/ed25519" commit -q -S -m foreign
    if tv_git_verify "$g" HEAD "$T/signers" 2>/dev/null; then echo "  ✗ foreign-signed commit ACCEPTED"
    else echo "  ✓ foreign-signed commit refused"; fi
) > "$T/fleet.out" 2>&1 || true
cat "$T/fleet.out"
PASS=$((PASS + $(grep -c '✓' "$T/fleet.out" || true)))
FAIL=$((FAIL + $(grep -c '✗' "$T/fleet.out" || true)))
[ "$(grep -c '[✓✗]' "$T/fleet.out" || true)" -eq 4 ] || { echo "  ✗ fleet checks did not all run"; FAIL=$((FAIL + 1)); }

echo ""
echo "release-verify: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
