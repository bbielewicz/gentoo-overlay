#!/usr/bin/env bash
# Anthropic's apt repository is checked for a newer Claude Desktop, and an
# ebuild is added for it.
#
# The repository's Release file is verified against Anthropic's signing
# key with gpg, or with sqv where gpg is missing (Debian 13 and later install
# sqv for apt, but not gpg). As in apt, the clearsigned InRelease is used when
# it is published, and Release with its detached Release.gpg otherwise. The
# Packages index is checked against the hash in Release, so the version and
# the .deb checksum come from signed metadata. The .deb is then downloaded and checked against the signed
# SHA-256 before the Manifest is written:
#   - On Gentoo, `ebuild ... manifest` is used. This needs root, or a user
#     who can write to the distfiles directory. Otherwise the script stops
#     after creating the new ebuild.
#   - On other systems, such as Debian, scripts/manifest.sh runs Portage in
#     Docker and is given the verified .deb.
#
# Usage: scripts/bump-claude-desktop.sh [--check]
#   --check   Only the packaged and the latest versions are reported.

set -euo pipefail

REPO=https://downloads.claude.ai/claude-desktop/apt/stable
KEY_URL=https://downloads.claude.ai/claude-desktop/key.asc
ARCH=amd64
# This is the key "Anthropic Claude Code Release Signing
# <security@anthropic.com>", as published at
# https://code.claude.com/docs/en/desktop-linux.
FINGERPRINT=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE

overlay=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pkgdir=${overlay}/app-misc/claude-desktop

die() { echo "error: $*" >&2; exit 1; }

check_only=false
case ${1:-} in
	--check) check_only=true ;;
	"") ;;
	*) die "unknown argument: $1 (usage: $0 [--check])" ;;
esac

for tool in curl sha256sum awk; do
	command -v "${tool}" >/dev/null || die "${tool} is required"
done
if command -v gpg >/dev/null; then
	verifier=gpg
elif command -v sqv >/dev/null; then
	verifier=sqv
else
	die "gpg or sqv is required"
fi

tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT

# --- Repository metadata verification --------------------------------------

curl -fsSL "${KEY_URL}" -o "${tmp}/key.asc"

# Upstream has published both layouts. For InRelease, both tools write out
# only the signed text, so nothing outside the signature can sneak into what
# is parsed below.
if curl -fsL "${REPO}/dists/stable/InRelease" -o "${tmp}/InRelease"; then
	gpg_args=(--output "${tmp}/Release" --decrypt "${tmp}/InRelease")
	sqv_args=(--cleartext --output "${tmp}/Release" "${tmp}/InRelease")
else
	curl -fsSL "${REPO}/dists/stable/Release" -o "${tmp}/Release"
	curl -fsSL "${REPO}/dists/stable/Release.gpg" -o "${tmp}/Release.gpg"
	gpg_args=(--verify "${tmp}/Release.gpg" "${tmp}/Release")
	sqv_args=("${tmp}/Release.gpg" "${tmp}/Release")
fi

case ${verifier} in
	gpg)
		export GNUPGHOME=${tmp}/gnupg
		mkdir -m 700 "${GNUPGHOME}"
		gpg --batch --quiet --import "${tmp}/key.asc" 2>/dev/null
		gpg --batch --status-file "${tmp}/status" "${gpg_args[@]}" 2>/dev/null \
			|| die "Release signature verification failed"
		awk -v fp="${FINGERPRINT}" '$2 == "VALIDSIG" && ($3 == fp || $NF == fp) { ok = 1 } END { exit !ok }' \
			"${tmp}/status" || die "Release is not signed by ${FINGERPRINT}"
		;;
	sqv)
		# sqv prints the fingerprint of each certificate with a valid signature.
		sqv --keyring "${tmp}/key.asc" "${sqv_args[@]}" >"${tmp}/signers" \
			|| die "Release signature verification failed"
		awk -v fp="${FINGERPRINT}" '$1 == fp { ok = 1 } END { exit !ok }' \
			"${tmp}/signers" || die "Release is not signed by ${FINGERPRINT}"
		;;
esac

valid_until=$(awk -F': ' '$1 == "Valid-Until" { print $2 }' "${tmp}/Release")
if [[ -n ${valid_until} ]] && (( $(date -d "${valid_until}" +%s) < $(date +%s) )); then
	die "Release expired on ${valid_until} (stale mirror or replayed metadata?)"
fi

packages_sha=$(awk -v f="main/binary-${ARCH}/Packages" '
	/^SHA256:/ { s = 1; next }
	/^[^ ]/    { s = 0 }
	s && $3 == f { print $1 }' "${tmp}/Release")
[[ -n ${packages_sha} ]] || die "no SHA256 for main/binary-${ARCH}/Packages in Release"

curl -fsSL "${REPO}/dists/stable/main/binary-${ARCH}/Packages" -o "${tmp}/Packages"
echo "${packages_sha}  ${tmp}/Packages" | sha256sum -c --quiet - \
	|| die "Packages index does not match the signed Release"

# `field VERSION NAME` prints a single-line field of the claude-desktop
# stanza for VERSION.
field() {
	awk -v want="$1" -v key="$2" '
		BEGIN { RS = ""; FS = "\n" }
		{
			pkg = ver = ""
			for (i = 1; i <= NF; i++) {
				if ($i ~ /^Package: /) pkg = substr($i, 10)
				if ($i ~ /^Version: /) ver = substr($i, 10)
			}
			if (pkg != "claude-desktop" || ver != want) next
			for (i = 1; i <= NF; i++)
				if (index($i, key ": ") == 1) print substr($i, length(key) + 3)
		}' "${tmp}/Packages"
}

# --- Version comparison -----------------------------------------------------

latest=$(awk '/^Package: / { p = $2 } /^Version: / && p == "claude-desktop" { print $2 }' \
	"${tmp}/Packages" | sort -V | tail -n1)
[[ -n ${latest} ]] || die "no claude-desktop package in the index"

current=$(find "${pkgdir}" -maxdepth 1 -name 'claude-desktop-*.ebuild' -printf '%f\n' \
	| sed -E 's/^claude-desktop-(.*)\.ebuild$/\1/' | sort -V | tail -n1)
[[ -n ${current} ]] || die "no existing ebuild in ${pkgdir} to copy"
current_pv=${current%-r[0-9]*}

echo "packaged: ${current}"
echo "upstream: ${latest}"

if [[ ${latest} == "${current_pv}" ]]; then
	echo "Up to date."
	exit 0
fi
if [[ $(printf '%s\n%s\n' "${latest}" "${current_pv}" | sort -V | tail -n1) != "${latest}" ]]; then
	echo "Upstream's newest version is older than the packaged one; nothing to do."
	exit 0
fi

if ${check_only}; then
	echo "Update available."
	exit 0
fi

filename=$(field "${latest}" Filename)
expected="pool/main/c/claude-desktop/claude-desktop_${latest}_${ARCH}.deb"
[[ ${filename} == "${expected}" ]] \
	|| die "upstream file is ${filename}, not ${expected}: SRC_URI in the ebuild needs updating"

# Upstream's dependency list is the best hint that RDEPEND needs a look.
for key in Depends Recommends; do
	old=$(field "${current_pv}" "${key}")
	new=$(field "${latest}" "${key}")
	if [[ -n ${old} && ${old} != "${new}" ]]; then
		echo
		echo "NOTE: upstream ${key} changed since ${current_pv}; check RDEPEND / optfeature:"
		diff <(tr ',' '\n' <<<"${old}" | sed 's/^ *//' | sort) \
			<(tr ',' '\n' <<<"${new}" | sed 's/^ *//' | sort) || true
	fi
done

new_ebuild=${pkgdir}/claude-desktop-${latest}.ebuild
cp "${pkgdir}/claude-desktop-${current}.ebuild" "${new_ebuild}"
echo
echo "Created ${new_ebuild}"

# --- Download, verification and Manifest ------------------------------------

if command -v ebuild >/dev/null; then
	distdir=$(portageq distdir 2>/dev/null || echo /var/cache/distfiles)
	if [[ ! -w ${distdir} ]]; then
		echo "Re-run as root to download and verify the .deb and write the Manifest,"
		echo "or run:  ebuild ${new_ebuild} manifest"
		exit 0
	fi
	deb=${distdir}/${filename##*/}
	write_manifest() { ebuild "${new_ebuild}" manifest; }
elif command -v docker >/dev/null; then
	# Without Portage, the .deb is verified here and the same file is handed
	# to the container, so the Manifest hashes the verified copy.
	deb=${tmp}/${filename##*/}
	write_manifest() { "${overlay}/scripts/manifest.sh" --distfile "${deb}" "${new_ebuild}"; }
else
	echo "Neither Portage nor Docker is available. Write the Manifest with:"
	echo "  ebuild ${new_ebuild} manifest   (on Gentoo)"
	echo "  scripts/manifest.sh ${new_ebuild}   (anywhere with Docker)"
	exit 0
fi

if [[ ! -f ${deb} ]]; then
	curl -fL --progress-bar "${REPO}/${filename}" -o "${deb}.part"
	mv "${deb}.part" "${deb}"
fi
if ! echo "$(field "${latest}" SHA256)  ${deb}" | sha256sum -c --quiet -; then
	rm -f "${deb}" "${new_ebuild}"
	die "${deb##*/} does not match the signed index; deleted it and the new ebuild"
fi
echo "${deb##*/}: SHA-256 matches the signed index"

write_manifest
echo
echo "Done. Install with:  emerge -av1 =app-misc/claude-desktop-${latest}"
echo "Old ebuilds stay in place for rollback; delete them when you no longer need them."
