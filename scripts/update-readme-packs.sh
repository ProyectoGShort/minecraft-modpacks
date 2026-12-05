#!/usr/bin/env bash
# Regenerates the modpack list section in README.md from modpacks/*/pack.toml.
#
# Reads every modpacks/<slug>/pack.toml, builds a markdown table and replaces the
# block between the BEGIN/END markers in README.md. If the markers are missing,
# the section is inserted before the first "## " heading (right after the intro).
#
# Idempotent: rewrites README.md only when the generated block changes, and keeps
# the file's original line endings (LF or CRLF).

set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MODPACKS_DIR="$REPO_ROOT/modpacks"
README="$REPO_ROOT/README.md"

BEGIN_MARKER="<!-- BEGIN MODPACKS -->"
END_MARKER="<!-- END MODPACKS -->"

# "owner/repo" used to build GitHub Release download links. Derived from the
# origin remote so it works both locally and in CI (override with REPO_SLUG).
repo_slug() {
    local url
    url=$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || true)
    url=${url%.git}
    [ -n "$url" ] || return 0
    printf '%s' "$url" | sed -E 's#^.*[:/]([^/]+/[^/]+)$#\1#'
}

REPO_SLUG=${REPO_SLUG:-$(repo_slug)}
[ -n "$REPO_SLUG" ] || REPO_SLUG="ProyectoGShort/minecraft-modpacks"

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

# Read a top-level string value from a TOML file: toml_string <file> <key>
# Only matches the key at the very start of a line (pack.toml keeps name/author/
# version at the top level, and minecraft/<loader> inside [versions]).
toml_string() {
    local file="$1" key="$2"
    { grep -m1 -E "^${key}[[:space:]]*=" "$file" || true; } \
        | sed -E 's/^[^=]*=[[:space:]]*"(.*)"[[:space:]]*$/\1/' \
        | tr -d '\r'
}

# Render "Label version" for the first known loader found in [versions].
loader_label() {
    local file="$1" pair key label value
    for pair in "neoforge:NeoForge" "forge:Forge" "fabric:Fabric" "quilt:Quilt"; do
        key=${pair%%:*}
        label=${pair#*:}
        value=$(toml_string "$file" "$key")
        if [ -n "$value" ]; then
            printf '%s %s' "$label" "$value"
            return 0
        fi
    done
    printf '%s' '-'
}

# Escape a value so it is safe inside a markdown table cell.
escape_cell() {
    printf '%s' "$1" | sed 's/|/\\|/g'
}

# Direct download URL for the .mrpack published as an asset of the single
# "latest" GitHub Release. Asset = <slug>-<version>.mrpack.
release_url() {
    local slug="$1" version="$2"
    printf 'https://github.com/%s/releases/latest/download/%s-%s.mrpack' \
        "$REPO_SLUG" "$slug" "$version"
}

build_row() {
    local pack_toml="$1"
    local slug name version minecraft loader author download
    slug=$(basename "$(dirname "$pack_toml")")
    name=$(toml_string "$pack_toml" name)
    version=$(toml_string "$pack_toml" version)
    minecraft=$(toml_string "$pack_toml" minecraft)
    loader=$(loader_label "$pack_toml")
    author=$(toml_string "$pack_toml" author)
    [ -n "$name" ] || name="$slug"
    [ -n "$minecraft" ] || minecraft='-'
    [ -n "$author" ] || author='-'
    if [ -n "$version" ]; then
        download="[.mrpack]($(release_url "$slug" "$version"))"
    else
        version='-'
        download='-'
    fi
    printf '| **%s** | `%s` | %s | %s | %s | %s | %s |\n' \
        "$(escape_cell "$name")" \
        "$(escape_cell "$slug")" \
        "$(escape_cell "$version")" \
        "$(escape_cell "$minecraft")" \
        "$(escape_cell "$loader")" \
        "$(escape_cell "$author")" \
        "$download"
}

# Collect pack directories sorted by slug (deterministic across platforms).
PACK_DIRS=()
while IFS= read -r pack_dir; do
    [ -f "$pack_dir/pack.toml" ] && PACK_DIRS+=("$pack_dir")
done < <(find "$MODPACKS_DIR" -mindepth 1 -maxdepth 1 -type d | LC_ALL=C sort)
PACK_COUNT=${#PACK_DIRS[@]}

# Build the marker-delimited block (LF line endings).
{
    printf '%s\n' "$BEGIN_MARKER"
    printf '%s\n' "| Modpack | Carpeta | Version | Minecraft | Loader | Author | Descarga |"
    printf '%s\n' "| --- | --- | --- | --- | --- | --- | --- |"
    for pack_dir in "${PACK_DIRS[@]}"; do
        build_row "$pack_dir/pack.toml"
    done
    printf '\n'
    printf '%s\n' "> Cada **.mrpack** se publica como asset del **único** GitHub Release (tag modpacks-latest): haz clic en **.mrpack** de la fila para descargarlo (enlace directo, sin caducidad)."
    printf '%s\n' "$END_MARKER"
} > "$WORKDIR/block"

# Full section used when the markers are not present yet.
{
    printf '%s\n' "## Modpacks"
    printf '\n'
    cat "$WORKDIR/block"
    printf '\n'
} > "$WORKDIR/section"

# Work on an LF-normalised copy so marker matching is exact, then restore EOLs.
CRLF=0
if grep -q $'\r' "$README"; then
    CRLF=1
    tr -d '\r' < "$README" > "$WORKDIR/readme"
else
    cp "$README" "$WORKDIR/readme"
fi

if grep -qF "$BEGIN_MARKER" "$WORKDIR/readme" && grep -qF "$END_MARKER" "$WORKDIR/readme"; then
    awk -v b="$BEGIN_MARKER" -v e="$END_MARKER" -v bf="$WORKDIR/block" '
        $0 == b { while ((getline line < bf) > 0) print line; close(bf); skip = 1; next }
        $0 == e { skip = 0; next }
        !skip { print }
    ' "$WORKDIR/readme" > "$WORKDIR/out"
elif grep -q '^## ' "$WORKDIR/readme"; then
    awk -v bf="$WORKDIR/section" '
        !done && /^## / { while ((getline line < bf) > 0) print line; close(bf); done = 1 }
        { print }
    ' "$WORKDIR/readme" > "$WORKDIR/out"
else
    cat "$WORKDIR/readme" > "$WORKDIR/out"
    printf '\n' >> "$WORKDIR/out"
    cat "$WORKDIR/section" >> "$WORKDIR/out"
fi

if [ "$CRLF" -eq 1 ]; then
    awk '{ printf "%s\r\n", $0 }' "$WORKDIR/out" > "$WORKDIR/out.crlf"
    mv "$WORKDIR/out.crlf" "$WORKDIR/out"
fi

if cmp -s "$README" "$WORKDIR/out"; then
    echo "README.md already up to date"
else
    cp "$WORKDIR/out" "$README"
    echo "README.md updated with $PACK_COUNT packs"
fi
