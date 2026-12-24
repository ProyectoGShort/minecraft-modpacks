---
name: minecraft-modpack
description: Create and edit Minecraft modpacks in this repo using packwiz. Use when adding a new modpack, adding/removing/updating mods, configuring client/server sides, editing config files, or running packwiz commands. Building/exporting the .mrpack, uploading to S3, hashes/index.toml and the README table are CI/CD's job — never do them by hand.
---

# Minecraft modpack (packwiz)

This repo stores each modpack as versioned packwiz TOML files under `modpacks/`.
The GitHub Actions pipeline (`.github/workflows/export.yml`) exports the Modrinth `.mrpack`, uploads it to
the S3 bucket and regenerates `README.md`. **That is CI/CD's job — never do it by hand.**

## CI/CD owns these (never do them manually)

| Never by hand | Done by |
|---|---|
| Editing `README.md` (the modpack table is generated between the BEGIN/END markers) | `docs` job → `scripts/update-readme-packs.sh` |
| Running `packwiz modrinth export`, creating/editing `builds/*.mrpack` | `build` job |
| Uploading/deleting objects in the S3 bucket or "publishing" a pack | `build` job |
| Writing, recalculating or "fixing" any hash: `index.toml` entries, `pack.toml [index].hash`, jar sha512 in `.pw.toml` | `packwiz refresh` (run by CI at build time) |

- Hashes only ever come out of `packwiz refresh`. Never compute, edit or hand-tune a hash and never try to
  make a local hash match CI — run `refresh` (indexing is not a release step) and let CI deal with the rest.
- Do not commit a README change, do not touch `builds/`, do not commit `.mrpack` files.
- **If you catch yourself editing `README.md` or building/publishing a `.mrpack`, stop**: commit only the
  source files and push; the pipeline builds, uploads and documents.
- **You MAY edit by hand:** `mods/*.pw.toml` (add/remove/update mods, `side`), `config/` overrides and
  `version` in `pack.toml` (CI takes the artifact name `<slug>-<version>.mrpack` and the README row from it,
  so bump it when the user wants a new release). Everything else (hashing, index, build, README) → CI/CD.

Key rules before touching anything:

- **One pack = one folder** `modpacks/minecraft-<slug>/` (kebab-case: lowercase, words/numbers separated by `-`). Never camelCase, glued numbers, or underscores.
- The display `name = "..."` in `pack.toml` is human-readable (spaces, `Minecraft …` prefix). It is **not** the folder slug.
- `author` = the user's nickname.
- Build artifacts are named from the **folder basename** by CI: `<slug>-<version>.mrpack` and `<slug>-latest.mrpack`, uploaded to the `minecraft-modpacks` S3 bucket (Garage). `builds/` is gitignored and local-only.
- Run packwiz **from the repo root** and **always pass both** `--pack-file` and `--meta-folder-base` (see below). Omitting `--meta-folder-base` writes new `mods/*.pw.toml` at the repo root — a very common mistake.

Full command reference, TOML field reference, and troubleshooting live in [docs/packwiz.md](docs/packwiz.md). Templates: [templates/pack.toml](templates/pack.toml), [templates/mod.pw.toml](templates/mod.pw.toml).

## The packwiz binary

- In this repo the bundled binary is `./tools/packwiz.exe` — **Windows / PowerShell** (per README, run `pwsh`/PowerShell from the repo root).
- On macOS/Linux use packwiz installed via `go install github.com/packwiz/packwiz@latest` (that is exactly what CI does) and call it as `packwiz`. The bundled `.exe` will **not** run on macOS/Linux.

The command shapes below are shown for the POSIX `packwiz` binary; on Windows replace `packwiz` with `& .\tools\packwiz.exe` and use PowerShell backtick line-continuation instead of `\`.

## Mental model

| Path inside a pack | Purpose |
|--------------------|---------|
| `pack.toml` | Pack name/author/version, Minecraft + loader versions, and the hash of `index.toml` |
| `index.toml` | Every file in the pack with its hash (`metafile = true` for `.pw.toml`) — maintained by packwiz `refresh`, do not hand-edit |
| `mods/*.pw.toml` | Per-mod metadata: download URL, sha512, and Modrinth update id |
| `config/`, `resourcepacks/`, `shaderpacks/`, `options.txt`, ... | Actual override files that ship into `overrides/` in the `.mrpack` |
| `pack.toml` `[versions]` | `minecraft`, plus exactly one loader key (`neoforge` / `forge` / `fabric` / `quilt`) |

Packwiz keeps a chain of hashes: files → `index.toml` → `pack.toml [index].hash`. Editing `mods/`, `config/`, etc. requires a **`refresh`** to re-index. **Hashes can differ between operating systems** (line endings); this is expected and safe — the CI build runs `refresh` and standardizes everything, so don't fight a hash diff on its own. `.gitattributes` (`* -text`) reduces line-ending churn, but the pipeline is the source of truth.

## Core workflow

Set the pack path once (POSIX example):

```bash
pack="modpacks/minecraft-horizons-2"
# base shape used by every command:
#   packwiz --pack-file "$pack/pack.toml" --meta-folder-base "$pack" <command> [args...]
```

### 1. Initialize a new pack
Pick the kebab-case folder slug first, then run `init` **inside** the pack folder (packwiz writes `pack.toml`/`index.toml` to the current dir):

```bash
mkdir -p modpacks/minecraft-horizons-2
pushd modpacks/minecraft-horizons-2
packwiz init \
  --name "Minecraft Horizons 2" \
  --author "YourNickname" \
  --version "1.0.0" \
  --mc-version "1.21.1" \
  --modloader neoforge \
  --neoforge-version "21.1.227"
popd
```

Swap `neoforge` for `forge`/`fabric`/`quilt` and use the matching version flag (`--forge-version`, `--fabric-version`, `--quilt-version`).

### 2. Add a mod from Modrinth

```bash
packwiz --pack-file "$pack/pack.toml" --meta-folder-base "$pack" \
  modrinth add "<Modrinth URL | slug | search term>"
```

This creates `mods/<mod>.pw.toml` with the exact version, URL, and hash, plus `[update.modrinth]` so `update` works later. Prefer adding by Modrinth URL/slug for reproducible pinned versions.

### 3. Set client-only / server-only / both
There is **no `--side` flag on `add`**. Edit the generated `mods/<mod>.pw.toml` and add a top-level key:

```toml
side = "client"   # client only (skipped on servers)
side = "server"   # server only
side = "both"     # both sides (also the implicit default)
```

Then re-index:

```bash
packwiz --pack-file "$pack/pack.toml" --meta-folder-base "$pack" refresh
```

### 4. Add / remove / edit config or override files
1. Create/edit/delete files under `$pack/config/` (or `resourcepacks/`, `shaderpacks/`, etc.).
2. Regenerate the index:

```bash
packwiz --pack-file "$pack/pack.toml" --meta-folder-base "$pack" refresh
```

### 5. List installed mods

```bash
packwiz --pack-file "$pack/pack.toml" --meta-folder-base "$pack" list
```

### 6. Update mods

```bash
# all updatable mods
packwiz --pack-file "$pack/pack.toml" --meta-folder-base "$pack" update
# a single mod by metadata name (the .pw.toml filename without ".pw.toml")
packwiz --pack-file "$pack/pack.toml" --meta-folder-base "$pack" update <metadata-name>
```

### 7. Publishing / exporting — CI only, never locally

Do **not** run `packwiz modrinth export` yourself and do not create `builds/*.mrpack`. The pipeline does it
on every push to `main` that touches `modpacks/**`:

```text
push → build job: packwiz refresh → packwiz modrinth export → s3://minecraft-modpacks/<slug>-<version>.mrpack
              → <slug>-latest.mrpack → docs job regenerates README.md and commits it
```

Your job ends at the source files: `mods/*.pw.toml`, `config/`, and `version` in `pack.toml`. After adding
or changing mods just `refresh` (so the local index is not stale — hashing is packwiz's work, never yours),
then commit. Never edit `README.md`, `index.toml` by hand, `pack.toml [index].hash`, or anything under
`builds/`.

## The auto-export pipeline (S3)

- Workflow: `.github/workflows/export.yml`. Triggers on **push to `main` touching `modpacks/**`** or manual `workflow_dispatch` (optional `pack` input; blank = all packs).
- `scripts/detect-changed-packs.sh` computes which pack dirs changed (accepts a slug or `modpacks/<slug>` on manual runs; falls back to all packs if the diff cannot be computed), then a matrix job per pack:
  1. `go install github.com/packwiz/packwiz@latest`
  2. `packwiz refresh` then `packwiz modrinth export` into `builds/<slug>-<version>.mrpack`
  3. copies it to `builds/<slug>-latest.mrpack`
  4. uploads both to `s3://minecraft-modpacks/` with `aws s3 cp` (Garage endpoint, path-style, content-type `application/x-modrinth-modpack+zip`)
  5. verifies the public URL returns HTTP 200
- Credentials come from the `S3_KEY` / `S3_SECRET` Actions secrets. Public downloads: `https://minecraft-modpacks.garage.proyectogshort.xyz/<file>`.
- Old `<slug>-<version>.mrpack` objects are never deleted; `<slug>-latest.mrpack` is overwritten each build. GitHub Releases are not used at all.
- A `docs` job regenerates the README table after **all** matrix builds succeed and commits it itself (`docs: update modpack list [skip ci]`). **Never edit `README.md` by hand.**
- `version` is read from `pack.toml`; `slug` is the **folder basename**. To ship a new build: bump `version` in `pack.toml` (and/or change files) and push to `main` — that `version` is the only release value you edit by hand. Do not edit `builds/`, `index.toml`, `pack.toml [index].hash`, jar hashes or the README.

## Building a CurseForge pack (proven procedure)

When every mod comes from CurseForge (like `minecraft-navidad-2026-angelo`), follow this. Detail and pitfalls in [docs/packwiz.md](docs/packwiz.md#curseforge-deep-dive).

1. **init + pin version.** `packwiz init ... --modloader forge --forge-version <v>` then
   `packwiz ... settings acceptable-versions <mc>`. If `init` fails with
   `files.minecraftforge.net ... i/o timeout`, it is **transient** — just retry once.
2. **Add mods SEQUENTIALLY with pauses.** `packwiz ... curseforge add "<name|slug>" -y`.
   The packwiz binary ships a working **embedded CurseForge API key** — you do NOT need the
   user's own key. **Never fire adds/searches concurrently**: it triggers `403 Forbidden`
   (rate limit of the embedded key). One at a time with ~1s sleep; on 403 wait ~25s and retry.
3. **Beware: CurseForge search AND slug lookup are fuzzy/degraded.** `add "<name>" -y` (and even
   `add <slug>`) can silently pick the WRONG project for short/generic names
   (e.g. `Create`, `Curios API`, `Better Combat`, `Bookshelf`, `Camera Mod`, `Oculus`,
   `EntityCulling`, `Corpse`, `Emotecraft`, `Xaero's…`) and slug collisions exist
   (`create`→"Create+", `oculus`→wrong, `entityculling`→"Bukkit", `better-combat`→"Better Combat +").
   **Always add by exact project id** `--addon-id <id>` for those, or resolve the id first.
4. **Resolving a reliable id:** query `GET https://api.curseforge.com/v1/mods/search?gameId=432&slug=<slug>`
   (add `&pageSize=10`) and pick the result with the **highest `downloadCount`** (the original dwarfs
   clones). For known classics use their well-known ids. If none match a 1.20.1 Forge build, `add`
   returns `mod not available for the configured Minecraft version(s) or loader` → report/skip it.
5. **Dependencies are auto-installed.** Adding a mod also adds its *required* CurseForge dependencies
   (Create pulls Create; TaCZ addons pull TaCZ; AmbientSounds pulls CreativeCore; etc.). Keep them —
   they are needed even if not in the user's list.
6. **Clean up wrong/misplaced adds.** Zips and "category unknown" files are written to
   `--meta-folder-base` **root** (e.g. a stray `*.pw.toml` at the pack root). Delete wrong `.pw.toml`
   (mods + their now-orphan deps), then `refresh`. Watch for two projects sharing the same display name.
7. **Assign sides** (see next section), then `refresh` and verify (see Finish checklist).

Helper pattern that works well in this environment: write a small **Python script to `/tmp/*.py`**
with the editor tool and run `python3 /tmp/x.py` (log to a file and read it). Avoid long shell
**heredocs and background `&` jobs** — this terminal mangles heredocs and kills background jobs.

## Sides (client / server / both)

Set `side` per mod so dedicated servers don't load client-only code (and vice-versa). Criteria:

- **`client`** — rendering/HUD/audio/accessibility/keybind/GUI/performance-of-client mods. Setting a
  client-only mod to `both` can crash a dedicated server on startup.
- **`server`** — anticheat, whitelist/login, map renderers, pure server-side economy/plugins.
- **`both`** — libraries/APIs, content (blocks/items/mobs), world-gen, inventory/gameplay logic,
  and anything that changes collision/slots/data (must exist on server and integrated server).

Starter **client** set (safe defaults): `embeddium`, `oculus`, `entityculling`, `immediatelyfast`,
`fancymenu`, `spiffyhud`, `ambientsounds`, `presence footsteps`, `not enough animations`, `inv move`,
`controlling`, `searchables`, `colorblindness`, `disable f5`, `camera mod`, `farsight`,
`better fps render distance`, `sodium options api`, `sodium/embeddium dynamic lights`,
`xaero's minimap`, `xaero's world map`, `render distant players`, `smooth movement`, `melody`,
`ambient environment`, `stellar view`, `chloride`, `accessible step`.
**Server** example: `adm anticheat`. Everything else → `both`.

Rule of thumb for unknowns: if it is purely visual/audio, choose `client`; if it alters world, items,
inventory or gameplay rules, choose `both`. When in doubt for a library/API, `both`.

## Finish checklist

1. Folder slug is kebab-case and matches `pack.toml` display `name`/`author` conventions.
2. New/changed metadata was created under the pack folder (both `--pack-file` **and** `--meta-folder-base` were passed) — no stray `mods/` at the repo root.
3. `packwiz ... refresh` was run after editing files/sides/config so `index.toml` / `pack.toml [index].hash` are not stale — but **never** edit those hashes by hand; `refresh` (and CI) compute them.
4. `packwiz ... list` shows the expected mods; sides are set where needed.
5. `version` in `pack.toml` was bumped if this is a release (this is the one release field edited by hand).
6. **Nothing else touched:** no `README.md` edit, no `packwiz modrinth export`, no `builds/`, no S3 upload. CI builds the `.mrpack` and commits the README.

### Verifying the mod set (do this after bulk adds)

- **Filename sanity:** for each `mods/*.pw.toml`, the `filename` jar must clearly correspond to the
  mod (e.g. `bettercombat-forge-...`, `oculus-...`). A jar that doesn't match = **wrong project added**
  (fuzzy search picked the wrong mod) → delete it and re-add by `--addon-id`.
- **No generated-file collisions:** count `[[files]]` in `index.toml` and confirm it equals
  `ls mods/*.pw.toml | wc -l`; `packwiz list` line count must match too.
- **No duplicates:** collect `project-id` from every `mods/*.pw.toml`; there must be no repeated id.
- **No stray root files:** `modpacks/<slug>/` should contain only `pack.toml`, `index.toml`, and
  the content folders (`mods/`, `config/`, ...). Delete any `*.pw.toml` sitting at the pack root.
- **Name-variant matching when checking "is X present?"**: compare against the real CurseForge names,
  not the user's label. e.g. `1wholibs`→`onewholibs`, `AmbientSounds`→"AmbientSounds 6",
  `GeckoLib 4`→"GeckoLib", `SDMCore`→"SDM Engine Core", `Timeless & Classics Guns: Zero`→TaCZ,
  `Sodium Dynamic Lights`→"Sodium/Embeddium Dynamic Lights". Otherwise you'll falsely think many are missing.

## Deploying to a server

Servers use itzg/docker-minecraft-server with the `.mrpack`. Known temporary bug: after updating the `.mrpack` the server does **not** auto-pick up the new version — delete the old mrpack from the server data dir and restart the container for a clean reinstall.

For full TOML field docs, every packwiz subcommand, side/hash details, and troubleshooting, read [docs/packwiz.md](docs/packwiz.md).

