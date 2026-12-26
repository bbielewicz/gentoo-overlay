#!/usr/bin/env bash
# Manifests are written on machines without Portage, such as Debian, by
# running `ebuild <file> digest` in a gentoo/stage3 container. The eclasses
# come from the ::gentoo tree in the gentoo/portage image.
#
# Usage: scripts/manifest.sh [--distfile FILE]... EBUILD...
#   --distfile FILE   An already downloaded distfile is copied into the
#                     cache, so the container does not download it again.
#
# Distfiles are cached in the Docker volume ${DISTFILES_VOLUME}, so each one
# is downloaded only once. Newer eclasses and a newer Portage are fetched
# with `docker pull gentoo/stage3 gentoo/portage`.
#
# On a Gentoo host, `ebuild <file> digest` is used directly instead.

set -euo pipefail

STAGE3=${STAGE3:-gentoo/stage3:latest}
PORTAGE=${PORTAGE:-gentoo/portage:latest}
DISTFILES_VOLUME=${DISTFILES_VOLUME:-gentoo-distfiles}

overlay=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

die() { echo "error: $*" >&2; exit 1; }
usage() { die "usage: $0 [--distfile FILE]... EBUILD..."; }

distfiles=()
pkgdirs=()
while (( $# )); do
	case $1 in
		--distfile)
			[[ -n ${2:-} ]] || usage
			[[ -f $2 ]] || die "no such file: $2"
			distfiles+=("$2")
			shift 2
			;;
		-*) usage ;;
		*)
			[[ $1 == *.ebuild && -f $1 ]] || die "not an ebuild: $1"
			rel=$(realpath --relative-to="${overlay}" "$1")
			[[ ${rel} == */*/*.ebuild && ${rel} != ../* ]] || die "$1 is not in ${overlay}"
			pkgdirs+=("$(dirname "${rel}")")
			shift
			;;
	esac
done
(( ${#pkgdirs[@]} )) || usage
command -v docker >/dev/null || die "docker is required"

# Portage regenerates the Manifest of the whole package, so one run per
# package directory is enough.
mapfile -t pkgdirs < <(printf '%s\n' "${pkgdirs[@]}" | sort -u)

for f in "${distfiles[@]}"; do
	echo ">>> Copying ${f##*/} into the ${DISTFILES_VOLUME} volume"
	docker run --rm -i -v "${DISTFILES_VOLUME}:/var/cache/distfiles" "${STAGE3}" sh -c '
		set -e
		cd /var/cache/distfiles
		cat > "$1.part"
		chown portage:portage "$1.part"
		mv "$1.part" "$1"' sh "${f##*/}" < "${f}"
done

# The overlay is mounted read-only and copied inside the container, and only
# the new Manifests are passed back as a tar stream. With user namespace
# remapping, container root cannot write to the bind mount. Without it, the
# Manifests would end up owned by root.
docker run --rm \
	--mount "type=image,source=${PORTAGE},target=/var/db/repos/gentoo,image-subpath=var/db/repos/gentoo" \
	-v "${overlay}:/src:ro" \
	-v "${DISTFILES_VOLUME}:/var/cache/distfiles" \
	-e FEATURES="-ipc-sandbox -network-sandbox -pid-sandbox" \
	"${STAGE3}" sh -c '
		set -e
		repo=/var/db/repos/local
		mkdir -p "${repo}"
		tar -C /src --exclude=.git -cf - . | tar -C "${repo}" -xf -
		for pkg in "$@"; do
			ebuild "$(ls "${repo}/${pkg}"/*.ebuild | head -n1)" digest >&2
		done
		cd "${repo}"
		for pkg in "$@"; do echo "${pkg}/Manifest"; done | tar -cf - -T -
	' sh "${pkgdirs[@]}" \
	| tar -C "${overlay}" -xvf -
