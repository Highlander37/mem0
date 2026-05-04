# README_Local — local fork-tracking layout for mem0 / openmemory

This repo (`D:\Hosting\Docker\mem0`) is a working clone of upstream
[`mem0ai/mem0`](https://github.com/mem0ai/mem0) that runs locally in Docker
(`openmemory-mcp`, `openmemory-ui`, `mem0_store`). To keep local patches alive
across upstream updates, the working tree follows a **fork-tracking layout**:
upstream is a separate read-only remote, your patches live as commits on a
branch you own, and a small wrapper boundary inside the codebase enforces
user-id isolation on every memory operation.

This file explains the layout, the update workflow, the docker compose split,
the in-codebase wrapper boundary, the User-id facet, and the rules for adding
new local patches.

---

## 1. Branch and remote layout

```
remotes:
  upstream  https://github.com/mem0ai/mem0           (fetch-only, never pushed to)
  origin    https://github.com/Highlander37/mem0     (your fork)

branches:
  upstream-main   fast-forward-only mirror of upstream/main
  local           your patches, rebased on top of upstream-main  ← default working branch
```

* `upstream-main` is **only ever fast-forwarded** from `upstream/main`. No
  hand commits, no merges — it is a clean reference point.
* `local` is the branch you build from. Every local change is one commit on
  this branch. The branch is rebased onto `upstream-main` whenever you pull
  upstream, so your patches always sit on top of the latest upstream code.
* `origin` points at the fork at `Highlander37/mem0`. The fork's default
  branch is `local`, so `git push origin local` is the canonical write path.

---

## 2. Current local patches

Each entry below is one commit on `local`. When upstream merges the equivalent
fix, drop the commit on the next rebase.

| # | Commit subject | Files | Reason |
|---|---|---|---|
| 1 | `Fix list_memories: pass user_id via filters dict per mem0 get_all API change` | `openmemory/api/app/mcp_server.py` | Mem0's `Memory.get_all` removed top-level `user_id`; openmemory had not been updated. Upstream PR candidate. |
| 2 | `Make default LLM and embedder models configurable via LLM_MODEL / EMBEDDER_MODEL env vars` | `openmemory/api/app/routers/config.py` | Lets the local stack pick a different OpenAI-compatible model without editing source. |
| 3 | `Add fork-tracking layout: split compose, GIT_REV in image, update script, README_Local` | compose, Dockerfile, scripts, README_Local | Local-only infrastructure. Not for upstreaming. |
| 4 | `Route all mem0 calls through ScopedMemoryClient (user_id boundary)` | `openmemory/api/app/utils/scoped_client.py`, `mcp_server.py`, `routers/memories.py`, `tests/test_scoped_client.py` | API safety: enforce user_id on every mem0 call from a single boundary. Upstream PR candidate. |
| 5 | `Add GET /api/v1/users for distinct-users facet` | `openmemory/api/app/routers/users.py`, `routers/__init__.py`, `main.py` | Backs the User selector in the Web UI. Upstream PR candidate. |
| 6 | `Add UserId facet to the Web UI` | `openmemory/ui/hooks/useUsers.ts`, `components/UserSelector.tsx`, `components/Navbar.tsx` | Lets a single OpenMemory instance run multiple user-id scopes (e.g. several Claude Code projects) and switch between them visually. Upstream PR candidate. |
| 7 | `Add pre-commit hook enforcing ScopedMemoryClient boundary` | `.pre-commit-config.yaml`, `scripts/check_scoped_client_boundary.py` | Local-only enforcement: prevents direct `memory_client.<method>(...)` calls in `mcp_server.py` and `routers/memories.py`. |
| 8 | `Force LF line endings on shell scripts and Dockerfiles` | `.gitattributes`, `openmemory/ui/entrypoint.sh` | Windows checkout used to give the UI image a CRLF entrypoint, which fails inside the Linux container with `exec: no such file or directory`. Upstream PR candidate. |
| 9 | `Persist SQLite DB on a named volume so it survives image rebuilds` | `openmemory/docker-compose.yml` | Without this, the prod compose silently dropped the SQLite DB on every `docker compose build && up` because the source bind mount was the only thing keeping the file alive. Local-only. |
| 10 | `Add all-users (admin) view via empty-user_id sentinel` | `openmemory/api/app/routers/memories.py`, `openmemory/api/tests/test_memories_router.py`, `openmemory/ui/components/UserSelector.tsx`, `openmemory/ui/app/memories/components/CreateMemoryDialog.tsx` | Lets the Web UI show a multi-user view from a single OpenMemory instance. Read-only memory endpoints accept empty `user_id`; create/delete remain strictly scoped. Upstream PR candidate. |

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
| `-Push` | After a successful rebuild, push `upstream-main`, `local` (`--force-with-lease`), and tags to `origin`. |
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
  bind mount on `./api`, no `--reload`. The image carries your patches because
  it's built from the local tree. The SQLite DB lives in a named volume so it
  survives image rebuilds.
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

In the original upstream setup, both `image:` and `build:` were declared and
the api folder was bind-mounted with `--reload`. That made hot edits Just
Work, but it also meant a rebase that touched `requirements.txt` or any other
dependency boundary would crash the live process on import without producing
a new image — the running container and the source on disk could silently
disagree about what version was deployed. The split removes that ambiguity:
the prod compose runs exactly what is baked into the image, the dev overlay
opts back in to hot-reload only when you ask for it.

---

## 6. Persistence

The prod compose stores the SQLite DB on a named docker volume:

```
volume          openmemory_openmemory_db
mounted at      /var/lib/openmemory   (inside the container)
DATABASE_URL    sqlite:////var/lib/openmemory/openmemory.db
```

Qdrant uses its own volume `openmemory_mem0_storage` (unchanged from upstream).

### Migrating an existing `./api/openmemory.db`

If you previously ran the dev compose (or upstream's compose), your data lives
at `openmemory/api/openmemory.db` on the host. Copy it into the named volume
before the first prod start:

```powershell
docker compose -f openmemory/docker-compose.yml up -d openmemory-mcp   # creates the volume
docker compose -f openmemory/docker-compose.yml stop openmemory-mcp
docker run --rm `
  -v openmemory_openmemory_db:/dst `
  -v "${PWD}/openmemory/api:/src:ro" `
  alpine sh -c "cp /src/openmemory.db /dst/openmemory.db"
docker compose -f openmemory/docker-compose.yml up -d openmemory-mcp
```

After this, `curl http://localhost:8765/api/v1/users/` should list your
existing users with their memory counts.

---

## 7. Backend hardening — the `ScopedMemoryClient` boundary

Every memory operation in OpenMemory must go through
`app.utils.scoped_client.ScopedMemoryClient`. The wrapper captures `user_id`
in its constructor and routes each call through the parameter shape mem0
currently requires (top-level `user_id` for `add`, `filters={"user_id": ...}`
for `get_all` / `search`).

### Why a wrapper

* mem0 has tightened its API to forbid top-level entity kwargs in `get_all`
  (the bug that broke `list_memories`). It will likely tighten more endpoints.
  Routing every call through one method-per-operation in a single class means
  changing one line per breakage instead of N call sites.
* `user_id` becomes a property of the wrapper *instance*, not of every call
  site. There is no way to construct a `ScopedMemoryClient` without a
  non-empty `user_id` (it raises `ValueError`). The single boundary is the
  only place a new tool author has to understand.
* When upstream merges the wrapper, your local commit retires automatically.

### Three lines of defense

1. **The wrapper class.** `ScopedMemoryClient` injects `user_id` on every
   method.
2. **Refactored call sites.** `mcp_server.py` and `routers/memories.py`
   contain zero direct `memory_client.<method>` references — the wrapper is
   the only path.
3. **The pre-commit hook.** `scripts/check_scoped_client_boundary.py` greps
   the two guarded files for `memory_client.{add,search,get_all,delete,
   vector_store,embedding_model}` and fails the commit if any are found. It
   runs automatically via `.pre-commit-config.yaml`.

### Tests

`openmemory/api/tests/test_scoped_client.py` covers:

* Constructor rejects empty `user_id` and `None` client.
* Each method injects `user_id` in the right shape (`add` → top-level,
  `get_all` / `search` → `filters` dict, `delete` → unchanged).
* Two scoped clients with different `user_id`s never share state.
* Regression test for the original `get_all` top-level-kwargs bug.

Run inside the container:

```powershell
docker exec openmemory-openmemory-mcp-1 sh -c 'cd /usr/src/openmemory && python -m pytest tests/ -q'
```

Expected: `34 passed` (21 MCP + 13 wrapper).

---

## 8. The User-id facet

A single OpenMemory instance can serve multiple Claude Code projects (one
per `user_id`) by hitting different SSE URLs:

```
http://localhost:8765/mcp/claude/sse/TpGroup
http://localhost:8765/mcp/claude/sse/OtherProject
```

Each `user_id` is a separate, isolated scope on the server side. The Web UI
exposes this as a first-class facet:

* `GET /api/v1/users/` — distinct `user_id`s with `memory_count` and
  `last_active_at`. Pass `?include_empty=true` to also list users with zero
  live memories.
* **Navbar `UserSelector` combobox** — driven by the endpoint above. Default
  value comes from `NEXT_PUBLIC_USER_ID`. Selecting a value dispatches
  `profileSlice.setUserId`, which causes every existing hook (memories, apps,
  stats) to re-fetch under the new scope. The selection persists in
  `localStorage` under the key `openmemory.activeUserId`.

### All-users (admin) view — the empty-`user_id` sentinel

The combobox pins a **"All users (admin view)"** item at the top. Selecting
it dispatches `setUserId('')`. Read-only listing endpoints interpret an
empty (or omitted) `user_id` as "no per-user scope" and return memories
across every user:

| Endpoint | Empty `user_id` | Non-empty unknown `user_id` |
|---|---|---|
| `GET /api/v1/memories/` | merged across users | 404 |
| `GET /api/v1/memories/categories` | merged across users | 404 |
| `POST /api/v1/memories/filter` | merged across users | 404 |
| `GET /api/v1/memories/{id}/related` | merged across users | 404 |

Endpoints that **stay scoped** even in all-users mode (they need an owner
or perform destructive work):

| Endpoint | Behavior with empty `user_id` |
|---|---|
| `POST /api/v1/memories/` (create) | UI disables the trigger with a tooltip; the API still requires an owner. |
| `DELETE /api/v1/memories/` (delete) | Strictly per-user; UI does not invoke this in all-users mode. |
| MCP tools (`add_memories`, `search_memory`, …) | Out of scope — the SSE URL carries the `user_id` for every MCP request. |

The all-users view is **a SQL-side concept only**. It never reaches mem0's
vector store, because vector ops are inherently per-user. `ScopedMemoryClient`
continues to reject empty `user_id` at construction time
(`tests/test_memories_router.py::test_scoped_client_still_rejects_empty_user_id_after_sentinel_added`
guards this), so a future refactor cannot accidentally widen the wrapper
boundary.

### Why empty string

* It's already a falsy value, so each filter site reads as
  `if user_id: query = query.filter(...)` — no magic constants.
* URL params handle it natively (`?user_id=` and an omitted param both work).
* `localStorage` and the redux store don't need a separate "is unset" flag.

---

## 9. Adding a new local patch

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
3. If your patch touches a guarded file (`mcp_server.py`,
   `routers/memories.py`), the pre-commit hook will run automatically. If it
   fails, route your call through `ScopedMemoryClient` instead.
4. Add a row to **§2. Current local patches** in this file, in the same commit
   if reasonable.
5. Tag and rebuild:
   ```powershell
   .\update-from-upstream.ps1 -Tag v<upstream>-local.<n+1>
   ```

---

## 10. First-time setup notes

If you clone this repo to a new machine, the layout above is reproduced as
follows:

```powershell
git clone https://github.com/Highlander37/mem0
cd mem0
git remote add upstream https://github.com/mem0ai/mem0
git fetch upstream

git checkout -B upstream-main upstream/main
git branch --set-upstream-to=upstream/main upstream-main

git checkout -B local origin/local
```

Then bring the stack up:

```powershell
docker compose -f openmemory/docker-compose.yml up -d
```

If you have an existing `openmemory/api/openmemory.db` from a previous
install, see §6 for the one-time migration.

---

## 11. What this layout is *not*

* It is not a replacement for sending fixes upstream — it is the staging area
  for them. The longer a patch lives on `local`, the higher the chance the
  next rebase fights with it.
* It is not a way to maintain a hard fork. If `local` accumulates more than a
  handful of commits with no upstream PR, that is a signal something is
  structurally wrong and needs a wrapper or extension instead of a patch.
* It is not coupled to mem0 specifically. The same layout (fork-tracking +
  wrapper boundary + pre-commit guard) works for any vendored upstream where
  you need to run lightly modified code locally.
