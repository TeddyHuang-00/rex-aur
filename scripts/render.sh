#!/usr/bin/env bash
# Renders the AUR repository for one package, if upstream has moved on.
#
#   scripts/render.sh PKGNAME OUTDIR
#
# PKGNAME is an AUR package listed in packages.json, which names the channel
# and the upstream package it repackages. The script reads that package from
# Superlogical's own pacman repository for the channel, compares it with what
# the AUR package has now, and, when they differ, renders
# templates/UPSTREAM/PKGBUILD.in into OUTDIR with .gitignore and, if the
# template declares install=, upstream's .INSTALL as UPSTREAM.install. The
# .SRCINFO is left to whoever publishes OUTDIR (makepkg --printsrcinfo).
#
# The pkgrel follows these rules:
#   - a new upstream version starts again at 1;
#   - a new upstream release of the same version (rex-1.0.1-2 after -1)
#     bumps pkgrel by one;
#   - FORCE=true bumps pkgrel by one even when upstream is unchanged, to
#     publish a change to the template.
#
# When run in GitHub Actions it writes changed=true|false, version=PKGVER-PKGREL
# and upstream=VERSION to $GITHUB_OUTPUT.
set -euo pipefail

pkgname=${1:?pkgname}
out=${2:?outdir}
force=${FORCE:-false}
here=$(cd "$(dirname "$0")/.." && pwd)
entry=$(jq -ce --arg p "$pkgname" '.[] | select(.pkgname == $p)' "$here/packages.json") || {
	echo "::error::$pkgname is not in packages.json" >&2
	exit 1
}
channel=$(jq -r .channel <<<"$entry")
upname=$(jq -r .upstream <<<"$entry")
template="$here/templates/$upname/PKGBUILD.in"
[[ -f "$template" ]] || {
	echo "::error::no template $template" >&2
	exit 1
}
repo="https://pkgs.superlogical.com/rex/arch/$channel"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

output() { [[ -n "${GITHUB_OUTPUT:-}" ]] && echo "$1=$2" >>"$GITHUB_OUTPUT"; return 0; }

# field FILE NAME prints the line after %NAME% in a pacman desc file.
field() { sed -n "/^%$2%\$/{n;p;q}" "$1"; }

declare -A sha file
upstream="" pkgarch=""
for arch in x86_64 aarch64; do
	mkdir -p "$work/db-$arch"
	curl -fsSL --retry 3 "$repo/$arch/rex.db" | tar -xz -C "$work/db-$arch"
	# A repo carries several packages (rex, rex-keyring); find(1) order is
	# not guaranteed, so select the package by its %NAME% field, not by path.
	desc=""
	while IFS= read -r d; do
		[[ "$(field "$d" NAME)" == "$upname" ]] && desc=$d && break
	done < <(find "$work/db-$arch" -name desc)
	[[ -n "$desc" ]] || {
		echo "::error::no $upname package in $repo/$arch/rex.db" >&2
		exit 1
	}
	v=$(field "$desc" VERSION)
	if [[ -z "$upstream" ]]; then
		upstream=$v
	elif [[ "$v" != "$upstream" ]]; then
		# Mid-publish: the architectures disagree. Try again tomorrow.
		echo "::warning::$channel: x86_64 has $upstream but $arch has $v; skipping"
		output changed false
		exit 0
	fi
	sha[$arch]=$(field "$desc" SHA256SUM)
	file[$arch]=$(field "$desc" FILENAME)
	# x86_64 or any; the template has to match.
	[[ $arch == x86_64 ]] && pkgarch=$(field "$desc" ARCH)
done

upver=${upstream%-*}
uprel=${upstream##*-}
[[ "${file[x86_64]}" == "$upname-$upver-$uprel-$pkgarch.pkg.tar.zst" ]] || {
	echo "::error::unexpected file name ${file[x86_64]}" >&2
	exit 1
}
# An arch=any package is the same file under every architecture.
if [[ "$pkgarch" == any && "${sha[x86_64]}" != "${sha[aarch64]}" ]]; then
	echo "::warning::$channel: $upname differs between x86_64 and aarch64; skipping"
	output changed false
	exit 0
fi

# What the AUR has now. A package that does not exist yet clones as empty.
cur_ver="" cur_rel=0 cur_uprel=""
if git clone -q --depth 1 "https://aur.archlinux.org/$pkgname.git" "$work/aur" 2>/dev/null &&
	[[ -f "$work/aur/.SRCINFO" ]]; then
	srcinfo="$work/aur/.SRCINFO"
	cur_ver=$(sed -n 's/^\tpkgver = //p' "$srcinfo")
	cur_rel=$(sed -n 's/^\tpkgrel = //p' "$srcinfo")
	# Read the upstream release from the URL, not the local file name, which a
	# template may change (rex-keyring's does).
	cur_uprel=$(sed -n "s#^\tsource\(_x86_64\)\? = .*::.*/$upname-$cur_ver-\([^-]*\)-\(x86_64\|any\)\.pkg\.tar\.zst\$#\2#p" "$srcinfo")
fi
echo "$pkgname: AUR has ${cur_ver:-nothing}-$cur_rel (upstream rel ${cur_uprel:-?}); $channel has $upstream"

if [[ "$upver" != "$cur_ver" ]]; then
	pkgrel=1
elif [[ "$uprel" != "$cur_uprel" || "$force" == true ]]; then
	pkgrel=$((${cur_rel%%.*} + 1))
else
	echo "$pkgname is up to date"
	output changed false
	exit 0
fi

case "$channel" in
stable) suffix="" ;;
*) suffix=", $channel channel" ;;
esac

mkdir -p "$out"
sed -e "s|@CHANNEL@|$channel|" \
	-e "s|@PKGNAME@|$pkgname|" \
	-e "s|@PKGVER@|$upver|" \
	-e "s|@PKGREL@|$pkgrel|" \
	-e "s|@UPREL@|$uprel|" \
	-e "s|@DESC_SUFFIX@|$suffix|" \
	-e "s|@SHA_X86_64@|${sha[x86_64]}|" \
	-e "s|@SHA_AARCH64@|${sha[aarch64]}|" \
	-e "s|@SHA_ANY@|${sha[x86_64]}|" \
	"$template" >"$out/PKGBUILD"
cp "$here/aur.gitignore" "$out/.gitignore"

# Ship upstream's own install hooks (rex's stop units on removal and restart
# them on upgrade; rex-keyring's run pacman-key --populate), taken from the
# package we are about to point at.
if grep -q '^install=' "$out/PKGBUILD"; then
	curl -fsSL --retry 3 -o "$work/pkg" "$repo/x86_64/${file[x86_64]}"
	echo "${sha[x86_64]}  $work/pkg" | sha256sum -c --quiet -
	tar --zstd -xOf "$work/pkg" .INSTALL >"$out/$upname.install"
	[[ -s "$out/$upname.install" ]] || {
		echo "::error::${file[x86_64]} has no .INSTALL" >&2
		exit 1
	}
fi

echo "$pkgname: rendered $upver-$pkgrel into $out"
output changed true
output version "$upver-$pkgrel"
output upstream "$upstream"
