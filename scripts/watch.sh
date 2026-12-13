#!/usr/bin/env bash
# Lists upstream packages that packages.json does not track.
#
#   scripts/watch.sh
#
# Reads rex.db for every channel and architecture of Superlogical's pacman
# repository and prints one JSON object per untracked (channel, package):
#
#   {"channel":"snapshot","name":"rex-keyring","version":"2026.09.18-1",
#    "arch":"any","desc":"...","arches":["x86_64","aarch64"]}
#
# A package counts as tracked on a channel when packages.json has an entry
# with that channel and that upstream name. The repository has no index of
# channels, so the channels checked are the known ones below plus any named
# in packages.json. A channel whose database is missing is reported on stderr.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
base="https://pkgs.superlogical.com/rex/arch"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

field() { sed -n "/^%$2%\$/{n;p;q}" "$1"; }

mapfile -t channels < <({
	printf '%s\n' stable preview snapshot
	jq -r '.[].channel' "$here/packages.json"
} | sort -u)

for channel in "${channels[@]}"; do
	for arch in x86_64 aarch64; do
		db="$work/$channel-$arch"
		mkdir -p "$db"
		if ! curl -fsSL --retry 3 "$base/$channel/$arch/rex.db" | tar -xz -C "$db"; then
			echo "::warning::cannot read $base/$channel/$arch/rex.db" >&2
			continue
		fi
		while IFS= read -r d; do
			jq -cn --arg channel "$channel" --arg arch "$arch" \
				--arg name "$(field "$d" NAME)" --arg version "$(field "$d" VERSION)" \
				--arg pkgarch "$(field "$d" ARCH)" --arg desc "$(field "$d" DESC)" \
				'{channel: $channel, repoarch: $arch, name: $name, version: $version, arch: $pkgarch, desc: $desc}'
		done < <(find "$db" -name desc)
	done
done |
	jq -sc --slurpfile known "$here/packages.json" '
		($known[0] | map({channel, name: .upstream})) as $tracked
		| map(select({channel, name} as $k | $tracked | index([$k]) | not))
		| group_by([.channel, .name])[]
		| {channel: .[0].channel, name: .[0].name, version: (map(.version) | unique | join(", ")),
		   arch: .[0].arch, desc: .[0].desc, arches: map(.repoarch)}'
