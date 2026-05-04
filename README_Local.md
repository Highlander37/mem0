# README_Local — local fork-tracking layout for mem0 / openmemory

This repo (`D:\Hosting\Docker\mem0`) is a working clone of upstream
[`mem0ai/mem0`](https://github.com/mem0ai/mem0) that runs locally in Docker
(`openmemory-mcp`, `openmemory-ui`, `mem0_store`). To keep local patches alive
across upstream updates, the working tree follows a **fork-tracking layout**:
upstream is a separate read-only remote, your patches live as commits on a
branch you own.

This file explains the layout, the update workflow, the docker compose split,
and the rules for adding new local patches.

---

## 1. Branch and remote layout

```
remotes:
  upstream  https://github.com/mem0ai/mem0          (fetch-only, never pushed to)
  origin    <your fork URL>                          (your fork; not yet wired)

branches:
  upstream-main   fast-forward-only mirror of upstream/main
  local           your patches, rebased on top of upstream-main  ← default working branch
```

* `upstream-main` is **only ever fast-forwarded** from `upstream/main`. No
  hand commits, no merges — it is a clean reference point.
* `local` is the branch you build from. Every local change is one commit on
  this branch. The branch is rebased onto `upstream-main` whenever you pull
  upstream, so your patches always sit on top of the latest upstream code.
* `origin` is left unconfigured by default. When you create a fork on Gitea or
  GitLab, add it with `git remote add origin <url>` and the
  `update-from-upstream.ps1 -Push` flag will start pushing to it.

---

## 2. Current local patches

Each entry below is one commit on `local`. When upstream merges the equivalent
fix, drop the commit on the next rebase.

| Commit subject | Files | Reason |
| --- | --- | --- |
| `Fix list_memories: pass user_id via filters dict per mem0 get_all API change` | `openmemory/api/app/mcp_server.py` | Mem0's `Memory.get_all` removed top-level `user_id`; openmemory had not been updated. Upstream PR candidate. |
| `Make default LLM and embedder models configurable via LLM_MODEL / EMBEDDER_MODEL env vars` | `openmemory/api/app/routers/config.py` | Lets the local stack pick a different OpenAI-compatible model without editing source. |

Standing rule: **every commit on `local` either has an upstream PR open or has
a recorded reason it can't be upstreamed.** Patches are debt, not assets.

---

## 3. Updating from upstream

Run the helper script from the repo root in **PowerShell 7+**:

```powershell
.\update-from-upstream.ps1
```

What it does:

1. Refuses to start if the working tree is dirty.
2. `git fetch upstream --tags --prune`.
3. `git checkout upstream-main && git merge --ff-only upstream/main`.
4. `git checkout local && git rebase upstream-main`.
5. On conflict, stops and prints how to resume.
6. `docker compose build --build-arg GIT_REV=<git-describe>` for the mcp image.
7. `docker compose up -d` to bring the stack back up with the new image.

Useful flags:

| Flag | Effect |
| --- | --- |
| `-Tag v1.0.12-local.1` | Tag the new HEAD of `local` after a successful rebase. |
| `-Push` | After a successful rebuild, push `upstream-main`, `local` (`--force-with-lease`), and tags to `origin` (skipped if no `origin` remote). |
| `-SkipBuild` | Do the git work only, don't touch docker. |

If a rebase conflicts:

```powershell
# resolve files, then:
git rebase --continue
# re-run the script without -Push to finish the build/up cycle:
.\update-from-upstream.ps1
```

---

## 4. Versioning

Tags on `local` use the form `<upstream-tag>-local.<n>`:

```
v1.0.11-local.1
^^^^^^^^^         upstream version this batch was rebased onto
          ^^^^^^^ generation of local patches on top
```

The build process injects `GIT_REV` (output of `git describe --tags --always --dirty`)
as both a build arg and runtime env var on the openmemory-mcp container. To
inspect the live revision:

```powershell
docker inspect openmemory-openmemory-mcp-1 `
  --format '{{ index .Config.Labels "org.opencontainers.image.version" }}'

docker exec openmemory-openmemory-mcp-1 sh -c 'echo $OPENMEMORY_GIT_REV'
```

---

## 5. Docker compose split

The compose stack is split into a clean **base** file and a thin **dev**
overlay:

* `openmemory/docker-compose.yml` — production-ish: built image only, no host
  bind mount, no `--reload`. The image carries your patches because it's
  built from the local tree.
* `openmemory/docker-compose.dev.yml` — overlay that re-adds the
  `./api → /usr/src/openmemory` bind mount and `uvicorn --reload`. Useful
  while you are actively iterating on a patch.

### Run modes

```powershell
# Production-ish: image only, no live edits.
docker compose -f openmemory/docker-compose.yml up -d

# Dev: bind-mounted source, hot reload.
docker compose `
  -f openmemory/docker-compose.yml `
  -f openmemory/docker-compose.dev.yml `
  up -d
```

`update-from-upstream.ps1` always uses the base file.

### Why this matters

In the previous setup, both `image:` and `build:` were declared and the api
folder was bind-mounted with `--reload`. That made hot edits Just Work, but it
also meant a rebase that touched `requirements.txt` or any other dependency
boundary would crash the live process on import without producing a new image
— the running container and the source on disk could silently disagree about
what version was deployed. The split removes that ambiguity: the prod compose
runs exactly what is baked into the image, the dev overlay opts back in to
hot-reload only when you ask for it.

---

## 6. Adding a new local patch

1. Make sure you are on `local`:
   ```powershell
   git checkout local
   ```
2. Edit, commit. One logical change per commit, descriptive subject:
   ```
   Fix <something>: <one-sentence why>
   ```
   Patches that are pure local policy (e.g. defaulting an env var) don't need
   an upstream PR; patches that are real bug fixes should also be submitted
   upstream so the local commit can be retired on a future rebase.
3. Add a row to **§2. Current local patches** in this file, in the same commit
   if reasonable.
4. Tag and rebuild:
   ```powershell
   .\update-from-upstream.ps1 -Tag v<upstream>-local.<n+1>
   ```

---

## 7. First-time setup notes

If you clone this repo to a new machine, the layout above is reproduced as
follows:

```powershell
git clone <your-fork-url> mem0
cd mem0
git remote rename origin _origin_temp        # if your fork is currently 'origin'
git remote add upstream https://github.com/mem0ai/mem0
git fetch upstream
git fetch _origin_temp
git remote rename _origin_temp origin

git checkout -B upstream-main upstream/main
git branch --set-upstream-to=upstream/main upstream-main

git checkout -B local origin/local           # if local was already pushed
# OR, if starting fresh:
git checkout -B local upstream-main
```

If you have **not yet created a fork**, omit every `origin` step. You can run
`update-from-upstream.ps1` with no `origin` remote — the `-Push` flag will be
silently skipped until you add one.

---

## 8. What this layout is *not*

* It is not a replacement for sending fixes upstream — it is the staging area
  for them. The longer a patch lives on `local`, the higher the chance the
  next rebase fights with it.
* It is not a way to maintain a hard fork. If `local` accumulates more than a
  handful of commits with no upstream PR, that is a signal something is
  structurally wrong and needs a wrapper or extension instead of a patch.
* It is not coupled to mem0 specifically. The same layout works for any
  vendored upstream where you need to run lightly modified code locally.
