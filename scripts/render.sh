#!/usr/bin/env bash
# Renders the AUR repository for one Rex channel, if the channel has moved on.
#
#   scripts/render.sh CHANNEL PKGNAME OUTDIR
#
# It reads the newest package on CHANNEL from Superlogical's own pacman
# repository, compares it with what the AUR package PKGNAME has now, and, when
# they differ, writes PKGBUILD, rex.install and .gitignore into OUTDIR. The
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

channel=${1:?channel}
pkgname=${2:?pkgname}
out=${3:?outdir}
force=${FORCE:-false}
here=$(cd "$(dirname "$0")/.." && pwd)
repo="https://pkgs.superlogical.com/rex/arch/$channel"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

output() { [[ -n "${GITHUB_OUTPUT:-}" ]] && echo "$1=$2" >>"$GITHUB_OUTPUT"; return 0; }

# field FILE NAME prints the line after %NAME% in a pacman desc file.
field() { sed -n "/^%$2%\$/{n;p;q}" "$1"; }

declare -A sha file
upstream=""
for arch in x86_64 aarch64; do
	mkdir -p "$work/db-$arch"
	curl -fsSL --retry 3 "$repo/$arch/rex.db" | tar -xz -C "$work/db-$arch"
	# The snapshot repo also carries rex-keyring; find(1) order is not
	# guaranteed, so select the package by its %NAME% field, not by path.
	desc=""
	while IFS= read -r d; do
		[[ "$(field "$d" NAME)" == rex ]] && desc=$d && break
	done < <(find "$work/db-$arch" -name desc)
	[[ -n "$desc" ]] || {
		echo "::error::no rex package in $repo/$arch/rex.db" >&2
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
done

upver=${upstream%-*}
uprel=${upstream##*-}
[[ "${file[x86_64]}" == "rex-$upver-$uprel-x86_64.pkg.tar.zst" ]] || {
	echo "::error::unexpected file name ${file[x86_64]}" >&2
	exit 1
}

# What the AUR has now. A package that does not exist yet clones as empty.
cur_ver="" cur_rel=0 cur_uprel=""
if git clone -q --depth 1 "https://aur.archlinux.org/$pkgname.git" "$work/aur" 2>/dev/null &&
	[[ -f "$work/aur/.SRCINFO" ]]; then
	srcinfo="$work/aur/.SRCINFO"
	cur_ver=$(sed -n 's/^\tpkgver = //p' "$srcinfo")
	cur_rel=$(sed -n 's/^\tpkgrel = //p' "$srcinfo")
	cur_uprel=$(sed -n "s/^\tsource_x86_64 = rex-$cur_ver-\([^-]*\)-x86_64\.pkg\.tar\.zst::.*/\1/p" "$srcinfo")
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
	"$here/PKGBUILD.in" >"$out/PKGBUILD"
cp "$here/aur.gitignore" "$out/.gitignore"

# Ship upstream's own install hooks (they stop units on removal and restart
# them on upgrade), taken from the package we are about to point at.
curl -fsSL --retry 3 -o "$work/pkg" "$repo/x86_64/${file[x86_64]}"
echo "${sha[x86_64]}  $work/pkg" | sha256sum -c --quiet -
tar --zstd -xOf "$work/pkg" .INSTALL >"$out/rex.install"
[[ -s "$out/rex.install" ]] || {
	echo "::error::${file[x86_64]} has no .INSTALL" >&2
	exit 1
}

echo "$pkgname: rendered $upver-$pkgrel into $out"
output changed true
output version "$upver-$pkgrel"
output upstream "$upstream"
