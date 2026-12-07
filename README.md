# rex-aur

Keeps the AUR packages for [Superlogical Rex](https://www.superlogical.com/rex)
in step with Superlogical's own pacman repositories
(`https://pkgs.superlogical.com/rex/arch/<channel>`):

| Channel  | AUR package                                                        |
| -------- | ------------------------------------------------------------------ |
| stable   | [rex-bin](https://aur.archlinux.org/packages/rex-bin)               |
| preview  | [rex-preview-bin](https://aur.archlinux.org/packages/rex-preview-bin) |
| snapshot | [rex-snapshot-bin](https://aur.archlinux.org/packages/rex-snapshot-bin) |

Each package repackages upstream's own `.pkg.tar.zst` for x86_64 and aarch64,
including its systemd units, sysusers/tmpfiles snippets and install hooks.

## How it works

`.github/workflows/update.yml` runs daily. For each channel,
`scripts/render.sh` reads the channel's `rex.db`, compares it with the
package's current `.SRCINFO` on the AUR, and when upstream has moved on renders
`PKGBUILD.in` and upstream's `.INSTALL` into a package directory, which
[github-actions-deploy-aur](https://github.com/KSXGitHub/github-actions-deploy-aur)
test-builds and pushes.

pkgrel: a new upstream version resets it to 1; a new upstream release of the
same version, or a forced run, bumps it by one.

## Manual runs

```sh
gh workflow run update.yml                     # check every channel
gh workflow run update.yml -f channel=preview  # one channel
gh workflow run update.yml -f force=true       # republish after editing PKGBUILD.in
```

Locally: `scripts/render.sh preview rex-preview-bin /tmp/out`.

Needs the `AUR_PRIVATE_KEY` secret: an SSH key registered on the AUR account
that maintains the packages.
