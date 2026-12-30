# Import evaluated variables from another Markdown page with `@use "./other.md"`.
#
# When the target page is open (or was evaluated in this session and hasn't
# changed on disk), its live published values are returned immediately so heavy
# pages (3D designs, CFD, multi-day sims) aren't recomputed and unsaved edits
# propagate live. Otherwise the file's sheets and inline named sums are
# evaluated on demand from disk and cached by mtime/size.

@use "github.com/jkroso/UI.jl" redraw_in!
@use "../markdown" Kind classify
@use "../blocks/sheet" => Sheets
@use "../blocks/sheet" SHEET PageVars Given parts ident name_values SHEET_PAGE LOAD_PAGE_VARS IMPORTS_VERSION page_use_bindings
@use "./guard" => Guard
@use "../base" exports...

export PUBLISHED_PAGE_VARS, DISK_PAGE_VARS, PAGE_DEPS, LOADING_PAGES, CURRENT_PAGE_PATH,
       resolve_markdown_path, extract_markdown_rows, eval_markdown_lines,
       load_ladder_page_vars, publish_page_vars!, clear_page_import_caches!,
       note_page_dep!, first_page_import, imports_changed, IMPORTS_CHANGED

"Published live variables per canonical page path: `(mtime, buf_version, PageVars)`."
const PUBLISHED_PAGE_VARS = Dict{String,NamedTuple{(:mtime,:version,:vars),Tuple{Float64,Int,PageVars}}}()

"Cached disk-evaluated variables per canonical page path: `(mtime, size, imports_ver, PageVars)`."
const DISK_PAGE_VARS = Dict{String,NamedTuple{(:mtime,:size,:imp,:vars),Tuple{Float64,Int64,Int,PageVars}}}()

"Dependency graph mapping imported page key -> set of importing page keys."
const PAGE_DEPS = Dict{String,Set{String}}()

"""
How many times a page that each page imports gave new values, by the key of
the page that imports it. A page imported through another page counts too.
A page's run starts again when its own count goes up: see `outside_came!`.
"""
const IMPORTS_CHANGED = Dict{String,Int}()

# What `imports_changed` found in it for the path of each page, until it changes. A frame asks more than once, and the
# key took a look at the disk each time to find the file's real path.
const IMPORTS_FOUND = Dict{String,Int}()

const PAGE_IMPORT_LOCK = ReentrantLock()

"Stack of canonical paths currently being evaluated, for cycle detection."
const LOADING_PAGES = Base.ScopedValues.ScopedValue{Vector{String}}(String[])

"Current page path for non-sheet code (`run_in` / `run_sum`), so relative `@use` and dependency tracking work."
const CURRENT_PAGE_PATH = Base.ScopedValues.ScopedValue{String}("")

"Clear all page-import caches (useful in tests)."
clear_page_import_caches!() = lock(PAGE_IMPORT_LOCK) do
  empty!(PUBLISHED_PAGE_VARS)
  empty!(DISK_PAGE_VARS)
  empty!(PAGE_DEPS)
  empty!(IMPORTS_CHANGED)
  empty!(IMPORTS_FOUND)
  nothing
end

"How many times a page that the page at `path` imports gave new values: see `IMPORTS_CHANGED`"
imports_changed(path::AbstractString) =
  isempty(path) ? 0 : lock(PAGE_IMPORT_LOCK) do
    get!(() -> get(IMPORTS_CHANGED, page_key(path), 0), IMPORTS_FOUND, String(path))
  end

"The keys of the pages that import `key`, and of the pages that import those, and so on. Call it with `PAGE_IMPORT_LOCK` held."
importers_of(key::String) = begin
  out = Set{String}()
  todo = String[key]
  while !isempty(todo)
    for k in get(PAGE_DEPS, pop!(todo), ())
      k == key || k in out || (push!(out, k); push!(todo, k))
    end
  end
  out
end

"Record that `importer` depends on variables from `imported`."
note_page_dep!(imported::AbstractString, importer::AbstractString) = begin
  (isempty(imported) || isempty(importer) || imported == importer) && return nothing
  lock(PAGE_IMPORT_LOCK) do
    push!(get!(() -> Set{String}(), PAGE_DEPS, String(imported)), String(importer))
  end
  nothing
end

"Resolve a Markdown `@use` path relative to `base` (falling back to the active page folder or `pwd`)."
resolve_markdown_path(spec::AbstractString, base::AbstractString) = begin
  s = startswith(spec, "~/") ? expanduser(spec) : String(spec)
  isabspath(s) && return normpath(s)
  dir = if !isempty(base) && isdir(base)
    String(base)
  elseif !isempty(SHEET_PAGE[]) && isfile(SHEET_PAGE[])
    dirname(realpath(SHEET_PAGE[]))
  elseif !isempty(CURRENT_PAGE_PATH[]) && isfile(CURRENT_PAGE_PATH[])
    dirname(realpath(CURRENT_PAGE_PATH[]))
  else
    pwd()
  end
  normpath(joinpath(dir, s))
end

"Extract `(name, expr)` rows from a Markdown file's `sheet` blocks and inline named sums in document order."
extract_markdown_rows(lines::Vector{String}) = begin
  ks = classify(lines)
  out = Tuple{String,Any}[]
  i, n = 1, length(ks)
  while i <= n
    k = ks[i]
    if k.kind == Kind.fence && k.level == 0
      j = i + 1
      while j <= n && !(ks[j].kind == Kind.fence && ks[j].level == 1)
        j += 1
      end
      if j <= n && k.lang == SHEET
        for r in (i + 1):(j - 1)
          name, expr = parts(lines[r])
          if !isempty(ident(name)) || page_use_bindings(expr) !== nothing
            push!(out, (name, expr))
          end
        end
      end
      i = j + 1
    elseif !(k.kind in (Kind.fence, Kind.code)) && occursin(INLINE, lines[i])
      for m in eachmatch(INLINE_CODE, lines[i])
        code = String(m[1])
        ex = try Meta.parse(code, raise=false) catch; nothing end
        if ex isa Expr && ex.head == :(=) && length(ex.args) == 2 && ex.args[1] isa Symbol
          eq = findfirst('=', code)
          eq === nothing && continue
          rhs = String(strip(code[nextind(code, eq):end]))
          push!(out, (replace(String(ex.args[1]), '_' => ' '), rhs))
        end
      end
      i += 1
    else
      i += 1
    end
  end
  out
end

"Evaluate a Markdown page's sheets and named inline sums into a `PageVars`."
eval_markdown_lines(key::String, lines::Vector{String}, stack::Vector{String}=LOADING_PAGES[]) = begin
  rows = extract_markdown_rows(lines)
  vals = Dict{Symbol,Any}()
  isempty(rows) && return PageVars(key, vals)
  next_stack = String[stack..., key]
  pairs = Base.ScopedValues.with(SHEET_PAGE => key, LOADING_PAGES => next_stack) do
    name_values(rows)
  end
  for (id, v) in pairs
    vals[Symbol(id)] = v
  end
  PageVars(key, vals)
end

"Find an open `Editor` currently showing `key`, or `nothing`."
open_editor_for(key::String) = begin
  for ed in editors
    !isempty(ed.buf.path) && page_key(ed.buf.path) == key && return ed
  end
  nothing
end

"True when `a` and `b` hold equal published variable dictionaries (safe against throwing `==` methods)."
same_page_vars(a::PageVars, b::PageVars) = begin
  va, vb = getfield(a, :values), getfield(b, :values)
  length(va) == length(vb) || return false
  for (k, v) in va
    haskey(vb, k) || return false
    w = vb[k]
    same = (v === w) || (typeof(v) === typeof(w) && try isequal(v, w) catch; false end)
    same || return false
  end
  true
end

"Publish a page's latest evaluated variables and wake any open pages that import it."
publish_page_vars!(e::Editor, pairs) = begin
  isempty(e.buf.path) && return nothing
  key = page_key(e.buf.path)
  vals = Dict{Symbol,Any}()
  for (k, v) in pairs
    vals[Symbol(k)] = v
  end
  pv = PageVars(key, vals)
  mt = isfile(key) ? mtime(key) : 0.0
  ver = e.buf.version
  deps = String[]
  changed = false
  lock(PAGE_IMPORT_LOCK) do
    old = get(PUBLISHED_PAGE_VARS, key, nothing)
    changed = old === nothing || !same_page_vars(old.vars, pv)
    PUBLISHED_PAGE_VARS[key] = (mtime=mt, version=ver, vars=pv)
    if changed
      delete!(DISK_PAGE_VARS, key)
      IMPORTS_VERSION[] += 1
      empty!(IMPORTS_FOUND)
      # Only the pages that import this one run again. A page's own new values don't make it run again,
      # nor do another page's that it doesn't import, so two pages whose values differ on each run don't wake each other forever.
      for k in importers_of(key)
        IMPORTS_CHANGED[k] = get(IMPORTS_CHANGED, k, 0) + 1
        push!(deps, k)
      end
    end
  end
  if changed && !isempty(deps)
    dep_set = Set(deps)
    woke = false
    for ed in editors
      isempty(ed.buf.path) && continue
      ek = page_key(ed.buf.path)
      ek in dep_set || continue
      empty!(ed.flows)
      redraw_in!(ed, 0)
      woke = true
    end
    woke && (sums_run[] += 1)
  end
  nothing
end

"Index of the first step in `steps` that imports variables from a Markdown page, or `nothing`."
first_page_import(steps) = begin
  for (i, s) in enumerate(steps)
    if s.kind == :sum
      occursin("@use", s.code) && (occursin(".md", lowercase(s.code)) || occursin(".markdown", lowercase(s.code))) && return i
    elseif s.kind == :sheet
      any(l -> occursin("@use", l) && (occursin(".md", lowercase(l)) || occursin(".markdown", lowercase(l))), s.lines) && return i
    end
  end
  nothing
end

"Main loader installed into `Sheets.LOAD_PAGE_VARS[]`: resolves live open pages first, then disk."
load_ladder_page_vars(spec::AbstractString, base::AbstractString) = begin
  file = resolve_markdown_path(spec, base)
  isfile(file) || error("Can't find page $spec")
  key = page_key(file)
  caller = !isempty(SHEET_PAGE[]) ? SHEET_PAGE[] : CURRENT_PAGE_PATH[]
  caller_key = isempty(caller) ? "" : page_key(caller)
  stack = isempty(LOADING_PAGES[]) && !isempty(caller_key) ? String[caller_key] : LOADING_PAGES[]
  if key in stack
    chain = join(basename.([stack..., key]), " → ")
    error("Cyclic page import: $chain")
  end
  isempty(caller_key) || note_page_dep!(key, caller_key)

  # 1. Open editor currently holding this page: use its published live values if up to date, else evaluate its live buffer
  ed = open_editor_for(key)
  if ed !== nothing
    snap = lock(PAGE_IMPORT_LOCK) do
      get(PUBLISHED_PAGE_VARS, key, nothing)
    end
    if snap !== nothing && snap.version == ed.buf.version
      return snap.vars
    end
    return eval_markdown_lines(key, copy(ed.buf.lines), stack)
  end

  # 2. Recently published snapshot from another tab/window, if disk mtime matches
  mt = mtime(key)
  snap = lock(PAGE_IMPORT_LOCK) do
    get(PUBLISHED_PAGE_VARS, key, nothing)
  end
  if snap !== nothing && snap.mtime == mt
    return snap.vars
  end

  # 3. Cold file on disk, cached by (mtime, size, imports version)
  sz = filesize(key)
  imp = IMPORTS_VERSION[]
  cached = lock(PAGE_IMPORT_LOCK) do
    get(DISK_PAGE_VARS, key, nothing)
  end
  if cached !== nothing && cached.mtime == mt && cached.size == sz && cached.imp == imp
    return cached.vars
  end
  pv = eval_markdown_lines(key, readlines(key), stack)
  lock(PAGE_IMPORT_LOCK) do
    length(DISK_PAGE_VARS) >= 128 && empty!(DISK_PAGE_VARS)
    DISK_PAGE_VARS[key] = (mtime=mt, size=sz, imp=IMPORTS_VERSION[], vars=pv)
  end
  pv
end

function __init__()
  Sheets.LOAD_PAGE_VARS[] = load_ladder_page_vars
  push!(Guard.EXTRA_USE_MACROS, Sheets.var"@page_use")
end
