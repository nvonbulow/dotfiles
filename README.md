# dotfiles

Unix dotfiles managed by [mise](https://mise.jdx.dev/) (supported baseline: **2026.11.8**), with this checkout as the source of truth. Supports macOS and ordinary Linux; Fish is the only managed interactive shell. No Windows, WSL-specific wrappers, WezTerm, or Zsh deployment remains.

## Install and update

From a persistent checkout:

```sh
./install.sh --dry-run
./install.sh
```

The installer locates mise or installs the pinned baseline, rejects older versions, trusts only this repository's `mise.toml`, and runs the complete native bootstrap lifecycle with managed-only dotfile pruning: packages → repositories → dotfiles → login shell → tools → application task. Noninteractive runs use default identity without prompting; interactive real runs prompt for identity. Preview may install mise and record trust, but does not deploy targets, change the login account, install application dependencies, execute the task, or save prompted identity.

```sh
./install.sh --only files,dotfiles  # configuration only
./install.sh --skip user           # provision without changing the login shell
mise bootstrap --only task        # rerun apps after native provisioning/deployment
```

Full setup requires a supported native package provider and root/sudo access for missing packages; macOS also requires Apple Command Line Tools (`xcode-select --install`). The automated macOS target is Apple Silicon. No alternate package manager, full Xcode, GUI apps, fonts, authentication setup, or services are installed. Tide v6.2.1 requires Fish >=4.0; upgrade an older installed Fish through your native provider before rerunning.

`[bootstrap.user] login_shell = "fish"` makes Fish the account's default login shell. Mise resolves a stable native executable after package installation, registers it in `/etc/shells` if necessary, then runs `chsh` only when the account differs. Sudo/chsh can request authentication even with `--yes`; unattended runs require the corresponding permissions. Existing shells are not replaced—start a new login session afterward. Native bootstrap changes the login shell before tools/application setup; a later failure does not undo it.

To inspect or apply only this setting after Fish is installed:

```sh
mise bootstrap user status
mise bootstrap user apply --dry-run
mise bootstrap user apply
```

The tools-only `home/.config/mise/conf.d/dotfiles-tools.toml` is included by the project and linked globally, making Neovim, tmux, Tree-sitter CLI, JJ, ripgrep, fd, Node and Python available outside the checkout. It does not replace your global `config.toml`; normal mise overrides still apply. Full bootstrap merges global/project declarations, so unrelated missing global tools may also be installed.

The bootstrap task installs pinned Fisher/Tide, missing TPM plugins on a private tmux socket, locked Neovim plugins, Mason tools and all declared Tree-sitter parsers. Xcode-specific tooling is conditional on working full Xcode. It never reloads live tmux sessions, cleans plugins, or updates source lockfiles. Task/hooks run on every selected phase; repeat runs preserve unmanaged runtime state. Fisher failures restore the desired manifest, not all partially changed runtime files. Native `--upgrade` does not update these arbitrary plugin commands.

Fish bootstrap checks every configured Tide prompt item, including Bun, against the pinned release. Application smoke coverage also renders the two-line prompt and rejects rendering errors rather than checking plugin installation alone.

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
- Pi/omp preferences, Neovim's `lazy-lock.json`, and Fish's `fish_plugins` are authoritative source-to-target copies. Preferences are `0600`; `.pi`, `.pi/agent`, and `.omp/agent` are real `0700` directories.
- Four agent links point literally to `../../.config/agents/skills` or `../../.config/agents/AGENTS.md` from the Pi/omp agent directories. They resolve within the destination home, permit missing referents, and reject non-symlink conflicts. Do not replace the shared instructions with a placeholder.
- `.config/nvim/.neoconf.json` stays inactive. Templates and retired chezmoi control files are not deployed as literal files. Runtime files, credentials, sessions, caches, and local overrides are not capture inputs.
- Managed-only pruning removes recorded obsolete managed leaves, not unmanaged files. Retired integrations already present in a home are left alone.
- Fish's `conf.d/mise-activate.fish` activates mise only interactively. Plugin installation is explicit in the bootstrap task, never downloaded during shell startup.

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

Use Git status/diff instead when explicitly requested. Source VCS shows linked-target edits that native deployment status may already consider applied. Configuration-only deployment needs both `files,dotfiles` phases, not just `mise dot apply`.

CI runs `bash tests/bootstrap.sh dotfiles` for deployment, conflicts, privacy, pruning, identity and controlled Fish activation, plus `bash tests/bootstrap.sh apps` for the real package/repository/tool/plugin lifecycle. Both use disposable Linux and native macOS homes/checkouts, never the operator's home. Application fixtures preview the login-shell phase but use `--skip user` for real full installs and assert the account's shell stays unchanged: changing HOME does not isolate `/etc/shells` or the login account. Real login-shell mutation is verified only in a disposable container. Generated plugin files, manager checkouts, universal variables and caches are runtime state, not capture inputs.

Verified locally on Linux arm64: all ten configuration scenarios and all eight application lifecycle scenarios pass, including fresh preview/install, global tool selection, repeat preservation, inherited tmux isolation and real fetch/conflict recovery. Native macOS coverage is configured in CI but has not been run for this change. No full bootstrap was applied to the operator's live home.

Fish setup uses an empty temporary startup tree linked to the real universal-variable store: `fish --no-config` disables persistence and user-function loading, so it cannot install persistent Fisher/Tide state. Short temporary paths also work around pinned Fisher/LuaSnip build quoting limitations without changing managed sources at runtime. The existing Neovim navigator spec now has an explicit lock entry; bootstrap continues to reject unlocked plugins.

## License

MIT