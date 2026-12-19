# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

CHROMIUM_LANGS="
	af am ar bg bn ca cs da de el en-GB es es-419 et fa fi fil fr gu he hi hr
	hu id it ja kn ko lt lv ml mr ms nb nl pl pt-BR pt-PT ro ru sk sl sr sv sw
	ta te th tr uk ur vi zh-CN zh-TW
"

inherit chromium-2 desktop linux-info optfeature pax-utils unpacker xdg

DESCRIPTION="Development environment for running coding agents in parallel"
HOMEPAGE="
	https://orca.dev/
	https://github.com/stablyai/orca
"
SRC_URI="https://github.com/stablyai/orca/releases/download/v${PV}/${PN}_${PV}_amd64.deb"
S="${WORKDIR}"

LICENSE="
	all-rights-reserved Apache-2.0 Apache-2.0-with-LLVM-exceptions BSD BSD-2
	ISC LGPL-2.1+ LGPL-3 LGPL-3+ MIT OFL-1.1 Unlicense
"
SLOT="0"
KEYWORDS="-* ~amd64"
RESTRICT="bindist mirror strip"

RDEPEND="
	>=app-accessibility/at-spi2-core-2.46.0:2
	app-crypt/libsecret
	app-misc/ca-certificates
	dev-libs/expat
	dev-libs/glib:2
	dev-libs/nspr
	dev-libs/nss
	dev-vcs/git
	media-libs/alsa-lib
	media-libs/mesa[opengl]
	net-print/cups
	sys-apps/dbus
	virtual/libudev
	x11-libs/cairo
	x11-libs/gtk+:3
	x11-libs/libnotify
	x11-libs/libX11
	x11-libs/libxcb
	x11-libs/libXcomposite
	x11-libs/libXdamage
	x11-libs/libXext
	x11-libs/libXfixes
	x11-libs/libxkbcommon
	x11-libs/libXrandr
	x11-libs/pango
	x11-misc/xdg-utils
"

QA_PREBUILT="opt/Orca/*"
# These binaries are for other platforms, mainly for SSH hosts.
REQUIRES_EXCLUDE="
	opt/Orca/resources/orcad-template/*
	opt/Orca/resources/node_modules/@koromix/koffi-linux-x64/musl_x64/*
"

pkg_setup() {
	linux-info_pkg_setup
	chromium_suid_sandbox_check_kernel_config
}

src_prepare() {
	default

	pushd opt/Orca/locales >/dev/null || die
	chromium_remove_language_paks
	popd >/dev/null || die
}

src_install() {
	# Headless mode looks for the app only in /opt/Orca.
	local dest="/opt/Orca"

	pushd opt/Orca >/dev/null || die
	pax-mark m "${PN}"
	dodir "${dest}"
	cp -r . "${ED}${dest}" || die
	popd >/dev/null || die

	fowners root "${dest}/chrome-sandbox"
	fperms 4711 "${dest}/chrome-sandbox"

	dosym -r "${dest}/resources/bin/${PN}" "/usr/bin/${PN}"

	domenu "usr/share/applications/${PN}.desktop"
	local icon size
	for icon in usr/share/icons/hicolor/*/apps/"${PN}".png; do
		size=${icon#usr/share/icons/hicolor/}
		doicon -s "${size%%/*}" "${icon}"
	done
}

pkg_postinst() {
	xdg_pkg_postinst

	optfeature "storing secrets in the system keyring" virtual/secret-service
	optfeature "connecting to SSH hosts" virtual/openssh
}
