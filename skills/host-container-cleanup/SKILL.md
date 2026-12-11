---
name: host-container-cleanup
description: Free disk space used by containers on a Windows host, when the user asks for it - prune dangling images on the Windows engine and inside WSL distros' own Docker, and compact WSL disk images (ext4.vhdx). Use when the user says the disk is full and Docker, ProgramData\docker or a WSL ext4.vhdx is the cause, or asks to prune images or compact WSL. Not for cleaning up what an agent created during a task; that is section 4 of host-container-capabilities.
license: MIT
metadata:
  version: "0.11.0"
  repository: https://github.com/kothar-hq/host-container-capabilities
---

# Host container cleanup

The host-container-capabilities skill forbids `docker image prune` and `wsl --shutdown` on a shared host, because they affect things the agent didn't create. This skill is the exception, and it applies only when **the user has asked** to free disk space or to prune or compact. Never run it on your own initiative, and never as part of other container work.

The script is `<skill>/scripts/Invoke-HostContainerCleanup.ps1`, where `<skill>` is the directory that holds this `SKILL.md`. It needs Windows and PowerShell 7.

## 1. Find out what is using the space

Before cleaning, show the user where the space is:

```pwsh
docker system df                                   # the Windows engine
wsl.exe --distribution <distro> --exec docker system df
wsl.exe --distribution <distro> --exec df -h /     # space used inside the distro
Get-ChildItem $env:LOCALAPPDATA\wsl, $env:LOCALAPPDATA\Packages -Recurse -Filter *.vhdx | Select-Object FullName, Length
```

A disk image much larger than `df` reports inside the distro is what compaction recovers. Many images with `<none>` tags (`docker images --filter dangling=true`) are what a prune recovers. Hosts that run CI runner containers or rebuild images often collect hundreds of them.

## 2. Preview, then run

Always run with `-WhatIf` first, and show the user the result:

```pwsh
<skill>/scripts/Invoke-HostContainerCleanup.ps1 -All -WhatIf
```

| Switch | Does | Runs only when |
| --- | --- | --- |
| `-WindowsImagePrune` | `docker image prune` on the Windows engine | the default docker context answers with OSType `windows` |
| `-WslImagePrune` | `docker image prune` in each selected distro | the distro is WSL 2 and its own Docker answers with OSType `linux` |
| `-CompactWsl` | `fstrim` in each selected distro, `wsl --shutdown`, then `Optimize-VHD` (or `diskpart` without Hyper-V) on each `ext4.vhdx` | the session is elevated, and the disk image exists |
| `-All` | all three | |
| `-Distribution` | limits the WSL steps to these distros | default: every WSL 2 distro except `docker-desktop*` |
| `-IncludeUnusedImages` | prunes with `--all`: also removes tagged images no container uses | |

A step whose conditions don't hold is reported as `skipped` with the reason, and the rest still run. The script asks before each change. Pass `-Confirm:$false` only after the user has seen the `-WhatIf` output and agreed.

The prunes remove only dangling images by default. Running containers, including CI runners, keep their images. Ask before adding `-IncludeUnusedImages`: the user may need those images offline, and big Windows base images are slow to pull again.

## 3. Compacting

- `wsl --shutdown` stops every distro, every devcontainer in them, and any terminal or editor attached to them. Tell the user, and get a yes, before running `-CompactWsl`.
- It needs an elevated PowerShell 7. If the agent isn't elevated, the step is skipped. Ask the user to run it themselves from an elevated prompt, or start it with `Start-Process pwsh -Verb RunAs -ArgumentList '-NoProfile','-File','<script>','-CompactWsl','-Confirm:$false'`, which shows them a UAC prompt.
- Run the prunes first, so the space they free inside the distro is released by the compaction.
- Clients such as VS Code's Remote - WSL windows restart a distro within seconds of `wsl --shutdown`, which locks its disk image (`0x80070020`, "being used by another process"). The script shuts WSL down immediately before compacting each disk image and retries up to five times. If it still fails, it names the programs that restarted the distro: ask the user to close them and run `-CompactWsl` again.

## 4. Report

The script returns one row per step and target: `step`, `target`, `status` (`done`, `skipped`, `failed`, `whatif`), `detail` and `freedBytes`. Pass `-AsJson` for JSON. Tell the user what ran, what was skipped and why, and how much space came back. Check the drive's free space before and after (`Get-PSDrive C`), because a prune's "reclaimed" figure can differ from what the filesystem gets back.

## Never

- `docker system prune`, `docker volume prune` or `docker container prune`. They remove containers and data, not just images.
- Remove a container, or stop one, to free its image.
- Touch the `docker-desktop` distros. Docker Desktop manages them.
- Delete files under `C:\ProgramData\docker` by hand while the engine is running.
