# dotfiles

Unix dotfiles managed by [mise](https://mise.jdx.dev/) (supported baseline: **2026.11.8**), with this checkout as the source of truth. Supports macOS and ordinary Linux; Fish is the only managed interactive shell. No Windows, WSL-specific wrappers, WezTerm, or Zsh deployment remains.

## Install and update

From a persistent checkout:

```sh
./install.sh --dry-run
./install.sh
```

The installer locates mise or installs the pinned baseline, rejects older versions, trusts only this repository's `mise.toml`, and runs the complete native bootstrap lifecycle with managed-only dotfile pruning: packages → repositories → dotfiles → Fish activation/macOS preferences → login shell → tools → application task. Noninteractive runs use default identity without prompting; interactive real runs prompt for identity. Preview may install mise and record trust, but does not deploy targets, change the login account/preferences, install application dependencies, execute the task, or save prompted identity.

```sh
./install.sh --only files,dotfiles,mise-shell-activate  # configuration only
./install.sh --skip user,macos-defaults                # no account/preference changes
mise bootstrap --only task                            # rerun apps after provisioning
```

Full setup requires a supported native package provider and root/sudo access for missing packages; macOS also requires Apple Command Line Tools (`xcode-select --install`). The automated macOS target is Apple Silicon. No alternate package manager, full Xcode, GUI apps, fonts, authentication setup, or services are installed. Tide v6.2.1 requires Fish >=4.0; upgrade an older installed Fish through your native provider before rerunning.

`[bootstrap.user] login_shell = "fish"` makes Fish the account's default login shell. Mise resolves a stable native executable after package installation, registers it in `/etc/shells` if necessary, then runs `chsh` only when the account differs. Sudo/chsh can request authentication even with `--yes`; unattended runs require the corresponding permissions. Existing shells are not replaced—start a new login session afterward. Native bootstrap changes the login shell before tools/application setup; a later failure does not undo it.

To inspect or apply only this setting after Fish is installed:

```sh
mise bootstrap user status
mise bootstrap user apply --dry-run
mise bootstrap user apply
```

The shared `home/.config/mise/conf.d/dotfiles-tools.toml` fragment is included by the project and linked globally, making Neovim, tmux, Tree-sitter CLI, JJ, ripgrep, fd, Node and Python available outside the checkout. It also sets `EDITOR=nvim` and `VISUAL=nvim` through mise activation/exec. It does not replace your global `config.toml`; normal mise overrides still apply. Full bootstrap merges global/project declarations, so unrelated missing global tools may also be installed.

The bootstrap task installs pinned Fisher/Tide, missing TPM plugins on a private tmux socket, locked Neovim plugins, Mason tools and all declared Tree-sitter parsers. Xcode-specific tooling is conditional on working full Xcode. It never reloads live tmux sessions, cleans plugins, or updates source lockfiles. Task/hooks run on every selected phase; repeat runs preserve unmanaged runtime state. Fisher failures restore the desired manifest, not all partially changed runtime files. Native `--upgrade` does not update these arbitrary plugin commands.

Fish bootstrap checks every configured Tide prompt item, including Bun, against the pinned release. Application smoke coverage also renders the two-line prompt and rejects rendering errors rather than checking plugin installation alone.

## Workstation defaults

- Native `[bootstrap.mise_shell_activate] fish = "auto"` manages only its marked block in `~/.config/fish/config.fish`: full activation interactively, shims for scripts. A prepended native dotfile line puts `~/.local/bin` on PATH first, including first installs via mise.run. Other startup content is preserved; remove any manually added activation outside the block to avoid running it twice. Managed pruning retires the old `conf.d/mise-activate.fish` link.
- macOS native `[bootstrap.settings.macos]` sets keyboard repeat to `2`, initial delay to `15`, disables press-and-hold accents, and enables Finder's hidden files/path bar. Other platforms skip these declarations. No apps are automatically restarted; reopen affected apps or log in again to see all changes. Removing a preference declaration does not undo its stored value.
- `~/.ssh` is a real `0700` directory. Existing contents are preserved; keys, SSH configuration, agents, and authentication are not managed.

Inspect or apply these phases independently:

```sh
mise bootstrap mise-shell-activate status
mise bootstrap macos defaults apply --dry-run
mise bootstrap macos defaults apply
```

Configuration-only installs include Fish activation but exclude macOS preferences and login-shell changes. To update activation safely, use the complete configuration-only command above so dotfile edits and obsolete-hook pruning run together; do not run the activation phase alone when migrating from the previous hook.

**Do not perform a live-home cutover without explicit authorization.** First separately back up conflicting regular files left by chezmoi and move them aside deliberately. Matching contents still conflict with symlink deployment. The installer never adds `--force-dotfiles`; force is destructive and makes no durable backup. Copy/template apply overwrites destination edits, so inspect and capture intentional changes first.

For remote bootstrap, supply your repository URL and a persistent checkout location:

```sh
mise bootstrap --from <repository-url> --from-dir <persistent-checkout> --prune-dotfiles
```

Add `--prompt-vars` only when desired. Keep that checkout available: deployed symlinks depend on it. Do not use history adoption or replace the user's global mise configuration.

## Deployment model and migration notes

`home/` now uses literal destination-relative names, not chezmoi modifiers. `mise.toml` declares deployment:

- Most leaves are symlinks; application directories remain real so runtime additions stay outside the checkout.
- Git and JJ identities are rendered from `.gitconfig.tera` and `.config/jj/config.toml.tera`. Edit templates in source; never capture rendered targets. Git's `secure-transport` backend is macOS-only.
- Pi/omp preferences, Neovim's `lazy-lock.json`, and Fish's `fish_plugins` are authoritative source-to-target copies. Preferences are `0600`; `.pi`, `.pi/agent`, `.omp/agent`, and `.ssh` are real `0700` directories.
- Four agent links point literally to `../../.config/agents/skills` or `../../.config/agents/AGENTS.md` from the Pi/omp agent directories. They resolve within the destination home, permit missing referents, and reject non-symlink conflicts. Do not replace the shared instructions with a placeholder.
- `.config/nvim/.neoconf.json` stays inactive. Templates and retired chezmoi control files are not deployed as literal files. Runtime files, credentials, sessions, caches, and local overrides are not capture inputs.
- Managed-only pruning removes recorded obsolete managed leaves, not unmanaged files. Retired integrations already present in a home are left alone.
- Fish activation uses native bootstrap blocks, not a custom `conf.d` hook. Plugin installation is explicit in the bootstrap task, never downloaded during shell startup.

Identity defaults are `nvonbulow` / `nick@nvonbulow.com`. Set native overrides from the checkout:

```sh
mise -C "$repo" vars git_name='Your Name' git_email='you@example.invalid'
```

Normal mise overrides also work; `mise.local.toml` and `mise.*.local.toml` stay untracked. No host chezmoi identity is imported.

## Editing and inspection

Editing a deployed symlink edits its source immediately. For a copied target, inspect its contents and then explicitly capture only that target:

```sh
mise -C "$repo" dot add --group home <target>
```

Never capture secrets or whole runtime directories. Before an authorized deployment, inspect scoped native state and source VCS changes:

```sh
mise -C "$repo" dot status <target>
mise -C "$repo" dot diff <target>
# In the checkout:
jj status
jj diff
```

Use Git status/diff instead when explicitly requested. Source VCS shows linked-target edits that native deployment status may already consider applied. Configuration-only deployment needs `files,dotfiles,mise-shell-activate`, not just `mise dot apply`.

CI runs `bash tests/bootstrap.sh dotfiles` for deployment, conflicts, privacy, pruning, identity and real interactive/noninteractive Fish startup, plus `bash tests/bootstrap.sh apps` for the real package/repository/tool/plugin lifecycle. Both use disposable Linux and native macOS homes/checkouts, never the operator's home. Application fixtures preview the login-shell/preferences phases but use `--skip user,macos-defaults` for real full installs and assert the account's shell stays unchanged: changing HOME does not safely isolate `/etc/shells`, the login account, or macOS preferences. Real login-shell mutation is verified only in a disposable container. Generated plugin files, manager checkouts, universal variables and caches are runtime state, not capture inputs.

Current local verification: all ten configuration scenarios pass on native macOS, including real Fish startup and old-hook migration; all eight application scenarios pass in a disposable Linux arm64 container. The pinned mise macOS dry-run recognizes all five declared keyboard/Finder preferences; preference writes and UI effects were not applied on the operator's account.

Fish setup uses an empty temporary startup tree linked to the real universal-variable store: `fish --no-config` disables persistence and user-function loading, so it cannot install persistent Fisher/Tide state. Short temporary paths also work around pinned Fisher/LuaSnip build quoting limitations without changing managed sources at runtime. The existing Neovim navigator spec now has an explicit lock entry; bootstrap continues to reject unlocked plugins.

## License

MIT