#!/usr/bin/env bash
#
# extract_pot.sh
# Copyright (C) 2026 AbbyRead. CC0 v1.0.
#
# Generate/update gettext .pot templates for Luanti mods.
#
# Usage: tools/extract_pot.sh [PATH...]
#
# Each PATH may be a mod (contains mod.conf), a modpack, or any directory
# containing mods. Defaults to the current directory. Every mod that calls
# minetest.get_translator("<modname>") gets <mod>/locale/<modname>.pot.

set -euo pipefail

if ! command -v xgettext >/dev/null 2>&1; then
    echo "Error: 'xgettext' not found. Please install gettext." >&2
    exit 1
fi

# Print the mod name for a mod directory (mod.conf "name", else dir name).
mod_name() {
    local name
    name=$(sed -n 's/^[[:space:]]*name[[:space:]]*=[[:space:]]*//p' "$1/mod.conf" | head -n1 | tr -d '\r')
    echo "${name:-$(basename "$(cd "$1" && pwd)")}"
}

# Replace dest with tmp only if content differs, ignoring POT-Creation-Date.
write_if_changed() {
    local dest="$1" tmp="$2"
    if [ -f "$dest" ] && diff -q \
        <(grep -v '^"POT-Creation-Date:' "$dest") \
        <(grep -v '^"POT-Creation-Date:' "$tmp") >/dev/null; then
        rm -f "$tmp"
        echo "  No change: $dest"
    else
        mv "$tmp" "$dest"
        echo "  Updated: $dest"
    fi
}

process_mod() {
    local dir="$1" name tmp
    name=$(mod_name "$dir")

    # Skip mods that do not use their own textdomain
    if ! grep -rqE "get_translator\(\s*[\"']${name}[\"']\s*\)" --include='*.lua' "$dir"; then
        return
    fi

    echo "Processing: $name ($dir)"
    mkdir -p "$dir/locale"
    tmp=$(mktemp)

    # Run inside the mod so source references are relative to it
    (
        cd "$dir"
        find . -type f -name '*.lua' \
            -not -path './.git/*' -not -path './vendor/*' -not -path './spec/*' \
            -print | sed 's#^\./##' | sort \
            | xgettext --from-code=UTF-8 -L lua \
                -kS -kPS:1,2 -kminetest.translate:1c,2 -kminetest.translate_n:1c,2,3 \
                -d "$name" -o "$tmp" -f -
    )

    if [ -s "$tmp" ]; then
        write_if_changed "$dir/locale/$name.pot" "$tmp"
    else
        rm -f "$tmp"
    fi
}

echo "=== Extracting strings to .pot templates ==="

roots=("$@")
[ ${#roots[@]} -eq 0 ] && roots=(.)

for root in "${roots[@]}"; do
    if [ ! -d "$root" ]; then
        echo "Error: not a directory: $root" >&2
        exit 1
    fi
    while IFS= read -r conf; do
        process_mod "$(dirname "$conf")"
    done < <(find "$root" -name mod.conf -not -path '*/.git/*' | sort)
done

echo "Done."
