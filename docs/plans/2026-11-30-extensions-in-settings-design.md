# Storing Extensions in the Settings Folder

## Goal

Store user-installed extensions in `Welcome/settings/extensions/<user>/<repo>` in the built Ladder app, making installed extensions easy to discover and inspect right alongside `startup.md` and `settings.md`, while keeping Ladder's bundled libraries (`UI.jl`, `Buffer.jl`, `Ladder`, etc.) tucked away in `Application Support/Ladder/source`.

Running Ladder from source continues to use `~/.kip/repos` so development repositories stay out of Ladder's git tree.

## Architecture

### 1. Kip fallback repository search path (`Kip/src/Kip.jl`)

Add a read-only fallback search list so `Kip.repos` can point solely to user extensions while bundled sources live separately:

- Add `global fallback_repos::Vector{String}`, initialized to `String[]` in `Kip.__init__()`.
- Add `findrepo(user, repo)` which checks `joinpath(repos, user, repo)` first, then each directory in `fallback_repos`, returning the first existing directory or `nothing`.
- Add `hasrepo(user, repo) = findrepo(user, repo) !== nothing`.
- Update `getrepo(user, repo)` to open a repository at `findrepo(user, repo)` if present (as `LibGit2.GitRepo`, falling back to `FrozenRepo`), and otherwise clone from GitHub into `joinpath(repos, user, repo)`.
- Update `dir(spec)` to resolve via `findrepo`, and key `checkouts` by `(LibGit2.path(repo), tag)` so checkouts from `repos` and `fallback_repos` stay distinct.
- `Kip.update()` and `Kip.link()` continue operating only on `Kip.repos`.

### 2. Built-app unpack and migration (`app/app.jl`, `app/extensions.jl`)

- Put the pure migration logic (`migrate_extensions!(source, extensions)`) in a small testable helper (e.g. `app/extensions.jl` or directly in `window/` / `app/`) so unit tests can exercise it without loading the whole `app/app.jl` build script.
- In `app/app.jl`'s `unpack(dir)`:
  - Keep bundled sources unpacked into `source = joinpath(dir, "source")`.
  - Create `extensions = joinpath(welcome, "settings", "extensions")` via `mkpath(extensions)` so the folder is always visible in `Welcome/settings`.
  - Run `migrate_extensions!(source, extensions)` on every launch (fast scan of `source/<user>/<repo>`):
    - Any entry that is a symlink (`islink`) or a git clone (`isdir(joinpath(entry, ".git"))`) is moved to `extensions/<user>/<repo>` if the destination does not already exist (`!ispath(dest) && !islink(dest)`).
    - Plain unpacked bundled directories (no `.git`, not a symlink) remain in `source/`.
    - Empty `<user>` directories left behind in `source/` are removed.
  - Configure Kip:
    ```julia
    setglobal!(Kip, :repos, extensions)
    setglobal!(Kip, :fallback_repos, [source])
    setglobal!(Kip, :refs, joinpath(dir, "refs"))
    ```
  - Keep `Kip.modules` and `SOURCE_FILES` mapped to `realpath(source)` for bundled libraries; `Kip.getrepo` resolves them via `fallback_repos` without cloning.

### 3. Sandbox and file-block repo checks (`code/guard.jl`, `code/sum_functions.jl`)

- Update `use_action` in `code/guard.jl` to check `Kip.hasrepo(user, repo)` (with fallback to `isdir(joinpath(Kip.repos, user, repo))` if `hasrepo` isn't defined).
- Update `here` in `code/sum_functions.jl` to check `Kip.repos` and `Kip.fallback_repos`.
- `window/update.jl` (`Update.extensions()`) already reads `Kip.repos`, so automatic updates and status reporting automatically target `Welcome/settings/extensions/`.
- `app/ext_cache.jl` resolves extensions through `Kip.getrepo`/`Kip.checkout`, so precompiled `.lad` caches continue working unchanged.

### 4. Documentation (`pages/settings/settings.md`)

Mention in the Updates section of `pages/settings/settings.md` that installed extensions live in the `extensions` folder inside settings so you can inspect them.

### 5. `Install Extension` command and `startup.md` toggles (`window/startup_page.jl`, `shared.jl`)

- **Palette command:** `install_extension!(e, ext::ExtensionChoice)` registered via `add_command!`.
  - Built-in suggestions in the palette: `Mail.lad`, `Media.lad`, `X.lad`, `Centient.lad` (showing `"installed"` in the sidenote when already present in `Kip.repos`).
  - Accepts any typed/pasted GitHub repository address (`user/repo`, `github.com/user/repo`, `https://github.com/user/repo`, with optional `.git` or trailing `/`).
- **Async clone & immediate activation:**
  - If the repo isn't yet in `Kip.repos`, clones it on a background thread while showing a brief status bubble under the top bar.
  - On thread 1, loads the module via `Kip.require`, calls `start(Ladder)` if defined for `(Module,)`, flushes staged icons/commands, and refreshes open windows.
  - On clone/load failure, surfaces an error toast without modifying `startup.md`.
- **Markdown checkbox toggle in `startup.md`:**
  - Adds (or re-checks) a clickable Markdown to-do link under `## Extensions` in `startup.md`:
    ```markdown
    ## Extensions

    - [x] [Mail](extensions/jkroso/Mail.lad)
    ```
  - Clicking the box toggles `- [x]` / `- [ ]` to enable or disable the extension on startup; ⌘-clicking the link opens the extension folder to inspect it.
  - `run_startup!` and `start_startup_async!` load every checked (`- [x]`) extension under `## Extensions` (with active-folder prioritization and `.lad` precompile cache support) alongside any existing `julia` blocks.

## Testing

1. **Kip tests:** Verify `fallback_repos`, `findrepo`, `hasrepo`, `getrepo` (user repo shadows fallback, fallback resolves without cloning, missing repo clones into `Kip.repos`), and `checkout` cache keys.
2. **Ladder tests:**
   - `migrate_extensions!` moves git clones and symlinks, leaves plain bundled directories behind, removes empty owner directories, and does not overwrite an existing destination.
   - `guard.jl` (`use_action`) and `sum_functions.jl` (`here`) recognize repositories in `Kip.fallback_repos`.
   - `Update.clones` / `Update.extensions` work with `Kip.repos` pointed at `extensions/`.
   - `app/app.jl` `unpack` wires `Kip.repos` to `Welcome/settings/extensions` and `Kip.fallback_repos` to `[source]`.
   - `ExtensionChoice` parsing, `add_startup_extension!` toggle insertion/re-enabling, `startup_extensions` checked/unchecked execution in `run_startup!` and `start_startup_async!`, and `install_extension!` end-to-end (sync + async + error handling).
