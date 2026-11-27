#!/usr/bin/env bash
set -euo pipefail

fail() { printf 'Fish bootstrap: %s\n' "$*" >&2; exit 1; }
[[ $# == 1 ]] || fail 'Expected exactly one argument: the native Fisher checkout directory.'
repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fisher_source=$1/functions/fisher.fish
config_dir=$HOME/.config/fish
manifest=$config_dir/fish_plugins
source_manifest=$repo_root/home/.config/fish/fish_plugins
settings=$config_dir/conf.d/00-tide-vars.fish
vcs=$config_dir/functions/_tide_item_vcs.fish

command -v fish >/dev/null || fail 'Fish >=4.0 is required by Tide 6.2.1; install or upgrade Fish with your native package manager.'
fish --no-config --command '
    set -l parts (string split . -- $version)
    test "$parts[1]" -ge 4
' || fail 'Fish >=4.0 is required by Tide 6.2.1; upgrade Fish with your native package manager, then rerun mise bootstrap.'
[[ -f "$manifest" && ! -L "$manifest" ]] || fail "Expected a deployed regular, non-symlink manifest: $manifest"
cmp -s "$source_manifest" "$manifest" || fail "Deployed manifest differs from $source_manifest: $manifest"
[[ -f "$fisher_source" ]] || fail "Missing native Fisher function: $fisher_source"
for relative in conf.d/00-tide-vars.fish functions/_tide_item_vcs.fish; do
    target=$config_dir/$relative
    [[ -L "$target" && "$target" -ef "$repo_root/home/.config/fish/$relative" ]] ||
        fail "Expected managed source link: $target"
done
settings_link=$(readlink "$settings")
vcs_link=$(readlink "$vcs")

# Fisher embeds mktemp paths in child Fish source without quoting them.
tempdir=$(mktemp -d /tmp/dotfiles-fish.XXXXXX)
snapshot_ready=false
cleanup() {
    local status=$?
    trap - EXIT
    if [[ $status != 0 && $snapshot_ready == true ]]; then
        if [[ -L "$manifest" || ( -e "$manifest" && ! -f "$manifest" ) ]]; then
            printf 'Fish bootstrap: Cannot restore conflicting manifest path: %s\n' "$manifest" >&2
        elif ! cat "$tempdir/fish_plugins" > "$manifest"; then
            printf 'Fish bootstrap: Failed to restore manifest: %s\n' "$manifest" >&2
        fi
    fi
    rm -rf -- "$tempdir"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cp "$manifest" "$tempdir/fish_plugins"
snapshot_ready=true

# --no-config disables universal-variable persistence as well as startup files.
# An empty startup tree keeps user config out while Fish itself reads/writes the
# real universal store (Fish preserves fish_variables symlinks).
mkdir -p "$tempdir/config/fish"
variables=$config_dir/fish_variables
if [[ -e "$variables" || -L "$variables" ]]; then
    [[ -f "$variables" ]] || fail "Conflicting Fish universal-variable store: $variables"
else
    touch "$variables"
fi
ln -s "$variables" "$tempdir/config/fish/fish_variables"
# Keep Fisher's manifest lookup in the sandbox; its supported fisher_path
# override sends plugin files to the real destination without changing Fish's
# read-only __fish_config_dir.
ln -s "$manifest" "$tempdir/config/fish/fish_plugins"
controlled_fish() {
    XDG_CONFIG_HOME="$tempdir/config" XDG_CONFIG_DIRS="$tempdir/config" \
    DOTFILES_FISH_CONFIG_DIR="$config_dir" TMPDIR="$tempdir" \
    fish --init-command '
        set -g fisher_path "$DOTFILES_FISH_CONFIG_DIR"
        set -gp fish_function_path "$fisher_path/functions"
    ' "$@"
}

# The removed startup helper left an unowned Fisher function behind. Only
# migrate that seed if its exact bytes match the native pinned checkout.
seed=$config_dir/functions/fisher.fish
if [[ -e "$seed" || -L "$seed" ]]; then
    if controlled_fish --command '
        set -l target $argv[1]
        for name in (set --names | string match --regex "^_fisher_.+_files\$")
            for file in $$name
                if test (string replace --regex "^~" "$HOME" -- "$file") = "$target"
                    exit 0
                end
            end
        end
        exit 1
    ' -- "$seed"; then
        : # Fisher owns its installed files, including updates/removals.
    elif [[ -f "$seed" && ! -L "$seed" ]] && cmp -s "$seed" "$fisher_source"; then
        rm -- "$seed"
    else
        fail "Unowned Fisher path conflicts with installation; move it aside: $seed"
    fi
fi

controlled_fish --command '
    test "$fisher_path" = "$argv[2]"; and test "$__fish_config_dir/fish_plugins" -ef "$argv[2]/fish_plugins"; or begin
        echo "Fish bootstrap: Unexpected Fisher destination or manifest (expected $argv[2])" >&2
        exit 1
    end
    source "$argv[1]"; or exit 1
    fisher update </dev/null
' -- "$fisher_source" "$config_dir" || fail "Fisher update failed for $manifest"

[[ -f "$manifest" && ! -L "$manifest" ]] && cmp -s "$tempdir/fish_plugins" "$manifest" ||
    fail "Fisher changed or removed the desired manifest: $manifest"
controlled_fish --command '
    source "$argv[1]"; or exit 1
    fisher list
' -- "$fisher_source" > "$tempdir/installed" || fail "Cannot list installed Fisher plugins in $config_dir"
LC_ALL=C sort "$tempdir/fish_plugins" > "$tempdir/expected.sorted"
LC_ALL=C sort "$tempdir/installed" > "$tempdir/installed.sorted"
cmp -s "$tempdir/expected.sorted" "$tempdir/installed.sorted" || fail "Installed Fisher plugins do not match $manifest"
for relative in functions/fisher.fish functions/tide.fish functions/_tide_item_git.fish conf.d/_tide_init.fish; do
    [[ -f "$config_dir/$relative" ]] || fail "Missing installed plugin entrypoint: $config_dir/$relative"
done

# Tide's install event writes defaults even without a terminal. Reapply only
# the committed settings, never the general interactive startup configuration.
controlled_fish --interactive --command 'source "$argv[1]"' -- "$settings" </dev/null ||
    fail "Unable to apply managed Tide settings: $settings"
controlled_fish --command '
    test (string join " " -- $tide_left_prompt_items) = "os pwd vcs newline character"; or exit 1
    for name in fisher tide _tide_item_git _tide_item_vcs
        functions --query $name; or begin
            echo "Fish bootstrap: Missing function: $name" >&2
            exit 1
        end
    end
    # The renderer also declares the built-in pwd/newline item functions.
    source "$fisher_path/functions/_tide_2_line_prompt.fish"; or exit 1
    for item in $tide_left_prompt_items $tide_right_prompt_items
        functions --query _tide_item_$item; or begin
            echo "Fish bootstrap: Missing configured Tide item: $item" >&2
            exit 1
        end
    end
' </dev/null || fail "Fish/Tide readiness check failed in $config_dir"
[[ -L "$settings" && $(readlink "$settings") == "$settings_link" && "$settings" -ef "$repo_root/home/.config/fish/conf.d/00-tide-vars.fish" ]] ||
    fail "Managed settings link changed: $settings"
[[ -L "$vcs" && $(readlink "$vcs") == "$vcs_link" && "$vcs" -ef "$repo_root/home/.config/fish/functions/_tide_item_vcs.fish" ]] ||
    fail "Managed VCS link changed: $vcs"
