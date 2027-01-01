# The startup page, which is yours from the start, and the commands that a page's own code makes

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" epoch padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of popup! close_popup! redraw_in! Bubble
@use "github.com/jkroso/URI.jl/FS" => FS
@use "../markdown" words
@use "../code/guard" => Guard
@use "../base" exports...
@use "../additions" exports...
@use "../code/code_names" exports...
@use "../blocks/file_blocks" exports...
@use "./toasts" exports...
@use "./commands" exports...
@use "./update" => Update
@use "./store" => Store
@use "../agent/for_agents" on_main
@use "../app/env" => AppEnv

export STARTUP, STARTUP_FOLDER, STARTUP_TASK, STARTUP_BUILDING, STARTUP_PENDING, page_commands, startup_text,
       startup_tick!, startup_stanzas, match_startup_stanza, startup_extensions,
       startup_cache_code, add_startup_extension!, ExtensionChoice, KNOWN_EXTENSIONS,
       install_extension!, install_tick!, finish_installed!, INSTALL_TASK, INSTALL_CLONE, extension_news!,
       extension_choices, sign_in_to_store!, store_code!, sign_out_of_store!, AFTER_SIGN_IN, BUYING, BUY_POLL, BUY_WAIT, KEYRING_ASKS,
       INSTALL_QUEUE

# --- the startup page ------------------------------------------------------------------
#
# Ladder has one page that's yours from the start: the startup page. It does
# two things.
#
#   - It's the page that shows the first time you open Ladder, and when
#     Ladder can't open where you were when you last quit it: see "where
#     Ladder opens". So it's the place for links to your pages and a list of
#     what's to do.
#   - Each time Ladder starts, it runs the Julia code of the page: each
#     `julia` block, from the top, in one module. Julia does the same with
#     its startup.jl. So the page is where you load code that adds to Ladder,
#     and it can say in words what each piece of code is for.
#
# The code has what a Julia file that Kip loads has, like `@use`, and one name
# more: `Ladder`, which is this module. Code that adds to Ladder calls
# Ladder's own functions and adds to its tables, as Ladder's own files do.
# There's no other layer between the two. The part before this one has the
# tables for what Ladder does at its own times.
#
# The page is `startup.md`, in the folder of the pages of the settings, since
# it's where you set what Ladder is. The Settings page has a link to it. The
# first time Ladder starts, it writes the page, with links to the welcome page
# and to the settings. From then on the page is yours, and Ladder never writes
# to it: it isn't one of the pages that a newer Ladder brings, and git leaves
# it out of Ladder's own repository. Only the command Keep This Change adds to
# it, when you run it: see "ask for a change to a thing".
#
# Code that fails stops the code after it, and Ladder opens all the same. The
# window then says which line of the page failed, in a toast that stays until
# you close it: see "toasts".

"A folder for the startup page that isn't the folder of the settings. A test names a folder of its own here."
const STARTUP_FOLDER = Ref("")

"The page that Ladder opens when no file is named and it has no place to open from the last time (see `take_place!`), and whose Julia code it runs when it starts"
startup_page() = isempty(STARTUP_FOLDER[]) ? settings_page("startup.md") : joinpath(STARTUP_FOLDER[], "startup.md")

"What the startup page says the first time, before you change it. Its links go from the folder of the settings."
startup_text() = """
  # Home

  Ladder opens this page the first time it starts, and when the place where you last were is gone. The page is yours, so change it as you like.

  - [Welcome](../welcome.md) shows what Ladder can do.
  - [Settings](settings.md) has the colours, the font and the keys. $(key_tip("⌘,")) opens it too.

  ## Code that runs when Ladder starts

  Each time Ladder starts, it runs the Julia code on this page, from the top. Code here can add to Ladder: the name `Ladder` is Ladder itself. The block below does nothing yet.

  ```julia
  # @use "github.com/you/something" => Something
  # Something.start(Ladder)
  ```
  """

"Write the startup page, if there's none. It gives the page's path."
startup_page!() = begin
  path = startup_page()
  if !isfile(path)
    mkpath(dirname(path))
    write(path, startup_text())
  end
  path
end

"What failed in the code of the startup page when Ladder started, or \"\", and when Ladder started"
const STARTUP = Ref(("", 0.0))
const STARTUP_TASK = Ref{Any}(nothing)
const STARTUP_PENDING = Ref{Any}(nothing)

"The task that loaded the startup page, kept from when it hands the page over until it has built the extensions' caches too"
const STARTUP_BUILDING = Ref{Any}(nothing)
const STARTUP_READY_TO_FLUSH = Threads.Atomic{Bool}(false)
const STARTUP_PARTIAL_FLUSH = Threads.Atomic{Bool}(false)
const STARTUP_BG_LOCK = ReentrantLock()
const STARTUP_BG_RESULT = Ref(("", 0.0))

const USE_LAD_LINE = r"^\s*@use\s+\"[^\"]*[/\\]([A-Za-z0-9_]+)\.lad\"\s*=>\s*([A-Za-z_][A-Za-z0-9_]*)\s*(?:#.*)?$"
const GITHUB_SPEC = r"^(?:https?://)?github\.com/([\w\-.]+)/([\w\-.]+?)(?:\.git)?(?:@([^/]+))?(?:/.*)?$"
const START_LAD_LINE = r"^\s*([A-Za-z_][A-Za-z0-9_]*)\.start\s*\("
const EXTENSIONS_HEADING = r"^##\s+Extensions\s*$"i
const CHECKED_ITEM = r"^\s*[-*]\s+\[[xX]\]\s+(.+)$"
const ANY_TODO_ITEM = r"^\s*[-*]\s+\[[ xX]\]\s+(.+)$"

"Short display name for an extension repository like `Mail.lad` -> `Mail`."
extension_name(repo::AbstractString) = replace(String(repo), r"\.(?:lad|jl)$"i => "")

"Valid Julia identifier derived from an extension name."
extension_alias(name::AbstractString) = begin
  clean = replace(String(name), r"[^A-Za-z0-9_]" => "_")
  isempty(clean) && return "Ext"
  occursin(r"^[0-9]", clean) ? "_" * clean : clean
end

"Parse a GitHub repository reference (`user/repo`, `github.com/user/repo`, or `https://github.com/user/repo`) into `(user, repo)`, or `nothing`."
parse_github_repo(text::AbstractString) = begin
  m = match(r"^(?:(?:https?://)?github\.com/)?([\w\-.]+)/([\w\-.]+?)(?:\.git)?/?$", strip(text))
  m === nothing ? nothing : (String(m[1]), String(m[2]))
end

"Extract the link target or first token from the text of a Markdown checklist item."
extension_item_target(rest::AbstractString) = begin
  m = match(r"\[([^\]]+)\]\(([^)]+)\)", rest)
  m !== nothing && return strip(String(m[2]))
  tok = first(split(strip(rest)))
  strip(String(tok), ('`',))
end

"Resolve a toggle link target from `startup.md` (in `base_dir`) into `(name, alias, spec)`, or `nothing`."
extension_spec(target::AbstractString, base_dir::AbstractString) = begin
  s = strip(target)
  isempty(s) && return nothing
  if (m = match(r"^(?:https?://)?(github\.com/([\w\-.]+)/([\w\-.]+?))(?:\.git)?/?$", s)) !== nothing
    name = extension_name(m[3])
    return (name=name, alias=extension_alias(name), spec="github.com/$(m[2])/$(m[3])")
  end
  if (m = match(r"^(?:\./)?extensions/([\w\-.]+)/([\w\-.]+?)/?$", s)) !== nothing
    name = extension_name(m[2])
    return (name=name, alias=extension_alias(name), spec="github.com/$(m[1])/$(m[2])")
  end
  full = startswith(s, "~/") ? homedir() * s[2:end] : normpath(joinpath(base_dir, s))
  repos_root = normpath(Kip.repos)
  if inside_path(full, repos_root)
    parts = splitpath(relative(full, repos_root))
    if length(parts) >= 2
      name = extension_name(parts[2])
      return (name=name, alias=extension_alias(name), spec="github.com/$(parts[1])/$(parts[2])")
    end
  end
  if isdir(full) || isfile(full)
    name = extension_name(basename(full))
    return (name=name, alias=extension_alias(name), spec=full)
  end
  nothing
end

"""
Return the enabled (`- [x]`) extensions listed under `## Extensions` in `path`.
Unchecked (`- [ ]`) entries are skipped so toggling a checkbox enables or
disables an extension on startup without deleting it.
"""
startup_extensions(path::AbstractString) = begin
  out = NamedTuple{(:name, :alias, :spec, :line),Tuple{String,String,String,Int}}[]
  isfile(path) || return out
  base_dir = dirname(path)
  in_section = false
  for (i, raw) in enumerate(eachline(path))
    s = strip(raw)
    if occursin(EXTENSIONS_HEADING, s)
      in_section = true
      continue
    elseif in_section && startswith(s, '#')
      in_section = false
      continue
    end
    in_section || continue
    m = match(CHECKED_ITEM, raw)
    m === nothing && continue
    info = extension_spec(extension_item_target(m[1]), base_dir)
    info === nothing && continue
    push!(out, (name=info.name, alias=info.alias, spec=info.spec, line=i))
  end
  out
end

"Synthetic `@use` lines covering both `julia` blocks and checked `## Extensions` toggles, for `.lad` cache preloading/building."
startup_cache_code(path::AbstractString) = begin
  parts = String[]
  for ext in startup_extensions(path)
    startswith(ext.spec, "github.com/") && push!(parts, "@use \"$(ext.spec)\" => $(ext.alias)")
  end
  for (_, code) in page_code(path)
    push!(parts, code)
  end
  join(parts, "\n")
end

pkg_lock() = isdefined(Kip, :PKG_LOCK) ? Kip.PKG_LOCK : AppEnv.EXT_PKG_LOCK

"Directory on disk for an extension `spec` (GitHub repo or local path relative to `base_dir`), or `nothing`."
extension_dir(spec::AbstractString, base_dir::AbstractString; allow_clone::Bool=false) = begin
  s = strip(spec)
  isempty(s) && return nothing
  if (m = match(GITHUB_SPEC, s)) !== nothing
    user, reponame = String(m[1]), String(m[2])
    tag = m[3] === nothing ? nothing : String(m[3])
    local_dir = isdefined(Kip, :findrepo) ? Kip.findrepo(user, reponame) : joinpath(Kip.repos, user, reponame)
    if local_dir === nothing || !isdir(local_dir)
      allow_clone || return nothing
      repo = Base.invokelatest(Kip.getrepo, user, reponame)
      dir = try
        tag === nothing ? Kip.LibGit2.path(repo) : Base.invokelatest(Kip.checkout, repo, user, reponame, tag)
      finally
        repo isa Kip.LibGit2.GitRepo && close(repo)
      end
      return isdir(dir) ? dir : nothing
    end
    if tag !== nothing
      repo = try
        Kip.LibGit2.GitRepo(local_dir)
      catch
        Kip.FrozenRepo(local_dir)
      end
      dir = try
        Base.invokelatest(Kip.checkout, repo, user, reponame, tag)
      finally
        repo isa Kip.LibGit2.GitRepo && close(repo)
      end
      return isdir(dir) ? dir : nothing
    end
    return local_dir
  end
  p = startswith(s, "~/") ? homedir() * s[2:end] : isabspath(s) ? String(s) : normpath(joinpath(base_dir, s))
  isdir(p) ? p : isfile(p) ? dirname(p) : nothing
end

"True when `dir` has an extension `Project.toml` with at least one unsatisfied dependency."
needs_dep_sync(dir::AbstractString) = begin
  info = AppEnv.read_ext_project(dir)
  info !== nothing && any(((name, uuid),) -> !AppEnv.dep_satisfied(name, uuid), info.deps)
end

"Install any missing Julia packages declared in an extension's `Project.toml` into Ladder's user environment."
sync_extension_deps!(spec::AbstractString, base_dir::AbstractString; on_status=nothing, allow_clone::Bool=false) = begin
  dir = extension_dir(spec, base_dir; allow_clone)
  dir === nothing && return false
  user_env = if isempty(Kip.initial_pwd)
    active = Base.active_project()
    active === nothing && return false
    dirname(active)
  else
    Kip.initial_pwd
  end
  AppEnv.ensure_ext_deps!(dir; user_env, pkg_lock=pkg_lock(), on_status)
end

"Normalize a `@use` string argument to a `.lad` spec (preserving any `@tag` on GitHub specs), or `nothing`."
lad_spec(spec::AbstractString) = begin
  s = strip(spec)
  isempty(s) && return nothing
  if (m = match(GITHUB_SPEC, s)) !== nothing
    user, reponame, tag = String(m[1]), String(m[2]), m[3]
    endswith(lowercase(reponame), ".lad") || return nothing
    return tag === nothing ? "github.com/$user/$reponame" : "github.com/$user/$reponame@$(String(tag))"
  end
  m = match(r"^(.*\.lad)(?:[/\\].*)?$"i, s)
  m === nothing ? nothing : String(m[1])
end

"Collect unique `.lad` specs from `@use` macro calls in `code` via AST walk."
extract_lad_specs(code::AbstractString) = begin
  specs = String[]
  seen = Set{String}()
  ast = try
    Meta.parseall(String(code); filename="startup.md")
  catch
    return specs
  end
  walk(ex) = begin
    ex isa Expr || return
    if ex.head == :macrocall && !isempty(ex.args) && ex.args[1] == Symbol("@use")
      args = [a for a in ex.args[2:end] if !(a isa LineNumberNode)]
      isempty(args) && return
      first_arg = args[1]
      raw = (first_arg isa Expr && first_arg.head == :call && first_arg.args[1] == :(=>) && length(first_arg.args) == 3) ?
        first_arg.args[2] : first_arg
      if raw isa Expr && raw.head == :... && !isempty(raw.args)
        raw = raw.args[1]
      end
      if raw isa AbstractString
        s = lad_spec(raw)
        if s !== nothing && !(s in seen)
          push!(seen, s)
          push!(specs, s)
        end
      end
      return
    end
    for a in ex.args
      walk(a)
    end
  end
  walk(ast)
  specs
end

"Sync `Project.toml` dependencies for any `.lad` extensions `@use`'d in `code`."
sync_code_ext_deps!(code::AbstractString, base_dir::AbstractString; on_status=nothing, allow_clone::Bool=true) = begin
  synced = false
  for spec in extract_lad_specs(code)
    sync_extension_deps!(spec, base_dir; on_status, allow_clone) && (synced = true)
  end
  synced
end

"Sync `Project.toml` dependencies for any `.lad` extensions referenced in `julia` blocks of `path`."
sync_page_ext_deps!(path::AbstractString) = begin
  base_dir = dirname(path)
  for (_, code) in page_code(path)
    sync_code_ext_deps!(code, base_dir)
  end
  nothing
end

"Load and start one toggle-enabled extension from `startup.md` in module `m`."
run_startup_extension!(m::Module, path::AbstractString, ext) = begin
  try
    sync_extension_deps!(ext.spec, dirname(path); allow_clone=true)
    mod = Base.invokelatest(Kip.require, ext.spec, dirname(path))
    alias = Symbol(ext.alias)
    isdefined(m, alias) || Core.eval(m, :(const $alias = $mod))
    if Base.invokelatest(isdefined, mod, :start)
      fn = Base.invokelatest(getglobal, mod, :start)
      if Base.invokelatest(hasmethod, fn, Tuple{Module})
        Base.invokelatest(fn, Guard.LADDER[])
      end
    end
    mod
  catch err
    error("Line $(ext.line) of $(basename(path)): $(trouble(err))")
  end
end

"""
Split a startup page whose `julia` blocks are purely independent `@use "…/<Name>.lad" => Alias`
plus `Alias.start(…)` stanzas into `(name, alias, line, code)` tuples.
Returns `nothing` if the page contains any other top-level code so custom scripts never reorder.
"""
startup_stanzas(path::AbstractString) = begin
  blocks = page_code(path)
  isempty(blocks) && return nothing
  stanzas = NamedTuple{(:name, :alias, :line, :lines),Tuple{String,String,Int,Vector{String}}}[]
  for (start_line, code) in blocks
    for (i, raw) in enumerate(split(code, '\n'))
      s = strip(raw)
      (isempty(s) || startswith(s, '#')) && continue
      if (m = match(USE_LAD_LINE, raw)) !== nothing
        push!(stanzas, (name=String(m[1]), alias=String(m[2]), line=start_line + i - 1, lines=String[String(raw)]))
      elseif !isempty(stanzas) && (m = match(START_LAD_LINE, raw)) !== nothing && String(m[1]) == stanzas[end].alias
        ex = Meta.parse(raw; raise=false)
        (ex isa Expr && ex.head == :incomplete) && return nothing
        push!(stanzas[end].lines, String(raw))
      else
        return nothing
      end
    end
  end
  isempty(stanzas) ? nothing : [(name=s.name, alias=s.alias, line=s.line, code=join(s.lines, "\n")) for s in stanzas]
end

"Index of the extension stanza matching the active folder/file path (e.g. ~/Mail, ~/Centient, ~/web/x.com), or `nothing`."
match_startup_stanza(stanzas, active::AbstractString) = begin
  (isempty(active) || stanzas === nothing || isempty(stanzas)) && return nothing
  parts = [lowercase(p) for p in split(active, ('/', '\\', '\n'); keepempty=false)]
  isempty(parts) && return nothing
  findfirst(stanzas) do s
    n = lowercase(s.name)
    any(p -> p == n || startswith(p, n * "."), parts)
  end
end

precompile_startup_hooks!() = begin
  for tbl in (EACH_FRAME, BAR_PARTS, PAGE_TITLES)
    for fn in values(tbl)
      try Base.invokelatest(precompile, fn, (Editor,)) catch end
    end
  end
  # The palette asks each command's `works_here` as it opens. An extension adds its own methods with `@eval`
  # as it starts, so no cache holds them, and the palette's first opening compiled them: about 0.15 s with 15 extensions.
  for name in (try collect(keys(COMMANDS)) catch; Symbol[] end)
    try Base.invokelatest(precompile, works_here, (Editor, Val{name})) catch end
  end
  nothing
end

run_startup_stanza!(m::Module, path::AbstractString, stanza) = begin
  try
    sync_code_ext_deps!(stanza.code, dirname(path))
    Base.invokelatest(run_in, m, "\n"^(stanza.line - 1) * stanza.code, path)
  catch err
    error("Line $(err isa LoadError ? err.line : stanza.line) of $(basename(path)): $(trouble(err))")
  end
end

"""
A new module for the code of the startup page, or of a folder's page, at
`path`. It has what a Julia file that Kip loads has, like `@use`, and the
name `Ladder`, which is this module. Its name is the page's path.
"""
code_module(path::AbstractString) = begin
  m = Module(page_module_name(path))
  Core.eval(m, :(const Kip = $Kip))
  Core.eval(m, :(using .Kip))
  # From Julia 1.14 a new module has its own eval and include, and defining them again is an error
  isdefined(m, :eval) || Core.eval(m, :(eval(x) = Core.eval($m, x)))
  isdefined(m, :include) || Core.eval(m, :(include(file) = Base.include($m, file)))
  Core.eval(m, :(const Ladder = $(Guard.LADDER[])))
  m
end

"""
A new module for the code of the startup page, or of a folder's page, at
`path`, for Ladder to run the page in now. It's the page's module from now on,
so code that you run on the page in a window runs where Ladder ran it: what
the startup page loaded, like `Mail`, is there.
"""
code_module!(path::AbstractString) = (PAGE_MODULES[page_key(path)] = code_module(path))

"True when Ladder runs the code of the page at `path` itself: the startup page, and a folder's page"
ladder_runs(path::AbstractString) = basename(path) == FOLDER_PAGE || page_key(path) == page_key(startup_page())

"""
Run the code of the startup page: each checked extension under `## Extensions`,
then each of its `julia` blocks, from the top, in one module, which this gives.
In that module `Ladder` is this module. Code that fails stops what follows it,
and `STARTUP[]` then says what failed.
"""
run_startup!(path=startup_page()) = begin
  m = code_module!(path)
  STARTUP[] = try
    if isfile(path)
      preload = EXT_CACHE_PRELOAD[]
      preload === nothing || try Base.invokelatest(preload, startup_cache_code(path)) catch end
      for ext in startup_extensions(path)
        run_startup_extension!(m, path, ext)
      end
      app_step!(LEARNED_LOAD, startup_cache_code(path))
      sync_page_ext_deps!(path)
      Base.invokelatest(run_page!, m, path)
    end
    ("", time())
  catch err
    (trouble(err), time())
  end
  # A window says so with a toast, which stays until it's closed: the code runs before the first window opens
  words = STARTUP[][1]
  isempty(words) ? untoast!(:startup) : toast!(:startup, "The startup page stopped", words)
  m
end

"Run a callback of the built app, like `LEARN`, with the startup page's `code`. It only makes the app faster, so nothing depends on it."
app_step!(step::Ref, code::AbstractString) = begin
  f = step[]
  f === nothing || isempty(code) || try Base.invokelatest(f, code) catch end
  nothing
end

"""
Run the startup page on a background worker thread so the window opens at once,
precompiling any newly registered `EACH_FRAME`, `BAR_PARTS` and `PAGE_TITLES`
callbacks on that worker thread before handing off to thread 1.
When `active` matches one of the `.lad` extensions in `startup.md`, that extension
runs first and flushes immediately before the remaining extensions load.
When `defer=true`, queues the worker thread to launch on the frame after the
window's first frame paints so background package/extension loading cannot race
Frame 1 method dispatch.
Falls back to synchronous `run_startup!` when running with fewer than 2 default threads.
"""
start_startup_async!(path=startup_page(); active::AbstractString="", defer::Bool=false) = begin
  (isfile(path) && Threads.nthreads(:default) >= 2) || return run_startup!(path)
  if defer
    STARTUP_PENDING[] = (String(path), String(active))
    return nothing
  end
  # Create the startup module and snapshot built-in bar keys on thread 1 before spawning
  m = code_module!(path)
  sizehint!(FS.kinds, 128)
  STARTUP_BUILTIN_BAR_KEYS[] = Set{Symbol}(keys(BAR_PARTS))
  STARTUP_READY_TO_FLUSH[] = false
  STARTUP_PARTIAL_FLUSH[] = false
  STARTUP_LOADING[] = true
  exts = startup_extensions(path)
  ext_first = match_startup_stanza(exts, active)
  stanzas = startup_stanzas(path)
  first_idx = match_startup_stanza(stanzas, active)
  ordered = if first_idx !== nothing && length(stanzas) > 1
    [stanzas[first_idx]; stanzas[1:first_idx-1]; stanzas[first_idx+1:end]]
  else
    nothing
  end
  # When it's time, Ladder gets the extensions' new code from GitHub before it loads them: see "the extensions' updates"
  updater = Update.extensions()
  looking = Update.opening!(updater)
  STARTUP_TASK[] = Threads.@spawn run_startup_bg!(String(path), ordered, updater, looking, ext_first, exts, m)
  m
end

run_startup_bg!(path::String, ordered, updater, looking, ext_first, exts, m::Module) = begin
  Update.opened!(updater, looking)
  if !isempty(updater.moved)
    wake = STARTUP_WAKE[]
    wake == C_NULL || ccall(wake, Cvoid, ())
  end
  preload = EXT_CACHE_PRELOAD[]
  all_code = try startup_cache_code(path) catch; "" end
  result = try
    if ext_first !== nothing && (length(exts) > 1 || !isempty(page_code(path)))
      ordered_exts = [exts[ext_first]; exts[1:ext_first-1]; exts[ext_first+1:end]]
      preload === nothing || try Base.invokelatest(preload, "@use \"$(ordered_exts[1].spec)\"") catch end
      run_startup_extension!(m, path, ordered_exts[1])
      precompile_startup_hooks!()
      wake = STARTUP_WAKE[]
      if wake != C_NULL
        STARTUP_PARTIAL_FLUSH[] = true
        ccall(wake, Cvoid, ())
        t0 = time()
        while STARTUP_PARTIAL_FLUSH[] && time() - t0 < 0.1
          sleep(0.002)
        end
      end
      for ext in @view ordered_exts[2:end]
        preload === nothing || try Base.invokelatest(preload, "@use \"$(ext.spec)\"") catch end
        run_startup_extension!(m, path, ext)
      end
      sync_page_ext_deps!(path)
      Base.invokelatest(run_page!, m, path)
    elseif isempty(exts) && ordered !== nothing
      # Run the active folder's extension first and let thread 1 refresh before loading the rest
      preload === nothing || try Base.invokelatest(preload, ordered[1].code) catch end
      run_startup_stanza!(m, path, ordered[1])
      precompile_startup_hooks!()
      wake = STARTUP_WAKE[]
      if wake != C_NULL
        STARTUP_PARTIAL_FLUSH[] = true
        ccall(wake, Cvoid, ())
        # Briefly wait for thread 1 to flush and refresh without racing FS.kinds
        t0 = time()
        while STARTUP_PARTIAL_FLUSH[] && time() - t0 < 0.1
          sleep(0.002)
        end
      end
      for stanza in @view ordered[2:end]
        preload === nothing || try Base.invokelatest(preload, stanza.code) catch end
        run_startup_stanza!(m, path, stanza)
      end
    else
      preload === nothing || try Base.invokelatest(preload, all_code) catch end
      for ext in exts
        run_startup_extension!(m, path, ext)
      end
      sync_page_ext_deps!(path)
      Base.invokelatest(run_page!, m, path)
    end
    ("", time())
  catch err
    (trouble(err), time())
  end
  # The code that earlier runs had to compile, before the window shows what the extensions draw
  isempty(result[1]) && app_step!(LEARNED_LOAD, all_code)
  # Precompile newly registered hooks off the UI thread so frame handoff doesn't stall
  precompile_startup_hooks!()
  @lock STARTUP_BG_LOCK (STARTUP_BG_RESULT[] = result)
  STARTUP_PARTIAL_FLUSH[] = false
  STARTUP_READY_TO_FLUSH[] = true
  STARTUP_LOADING[] = false
  wake = STARTUP_WAKE[]
  wake == C_NULL || ccall(wake, Cvoid, ())
  # Build any missing `.lad` extension caches in the background after startup handoff is complete
  builder = EXT_CACHE_BUILD[]
  if isempty(result[1]) && builder !== nothing && !isempty(all_code)
    try Base.invokelatest(builder, all_code) catch end
  end
  isempty(result[1]) && app_step!(LEARN, all_code)
  nothing
end

# --- installing extensions ---------------------------------------------------------------
#
# Install Extension clones an extension from GitHub, or from the store when
# you bought it (see "the store" below), into `Kip.repos` (which is
# `Welcome/settings/extensions/` in the built app), loads and starts it right
# away, and adds a checked toggle under `## Extensions` in `startup.md` pointing
# to the extension's folder. Unchecking the box in `startup.md` disables it on
# the next launch without deleting it, and ⌘-clicking the link opens its folder.

"""
An extension repository that Install Extension can install from GitHub.
`name` is what the palette shows, `spec` is `"github.com/user/repo"`, and
`about` is a short description for built-in suggestions. A row for one of
the store's packages has no `spec`: its `package` is the package's id, and
choosing it gets each extension in the package.
"""
struct ExtensionChoice
  name::String
  spec::String
  about::String
  package::String
end
ExtensionChoice(name, spec, about) = ExtensionChoice(name, spec, about, "")

const KNOWN_EXTENSIONS = (
  ExtensionChoice("Mail.lad", "github.com/jkroso/Mail.lad", "email client for ~/Mail"),
  ExtensionChoice("Media.lad", "github.com/jkroso/Media.lad", "films and shows library"),
  ExtensionChoice("X.lad", "github.com/jkroso/X.lad", "viewer for x.com"),
  ExtensionChoice("News.lad", "github.com/jkroso/News.lad", "a newspaper that agents write, with your feeds and podcasts"),
  ExtensionChoice("ArchLang.lad", "github.com/jkroso/ArchLang.lad", "floor plans as code"),
  ExtensionChoice("TSCircuit.lad", "github.com/jkroso/TSCircuit.lad", "circuit boards as code"),
  ExtensionChoice("Geo.lad", "github.com/jkroso/Geo.lad", "GIS maps, contours & surveys"),
  ExtensionChoice("Binary.lad", "github.com/jkroso/Binary.lad", "packet captures, ELF files, WebAssembly and Kaitai specs"),
  ExtensionChoice("Beam.lad", "github.com/jkroso/Beam.lad", "beams, trusses and frames, with their forces and deflection"),
  ExtensionChoice("FEA.lad", "github.com/jkroso/FEA.lad", "the stress in a solid part, from a design, a STEP file or an STL file"),
  ExtensionChoice("Dyad.lad", "github.com/jkroso/Dyad.lad", "physical system schematics & simulation"),
  ExtensionChoice("WireViz.lad", "github.com/jkroso/WireViz.lad", "wire harnesses, pinouts & cut-list BOMs"),
  ExtensionChoice("Wave.lad", "github.com/jkroso/Wave.lad", "digital timing diagrams, VCD/FST waveforms & bus decoding"),
  ExtensionChoice("GCode.lad", "github.com/jkroso/GCode.lad", "3D print & CNC toolpaths, and the cuts of a DXF drawing"),
  ExtensionChoice("DXF.lad", "github.com/jkroso/DXF.lad", "see, change, dimension and print DXF drawings"),
)

"True when the extension repository `spec` (`github.com/user/repo`) is already in `Kip.repos`."
extension_installed(spec::AbstractString) = begin
  pair = parse_github_repo(spec)
  pair === nothing ? false : isdir(joinpath(Kip.repos, pair[1], pair[2]))
end

"""
What the store's listing `l` says it is, short enough for a row's note: its
`about` without the full stop, and with a small first letter, as the notes
of `KNOWN_EXTENSIONS` are written
"""
listing_about(l) = begin
  about = rstrip(isempty(l.about) ? l.title : l.about, '.')
  length(about) > 1 && islowercase(about[nextind(about, 1)]) ? lowercasefirst(about) : String(about)
end

"""
The extensions that Install Extension lists: the store's packages, the ones
that Ladder knows, then each other one that the store has on sale. It starts
a look at the store's catalogue, at most once in ten minutes, so the rows can
change once it ends.
"""
extension_choices() = begin
  Store.refresh!()
  out = ExtensionChoice[package_choice(p) for p in Store.packages()]
  append!(out, KNOWN_EXTENSIONS)
  for l in Store.catalogue()
    any(c -> lowercase(c.spec) == lowercase(l.spec), out) && continue
    push!(out, ExtensionChoice(l.name, l.spec, listing_about(l)))
  end
  out
end

"The title of the extension `id` (`owner/repo`), as the store's catalogue gives it"
extension_title(id) = (l = Store.listing("github.com/$id"); l === nothing || isempty(l.title) ? extension_name(last(split(id, '/'))) : l.title)

"\"A\", \"A and B\", or \"A, B and C\""
and_list(words) = length(words) < 2 ? join(words) : join(words[1:end-1], ", ") * " and " * words[end]

"The row of Install Extension for the store's package `p`: its name, and the extensions in it"
package_choice(p) = ExtensionChoice("$(p.title) package", "", and_list(extension_title.(p.includes)), p.id)

"The row of Install Extension for the extension `id` (`owner/repo`)"
extension_choice(id) = begin
  spec = "github.com/$id"
  i = findfirst(k -> lowercase(k.spec) == lowercase(spec), KNOWN_EXTENSIONS)
  i === nothing || return KNOWN_EXTENSIONS[i]
  l = Store.listing(spec)
  l === nothing ? ExtensionChoice(String(last(split(id, '/'))), spec, "") : ExtensionChoice(l.name, l.spec, listing_about(l))
end

choices_for(::Type{ExtensionChoice}, e) = extension_choices()
typed_as(::Type{ExtensionChoice}, text) = begin
  pair = parse_github_repo(text)
  pair === nothing && return nothing
  spec = "github.com/$(pair[1])/$(pair[2])"
  i = findfirst(k -> lowercase(k.spec) == lowercase(spec), KNOWN_EXTENSIONS)
  i === nothing || return KNOWN_EXTENSIONS[i]
  l = Store.listing(spec)
  l === nothing || return ExtensionChoice(l.name, l.spec, listing_about(l))
  ExtensionChoice("$(pair[1])/$(pair[2])", spec, "")
end
worded(x::ExtensionChoice) = x.name

"""
What a row of Install Extension says of `x` at its right, after what it is:
installed, owned (bought, and not installed yet), free, or its price. One
that the store doesn't sell comes from GitHub.
"""
sidenote(x::ExtensionChoice) = begin
  isempty(x.package) || return package_note(x)
  l = Store.listing(x.spec)
  state = extension_installed(x.spec) ? "installed" :
          l === nothing ? (isempty(x.about) ? "from GitHub" : "") :
          l.owned ? "owned" : Store.price_words(l.price)
  isempty(x.about) ? state : isempty(state) ? x.about : "$(x.about) · $state"
end

"""
What a package's row says at its right: the extensions in it, then whether
they're all installed, or you own them, or its price. When you have some of
them, its price leaves out their share, and the row says which you have.
"""
package_note(x::ExtensionChoice) = begin
  p = Store.package(x.package)
  p === nothing && return x.about
  paid = [extension_title(id) for id in p.have if (l = Store.listing("github.com/$id"); l !== nothing && l.price > 0)]
  state = p.owned ? (all(id -> extension_installed("github.com/$id"), p.includes) ? "installed" : "owned") :
          p.yours == 0 ? "free for you, as you have the rest" :
          p.yours < p.price && !isempty(paid) ? "$(Store.price_words(p.yours)) for you, as you have $(and_list(paid))" :
          Store.price_words(p.price)
  "$(x.about) · $state"
end

"Link target written in `page` for an installed extension at `Kip.repos/<user>/<repo>`."
extension_link(page::AbstractString, user::AbstractString, repo::AbstractString) = begin
  repo_dir = normpath(joinpath(Kip.repos, user, repo))
  page_dir = normpath(dirname(page))
  if inside_path(repo_dir, page_dir)
    relative(repo_dir, page_dir)
  else
    slashed(tilde(repo_dir))
  end
end

"""
Add (or re-check) a Markdown toggle `- [x] [Name](extensions/user/repo)` under
`## Extensions` in `page` (`startup.md`). Returns the written toggle line.
"""
add_startup_extension!(page::AbstractString, spec::AbstractString) = begin
  pair = parse_github_repo(spec)
  pair === nothing && error("Not a GitHub repository: $spec")
  user, repo = pair
  canon = "github.com/$user/$repo"
  label = extension_name(repo)
  link = extension_link(page, user, repo)
  item = "- [x] [$label]($link)"
  base_dir = dirname(page)
  raw = isfile(page) ? read(page, String) : ""
  lines = isempty(raw) ? String[] : String.(split(chomp(raw), '\n'))
  heading = findfirst(l -> occursin(EXTENSIONS_HEADING, strip(l)), lines)
  if heading !== nothing
    next_h = findnext(l -> startswith(strip(l), '#'), lines, heading + 1)
    stop = next_h === nothing ? length(lines) : next_h - 1
    existing = nothing
    for k in (heading + 1):stop
      m = match(ANY_TODO_ITEM, lines[k])
      m === nothing && continue
      info = extension_spec(extension_item_target(m[1]), base_dir)
      if info !== nothing && lowercase(info.spec) == lowercase(canon)
        existing = k
        break
      end
    end
    if existing !== nothing
      lines[existing] = item
    else
      last_nonblank = findlast(k -> !isempty(strip(lines[k])), heading:stop)
      at = last_nonblank === nothing ? heading : (heading:stop)[last_nonblank]
      if at == heading
        insert!(lines, heading + 1, "")
        insert!(lines, heading + 2, item)
      else
        insert!(lines, at + 1, item)
      end
      # Ensure a blank line remains before the following heading
      if next_h !== nothing
        new_next = findnext(l -> startswith(strip(l), '#'), lines, heading + 1)
        if new_next !== nothing && !isempty(strip(lines[new_next - 1]))
          insert!(lines, new_next, "")
        end
      end
    end
  else
    code_h = findfirst(l -> occursin(r"^##\s+Code that runs when Ladder starts\s*$"i, strip(l)), lines)
    if code_h !== nothing
      block = ["## Extensions", "", item, ""]
      if code_h > 1 && !isempty(strip(lines[code_h - 1]))
        pushfirst!(block, "")
      end
      splice!(lines, code_h:(code_h - 1), block)
    else
      while !isempty(lines) && isempty(strip(lines[end]))
        pop!(lines)
      end
      isempty(lines) || push!(lines, "")
      append!(lines, ["## Extensions", "", item])
    end
  end
  mkpath(dirname(page))
  write(page, join(lines, "\n") * "\n")
  item
end

const INSTALL_TASK = Ref{Any}(nothing)
const INSTALL_CLONE = Ref{Any}(nothing)
const INSTALL_STATUS_LOCK = ReentrantLock()
const INSTALL_STATUS = Ref{Union{Nothing,String}}(nothing)
const INSTALL_READY = Ref{Union{Nothing,ExtensionChoice}}(nothing)

"Finish installing `choice` on thread 1 after its repository is on disk: load, start, and add its toggle to `startup.md`."
finish_install_extension!(choice::ExtensionChoice) = begin
  pair = parse_github_repo(choice.spec)
  pair === nothing && return nothing
  _, repo = pair
  try
    page = startup_page!()
    m = get!(() -> code_module(page), PAGE_MODULES, page_key(page))
    sync_extension_deps!(choice.spec, dirname(page); on_status=name -> news!(:install_extension, "", "Installing packages for $name…", lasts=Inf))
    mod = Base.invokelatest(Kip.require, choice.spec, dirname(page))
    alias = Symbol(extension_alias(extension_name(repo)))
    isdefined(m, alias) || Core.eval(m, :(const $alias = $mod))
    started = false
    if Base.invokelatest(isdefined, mod, :start)
      fn = Base.invokelatest(getglobal, mod, :start)
      if Base.invokelatest(hasmethod, fn, Tuple{Module})
        Base.invokelatest(fn, Guard.LADDER[])
        started = true
      end
    end
    add_startup_extension!(page, choice.spec)
    flush_icons!()
    flush_commands!()
    flush_staged!(BLOCKS)
    refresh_after_startup!()
    x = Update.extensions_updater[]
    x === nothing || Update.look!(x)
    news!(:install_extension, "", started ? "Installed $repo." : "Installed $repo in settings/extensions.")
  catch err
    toast!(:install_extension, "Couldn't install $repo", trouble(err))
  end
  foreach(ed -> redraw_in!(ed, 0), editors)
  nothing
end

"""
Install an extension from GitHub into the settings folder (`settings/extensions`
in the app), add a toggle for it to `startup.md`, and start it right away.
"""
install_extension!(e, extension::ExtensionChoice) = begin
  isempty(extension.package) || return install_package!(e, extension)
  pair = parse_github_repo(extension.spec)
  pair === nothing && error("Not a GitHub repository: $(extension.spec)")
  user, repo = pair
  if INSTALL_TASK[] !== nothing
    news!(:install_busy, "", "Already installing an extension…")
    return nothing
  end
  repo_dir = joinpath(Kip.repos, user, repo)
  already_cloned = isdir(repo_dir)
  if already_cloned && !needs_dep_sync(repo_dir)
    finish_install_extension!(extension)
    return nothing
  end
  # An extension that the store sells from a private repository comes from the store, once you've bought it
  l = already_cloned ? nothing : Store.listing(extension.spec)
  private = l !== nothing && !l.public
  if private && !Store.signed_in()
    AFTER_SIGN_IN[] = extension
    news!(:install_extension, "", "Sign in to the store to install $repo.")
    open_palette!(e, :sign_in_to_store)
    return nothing
  end
  private && !l.owned && return buy!(e, extension, l)
  # The toast stays until the extension is installed, or a toast says why it couldn't be
  @lock INSTALL_STATUS_LOCK (INSTALL_STATUS[] = nothing)
  news!(:install_extension, "", already_cloned ? "Installing packages for $repo…" : "Installing $repo…", lasts=Inf)
  base_dir = dirname(startup_page())
  from_store = (u, r) -> Store.clone(u, r, repo_dir)
  cloner = something(INSTALL_CLONE[], private ? from_store : Kip.getrepo)
  INSTALL_TASK[] = Threads.@spawn begin
    err = try
      already_cloned || Base.invokelatest(cloner, user, repo)
      sync_extension_deps!(extension.spec, base_dir; on_status=name -> begin
        @lock INSTALL_STATUS_LOCK (INSTALL_STATUS[] = "Installing packages for $name…")
        wake = STARTUP_WAKE[]
        wake == C_NULL || ccall(wake, Cvoid, ())
      end)
      nothing
    catch ex
      ex
    end
    wake = STARTUP_WAKE[]
    wake == C_NULL || ccall(wake, Cvoid, ())
    (extension, err)
  end
  redraw_in!(e, 0.1)
  nothing
end
add_command!(install_extension!, title="Install an extension from GitHub or the store into the settings folder, and add its toggle to startup.md")

# --- the store -------------------------------------------------------------------------------
#
# ladder.software sells extensions (see store.jl). Install Extension lists
# them with the ones that Ladder knows, and each row says its price, or that
# you own it. An extension from a private repository comes from the store:
#
#   - While this Mac isn't signed in to the store, Install Extension runs Sign
#     In To Store first, and goes on once you've typed the store's code.
#   - When you haven't bought it, Ladder asks the store for a page to pay on,
#     and opens it in your browser. It then asks the store every few seconds
#     whether the payment has come, for 15 minutes at most, and installs the
#     extension when it has. A free one is yours at once.
#   - When you own it, Ladder clones it from the store, with the store's token.

"The extension to install once you've signed in to the store, or nothing"
const AFTER_SIGN_IN = Ref{Union{Nothing,ExtensionChoice}}(nothing)
"Seconds between two questions to the store about a payment"
const BUY_POLL = Ref(4.0)
"Seconds that Ladder waits for a payment before it stops asking"
const BUY_WAIT = Ref(15 * 60.0)
"""
The payment that Ladder waits for: the extension (`choice`), the store's
`id` for it, the `task` that asks the store, and `stop`, which a newer
purchase sets. Nothing while Ladder waits for none.
"""
const BUYING = Ref{Any}(nothing)

"""
Buy the extension `choice`, which the store's listing `l` sells: open the
page to pay on, and wait for the payment. A free one, or one that's yours
already, installs at once.
"""
buy!(e, choice::ExtensionChoice, l) = begin
  got = Store.checkout(l.id)
  if haskey(got, :owned)
    Store.owns!(l.id)
    return install_extension!(e, choice)
  end
  Base.invokelatest(Store.browser[], got.url)
  news!(:install_extension, "", "Finish paying in your browser. Ladder installs $(l.name) when the payment arrives.", lasts=Inf)
  wait_for_payment!(choice, l.id)
end

"""
Get the store's package that the row `x` stands for. When you don't own it,
Ladder opens the page to pay on, and waits for the payment, as for one
extension. Then it installs each extension in the package that isn't
installed, one after another.
"""
install_package!(e, x::ExtensionChoice) = begin
  p = Store.package(x.package)
  p === nothing && error("The store doesn't sell the $(x.name) any more.")
  if !Store.signed_in()
    AFTER_SIGN_IN[] = x
    news!(:install_extension, "", "Sign in to the store to get the $(x.name).")
    open_palette!(e, :sign_in_to_store)
    return nothing
  end
  p.owned && return install_each!(e, p)
  got = Store.checkout(p.id)
  if haskey(got, :owned)
    Store.owns!(p.id)
    return install_each!(e, Store.package(p.id))
  end
  Base.invokelatest(Store.browser[], got.url)
  news!(:install_extension, "", "Finish paying in your browser. Ladder installs the extensions in the $(x.name) when the payment arrives.", lasts=Inf)
  wait_for_payment!(x, p.id)
end

"The extensions that Ladder installs after the one that it installs now: the rest of a package's"
const INSTALL_QUEUE = ExtensionChoice[]

"Install each extension in the package `p` that isn't installed, one after another"
install_each!(e, p) = begin
  todo = [extension_choice(id) for id in p.includes if !extension_installed("github.com/$id")]
  filter!(x -> !any(q -> q.spec == x.spec, INSTALL_QUEUE), todo)
  if isempty(todo) && isempty(INSTALL_QUEUE)
    news!(:install_extension, "", "Each extension in the $(p.title) package is installed.")
    return nothing
  end
  append!(INSTALL_QUEUE, todo)
  INSTALL_TASK[] === nothing && INSTALL_READY[] === nothing && install_next!(e)
  nothing
end

"Install the next extension that waits in `INSTALL_QUEUE`"
install_next!(e) = begin
  isempty(INSTALL_QUEUE) && return nothing
  x = popfirst!(INSTALL_QUEUE)
  try
    install_extension!(e, x)
  catch err
    toast!(:install_extension, "Couldn't install $(x.name)", trouble(err))
  end
  redraw_in!(e, 0.1)
  nothing
end

"Start a task that asks the store whether the address that's signed in owns `id`, every `BUY_POLL` seconds, for `BUY_WAIT` seconds at most"
wait_for_payment!(choice::ExtensionChoice, id) = begin
  old = BUYING[]
  old === nothing || (old.stop[] = true)
  stop, poll, patience = Ref(false), BUY_POLL[], BUY_WAIT[]
  task = Threads.@spawn begin
    until, paid = time() + patience, false
    while !stop[] && time() < until
      sleep(poll)
      stop[] && break
      got = try Store.me() catch; nothing end
      got !== nothing && id in got.owned && (paid = true; break)
    end
    wake = STARTUP_WAKE[]
    wake == C_NULL || ccall(wake, Cvoid, ())
    paid
  end
  BUYING[] = (choice=choice, id=id, task=task, stop=stop)
  nothing
end

"When the payment that Ladder waits for has come, install its extension. When Ladder stopped waiting, say so."
buy_tick!(e) = begin
  b = BUYING[]
  b === nothing && return
  istaskdone(b.task) || return redraw_in!(e, 2.0)
  BUYING[] = nothing
  paid = try fetch(b.task) catch; false end
  b.stop[] && return
  if !paid
    news!(:install_extension, "Ladder stopped waiting for the payment for $(b.choice.name)",
          "If you paid, run Install Extension again, and Ladder installs it.", lasts=Inf)
    return
  end
  Store.owns!(b.id)
  Store.refresh!(now=true)
  try
    install_extension!(e, b.choice)
  catch err
    toast!(:install_extension, "Couldn't install $(b.choice.name)", trouble(err))
  end
  nothing
end

"""
Sign in to the extension store with your email address. The store emails
you a code, and the palette asks for it next.
"""
sign_in_to_store!(e, email::String) = begin
  address = strip(email)
  occursin(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", address) || error("“$(address)” isn't an email address.")
  Store.send_code(address)
  news!(:store_sign_in, "", "The store emailed a code to $address.", lasts=15)
  open_palette!(e, :store_code)
  nothing
end
add_command!(sign_in_to_store!, title="Sign in to the extension store, to buy extensions and to install the ones you bought")

"Type the 6-digit code that the store emailed you, to finish signing in"
store_code!(e, code::String) = begin
  KEYRING_ASKS[] || return store_opened!(e, Store.verify(code))
  news!(:store_sign_in, "", "Signing in to the store…", lasts=KEYRING_WAIT)
  Threads.@spawn begin
    said = try Store.verify(code; patience=KEYRING_WAIT) catch err; err end
    on_main() do
      said isa Exception ? toast!(:store_sign_in, "Couldn't sign in to the store", trouble(said)) : store_opened!(e, said)
      redraw_in!(e, 0)
    end
  end
  nothing
end

"Linux can ask for the password of your keyring before it keeps something, and the window goes on meanwhile. A test can say that it doesn't."
const KEYRING_ASKS = Ref(!Sys.isapple())
"Seconds that a sign-in waits for the keyring. Ladder stops asking the keyring a little sooner."
const KEYRING_WAIT = 310

"Go on with what you signed in for, as `address`"
store_opened!(e, address) = begin
  news!(:store_sign_in, "", "Signed in to the store as $address.")
  Store.refresh!(now=true)
  next = AFTER_SIGN_IN[]
  AFTER_SIGN_IN[] = nothing
  next === nothing || install_extension!(e, next)
  nothing
end
works_here(e, ::Val{:store_code}) = !isempty(Store.pending[])
add_command!(store_code!, title="Type the 6-digit code that the store emailed you, to finish signing in")

"Sign out of the extension store on this Mac. The extensions that you installed stay."
sign_out_of_store!(e) = begin
  Store.sign_out!()
  news!(:store_sign_in, "", "Signed out of the store. Your extensions stay installed. Ladder updates the ones you bought after you sign in again.")
  nothing
end
works_here(e, ::Val{:sign_out_of_store}) = Store.signed_in()
add_command!(sign_out_of_store!, title="Sign out of the extension store on this Mac")

"Complete any background extension clone on thread 1, and show install status under the top bar."
install_tick!(e) = begin
  buy_tick!(e)
  # The next extension of a package starts once the last one has loaded
  INSTALL_TASK[] === nothing && INSTALL_READY[] === nothing && !isempty(INSTALL_QUEUE) && install_next!(e)
  t = INSTALL_TASK[]
  if t !== nothing
    if istaskdone(t)
      INSTALL_TASK[] = nothing
      @lock INSTALL_STATUS_LOCK (INSTALL_STATUS[] = nothing)
      choice, err = try
        fetch(t)
      catch ex
        (ExtensionChoice("", "", ""), ex)
      end
      if err !== nothing
        name = isempty(choice.name) ? "extension" : basename(choice.spec)
        toast!(:install_extension, "Couldn't install $name", trouble(err))
      else
        INSTALL_READY[] = choice
      end
    else
      status = @lock INSTALL_STATUS_LOCK begin
        s = INSTALL_STATUS[]
        INSTALL_STATUS[] = nothing
        s
      end
      status === nothing || news!(:install_extension, "", status, lasts=Inf)
      redraw_in!(e, 0.1)
    end
  end
end

"Load and start any cloned extension queued by `install_tick!`, once the frame's scene has been built."
finish_installed!() = begin
  choice = INSTALL_READY[]
  choice === nothing && return nothing
  INSTALL_READY[] = nothing
  finish_install_extension!(choice)
  epoch[] += 1
  nothing
end

# --- a page's own commands ---
#
# A function that a page's own Julia code makes is a command of the palette
# while the page shows, once the page's code has run. Its arguments are its
# chips, as they are for a command of Ladder's own, so it needs a type for
# each that the palette can ask for, like `invoice(client::String,
# hours::Number)`. Its documentation says what it does. What it gives back
# shows in a toast for a while.

"""
The functions that the Julia code of the page that `e` shows made, as
commands. The page's code must have run, so its module has them.
"""
page_commands(e) = begin
  b = e.buf
  (b.view == :markdown && !isempty(b.path)) || return Command[]
  m = get(PAGE_MODULES, page_key(b.path), nothing)
  m === nothing && return Command[]
  out = Command[]
  for made in page_bounds(e)
    made.span === nothing || continue
    name = Symbol(made.name)
    any(c -> c.name == name, out) && continue
    f = Base.invokelatest(isdefined, m, name) ? Base.invokelatest(getglobal, m, name) : nothing
    (f isa Function && parentmodule(f) === m) || continue
    # A function whose arguments the palette can't ask for, like one with no types, isn't a command
    isempty(callable_methods(f, in_focus(e))) && continue
    title = try first_words(f) catch; "" end
    c = Ref{Command}()
    c[] = Command(name, isempty(title) ? "A function of this page" : title, :page, "", (e, w, _) -> open_palette!(e, c[]), f)
    push!(out, c[])
  end
  out
end

"How many seconds a built app waits between frames while the startup page loads in the background"
const STARTUP_POLL = 0.25

"How many seconds a window waits between frames while the extensions' caches are built, after the page has loaded"
const BUILD_POLL = 0.5

"""
Keep the window waking while the task that loaded the startup page builds the
extensions' caches. It builds them after it hands the page over, and it waits
for another process for each one. Only thread 1 moves Julia's input and output
along, so a window that slept would stop the builds until the next input.
"""
building_tick!(e) = begin
  t = STARTUP_BUILDING[]
  t === nothing && return nothing
  istaskdone(t) ? (STARTUP_BUILDING[] = nothing) : redraw_in!(e, BUILD_POLL)
  nothing
end

"Finish background startup on thread 1, then show toasts for startup/folder page errors and command results"
startup_tick!(e) = begin
  pending = STARTUP_PENDING[]
  if pending !== nothing
    if !haskey(e.nodes, :startup_painted)
      e.nodes[:startup_painted] = true
      redraw_in!(e, 0)
    else
      STARTUP_PENDING[] = nothing
      start_startup_async!(pending[1]; active=pending[2])
    end
  end
  if STARTUP_LOADING[]
    if Threads.atomic_xchg!(STARTUP_PARTIAL_FLUSH, false)
      flush_icons!()
      flush_commands!()
      flush_staged!(BLOCKS)
      epoch[] += 1
      refresh_after_startup!()
    end
    # The task that loads wakes a built app when it has something to show. But while that task
    # waits for another process, such as one that compiles a package, only this thread moves
    # Julia's input and output along. With no input the window would sleep and the task with it.
    redraw_in!(e, STARTUP_WAKE[] == C_NULL ? 0.1 : STARTUP_POLL)
  elseif Threads.atomic_xchg!(STARTUP_READY_TO_FLUSH, false)
    flush_icons!()
    flush_commands!()
    flush_staged!(BLOCKS)
    STARTUP[] = @lock STARTUP_BG_LOCK STARTUP_BG_RESULT[]
    words = STARTUP[][1]
    isempty(words) ? untoast!(:startup) : toast!(:startup, "The startup page stopped", words)
    STARTUP_BUILDING[] = STARTUP_TASK[]
    STARTUP_TASK[] = nothing
    epoch[] += 1
    refresh_after_startup!()
  end
  building_tick!(e)
  extension_news!()
  install_tick!(e)
  toasts_tick!(e)
end

"""
Show a toast while Ladder loads the extensions that moved up to their new code
as it opened, and another once it has loaded them. See "the extensions' updates".
"""
extension_news!() = begin
  x = Update.extensions_updater[]
  x === nothing && return
  said = Update.opening_news!(x, STARTUP_LOADING[])
  said === nothing && return
  said.done ? news!(:extension_update, said.title) : news!(:extension_update, said.title, lasts=Inf)
  nothing
end
