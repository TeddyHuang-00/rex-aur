# rex-aur

Keeps the AUR packages for [Superlogical Rex](https://www.superlogical.com/rex)
in step with Superlogical's own pacman repositories
(`https://pkgs.superlogical.com/rex/arch/<channel>`):

| Channel  | Upstream      | AUR package                                                             |
| -------- | ------------- | ----------------------------------------------------------------------- |
| stable   | `rex`         | [rex-bin](https://aur.archlinux.org/packages/rex-bin)                   |
| preview  | `rex`         | [rex-preview-bin](https://aur.archlinux.org/packages/rex-preview-bin)   |
| snapshot | `rex`         | [rex-snapshot-bin](https://aur.archlinux.org/packages/rex-snapshot-bin) |
| snapshot | `rex-keyring` | [rex-keyring](https://aur.archlinux.org/packages/rex-keyring)           |

The list lives in `packages.json`; each upstream package has its template in
`templates/<upstream>/PKGBUILD.in`.

Each package repackages upstream's own `.pkg.tar.zst`, including its install
hooks. `rex` is the server and CLI for x86_64 and aarch64, with its systemd
units and sysusers/tmpfiles snippets. `rex-keyring` (arch `any`) holds the
OpenPGP keys that sign Superlogical's pacman repository; its hook runs
`pacman-key --populate rex`. It is only needed by people who add that
repository to `pacman.conf`.

## How it works

`.github/workflows/update.yml` runs daily. For each package in
`packages.json`, `scripts/render.sh` reads its channel's `rex.db`, compares it
with the package's current `.SRCINFO` on the AUR, and when upstream has moved
on renders the template and upstream's `.INSTALL` into a package directory, which
[github-actions-deploy-aur](https://github.com/KSXGitHub/github-actions-deploy-aur)
test-builds and pushes.

`.github/workflows/watch.yml` also runs daily. `scripts/watch.sh` lists every
package in every channel's `rex.db` that `packages.json` does not track, and
the workflow opens an issue, "New upstream package: NAME (CHANNEL)", for each
one. It opens only one issue per title, so closing the issue ignores that
package for good.

pkgrel: a new upstream version resets it to 1; a new upstream release of the
same version, or a forced run, bumps it by one.

## Manual runs

```sh
gh workflow run update.yml                        # check every package
gh workflow run update.yml -f channel=preview     # one channel's packages
gh workflow run update.yml -f package=rex-keyring # one package
gh workflow run update.yml -f force=true          # republish after editing a template
gh workflow run watch.yml                         # look for new upstream packages
```

Locally: `scripts/render.sh rex-preview-bin /tmp/out`, `scripts/watch.sh`.

Needs the `AUR_PRIVATE_KEY` secret: an SSH key registered on the AUR account
that maintains the packages.
