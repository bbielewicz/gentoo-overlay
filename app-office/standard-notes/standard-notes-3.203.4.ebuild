# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

CHROMIUM_LANGS="
	af am ar bg bn ca cs da de el en-GB es es-419 et fa fi fil fr gu he hi hr
	hu id it ja kn ko lt lv ml mr ms nb nl pl pt-BR pt-PT ro ru sk sl sr sv sw
	ta te th tr uk ur vi zh-CN zh-TW
"

inherit chromium-2 desktop linux-info optfeature pax-utils unpacker xdg

DESCRIPTION="Note-taking app with end-to-end encryption"
HOMEPAGE="
	https://standardnotes.com/
	https://github.com/standardnotes/app
"
SRC_URI="https://github.com/standardnotes/app/releases/download/%40standardnotes%2Fdesktop%40${PV}/${PN}-${PV}-linux-amd64.deb"
S="${WORKDIR}"

LICENSE="AGPL-3 0BSD Apache-2.0 BSD BSD-2 ISC LGPL-2.1+ MIT"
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
	media-libs/alsa-lib
	media-libs/mesa[opengl]
	net-print/cups
	sys-apps/dbus
	virtual/libudev
	x11-libs/cairo
	x11-libs/gtk+:3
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

QA_PREBUILT="opt/${PN}/*"

pkg_setup() {
	linux-info_pkg_setup
	chromium_suid_sandbox_check_kernel_config
}

src_prepare() {
	default

	local app="opt/Standard Notes"
	local mods="${app}/resources/app.asar.unpacked/node_modules"

	pushd "${app}/locales" >/dev/null || die
	chromium_remove_language_paks
	popd >/dev/null || die

	# Modules for other platforms and a dangling symlink are removed.
	rm -r "${mods}"/microtime/prebuilds/{darwin-x64+arm64,linux-arm,linux-arm64,win32-ia32,win32-x64} \
		"${mods}"/@cbor-extract/cbor-extract-linux-x64/*.musl.node \
		"${mods}"/cbor-extract/build/node_gyp_bins || die

	# The updater is disabled, as it would install new releases with dpkg.
	rm "${app}"/resources/{app-update.yml,package-type} || die

	sed -i -e "s:^Exec=.*:Exec=${PN} %U:" \
		"usr/share/applications/${PN}.desktop" || die
}

src_install() {
	local dest="/opt/${PN}"

	pushd "opt/Standard Notes" >/dev/null || die
	pax-mark m "${PN}"
	dodir "${dest}"
	cp -r . "${ED}${dest}" || die
	popd >/dev/null || die

	fowners root "${dest}/chrome-sandbox"
	fperms 4711 "${dest}/chrome-sandbox"

	dosym -r "${dest}/${PN}" "/usr/bin/${PN}"

	domenu "usr/share/applications/${PN}.desktop"
	doicon -s 512 "usr/share/icons/hicolor/512x512/apps/${PN}.png"
}

pkg_postinst() {
	xdg_pkg_postinst

	optfeature "keeping the account keys in the system keyring" virtual/secret-service

	if [[ -z ${REPLACING_VERSIONS} ]]; then
		elog
		elog "Standard Notes checks for a keyring only on its first start. Without"
		elog "one, it keeps the keys in its own storage from then on."
	fi
}
