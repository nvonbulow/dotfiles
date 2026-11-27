#!/usr/bin/env bash
set -euo pipefail

# Re-exec without inherited mise/Git selection, activation state, credentials, or
# user PATH entries. Nothing below reads the invoking user's home configuration.
script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
mode=${1:-dotfiles}
case "$mode" in dotfiles|apps) ;; *) echo 'usage: bootstrap.sh [dotfiles|apps]' >&2; exit 2 ;; esac
[[ $# -le 1 ]] || { echo 'usage: bootstrap.sh [dotfiles|apps]' >&2; exit 2; }
if [[ ${BOOTSTRAP_SMOKE_ISOLATED:-} != 1 ]]; then
    exec /usr/bin/env -i \
        PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin \
        BOOTSTRAP_SMOKE_ISOLATED=1 \
        /bin/bash "$script_dir/bootstrap.sh" "$mode"
fi
source_repo=$(CDPATH= cd -- "$script_dir/.." && pwd -P)
work=$(mktemp -d '/tmp/dotfiles smoke.XXXXXX')
trap 'rm -rf -- "$work"' EXIT
# macOS aliases /tmp to /private/tmp; keep every fixture path physical like mise.
work=$(CDPATH= cd -- "$work" && pwd -P)
trap 'printf "FAIL: line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'ok %s\n' "$*"; }
assert_eq() { [[ $1 == "$2" ]] || fail "${3:-value}: expected [$2], got [$1]"; }
assert_absent() { [[ ! -e $1 && ! -L $1 ]] || fail "unexpected path: $1"; }
assert_regular() { [[ -f $1 && ! -L $1 ]] || fail "not a regular copy: $1"; }
assert_contains() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 does not contain: $2"; }; }
assert_text() { assert_eq "$(cat -- "$1")" "$2" "$1"; }
assert_no_templates() {
    if grep -E '\{\{|\{%|\.git(Name|Email)|\.chezmoi' "$@"; then
        fail 'unrendered identity template'
    fi
}

case $(uname -s) in
    Linux) platform=linux ;;
    Darwin) platform=macos ;;
    *) fail 'smoke tests support only Linux and macOS' ;;
esac
system_path=$PATH
if [[ $mode == dotfiles ]]; then
    fish_bin=$(command -v fish) || fail 'install Fish before running the smoke tests'
    [[ $fish_bin == /* ]] || fail 'Fish must resolve to an absolute executable'
fi
command -v git >/dev/null || fail 'install Git before running the smoke tests'
command -v curl >/dev/null || fail 'install curl before running the smoke tests'

# An allowlisted tools directory guarantees even a preinstalled host mise cannot
# bypass the installer's first pinned download. These are real Unix tools, not
# mocks; later fixtures add only the freshly downloaded mise to this PATH.
tools="$work/tools"
shared_bin="$work/bin"
mkdir -p "$tools" "$shared_bin"
for name in awk basename bash cat chmod chown cmp cp curl cut date dirname env file find \
    git grep gzip head id install ldd ln ls mkdir mktemp mv printf ps pwd readlink \
    rm rmdir sed sh shasum sha256sum sort stat tail tar tee touch tr uname wc \
    wget xz zstd; do
    resolved=$(command -v "$name" || true)
    if [[ $resolved == /* && -x $resolved ]]; then
        ln -s "$resolved" "$tools/$name"
    fi
done
if [[ $mode == dotfiles ]]; then export PATH="$tools"; fi

use_fixture() {
    fixture="$work/$1"
    repo="$fixture/source checkout"
    export HOME="$fixture/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_CACHE_HOME="$HOME/.cache"
    export XDG_STATE_HOME="$HOME/.local/state"
    export MISE_CONFIG_DIR="$XDG_CONFIG_HOME/mise"
    export MISE_DATA_DIR="$XDG_DATA_HOME/mise"
    export MISE_CACHE_DIR="$XDG_CACHE_HOME/mise"
    export MISE_STATE_DIR="$XDG_STATE_HOME/mise"
    export MISE_SYSTEM_CONFIG_DIR="$fixture/system mise"
    # Explicit files also isolate macOS builds whose default global filename was
    # resolved independently of HOME/XDG directory overrides.
    export MISE_GLOBAL_CONFIG_FILE="$MISE_CONFIG_DIR/config.toml"
    export MISE_GLOBAL_CONFIG_ROOT="$HOME"
    export MISE_SYSTEM_CONFIG_FILE="$fixture/nonexistent-system.toml"
    if [[ $mode == apps ]]; then unset MISE_GLOBAL_CONFIG_FILE; fi
    export MISE_CEILING_PATHS="$fixture"
    export TMPDIR="$fixture/tmp"
    export GIT_CONFIG_NOSYSTEM=1
    export GIT_CONFIG_SYSTEM=/dev/null
    export GIT_CONFIG_GLOBAL=/dev/null
    export GIT_TERMINAL_PROMPT=0
    export TERM=xterm-256color
    export NO_COLOR=1
    if [[ $mode == apps ]]; then
        export PATH="$shared_bin:$system_path"
    else
        export PATH="$shared_bin:$tools"
    fi
    mkdir -p "$HOME" "$TMPDIR" "$MISE_CONFIG_DIR" "$MISE_DATA_DIR" \
        "$MISE_CACHE_DIR" "$MISE_STATE_DIR" "$MISE_SYSTEM_CONFIG_DIR" "$repo"
    # Exclude personal mise overrides as well as VCS metadata: defaults must not
    # accidentally depend on an operator's untracked identity configuration.
    tar -C "$source_repo" --exclude=.git --exclude=.jj \
        --exclude=mise.local.toml --exclude='mise.*.local.toml' \
        --exclude=.mise.local.toml --exclude='.mise.*.local.toml' \
        -cf - . | tar -C "$repo" -xf -
    assert_absent "$repo/.git"
    assert_absent "$repo/.jj"
    cd "$fixture"
}

run_installer() (
    cd "$repo"
    if [[ $mode == dotfiles ]]; then
        ./install.sh --only files,dotfiles,mise-shell-activate "$@" </dev/null
    else
        ./install.sh "$@" </dev/null
    fi
)

apply() {
    # HOME/XDG isolation does not isolate login accounts or macOS preferences.
    # Keep both out of hosted Linux/macOS application installs.
    if [[ $mode == apps ]]; then set -- --skip user,macos-defaults "$@"; fi
    if ! run_installer "$@" >"$fixture/install.log" 2>&1; then
        cat "$fixture/install.log" >&2
        fail "installer failed in $fixture"
    fi
}

assert_applied() {
    mise -C "$repo" dot status --missing
    mise -C "$repo" bootstrap files status --missing
    mise -C "$repo" bootstrap mise-shell-activate status --missing
}

mode_of() {
    if [[ $platform == linux ]]; then stat -c %a "$1"; else stat -f %Lp "$1"; fi
}

assert_identity() {
    assert_eq "$(git config --file "$HOME/.gitconfig" --get user.name)" "$1" 'Git name'
    assert_eq "$(git config --file "$HOME/.gitconfig" --get user.email)" "$2" 'Git email'
    assert_contains "$HOME/.config/jj/config.toml" "name = $3"
    assert_contains "$HOME/.config/jj/config.toml" "email = \"$2\""
    assert_no_templates "$HOME/.gitconfig" "$HOME/.config/jj/config.toml"
}

fresh_and_local_state() (
    use_fixture fresh
    command -v mise >/dev/null && fail 'first fixture unexpectedly found mise'
    assert_absent "$HOME/.local/bin/mise"
    printf '[tools]\nnode = "24"\n' >"$MISE_CONFIG_DIR/config.toml"
    cp "$MISE_CONFIG_DIR/config.toml" "$fixture/global.expected"
    apply
    [[ -x $HOME/.local/bin/mise ]] || fail 'installer did not install mise in the fixture'
    cp "$HOME/.local/bin/mise" "$shared_bin/mise"
    chmod +x "$shared_bin/mise"
    case $(mise --version) in
        2026.11.8\ *) ;;
        *) fail 'first installation did not use mise 2026.11.8' ;;
    esac
    cmp "$fixture/global.expected" "$MISE_CONFIG_DIR/config.toml"
    assert_absent "$MISE_DATA_DIR/installs/node"
    mise -C "$repo" config ls --json >"$fixture/configs.json"
    assert_contains "$fixture/configs.json" "$MISE_CONFIG_DIR/config.toml"
    if grep -Ei 'node.*(installing|would install|downloading)|(installing|downloading).*node' "$fixture/install.log"; then
        fail 'bootstrap attempted to install the unrelated Node tool'
    fi
    assert_applied
    assert_identity nvonbulow nick@nvonbulow.com '"nvonbulow"'
    if [[ $platform == linux ]]; then
        if git config --file "$HOME/.gitconfig" --get http.sslBackend; then
            fail 'Linux inherited the macOS Git TLS backend'
        fi
    else
        assert_eq "$(git config --file "$HOME/.gitconfig" --get http.sslBackend)" secure-transport
    fi
    pass '1 fresh unattended install, default identity, unchanged global tools'

    for path in .config/nvim/init.lua .config/fish/conf.d/00-tide-vars.fish; do
        [[ -L $HOME/$path && $HOME/$path -ef $repo/home/$path ]] || fail "wrong normalized source link: $path"
    done
    [[ -x $HOME/.config/agents/skills/nerd-fonts/tools/nerd-fonts-query.sh ]] || fail 'Nerd Fonts helper is not executable'
    for path in .pi .pi/agent .omp/agent .ssh; do
        [[ -d $HOME/$path && ! -L $HOME/$path ]] || fail "not a real private directory: $path"
        assert_eq "$(mode_of "$HOME/$path")" 700 "$path mode"
    done
    for path in .pi/agent/settings.json .omp/agent/config.yml .config/nvim/lazy-lock.json .config/fish/fish_plugins; do
        assert_regular "$HOME/$path"
        cmp "$repo/home/$path" "$HOME/$path"
    done
    for path in .pi/agent/settings.json .omp/agent/config.yml; do
        assert_eq "$(mode_of "$HOME/$path")" 600 "$path mode"
    done
    for path in .config/nvim/lazy-lock.json .config/fish/fish_plugins .gitconfig .config/jj/config.toml; do
        assert_eq "$(mode_of "$HOME/$path")" 644 "$path mode"
    done
    assert_absent "$HOME/.config/nvim/.neoconf.json"
    assert_regular "$HOME/.config/fish/config.fish"
    assert_absent "$HOME/.config/fish/conf.d/mise-activate.fish"
    unexpected=$(find "$HOME" \( -name '*.tera' -o -name '.chezmoi*' -o -name '.chezmoiroot' \) -print)
    [[ -z $unexpected ]] || fail "deployed template/control sources: $unexpected"
    pass '2 normalized links, mutable copies, permissions, inactive sources'

    for agent in .pi .omp; do
        assert_eq "$(readlink "$HOME/$agent/agent/skills")" '../../.config/agents/skills'
        assert_eq "$(readlink "$HOME/$agent/agent/AGENTS.md")" '../../.config/agents/AGENTS.md'
    done
    # The real shared source already exists. Unlink its fixture deployment before
    # writing the target-only sentinel; never write through a checkout symlink.
    cp "$repo/home/.config/agents/AGENTS.md" "$fixture/AGENTS.source.expected"
    [[ -L $HOME/.config/agents/AGENTS.md ]] || fail 'shared AGENTS deployment should be a leaf link'
    rm "$HOME/.config/agents/AGENTS.md"
    for agent in .pi .omp; do
        [[ -L $HOME/$agent/agent/AGENTS.md && ! -e $HOME/$agent/agent/AGENTS.md ]] || fail 'agent link is not valid while its home referent is missing'
    done
    printf 'fixture-only agent instructions\n' >"$HOME/.config/agents/AGENTS.md"
    for agent in .pi .omp; do
        assert_text "$HOME/$agent/agent/AGENTS.md" 'fixture-only agent instructions'
    done
    cmp "$fixture/AGENTS.source.expected" "$repo/home/.config/agents/AGENTS.md"
    rm "$HOME/.config/agents/AGENTS.md"
    ln -s "$repo/home/.config/agents/AGENTS.md" "$HOME/.config/agents/AGENTS.md"
    pass '3 literal home-relative agent links, missing referents, target-only instructions'

    mkdir -p "$HOME/.pi/agent/sessions" "$HOME/.config/fish/functions" "$HOME/.config/nvim/lua"
    printf 'fixture auth\n' >"$HOME/.pi/agent/auth.json"
    printf 'fixture session\n' >"$HOME/.pi/agent/sessions/smoke.txt"
    printf '# fixture generated function\n' >"$HOME/.config/fish/functions/smoke-generated.fish"
    printf '%s\n' '-- fixture unmanaged Lua' >"$HOME/.config/nvim/lua/smoke-unmanaged.lua"
    printf 'fixture private key sentinel\n' >"$HOME/.ssh/smoke-key"
    chmod 755 "$HOME/.ssh"
    apply
    assert_text "$HOME/.pi/agent/auth.json" 'fixture auth'
    assert_text "$HOME/.pi/agent/sessions/smoke.txt" 'fixture session'
    assert_text "$HOME/.config/fish/functions/smoke-generated.fish" '# fixture generated function'
    assert_text "$HOME/.config/nvim/lua/smoke-unmanaged.lua" '-- fixture unmanaged Lua'
    assert_text "$HOME/.ssh/smoke-key" 'fixture private key sentinel'
    assert_absent "$repo/home/.ssh/smoke-key"
    assert_eq "$(mode_of "$HOME/.ssh")" 700 '.ssh mode restored without changing contents'
    for path in .pi/agent/auth.json .pi/agent/sessions/smoke.txt .config/fish/functions/smoke-generated.fish .config/nvim/lua/smoke-unmanaged.lua; do
        assert_absent "$repo/home/$path"
    done
    cmp "$fixture/global.expected" "$MISE_CONFIG_DIR/config.toml"
    assert_absent "$MISE_DATA_DIR/installs/node"
    assert_applied
    pass '4 idempotence preserves runtime state without source-tree writes'
)

dry_run() (
    use_fixture preview
    mise -C "$repo" trust "$repo/mise.toml"
    if ! run_installer --dry-run >"$fixture/dry-run.log" 2>&1; then
        cat "$fixture/dry-run.log" >&2
        fail 'dry-run failed'
    fi
    assert_contains "$fixture/dry-run.log" dotfiles
    assert_contains "$fixture/dry-run.log" home
    assert_contains "$fixture/dry-run.log" 'agent-links.sh check'
    assert_contains "$fixture/dry-run.log" 'agent-links.sh apply'
    for path in .gitconfig .config/jj .config/nvim .config/fish .config/agents .pi .omp .ssh; do
        assert_absent "$HOME/$path"
    done
    assert_absent "$MISE_STATE_DIR/vars.toml"
    mise -C "$repo" dot diff "$HOME/.gitconfig" "$HOME/.config/jj/config.toml" >"$fixture/template.diff"
    assert_contains "$fixture/template.diff" 'nvonbulow'
    assert_contains "$fixture/template.diff" 'nick@nvonbulow.com'
    assert_contains "$fixture/template.diff" 'name = "nvonbulow"'
    assert_no_templates "$fixture/template.diff"
    if mise -C "$repo" dot status --missing >"$fixture/missing.status" 2>&1; then
        fail 'empty preview fixture unexpectedly reports applied dotfiles'
    else
        assert_eq "$?" 1 'native missing-status exit code'
    fi
    assert_contains "$fixture/missing.status" missing
    for path in .gitconfig .config/jj .config/nvim .config/fish .config/agents .pi .omp .ssh; do
        assert_absent "$HOME/$path"
    done
    assert_absent "$MISE_STATE_DIR/vars.toml"
    pass '5 dry-run prints group/hooks without targets or prompt answers; native diff renders'
)

identity_overrides() (
    use_fixture identity
    cp "$repo/home/.gitconfig.tera" "$fixture/git-template.expected"
    cp "$repo/home/.config/jj/config.toml.tera" "$fixture/jj-template.expected"
    mise -C "$repo" trust "$repo/mise.toml"
    mise -C "$repo" vars 'git_name=Migration Test' 'git_email=migration@example.invalid'
    apply
    assert_identity 'Migration Test' migration@example.invalid '"Migration Test"'
    mise -C "$repo" vars 'git_name=Migration "Quoted" \ Backslash' 'git_email=migration@example.invalid'
    apply
    assert_identity 'Migration "Quoted" \ Backslash' migration@example.invalid '"Migration \"Quoted\" \\ Backslash"'
    cmp "$fixture/git-template.expected" "$repo/home/.gitconfig.tera"
    cmp "$fixture/jj-template.expected" "$repo/home/.config/jj/config.toml.tera"
    assert_applied
    pass '6 persisted identity overrides and quote/backslash-safe Git/JJ templates'
)

safe_conflicts() (
    use_fixture file-conflict
    mkdir -p "$HOME/.config/nvim"
    printf 'keep conflicting init\n' >"$HOME/.config/nvim/init.lua"
    if run_installer >"$fixture/conflict.log" 2>&1; then
        fail 'noninteractive install overwrote a conflicting regular file'
    fi
    assert_regular "$HOME/.config/nvim/init.lua"
    assert_text "$HOME/.config/nvim/init.lua" 'keep conflicting init'
    assert_contains "$fixture/conflict.log" init.lua

    use_fixture agent-conflict
    mkdir -p "$HOME/.pi/agent"
    printf 'keep conflicting instructions\n' >"$HOME/.pi/agent/AGENTS.md"
    if run_installer >"$fixture/conflict.log" 2>&1; then
        fail 'agent pre-hook accepted a conflicting regular file'
    fi
    assert_regular "$HOME/.pi/agent/AGENTS.md"
    assert_text "$HOME/.pi/agent/AGENTS.md" 'keep conflicting instructions'
    assert_contains "$fixture/conflict.log" "$HOME/.pi/agent/AGENTS.md"
    assert_contains "$fixture/conflict.log" 'move'
    assert_absent "$HOME/.gitconfig"

    use_fixture parent-conflict
    mkdir -p "$HOME/.pi" "$fixture/parent-target"
    printf 'keep parent target\n' >"$fixture/parent-target/sentinel"
    ln -s "$fixture/parent-target" "$HOME/.pi/agent"
    for action in check apply; do
        if sh "$repo/scripts/agent-links.sh" "$action" >"$fixture/parent-$action.log" 2>&1; then
            fail "agent hook $action accepted a symlinked parent"
        fi
        assert_contains "$fixture/parent-$action.log" "$HOME/.pi/agent"
    done
    if run_installer >"$fixture/conflict.log" 2>&1; then
        fail 'installer accepted a symlinked private parent'
    fi
    assert_eq "$(readlink "$HOME/.pi/agent")" "$fixture/parent-target"
    assert_text "$fixture/parent-target/sentinel" 'keep parent target'
    assert_absent "$fixture/parent-target/skills"
    assert_absent "$fixture/parent-target/AGENTS.md"
    pass '7 regular-file, agent-link, and symlinked-parent conflicts preserve existing state'
)

managed_pruning() (
    use_fixture pruning
    printf '%s\n' '-- disposable managed leaf' >"$repo/home/.config/nvim/lua/smoke-pruned.lua"
    apply
    [[ -L $HOME/.config/nvim/lua/smoke-pruned.lua ]] || fail 'disposable managed leaf was not linked'
    printf '%s\n' '-- target-only neighbor' >"$HOME/.config/nvim/lua/smoke-neighbor.lua"
    rm "$repo/home/.config/nvim/lua/smoke-pruned.lua"
    apply
    assert_absent "$HOME/.config/nvim/lua/smoke-pruned.lua"
    assert_text "$HOME/.config/nvim/lua/smoke-neighbor.lua" '-- target-only neighbor'
    assert_absent "$repo/home/.config/nvim/lua/smoke-neighbor.lua"
    assert_applied
    pass '8 pruning removes recorded obsolete links, not unmanaged neighbors'
)

retired_integrations() (
    use_fixture retired
    apply
    for path in .local/bin/git .local/bin/gpg .config/wezterm .terminfo .zshenv .p10k.zsh .config/zsh .config/fsh; do
        assert_absent "$HOME/$path"
    done
    mkdir -p "$HOME/.config/wezterm" "$HOME/.terminfo" "$HOME/.config/zsh"
    printf 'keep legacy wezterm\n' >"$HOME/.config/wezterm/wezterm.lua"
    printf 'keep legacy terminfo\n' >"$HOME/.terminfo/smoke.txt"
    printf 'keep legacy zshenv\n' >"$HOME/.zshenv"
    printf 'keep legacy zsh config\n' >"$HOME/.config/zsh/smoke.zsh"
    apply
    assert_text "$HOME/.config/wezterm/wezterm.lua" 'keep legacy wezterm'
    assert_text "$HOME/.terminfo/smoke.txt" 'keep legacy terminfo'
    assert_text "$HOME/.zshenv" 'keep legacy zshenv'
    assert_text "$HOME/.config/zsh/smoke.zsh" 'keep legacy zsh config'
    for path in .config/wezterm/wezterm.lua .terminfo/smoke.txt .zshenv .config/zsh/smoke.zsh; do
        assert_absent "$repo/home/$path"
    done
    for path in .local/bin/git .local/bin/gpg .p10k.zsh .config/fsh; do
        assert_absent "$HOME/$path"
    done
    assert_applied
    pass '9 retired integrations stay undeployed and existing legacy files survive'
)

fish_activation() (
    use_fixture fish-activation
    mkdir -p "$HOME/.local/bin" "$HOME/.config/fish/conf.d" "$fixture/outside"
    cp "$shared_bin/mise" "$HOME/.local/bin/mise"
    # Simulate the previous managed hook so real pruning must retire it.
    printf 'set -gx DOTFILES_OLD_ACTIVATION loaded\n' >"$repo/home/.config/fish/conf.d/mise-activate.fish"
    apply
    [[ -L $HOME/.config/fish/conf.d/mise-activate.fish ]] || fail 'legacy hook not recorded'
    rm "$repo/home/.config/fish/conf.d/mise-activate.fish"
    printf 'set -gx DOTFILES_LOCAL_STARTUP preserved\n' >>"$HOME/.config/fish/config.fish"
    apply
    assert_absent "$HOME/.config/fish/conf.d/mise-activate.fish"
    cp "$HOME/.config/fish/config.fish" "$fixture/startup.expected"
    apply
    cmp "$fixture/startup.expected" "$HOME/.config/fish/config.fish"
    assert_applied
    # Native shims activation adds an existing directory. The tools phase normally
    # creates it; configuration-only fixtures deliberately install no tools.
    mkdir -p "$MISE_DATA_DIR/shims"
    # Read the deployed global fragment, not inherited project environment.
    unset MISE_GLOBAL_CONFIG_FILE
    cd "$fixture/outside"
    PATH=/usr/bin:/bin "$fish_bin" --interactive --command '
        test "$MISE_SHELL" = fish; or exit 1
        functions -q mise; or exit 1
        functions -q __mise_env_eval; or exit 1
        test (command -s mise) = "$HOME/.local/bin/mise"; or exit 1
        test "$EDITOR" = nvim; or exit 1
        test "$VISUAL" = nvim; or exit 1
        test "$DOTFILES_LOCAL_STARTUP" = preserved; or exit 1
        set -q DOTFILES_OLD_ACTIVATION; and exit 1
        mise --version >/dev/null; or exit 1
    '
    PATH=/usr/bin:/bin "$fish_bin" --command '
        functions -q mise; and exit 1
        functions -q __mise_env_eval; and exit 1
        contains -- "$MISE_DATA_DIR/shims" $PATH; or exit 1
        test (command -s mise) = "$HOME/.local/bin/mise"; or exit 1
        test "$DOTFILES_LOCAL_STARTUP" = preserved; or exit 1
        set -q DOTFILES_OLD_ACTIVATION; and exit 1
        mise --version >/dev/null; or exit 1
    '
    pass '10 native Fish interactive activation/noninteractive shims, global editors, legacy pruning and local startup preservation'
)

# Application scenarios share this fixture engine, but use native system packages
# and real plugin/tool installers rather than the configuration-only PATH.
app_fixture() {
    use_fixture "$1"
    printf '[env]\nDOTFILES_SMOKE_SENTINEL = "unchanged"\n' >"$MISE_CONFIG_DIR/config.toml"
    cp "$MISE_CONFIG_DIR/config.toml" "$fixture/global.expected"
}

assert_config_isolated() {
    mise -C "$repo" trust "$repo/mise.toml"
    mise -C "$repo" config ls --json >"$fixture/configs.json"
    assert_contains "$fixture/configs.json" "$repo/mise.toml"
    while IFS= read -r path; do
        case "$path" in "$fixture"/*) ;; *) fail "config outside fixture: $path" ;; esac
    done < <(sed -n 's/.*"path": *"\([^"]*\)".*/\1/p' "$fixture/configs.json")
}

app_exec() { mise -C "$repo" exec -- "$@"; }

source_snapshot() (
    cd "$repo"
    find home -type f -exec shasum {} \; | LC_ALL=C sort
)

plugin_heads() {
    find "$XDG_DATA_HOME/nvim/lazy" "$HOME/.config/tmux/plugins" "$XDG_DATA_HOME/dotfiles/fisher" \
        -name .git -type d -prune -print | LC_ALL=C sort |
    while IFS= read -r path; do
        printf '%s %s\n' "$(git -C "${path%/.git}" rev-parse HEAD)" "${path%/.git}"
    done
}

account_shell() {
    if [[ $platform == macos ]]; then
        dscl . -read "/Users/$(id -un)" UserShell
    else
        getent passwd "$(id -u)" | cut -d: -f7
    fi
}

apps() (
    original_shell=$(account_shell)
    app_fixture apps-preview
    # Bootstrap the shared test binary before reading native config/status.
    curl -fsSL https://mise.run -o "$TMPDIR/mise-installer"
    MISE_VERSION=v2026.11.8 MISE_INSTALL_PATH="$shared_bin/mise" sh "$TMPDIR/mise-installer"
    assert_config_isolated
    run_installer --dry-run >"$fixture/preview.log" 2>&1 || { cat "$fixture/preview.log"; fail 'full preview'; }
    for needle in fisher.git tpm.git lazy.nvim.git bootstrap-fish.sh bootstrap-tmux.sh \
        'bootstrap-nvim.lua plugins' 'bootstrap-nvim.lua tools'; do
        assert_contains "$fixture/preview.log" "$needle"
    done
    assert_contains "$fixture/preview.log" '0.12.6'
    assert_contains "$fixture/preview.log" 'login shell'
    if [[ $platform == macos ]]; then
        for key in KeyRepeat InitialKeyRepeat ApplePressAndHoldEnabled AppleShowAllFiles ShowPathbar; do
            assert_contains "$fixture/preview.log" "$key"
        done
    fi
    for path in .config/nvim .config/fish .config/tmux .pi .omp .ssh .local/share/dotfiles/fisher \
        .local/share/nvim/lazy .local/share/mise/installs; do
        assert_absent "$HOME/$path"
    done
    assert_absent "$MISE_STATE_DIR/vars.toml"
    cmp "$fixture/global.expected" "$MISE_CONFIG_DIR/config.toml"
    pass 'apps 1 full native preview has no application side effects'

    app_fixture apps-full
    assert_config_isolated
    apply
    assert_applied
    mise -C "$repo" bootstrap packages status --missing
    mise -C "$repo" bootstrap repos status --missing
    mise -C "$repo" ls --current --offline --json >"$fixture/tools.json"
    if grep -E '"(missing|installed)": *(true|false)' "$fixture/tools.json" | grep -E '"missing": *true|"installed": *false'; then
        fail 'declared tools are not installed'
    fi
    cmp "$fixture/global.expected" "$MISE_CONFIG_DIR/config.toml"
    assert_eq "$(git -C "$XDG_DATA_HOME/dotfiles/fisher" rev-parse HEAD)" a04308be92daa6cfecdbb0ca58b1e8508664cff2
    assert_eq "$(git -C "$HOME/.config/tmux/plugins/tpm" rev-parse HEAD)" e261deb1b47614eed3400089ce7197dc68acc4eb
    lazy_ref=$(app_exec node -p "require(process.argv[1])['lazy.nvim'].commit" "$repo/home/.config/nvim/lazy-lock.json")
    assert_eq "$(git -C "$XDG_DATA_HOME/nvim/lazy/lazy.nvim" rev-parse HEAD)" "$lazy_ref"
    app_exec fish --command '
        test (string join " " $tide_left_prompt_items) = "os pwd vcs newline character"; or exit 1
        for f in fisher tide _tide_item_git _tide_item_vcs
            functions -q $f; or exit 1
        end
        diff "$HOME/.config/fish/fish_plugins" (fisher list | psub); or exit 1
    '
    # Exercise the renderer that Fish's asynchronous prompt worker calls.
    # Its final exit status can be zero even after an unknown-item error.
    app_exec fish --interactive --command '
        source "$HOME/.config/fish/functions/fish_prompt.fish"; or exit 1
        set -g _tide_status 0
        set -g _tide_pipestatus 0
        set -g CMD_DURATION 0
        _tide_2_line_prompt
    ' >"$fixture/prompt.out" 2>"$fixture/prompt.err" || {
        cat "$fixture/prompt.err"; fail "Tide prompt rendering failed";
    }
    [[ ! -s $fixture/prompt.err ]] || { cat "$fixture/prompt.err"; fail 'Tide prompt emitted errors'; }
    assert_contains "$fixture/prompt.out" '@PWD@'
    if grep -Ei 'configure.*tide|tide.*configure.*now' "$fixture/install.log"; then fail 'Tide opened a wizard'; fi
    assert_regular "$HOME/.config/tmux/plugins/tmux-which-key/plugin/init.tmux"
    # Fresh real processes repeat all locked-head, executable and parser readiness
    # assertions in the application installer, not just receipt/file existence.
    app_exec nvim --headless -u NONE -l "$repo/scripts/bootstrap-nvim.lua" plugins
    app_exec nvim --headless -u NONE -l "$repo/scripts/bootstrap-nvim.lua" tools
    pass 'apps 2-3 complete unattended native install and real application readiness'

    mkdir -p "$fixture/outside"
    for command in 'nvim --version' 'tmux -V' 'node --version' 'python3 --version' \
        'jj --version' 'rg --version' 'fd --version'; do
        read -r -a argv <<<"$command"
        mise -C "$fixture/outside" which "${argv[0]}" >"$fixture/which"
        assert_contains "$fixture/which" "$MISE_DATA_DIR/installs/"
        mise -C "$fixture/outside" exec -- "${argv[@]}" >"$fixture/version"
        [[ -s $fixture/version ]] || fail "no version outside checkout: $command"
    done
    pass 'apps 4 global fragment selects installed binaries outside checkout'

    source_snapshot >"$fixture/source.expected"
    cp "$HOME/.config/nvim/lazy-lock.json" "$fixture/lock.expected"
    plugin_heads >"$fixture/heads.expected"
    mkdir -p "$HOME/.pi/agent/sessions"
    printf 'fixture auth\n' >"$HOME/.pi/agent/auth.json"
    printf 'fixture session\n' >"$HOME/.pi/agent/sessions/smoke.txt"
    printf '# unmanaged\n' >"$HOME/.config/fish/functions/smoke-generated.fish"
    printf '%s\n' '-- unmanaged' >"$HOME/.config/nvim/lua/smoke-unmanaged.lua"
    control_dir=$(mktemp -d /tmp/dotfiles-control.XXXXXX)
    control_socket="$control_dir/tmux.sock"
    trap 'app_exec tmux -S "$control_socket" kill-session -t dotfiles-control 2>/dev/null || true; rm -rf "$control_dir"' EXIT
    app_exec tmux -S "$control_socket" -f /dev/null new-session -d -s dotfiles-control /bin/sh
    app_exec tmux -S "$control_socket" set-option -g @smoke-sentinel untouched
    control_pid=$(app_exec tmux -S "$control_socket" display-message -p '#{pid}')
    control_id=$(app_exec tmux -S "$control_socket" display-message -p -t dotfiles-control '#{session_id}')
    TMUX="$control_socket,$control_pid,0" apply
    assert_eq "$(app_exec tmux -S "$control_socket" display-message -p '#{pid}')" "$control_pid"
    assert_eq "$(app_exec tmux -S "$control_socket" display-message -p -t dotfiles-control '#{session_id}')" "$control_id"
    assert_eq "$(app_exec tmux -S "$control_socket" show-option -gv @smoke-sentinel)" untouched
    app_exec tmux -S "$control_socket" kill-session -t dotfiles-control
    rm -rf "$control_dir"
    trap - EXIT
    source_snapshot >"$fixture/source.actual"
    cmp "$fixture/source.expected" "$fixture/source.actual"
    cmp "$fixture/lock.expected" "$HOME/.config/nvim/lazy-lock.json"
    plugin_heads >"$fixture/heads.actual"
    cmp "$fixture/heads.expected" "$fixture/heads.actual"
    assert_text "$HOME/.pi/agent/auth.json" 'fixture auth'
    assert_text "$HOME/.pi/agent/sessions/smoke.txt" 'fixture session'
    assert_text "$HOME/.config/fish/functions/smoke-generated.fish" '# unmanaged'
    assert_text "$HOME/.config/nvim/lua/smoke-unmanaged.lua" '-- unmanaged'
    pass 'apps 5-6 repeat preserves sources/runtime/plugin revisions and inherited tmux control server'

    # A failed real download must preserve the desired manifest and stop the task.
    cp "$repo/home/.config/fish/fish_plugins" "$fixture/plugins.expected"
    sed 's/ilancosman\/tide@.*/ilancosman\/tide@0000000000000000000000000000000000000000/' \
        "$fixture/plugins.expected" >"$repo/home/.config/fish/fish_plugins"
    run_installer --only files,dotfiles,mise-shell-activate >"$fixture/invalid-deploy.log" 2>&1
    cp "$HOME/.config/fish/fish_plugins" "$fixture/invalid.expected"
    if mise -C "$repo" bootstrap --only task --yes >"$fixture/failed-fetch.log" 2>&1; then
        fail 'invalid Tide revision succeeded'
    fi
    cmp "$fixture/invalid.expected" "$HOME/.config/fish/fish_plugins"
    cmp "$fixture/invalid.expected" "$repo/home/.config/fish/fish_plugins"
    source_snapshot | grep -v ' home/.config/fish/fish_plugins$' >"$fixture/source.failed"
    grep -v ' home/.config/fish/fish_plugins$' "$fixture/source.expected" >"$fixture/source.without-manifest"
    cmp "$fixture/source.without-manifest" "$fixture/source.failed"
    if grep -F bootstrap-tmux.sh "$fixture/failed-fetch.log"; then fail 'task continued after Fisher failure'; fi
    cp "$fixture/plugins.expected" "$repo/home/.config/fish/fish_plugins"
    run_installer --only files,dotfiles,mise-shell-activate >"$fixture/recover-deploy.log" 2>&1
    mise -C "$repo" bootstrap --only task --yes >"$fixture/recover.log" 2>&1 || { cat "$fixture/recover.log"; fail 'Fisher recovery'; }
    source_snapshot >"$fixture/source.actual"
    cmp "$fixture/source.expected" "$fixture/source.actual"

    plugin="$HOME/.config/tmux/plugins/tmux-sensible"
    original_origin=$(git -C "$plugin" remote get-url origin)
    git -C "$plugin" remote set-url origin https://example.invalid/wrong.git
    if app_exec bash "$repo/scripts/bootstrap-tmux.sh" >"$fixture/plugin-conflict.log" 2>&1; then fail 'wrong-origin plugin accepted'; fi
    assert_eq "$(git -C "$plugin" remote get-url origin)" https://example.invalid/wrong.git
    git -C "$plugin" remote set-url origin "$original_origin"
    yaml="$HOME/.config/tmux/plugins/tmux-which-key/config.yaml"
    cp "$yaml" "$fixture/yaml.expected"
    printf 'menu: [invalid\n' >"$yaml"
    if app_exec bash "$repo/scripts/bootstrap-tmux.sh" >"$fixture/yaml-conflict.log" 2>&1; then fail 'invalid menu YAML accepted'; fi
    assert_text "$yaml" 'menu: [invalid'
    cp "$fixture/yaml.expected" "$yaml"
    pass 'apps 7-8 real Fisher fetch failure/recovery, plugin origin and YAML conflicts'

    # Dedicated Fish fixtures require only the native repos and deployed config;
    # use the Fish supplied by the preceding full native package phase.
    for seed in identical conflicting; do
        app_fixture "apps-fisher-$seed"
        run_installer --only repos,files,dotfiles >"$fixture/deploy.log" 2>&1 || { cat "$fixture/deploy.log"; fail 'seed deployment'; }
        mkdir -p "$HOME/.config/fish/functions"
        if [[ $seed == identical ]]; then
            cp "$XDG_DATA_HOME/dotfiles/fisher/functions/fisher.fish" "$HOME/.config/fish/functions/fisher.fish"
            bash "$repo/scripts/bootstrap-fish.sh" "$XDG_DATA_HOME/dotfiles/fisher"
        else
            printf '# preserve unowned Fisher\n' >"$HOME/.config/fish/functions/fisher.fish"
            if bash "$repo/scripts/bootstrap-fish.sh" "$XDG_DATA_HOME/dotfiles/fisher" >"$fixture/conflict.log" 2>&1; then fail 'unowned Fisher conflict accepted'; fi
            assert_text "$HOME/.config/fish/functions/fisher.fish" '# preserve unowned Fisher'
        fi
    done
    for conflict in directory origin; do
        app_fixture "apps-repo-$conflict"
        path="$HOME/.config/tmux/plugins/tpm"
        mkdir -p "$path"
        printf 'keep native repo conflict\n' >"$path/sentinel"
        if [[ $conflict == origin ]]; then
            git -C "$path" init
            git -C "$path" remote add origin https://example.invalid/wrong.git
        fi
        if run_installer --only repos >"$fixture/conflict.log" 2>&1; then fail "native repo accepted $conflict conflict"; fi
        assert_text "$path/sentinel" 'keep native repo conflict'
        if [[ $conflict == origin ]]; then
            assert_eq "$(git -C "$path" remote get-url origin)" https://example.invalid/wrong.git
        fi
    done
    pass 'apps 7-8 identical Fisher seed migration and preserved unowned/native repository conflicts'
    assert_eq "$(account_shell)" "$original_shell" 'login account unchanged by application fixtures'
)

if [[ $mode == apps ]]; then
    apps
else
    fresh_and_local_state
    dry_run
    identity_overrides
    safe_conflicts
    managed_pruning
    retired_integrations
    fish_activation
fi
printf 'All isolated %s bootstrap scenarios passed (%s).\n' "$mode" "$platform"
