# Changelog

Versions follow [semantic versioning](https://semver.org). The probe report has its own `schemaVersion`.

## Unreleased

- New skill, `host-container-cleanup`, with `Invoke-HostContainerCleanup.ps1`: prunes dangling images on the Windows engine and in each WSL distro's own Docker, and trims and compacts WSL disk images. Each step is skipped, with the reason, when its engine, disk image or elevation is missing. It asks before every change and supports `-WhatIf`. Compaction shuts WSL down immediately before each disk image and retries when a client such as VS Code's Remote - WSL has restarted the distro.
- The installer installs every skill in the package, or only those named with `--skill <name>`. `bump-version` updates the version in every `SKILL.md`.
- The repo's own `bump-version` skill is marked `metadata.internal`, so `npx skills add` doesn't offer it.
- The README shows how to pick skills with `npx skills add --skill`/`--all` and `npx skills sync --exclude`.
- host-container-capabilities points to the cleanup skill when the user asks to free disk space.
- The skill's actionlint example adds `--userns=keep-id` for a rootless Podman and `:ro,Z` on SELinux hosts. The old example failed with `permission denied` on Fedora. Verified on Fedora 44 with rootless Podman and SELinux enforcing, from a Fedora container that has Podman but no podman-docker shim.

## 0.10.0

- Podman as a Linux engine (kind `podman`, and a `"linuxEngine": "podman"` override): tried after Docker, read with Podman's own `info` fields, and reported as `podman` where `docker` is the podman-docker shim.
- `linuxEngine.rootless` and `linuxEngine.selinux`, and the user and mount flags they call for.
- A `linuxEngine.reason` of `socket permission denied` when Docker is there but the user can't use its socket, and `no docker or podman CLI is installed` when there is no CLI.
- A Windows engine behind the docker CLI's current context fills in `windowsEngine` from Linux and macOS.

## 0.9.1

The first automated release by CI

## 0.9.0

The first public release. The skill comes from [zippy1981/windows-nano-baseimages](https://github.com/zippy1981/windows-nano-baseimages), where it was called `host-capabilities`.

- The skill, with `Get-HostCapabilities.ps1` for Windows and `host-capabilities.sh` for Linux, macOS and WSL. Report schema version 1.
- The probe scripts live inside the skill. The project root is the git work tree around the current directory, or `HOST_CONTAINER_CAPABILITIES_ROOT`.
- The cache and overrides files are named `.claude/host-container-capabilities.*.local.json`.
- New overrides: `createdByLabel`, `sessionLabelKey` and `runnerContainerPattern`. The report repeats the labels in `policy`.
- The npm package is `@kothar-hq/host-container-capabilities`. Its installer: `npx @kothar-hq/host-container-capabilities install`.
