#!/usr/bin/env bash
set -euo pipefail

fail() { printf 'tmux bootstrap: %s\n' "$*" >&2; exit 1; }
[[ $# == 0 ]] || fail 'Expected no arguments.'
repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
config=$HOME/.config/tmux/tmux.conf
plugins_dir=$HOME/.config/tmux/plugins
tpm=$plugins_dir/tpm
[[ -f "$config" && "$config" -ef "$repo_root/home/.config/tmux/tmux.conf" ]] ||
    fail "Missing deployed tmux configuration: $config"
[[ ${XDG_CONFIG_HOME:-$HOME/.config} == "$HOME/.config" ]] ||
    fail "TPM would read a different configuration under XDG_CONFIG_HOME: ${XDG_CONFIG_HOME}/tmux/tmux.conf"
[[ -f "$tpm/bin/install_plugins" ]] || fail "Missing native TPM installer: $tpm/bin/install_plugins"
command -v tmux >/dev/null || fail 'Missing tmux; rerun native mise bootstrap provisioning.'
command -v git >/dev/null || fail 'Missing git; rerun native mise bootstrap provisioning.'
command -v python3 >/dev/null || fail 'Missing python3; rerun native mise bootstrap provisioning.'

# Match TPM's configured plugin identities, including optional #ref suffixes.
# Do not load the rest of the configuration or duplicate its plugin inventory.
plugins=()
while IFS= read -r plugin; do
    [[ -n "$plugin" ]] && plugins+=("$plugin")
done < <(awk '/^[ \t]*set(-option)?[ \t]+-g[ \t]+@plugin[ \t]+/ { gsub(/["\047]/, "", $4); print $4 }' "$config")
[[ ${#plugins[@]} -gt 0 ]] || fail "No plugin declarations found in $config"

normalize_origin() {
    local origin=${1%/}
    origin=${origin%.git}
    case "$origin" in
        git@github.com:*) origin=github.com/${origin#git@github.com:} ;;
        ssh://git@github.com/*) origin=github.com/${origin#ssh://git@github.com/} ;;
        https://git::@github.com/*) origin=github.com/${origin#https://git::@github.com/} ;;
        https://github.com/*) origin=github.com/${origin#https://github.com/} ;;
        git://github.com/*) origin=github.com/${origin#git://github.com/} ;;
        *://*) ;; # Other explicit URLs must match exactly after .git removal.
        */*) origin=github.com/$origin ;;
    esac
    printf '%s\n' "$origin"
}
validate_plugins() {
    local required=$1 identity name path origin root
    for identity in "${plugins[@]}"; do
        identity=${identity%%#*}
        name=${identity##*/}
        name=${name%.git}
        [[ -n "$name" && "$name" != . && "$name" != .. ]] || fail "Invalid configured plugin: $identity"
        path=$plugins_dir/$name
        if [[ ! -e "$path" && ! -L "$path" ]]; then
            [[ "$required" == false ]] && continue
            fail "Configured plugin was not installed: $path ($identity)"
        fi
        [[ -d "$path" && ! -L "$path" ]] || fail "Conflicting plugin path; move it aside: $path"
        root=$(git -C "$path" rev-parse --show-toplevel 2>/dev/null) || fail "Non-Git plugin directory; move it aside: $path"
        [[ "$root" == "$(cd "$path" && pwd -P)" ]] || fail "Plugin is not its own Git checkout: $path"
        origin=$(git -C "$path" remote get-url origin 2>/dev/null) || fail "Plugin has no origin: $path"
        [[ $(normalize_origin "$origin") == "$(normalize_origin "$identity")" ]] ||
            fail "Wrong plugin origin at $path: $origin (expected $identity); preserve it and move it aside."
    done
}
validate_plugins false

# A short explicit socket avoids both the user's server and Unix socket length
# limits, even when a fixture's TMPDIR is a long path containing spaces.
tempdir=$(mktemp -d /tmp/dotfiles-tmux.XXXXXX)
socket=$tempdir/tmux.sock
cleanup() {
    local status=$?
    trap - EXIT
    tmux -S "$socket" kill-session -t '=dotfiles-bootstrap' 2>/dev/null || true
    rm -rf -- "$tempdir"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
unset TMUX
tmux -S "$socket" -f /dev/null new-session -d -s dotfiles-bootstrap /bin/sh
pid=$(tmux -S "$socket" display-message -p '#{pid}')
export TMUX=$socket,$pid,0
tmux -S "$socket" set-environment -g TMUX "$TMUX"
tmux -S "$socket" set-environment -g TMUX_PLUGIN_MANAGER_PATH "$plugins_dir/"
tmux -S "$socket" set-option -g default-shell /bin/sh

# TPM's own bare tmux child commands now target only this private server.
# install_plugins leaves already-installed checkouts untouched.
bash "$tpm/bin/install_plugins" || fail "TPM installation failed under $plugins_dir"
validate_plugins true

which_key=$plugins_dir/tmux-which-key
runtime_config=$which_key/config.yaml
if [[ ! -e "$runtime_config" && ! -L "$runtime_config" ]]; then
    [[ -f "$which_key/config.example.yaml" ]] || fail "Missing which-key example: $which_key/config.example.yaml"
    cp "$which_key/config.example.yaml" "$runtime_config"
elif [[ ! -f "$runtime_config" || -L "$runtime_config" ]]; then
    fail "Conflicting which-key configuration; move it aside: $runtime_config"
fi
pyyaml=$which_key/plugin/pyyaml
[[ -f "$pyyaml/lib/yaml/__init__.py" ]] || fail "Missing recursively cloned which-key PyYAML submodule: $pyyaml"
pyyaml_root=$(git -C "$pyyaml" rev-parse --show-toplevel 2>/dev/null) || fail "Invalid which-key PyYAML submodule: $pyyaml"
[[ "$pyyaml_root" == "$(cd "$pyyaml" && pwd -P)" ]] || fail "Uninitialized which-key PyYAML submodule: $pyyaml"
[[ -f "$which_key/plugin/build.py" ]] || fail "Missing which-key generator: $which_key/plugin/build.py"
generated=$which_key/plugin/init.tmux
[[ ! -L "$generated" && ( ! -e "$generated" || -f "$generated" ) ]] || fail "Conflicting generated menu path: $generated"
python3 "$which_key/plugin/build.py" "$runtime_config" "$generated" || fail "which-key menu generation failed for $runtime_config"
tmux -S "$socket" source-file "$generated" || fail "Cannot load generated which-key commands: $generated"
aliases=$(tmux -S "$socket" show-options -s command-alias)
[[ "$aliases" == *'show-wk-menu-root='* ]] || fail "Generated menu did not define show-wk-menu-root: $generated"
