# AGENTS.md

Guidance for coding agents working in this repository.

## Repository and deployment

- This is a mise-managed Unix dotfiles checkout; confirm root `mise.toml` and `home/` before working.
- Literal paths under `home/` map to `$HOME`. Root `mise.toml` owns deployment exceptions and permissions.
- `./install.sh` is the local deployment/update entrypoint; `./install.sh --dry-run` previews it. Preview may install mise or record trust, but must not deploy targets or prompt-save identity.
- Live-home deployment requires explicit user authorization. First cutover needs separate backups of conflicting chezmoi regular files; matching contents do not make them safe to replace. Never implicitly force: force makes no durable backup.
- Fresh deployment uses the complete native bootstrap lifecycle via `./install.sh` or `mise bootstrap --prune-dotfiles`: packages, repos, dotfiles, Fish activation/macOS preferences, Fish login shell, tools, application task. Configuration-only deployment is `./install.sh --only files,dotfiles,mise-shell-activate`; `./install.sh --skip user,macos-defaults` excludes account/preference changes, and `mise bootstrap --only task` reruns apps after native provisioning/deployment.
- Remote bootstrap uses `mise bootstrap --from <repository-url> --from-dir <persistent-checkout> --prune-dotfiles`; keep the checkout available for symlinks. Add `--prompt-vars` only deliberately. Global/project declarations merge; unrelated missing global tools may be installed by full bootstrap. Never replace global mise config.

## Source ownership and inspection

- Most deployed leaves are symlinks: editing them already edits source. Do not capture them as if they were independent copies.
- Pi/omp preferences, Neovim's lockfile, and Fish's `fish_plugins` are copies. Inspect intentional destination changes before `mise -C "$repo" dot add --group home <target>`. Never capture whole runtime trees.
- Git/JJ identity targets are rendered templates; edit their `.tera` sources instead of capturing rendered output.
- Copy/template apply overwrites target edits. Preserve those edits before authorized deployment.
- For “what changed?”, report both scoped `mise -C "$repo" dot status <target>` / `dot diff <target>` and source VCS inspection. Native status alone cannot show edits made through source-backed links.
- Prefer Jujutsu: `jj status`, `jj diff`, `jj log -n 12`, `jj op log -n 8`. Use scoped Git status/diff when explicitly requested. Keep changes atomic; never overwrite unrelated user changes.
- Identity uses native vars: `mise -C "$repo" vars git_name='Your Name' git_email='you@example.invalid'`. Defaults work unattended; local mise override files remain untracked.

## Literal mappings and privacy

- `home/.config/nvim/init.lua` -> `~/.config/nvim/init.lua` (symlink).
- Fish `config.fish` has a prepended local-bin PATH line from `[dotfiles]` and a native `[bootstrap.mise_shell_activate] fish = "auto"` block; preserve other content. Pruning retires the old `conf.d/mise-activate.fish` link.
- `home/.pi/agent/settings.json` -> `~/.pi/agent/settings.json` (copy, `0600`).
- `home/.omp/agent/config.yml` -> `~/.omp/agent/config.yml` (copy, `0600`).
- `home/.gitconfig.tera` -> `~/.gitconfig`; `home/.config/jj/config.toml.tera` -> `~/.config/jj/config.toml` (templates).
- `.pi`, `.pi/agent`, `.omp/agent`, and `.ssh` must remain real `0700` directories. Preserve SSH contents and never capture keys. Do not model privacy with filename prefixes.
- Pi/omp `skills` and `AGENTS.md` links contain literal `../../.config/agents/skills` and `../../.config/agents/AGENTS.md`; they resolve within the live home and may dangle. Preserve shared instruction sources; do not invent placeholders or replace regular-file conflicts.
- Keep `home/.config/nvim/.neoconf.json` inactive. Managed-only pruning preserves unrelated target files.
- Never commit `auth.json`, sessions, package caches, tokens, credentials, generated plugins, manager checkouts, Fish universal variables, or other runtime state.

## Managed applications

- `home/.config/nvim/`: Neovim.
- `home/.config/fish/`: Fish/Tide/Fisher; Fish is the only managed interactive shell. Native activation is interactive, with shims for scripts; do not add a second hook. Bootstrap owns pinned plugin installation, with no shell-startup downloader.
- `home/.config/tmux/`: tmux.
- `home/.config/agents/`, `home/.pi/agent/`, `home/.omp/agent/`: shared skills/instructions and agent preferences.
- Git/JJ configuration and other literal files under `home/`.
- Windows, WSL-specific wrappers, WezTerm, Zsh, and fsh are retired. Do not redeploy them or remove existing live-home legacy files.
- The shared mise tool/environment fragment deploys globally without replacing `config.toml`; it sets `EDITOR`/`VISUAL` to `nvim`. Native packages need a supported provider/root-or-sudo; macOS needs CLT. Do not install full Xcode, GUI apps, fonts, authentication, or services.
- Bootstrap scripts restore locked editor plugins, provision Mason/parsers, and use only a private tmux server for plugin/menu setup. No live reload, plugin cleanup/update, or source lock writes. Hooks/task rerun whenever their phases run; failed application changes are not fully transactional.
- Native `[bootstrap.user] login_shell = "fish"` may update `/etc/shells` and run `chsh`, requiring authentication; `--yes` does not bypass it. Existing shells stay running. The user phase precedes tools/task and is not rolled back if later setup fails.
- Native `[bootstrap.settings.macos]` manages only the declared keyboard/Finder preferences. Never restart apps automatically or apply preferences on the operator's account without authorization. HOME/XDG changes do not safely isolate macOS preferences.

## tmux reloads

- Reload with `tmux source-file ~/.config/tmux/tmux.conf` only when authorized.
- Never use `tmux kill-server` unless explicitly requested; explain full-restart session loss first.

## CI and PR expectations

- CI runs `bash tests/bootstrap.sh dotfiles` and `bash tests/bootstrap.sh apps` in separate disposable Linux/native macOS fixtures. Real full application installs must use `--skip user,macos-defaults`: HOME/XDG isolation does not safely isolate login-account state or macOS preferences. Verify account mutations only in disposable containers, never the operator's account or hosted runner account.
- Keep unattended installation supported. Config-only checks do not install/start applications; full checks exercise real applications and network dependencies. Do not apply the full lifecycle to live home without renewed authorization.
- Create feature branches from `master`; keep changes focused and small. Use `gh pr create` when requested; repair quoting with `gh pr edit --body-file <file>` if needed.
- Before finishing, ensure no secrets were introduced, mappings/permissions match `mise.toml`, and report actual scoped checks and notable behavior changes. Do not claim a live cutover or macOS proof from Linux-only verification.
