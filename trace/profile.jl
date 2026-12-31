# Profiles, flamegraphs and traces: unified data model and pure-Julia parsers
# for V8 `.cpuprofile`, Chrome Trace Event `.json`, folded stacks (`.folded`,
# `.stacks`), and Ladder's `.jlprof` format.
#
# Everything in this file is pure data and draws nothing, so unit tests and
# background workers can load it without starting a window.

@use "github.com/jkroso/Prospects.jl" @def ["Enum" @Enum]
@use "github.com/jkroso/UI.jl/Interface/Web/url" file_path
@use "github.com/jkroso/JSON.jl" JSONObject JSONNumber json_value write_json

export TRACES, MOST_TRACE, FrameKind, TraceFrame, FlameNode, TraceLane, TraceSpan, TraceData,
       HotspotRow, TraceSummary,
       is_trace_json, is_trace_file, load_trace,
       parse_folded, parse_cpuprofile, parse_chrome_trace, save_jlprof, load_jlprof,
       layout_flame!, hotspots, hotspots_table, trace_summary, matching_frames,
       format_trace_value, filter_c_frames, classify_frame_name, build_trace_from_stacks

const TRACES = (".cpuprofile", ".folded", ".stacks", ".jlprof")
const MOST_TRACE = 128_000_000   # bytes. Larger trace files are not loaded into RAM.

"What kind of code a frame represents, for category colouring and filtering."
@Enum FrameKind user stdlib gc dispatch c other

"An interned stack frame or trace span identity."
struct TraceFrame
  name::String
  file::String
  line::Int
  mod::String
  kind::FrameKind
end

"A node in an aggregated call tree (root is index 1)."
mutable struct FlameNode
  frame::Int
  parent::Int
  first_child::Int
  next_sibling::Int
  depth::Int
  self_val::Float64
  total_val::Float64
  x0::Float64
  x1::Float64
end

"A horizontal lane in Timeline mode (one per process/thread)."
struct TraceLane
  id::Int
  pid::Int
  tid::Int
  name::String
  max_depth::Int
end

"A single timed interval on a timeline lane."
struct TraceSpan
  lane::Int
  frame::Int
  depth::Int
  t0::Float64
  t1::Float64
end

"Parsed profile or trace ready for flamegraph, timeline, and hotspot views."
@def mutable struct TraceData
  frames::Vector{TraceFrame} = TraceFrame[]
  nodes::Vector{FlameNode} = FlameNode[]
  spans::Vector{TraceSpan} = TraceSpan[]
  lanes::Vector{TraceLane} = TraceLane[]
  unit::Symbol = :samples
  total::Float64 = 0.0
  t_min::Float64 = 0.0
  t_max::Float64 = 0.0
  source::String = ""
  kind::Symbol = :unknown
  problem::String = ""
end

"One row of a bottom-up or top-down hotspots table."
struct HotspotRow
  frame::Int
  name::String
  file::String
  line::Int
  mod::String
  kind::FrameKind
  self_val::Float64
  total_val::Float64
  self_pct::Float64
  total_pct::Float64
end

"High-level metrics for toolbars, breadcrumb previews, and Ladder sheets."
struct TraceSummary
  total::Float64
  samples::Int
  span_count::Int
  frame_count::Int
  max_depth::Int
  gc_pct::Float64
  dispatch_pct::Float64
  top_name::String
  unit::Symbol
end

# --- frame classification & interning ----------------------------------------------------------

"Classify a frame into GC, dynamic dispatch, C, stdlib, or user code from its name and file."
classify_frame_name(name::AbstractString, file::AbstractString="", mod::AbstractString=""; from_c::Bool=false) = begin
  low = lowercase(name)
  if low == "(garbage collector)" || low == "gc" || startswith(low, "jl_gc") || startswith(low, "ijl_gc") ||
     occursin("gc_collect", low) || occursin("gc_mark", low) || occursin("gc_sweep", low) || occursin("gc_pool_alloc", low)
    return FrameKind.gc
  end
  if startswith(low, "jl_apply_generic") || startswith(low, "ijl_apply_generic") ||
     startswith(low, "jl_invoke") || startswith(low, "ijl_invoke") || occursin("dynamic_dispatch", low)
    return FrameKind.dispatch
  end
  if from_c || startswith(low, "jl_") || startswith(low, "ijl_") || startswith(low, "sk_") || endswith(lowercase(file), ".c") || endswith(lowercase(file), ".cpp")
    return FrameKind.c
  end
  if startswith(low, "(") && endswith(low, ")")
    return FrameKind.other
  end
  f = replace(file, '\\' => '/')
  if mod in ("Base", "Core", "Main") && isempty(f)
    return FrameKind.stdlib
  end
  if startswith(f, "base/") || startswith(f, "./base/") || occursin("/share/julia/base/", f) || occursin("/share/julia/stdlib/", f) ||
     startswith(f, "node:") || startswith(f, "node:internal/")
    return FrameKind.stdlib
  end
  FrameKind.user
end

mutable struct FramePool
  frames::Vector{TraceFrame}
  index::Dict{Tuple{String,String,Int,String,FrameKind},Int}
end

FramePool() = begin
  root = TraceFrame("(all)", "", 0, "", FrameKind.other)
  FramePool([root], Dict((root.name, root.file, root.line, root.mod, root.kind) => 1))
end

intern_frame!(p::FramePool, name::AbstractString, file::AbstractString="", line::Int=0, mod::AbstractString="", kind::FrameKind=classify_frame_name(name, file, mod)) = begin
  key = (String(name), String(file), line, String(mod), kind)
  get!(p.index, key) do
    push!(p.frames, TraceFrame(key...))
    length(p.frames)
  end
end

# --- call tree builder & flame layout ----------------------------------------------------------

mutable struct TreeBuilder
  pool::FramePool
  nodes::Vector{FlameNode}
  children::Dict{Tuple{Int,Int},Int}
end

TreeBuilder(pool::FramePool=FramePool()) =
  TreeBuilder(pool, [FlameNode(1, 0, 0, 0, 0, 0.0, 0.0, 0.0, 1.0)], Dict{Tuple{Int,Int},Int}())

child_node!(b::TreeBuilder, parent::Int, frame::Int) = begin
  get!(b.children, (parent, frame)) do
    p = b.nodes[parent]
    id = length(b.nodes) + 1
    push!(b.nodes, FlameNode(frame, parent, 0, p.first_child, p.depth + 1, 0.0, 0.0, 0.0, 0.0))
    p.first_child = id
    id
  end
end

"Insert a root-to-leaf stack of frame IDs with weight `val` into `b`."
add_stack!(b::TreeBuilder, stack::AbstractVector{Int}, val::Float64) = begin
  val > 0.0 || return
  cur = 1
  for fid in stack
    fid == 1 && continue
    cur = child_node!(b, cur, fid)
  end
  b.nodes[cur].self_val += val
  nothing
end

"Build a `TraceData` from an existing `FramePool` and `(stack, weight)` list."
build_trace_from_stacks(pool::FramePool, stacks; unit::Symbol=:samples, source::String="", kind::Symbol=:folded, spans::Vector{TraceSpan}=TraceSpan[], lanes::Vector{TraceLane}=TraceLane[], t_min::Float64=0.0, t_max::Float64=0.0) = begin
  b = TreeBuilder(pool)
  for (stk, w) in stacks
    add_stack!(b, stk, Float64(w))
  end
  td = TraceData(frames=pool.frames, nodes=b.nodes, spans=spans, lanes=lanes, unit=unit,
                 t_min=t_min, t_max=t_max, source=source, kind=kind)
  layout_flame!(td)
  td
end

"Compute `total_val` bottom-up and normalized `[x0, x1]` coordinates for every node in `td`."
layout_flame!(td::TraceData; left_heavy::Bool=true) = begin
  nodes = td.nodes
  isempty(nodes) && return td
  # Recompute totals bottom-up using iterative post-order
  order = Int[1]
  i = 1
  while i <= length(order)
    u = order[i]
    c = nodes[u].first_child
    while c != 0
      push!(order, c)
      c = nodes[c].next_sibling
    end
    i += 1
  end
  for k in length(order):-1:1
    u = order[k]
    tot = nodes[u].self_val
    c = nodes[u].first_child
    while c != 0
      tot += nodes[c].total_val
      c = nodes[c].next_sibling
    end
    nodes[u].total_val = tot
  end
  td.total = nodes[1].total_val
  # Assign [x0, x1] top-down
  nodes[1].x0 = 0.0
  nodes[1].x1 = 1.0
  kids = Int[]
  for u in order
    p = nodes[u]
    empty!(kids)
    c = p.first_child
    while c != 0
      push!(kids, c)
      c = nodes[c].next_sibling
    end
    isempty(kids) && continue
    if left_heavy
      sort!(kids, by = k -> (-nodes[k].total_val, td.frames[nodes[k].frame].name))
    else
      reverse!(kids)   # restore insertion order (prepend linked list)
    end
    # Relink in sorted order so traversal matches visual left-to-right order
    p.first_child = kids[1]
    for j in 1:length(kids)-1
      nodes[kids[j]].next_sibling = kids[j+1]
    end
    nodes[kids[end]].next_sibling = 0
    span = p.x1 - p.x0
    denom = p.total_val > 0 ? p.total_val : 1.0
    x = p.x0
    for k in kids
      w = span * (nodes[k].total_val / denom)
      nodes[k].x0 = x
      x += w
      nodes[k].x1 = x
    end
  end
  td
end

# --- file detection & Chrome trace sniffing ----------------------------------------------------

const TRACE_JSON_CACHE = Dict{String,Tuple{Float64,Int64,Bool}}()

"Fast header sniff for Chrome Trace Event `.json` files (reads at most 4 KB, cached by mtime/size)."
is_trace_json(path::AbstractString) = begin
  lowercase(splitext(path)[2]) == ".json" || return false
  isfile(path) || return false
  st = stat(path)
  sz = Int64(st.size)
  (sz < 16 || sz > MOST_TRACE) && return false
  mt = Float64(st.mtime)
  kept = get(TRACE_JSON_CACHE, path, nothing)
  kept !== nothing && kept[1] == mt && kept[2] == sz && return kept[3]
  yes = try
    head = open(io -> String(read(io, min(sz, 4096))), path)
    s = lstrip(head)
    if startswith(s, '{')
      occursin("\"traceEvents\"", s)
    elseif startswith(s, '[')
      occursin("\"ph\"", s) && occursin("\"ts\"", s)
    else
      false
    end
  catch
    false
  end
  length(TRACE_JSON_CACHE) > 256 && empty!(TRACE_JSON_CACHE)
  TRACE_JSON_CACHE[path] = (mt, sz, yes)
  yes
end

"True when `path` is a profile/trace file (`.cpuprofile`, `.folded`, `.stacks`, `.jlprof`, or Chrome trace `.json`)."
is_trace_file(path::AbstractString) = begin
  ext = lowercase(splitext(path)[2])
  ext in TRACES || (ext == ".json" && is_trace_json(path))
end

# --- JSON value helpers ------------------------------------------------------------------------

jget(o::JSONObject, key::AbstractString, default=nothing) = begin
  i = findfirst(==(key), o.keys)
  i === nothing ? default : o.values[i]
end
jget(_, _, default=nothing) = default

jstr(v, default::String="") = v isa AbstractString ? String(v) : default
jfloat(v, default::Float64=0.0) = v isa JSONNumber ? something(tryparse(Float64, v.text), default) : v isa Real ? Float64(v) : default
jint(v, default::Int=0) = v isa JSONNumber ? (f = tryparse(Float64, v.text); f === nothing ? default : round(Int, f)) : v isa Real ? round(Int, v) : default

clean_url(url::AbstractString) = startswith(url, "file://") ? something(file_path(url), url[8:end]) : String(url)

# --- folded stacks parser ----------------------------------------------------------------------

"Parse classic folded stacks (`frame1;frame2;frame3 42`) into a `TraceData`."
parse_folded(text::AbstractString; source::String="") = begin
  pool = FramePool()
  b = TreeBuilder(pool)
  count = 0
  for raw in eachline(IOBuffer(text))
    line = strip(raw)
    (isempty(line) || startswith(line, '#')) && continue
    sp = findlast(c -> c == ' ' || c == '\t', line)
    sp === nothing && continue
    w = try parse(Float64, strip(SubString(line, sp + 1))) catch; continue end
    w > 0 || continue
    stack_str = strip(SubString(line, 1, prevind(line, sp)))
    isempty(stack_str) && continue
    fids = Int[]
    for part in split(stack_str, ';')
      nm = strip(part)
      isempty(nm) && continue
      push!(fids, intern_frame!(pool, nm))
    end
    isempty(fids) && continue
    add_stack!(b, fids, w)
    count += 1
  end
  count == 0 && return TraceData(source=source, kind=:folded, problem="No folded stack lines found.")
  td = TraceData(frames=pool.frames, nodes=b.nodes, unit=:samples, source=source, kind=:folded)
  layout_flame!(td)
end

# --- V8 / Node / Bun / Chrome .cpuprofile parser -----------------------------------------------

"Parse a V8 `.cpuprofile` JSON string into a `TraceData` with flamegraph and timeline spans."
parse_cpuprofile(text::AbstractString; source::String="") = begin
  root = try json_value(Vector{UInt8}(text)) catch err
    return TraceData(source=source, kind=:cpuprofile, problem="Invalid .cpuprofile JSON: $(sprint(showerror, err))")
  end
  root isa JSONObject || return TraceData(source=source, kind=:cpuprofile, problem="Expected a JSON object in .cpuprofile.")
  raw_nodes = jget(root, "nodes")
  raw_nodes isa Vector || return TraceData(source=source, kind=:cpuprofile, problem="Missing `nodes` array in .cpuprofile.")

  pool = FramePool()
  node_frame = Dict{Int,Int}()
  parent_of = Dict{Int,Int}()
  hit_counts = Dict{Int,Int}()
  for n in raw_nodes
    n isa JSONObject || continue
    nid = jint(jget(n, "id"), -1)
    nid < 0 && continue
    cf = jget(n, "callFrame")
    fname = jstr(jget(cf, "functionName"), "")
    isempty(fname) && (fname = "(anonymous)")
    url = clean_url(jstr(jget(cf, "url"), ""))
    ln = jint(jget(cf, "lineNumber"), -1)
    line = ln >= 0 ? ln + 1 : 0
    mod = isempty(url) ? "" : basename(url)
    node_frame[nid] = intern_frame!(pool, fname, url, line, mod)
    hc = jint(jget(n, "hitCount"), 0)
    hc > 0 && (hit_counts[nid] = hc)
    p = jint(jget(n, "parent"), -1)
    p >= 0 && (parent_of[nid] = p)
    ch = jget(n, "children")
    if ch isa Vector
      for cid_v in ch
        cid = jint(cid_v, -1)
        cid >= 0 && (parent_of[cid] = nid)
      end
    end
  end

  isempty(node_frame) && return TraceData(source=source, kind=:cpuprofile, problem="No call frames found in .cpuprofile.")

  # Build root-to-node frame stack for any V8 node id (cached)
  stack_cache = Dict{Int,Vector{Int}}()
  node_stack(nid::Int) = get!(stack_cache, nid) do
    chain = Int[]
    cur = nid
    seen = Set{Int}()
    while haskey(node_frame, cur) && !(cur in seen)
      push!(seen, cur)
      fid = node_frame[cur]
      nm = pool.frames[fid].name
      nm == "(root)" || push!(chain, fid)
      cur = get(parent_of, cur, -1)
    end
    reverse!(chain)
    chain
  end

  b = TreeBuilder(pool)
  samples = jget(root, "samples")
  deltas = jget(root, "timeDeltas")
  spans = TraceSpan[]
  lanes = TraceLane[]
  t_start = jfloat(jget(root, "startTime"), 0.0)
  t_cur = t_start
  max_depth = 0
  unit = :samples

  if samples isa Vector && !isempty(samples)
    has_deltas = deltas isa Vector && length(deltas) == length(samples)
    unit = has_deltas ? :us : :samples
    # Track active stack frames across samples to merge contiguous timeline spans
    open_fids = Int[]
    open_t0 = Float64[]
    for (idx, sv) in enumerate(samples)
      nid = jint(sv, -1)
      dt = has_deltas ? max(0.0, jfloat(deltas[idx], 0.0)) : 1.0
      stk = haskey(node_frame, nid) ? node_stack(nid) : Int[]
      if !isempty(stk) && dt > 0
        add_stack!(b, stk, dt)
      end
      if has_deltas
        # Close differing suffix frames, open new ones
        common = 0
        lim = min(length(open_fids), length(stk))
        while common < lim && open_fids[common+1] == stk[common+1]
          common += 1
        end
        for d in length(open_fids):-1:(common+1)
          t_cur > open_t0[d] && push!(spans, TraceSpan(1, open_fids[d], d - 1, open_t0[d], t_cur))
        end
        resize!(open_fids, common)
        resize!(open_t0, common)
        for d in (common+1):length(stk)
          push!(open_fids, stk[d])
          push!(open_t0, t_cur)
          max_depth = max(max_depth, d)
        end
        t_cur += dt
      end
    end
    if has_deltas
      for d in length(open_fids):-1:1
        t_cur > open_t0[d] && push!(spans, TraceSpan(1, open_fids[d], d - 1, open_t0[d], t_cur))
      end
      push!(lanes, TraceLane(1, 0, 0, "Main", max_depth))
    end
  else
    # Fallback to hitCount when samples array is absent
    for (nid, hc) in hit_counts
      stk = node_stack(nid)
      isempty(stk) || add_stack!(b, stk, Float64(hc))
    end
  end

  td = TraceData(frames=pool.frames, nodes=b.nodes, spans=spans, lanes=lanes,
                 unit=unit, t_min=t_start, t_max=t_cur, source=source, kind=:cpuprofile)
  layout_flame!(td)
  td.total <= 0 && (td.problem = "No samples recorded in .cpuprofile.")
  td
end

# --- Chrome Trace Event JSON parser ------------------------------------------------------------

"Parse a Chrome Trace Event JSON string (`{\"traceEvents\":[...]}` or `[...]`)."
parse_chrome_trace(text::AbstractString; source::String="") = begin
  root = try json_value(Vector{UInt8}(text)) catch err
    return TraceData(source=source, kind=:chrome, problem="Invalid Chrome trace JSON: $(sprint(showerror, err))")
  end
  events = root isa Vector ? root : root isa JSONObject ? jget(root, "traceEvents") : nothing
  events isa Vector || return TraceData(source=source, kind=:chrome, problem="Not a Chrome Trace Event file (missing `traceEvents`).")

  pool = FramePool()
  proc_names = Dict{Int,String}()
  thread_names = Dict{Tuple{Int,Int},String}()
  # Collect raw (pid, tid, frame_id, t0, t1) intervals
  raw_by_lane = Dict{Tuple{Int,Int},Vector{Tuple{Int,Float64,Float64}}}()
  b_stacks = Dict{Tuple{Int,Int},Vector{Tuple{Int,Float64}}}()

  for ev in events
    ev isa JSONObject || continue
    ph = jstr(jget(ev, "ph"), "")
    pid = jint(jget(ev, "pid"), 0)
    tid = jint(jget(ev, "tid"), 0)
    name = jstr(jget(ev, "name"), "")
    if ph == "M"
      args = jget(ev, "args")
      label = jstr(jget(args, "name"), "")
      isempty(label) && continue
      if name == "process_name"
        proc_names[pid] = label
      elseif name == "thread_name"
        thread_names[(pid, tid)] = label
      end
      continue
    end
    cat = jstr(jget(ev, "cat"), "")
    ts = jfloat(jget(ev, "ts"), NaN)
    isnan(ts) && continue
    if ph == "X"
      dur = jfloat(jget(ev, "dur"), 0.0)
      dur > 0 || continue
      fid = intern_frame!(pool, isempty(name) ? "(unnamed)" : name, "", 0, cat)
      push!(get!(raw_by_lane, (pid, tid), Tuple{Int,Float64,Float64}[]), (fid, ts, ts + dur))
    elseif ph == "B"
      fid = intern_frame!(pool, isempty(name) ? "(unnamed)" : name, "", 0, cat)
      push!(get!(b_stacks, (pid, tid), Tuple{Int,Float64}[]), (fid, ts))
    elseif ph == "E"
      stk = get(b_stacks, (pid, tid), nothing)
      (stk === nothing || isempty(stk)) && continue
      fid, t0 = pop!(stk)
      ts > t0 && push!(get!(raw_by_lane, (pid, tid), Tuple{Int,Float64,Float64}[]), (fid, t0, ts))
    end
  end

  isempty(raw_by_lane) && return TraceData(source=source, kind=:chrome, problem="No timed trace events (`X` or `B`/`E`) found.")

  # Sort lanes deterministically and compute nesting depths + call-tree self times
  lane_keys = sort!(collect(keys(raw_by_lane)))
  lanes = TraceLane[]
  spans = TraceSpan[]
  b = TreeBuilder(pool)
  t_min = Inf
  t_max = -Inf

  for (lane_id, key) in enumerate(lane_keys)
    pid, tid = key
    evs = raw_by_lane[key]
    sort!(evs, by = x -> (x[2], -(x[3] - x[2])))
    # Nesting stack: (frame_id, t0, t1, child_dur)
    active = Tuple{Int,Float64,Float64,Float64}[]
    max_d = 0

    flush_top!() = begin
      fid, a0, a1, child_d = pop!(active)
      self_d = max(0.0, (a1 - a0) - child_d)
      # Stack of ancestors + self
      stk = Int[x[1] for x in active]
      push!(stk, fid)
      self_d > 0 && add_stack!(b, stk, self_d)
      if !isempty(active)
        pf, p0, p1, pcd = active[end]
        active[end] = (pf, p0, p1, pcd + (a1 - a0))
      end
    end

    for (fid, t0, t1) in evs
      t_min = min(t_min, t0)
      t_max = max(t_max, t1)
      while !isempty(active) && t0 >= active[end][3] - 1e-6
        flush_top!()
      end
      d = length(active)
      max_d = max(max_d, d + 1)
      push!(spans, TraceSpan(lane_id, fid, d, t0, t1))
      push!(active, (fid, t0, t1, 0.0))
    end
    while !isempty(active)
      flush_top!()
    end

    tname = get(thread_names, key, "")
    pname = get(proc_names, pid, "")
    lname = !isempty(tname) ? tname : !isempty(pname) ? "$pname (tid $tid)" : "pid $pid · tid $tid"
    push!(lanes, TraceLane(lane_id, pid, tid, lname, max_d))
  end

  td = TraceData(frames=pool.frames, nodes=b.nodes, spans=spans, lanes=lanes,
                 unit=:us, t_min=isfinite(t_min) ? t_min : 0.0, t_max=isfinite(t_max) ? t_max : 0.0,
                 source=source, kind=:chrome)
  layout_flame!(td)
end

# --- .jlprof save & load -----------------------------------------------------------------------

kind_symbol(k::FrameKind) = k == FrameKind.user ? "user" : k == FrameKind.stdlib ? "stdlib" :
                            k == FrameKind.gc ? "gc" : k == FrameKind.dispatch ? "dispatch" :
                            k == FrameKind.c ? "c" : "other"

parse_frame_kind(s::AbstractString) = s == "user" ? FrameKind.user : s == "stdlib" ? FrameKind.stdlib :
                                      s == "gc" ? FrameKind.gc : s == "dispatch" ? FrameKind.dispatch :
                                      s == "c" ? FrameKind.c : FrameKind.other

"Serialize `td` to a compact `.jlprof` JSON file."
save_jlprof(path::AbstractString, td::TraceData) = begin
  # Collect (stack_of_frame_ids, self_val) for every node with self_val > 0
  stacks = Any[]
  for i in 2:length(td.nodes)
    n = td.nodes[i]
    n.self_val > 0 || continue
    stk = Int[]
    cur = i
    while cur > 1
      push!(stk, td.nodes[cur].frame)
      cur = td.nodes[cur].parent
    end
    reverse!(stk)
    push!(stacks, Any[stk, n.self_val])
  end
  frames_arr = Any[Any[f.name, f.file, f.line, f.mod, kind_symbol(f.kind)] for f in td.frames]
  lanes_arr = Any[Any[l.id, l.pid, l.tid, l.name, l.max_depth] for l in td.lanes]
  spans_arr = Any[Any[s.lane, s.frame, s.depth, s.t0, s.t1] for s in td.spans]
  obj = JSONObject(
    ["version", "unit", "source", "t_min", "t_max", "frames", "stacks", "lanes", "spans"],
    Any[1, String(td.unit), td.source, td.t_min, td.t_max, frames_arr, stacks, lanes_arr, spans_arr]
  )
  open(path, "w") do io
    write_json(io, obj, 0)
  end
  path
end

"Load a `.jlprof` file saved by `save_jlprof`."
load_jlprof(path::AbstractString) = begin
  text = try read(path, String) catch err
    return TraceData(source=String(path), kind=:jlprof, problem="Can't read $(basename(path)): $(sprint(showerror, err))")
  end
  parse_jlprof(text; source=String(path))
end

parse_jlprof(text::AbstractString; source::String="") = begin
  root = try json_value(Vector{UInt8}(text)) catch err
    return TraceData(source=source, kind=:jlprof, problem="Invalid .jlprof JSON: $(sprint(showerror, err))")
  end
  root isa JSONObject || return TraceData(source=source, kind=:jlprof, problem="Expected a JSON object in .jlprof.")
  raw_frames = jget(root, "frames")
  raw_stacks = jget(root, "stacks")
  (raw_frames isa Vector && raw_stacks isa Vector) || return TraceData(source=source, kind=:jlprof, problem="Missing frames or stacks in .jlprof.")

  frames = TraceFrame[]
  idx = Dict{Tuple{String,String,Int,String,FrameKind},Int}()
  for f in raw_frames
    f isa Vector && length(f) >= 5 || continue
    tf = TraceFrame(jstr(f[1]), jstr(f[2]), jint(f[3]), jstr(f[4]), parse_frame_kind(jstr(f[5])))
    push!(frames, tf)
    idx[(tf.name, tf.file, tf.line, tf.mod, tf.kind)] = length(frames)
  end
  isempty(frames) && return TraceData(source=source, kind=:jlprof, problem="No frames in .jlprof.")
  pool = FramePool(frames, idx)
  b = TreeBuilder(pool)
  for item in raw_stacks
    item isa Vector && length(item) == 2 || continue
    stk_v, w = item[1], jfloat(item[2], 0.0)
    (stk_v isa Vector && w > 0) || continue
    stk = Int[jint(x, 1) for x in stk_v if 1 <= jint(x, 0) <= length(frames)]
    add_stack!(b, stk, w)
  end
  lanes = TraceLane[]
  raw_lanes = jget(root, "lanes")
  if raw_lanes isa Vector
    for l in raw_lanes
      l isa Vector && length(l) >= 5 && push!(lanes, TraceLane(jint(l[1]), jint(l[2]), jint(l[3]), jstr(l[4]), jint(l[5])))
    end
  end
  spans = TraceSpan[]
  raw_spans = jget(root, "spans")
  if raw_spans isa Vector
    for s in raw_spans
      s isa Vector && length(s) >= 5 && push!(spans, TraceSpan(jint(s[1]), jint(s[2]), jint(s[3]), jfloat(s[4]), jfloat(s[5])))
    end
  end
  unit = Symbol(jstr(jget(root, "unit"), "samples"))
  td = TraceData(frames=frames, nodes=b.nodes, spans=spans, lanes=lanes, unit=unit,
                 t_min=jfloat(jget(root, "t_min"), 0.0), t_max=jfloat(jget(root, "t_max"), 0.0),
                 source=source, kind=:jlprof)
  layout_flame!(td)
end

# --- unified file loader (cached by path + mtime) ----------------------------------------------

const TRACE_LOAD_CACHE = Dict{String,Tuple{Float64,Int64,TraceData}}()

"Load any supported trace/profile file (`.cpuprofile`, Chrome `.json`, `.folded`, `.stacks`, `.jlprof`)."
load_trace(path::AbstractString) = begin
  isfile(path) || return TraceData(source=String(path), problem="File not found: $(basename(path))")
  st = stat(path)
  sz = Int64(st.size)
  sz > MOST_TRACE && return TraceData(source=String(path), problem="$(basename(path)) is larger than 128 MB.")
  mt = Float64(st.mtime)
  kept = get(TRACE_LOAD_CACHE, path, nothing)
  kept !== nothing && kept[1] == mt && kept[2] == sz && return kept[3]
  text = try read(path, String) catch err
    return TraceData(source=String(path), problem="Can't read $(basename(path)): $(sprint(showerror, err))")
  end
  ext = lowercase(splitext(path)[2])
  td = ext == ".cpuprofile" ? parse_cpuprofile(text; source=String(path)) :
       ext == ".jlprof" ? parse_jlprof(text; source=String(path)) :
       ext in (".folded", ".stacks") ? parse_folded(text; source=String(path)) :
       ext == ".json" ? parse_chrome_trace(text; source=String(path)) :
       TraceData(source=String(path), problem="Unsupported trace format: $ext")
  length(TRACE_LOAD_CACHE) >= 8 && empty!(TRACE_LOAD_CACHE)
  TRACE_LOAD_CACHE[path] = (mt, sz, td)
  td
end

# --- analysis, hotspots, filtering & formatting ------------------------------------------------

"Return a derived `TraceData` with `:c` frames collapsed while keeping `:gc`, `:dispatch`, `:stdlib`, and `:user`."
filter_c_frames(td::TraceData) = begin
  isempty(td.nodes) && return td
  pool = FramePool()
  b = TreeBuilder(pool)
  # Remap every leaf/node self_val along non-C ancestors
  for i in 2:length(td.nodes)
    n = td.nodes[i]
    n.self_val > 0 || continue
    stk = Int[]
    cur = i
    while cur > 1
      f = td.frames[td.nodes[cur].frame]
      if f.kind != FrameKind.c
        push!(stk, intern_frame!(pool, f.name, f.file, f.line, f.mod, f.kind))
      end
      cur = td.nodes[cur].parent
    end
    reverse!(stk)
    if isempty(stk)
      # Entire stack was C; keep the leaf frame so sample mass is not lost
      f = td.frames[n.frame]
      push!(stk, intern_frame!(pool, f.name, f.file, f.line, f.mod, f.kind))
    end
    add_stack!(b, stk, n.self_val)
  end
  out = TraceData(frames=pool.frames, nodes=b.nodes, spans=td.spans, lanes=td.lanes,
                  unit=td.unit, t_min=td.t_min, t_max=td.t_max, source=td.source, kind=td.kind)
  layout_flame!(out)
end

"Aggregate per-frame self and inclusive total times (avoiding double-counting recursion)."
hotspots(td::TraceData; by::Symbol=:self, limit::Int=200) = begin
  (isempty(td.nodes) || td.total <= 0) && return HotspotRow[]
  nf = length(td.frames)
  self_sum = zeros(Float64, nf)
  total_sum = zeros(Float64, nf)
  # DFS tracking active frames on current ancestor path so recursive calls aren't double-counted in total
  active_count = zeros(Int, nf)
  stack = Tuple{Int,Bool}[(1, false)]
  while !isempty(stack)
    u, leaving = pop!(stack)
    fid = td.nodes[u].frame
    if leaving
      active_count[fid] -= 1
      continue
    end
    if u > 1
      self_sum[fid] += td.nodes[u].self_val
      active_count[fid] == 0 && (total_sum[fid] += td.nodes[u].total_val)
      active_count[fid] += 1
      push!(stack, (u, true))
    end
    c = td.nodes[u].first_child
    while c != 0
      push!(stack, (c, false))
      c = td.nodes[c].next_sibling
    end
  end
  rows = HotspotRow[]
  for fid in 2:nf
    (self_sum[fid] > 0 || total_sum[fid] > 0) || continue
    f = td.frames[fid]
    push!(rows, HotspotRow(fid, f.name, f.file, f.line, f.mod, f.kind,
                           self_sum[fid], total_sum[fid],
                           self_sum[fid] / td.total * 100.0,
                           total_sum[fid] / td.total * 100.0))
  end
  if by == :total
    sort!(rows, by = r -> (-r.total_val, -r.self_val, r.name))
  else
    sort!(rows, by = r -> (-r.self_val, -r.total_val, r.name))
  end
  length(rows) > limit ? rows[1:limit] : rows
end

"Hotspots formatted as Ladder table rows (headings first) for `filter`, `chart`, and `view` embeds."
hotspots_table(td::TraceData; by::Symbol=:self, limit::Int=100) = begin
  out = Vector{String}[["Function", "File", "Self", "Total", "%"]]
  for r in hotspots(td; by, limit)
    loc = isempty(r.file) ? r.mod : r.line > 0 ? "$(basename(r.file)):$(r.line)" : basename(r.file)
    push!(out, [r.name, loc, format_trace_value(r.self_val, td.unit), format_trace_value(r.total_val, td.unit), string(round(r.self_pct, digits=1)) * "%"])
  end
  out
end

"Compute high-level summary stats for `td`."
trace_summary(td::TraceData) = begin
  (isempty(td.nodes) || td.total <= 0) && return TraceSummary(0.0, 0, length(td.spans), max(0, length(td.frames) - 1), 0, 0.0, 0.0, "", td.unit)
  max_d = maximum(n -> n.depth, td.nodes; init=0)
  gc_val = match_kind_total(td, FrameKind.gc)
  disp_val = match_kind_total(td, FrameKind.dispatch)
  hs = hotspots(td; by=:self, limit=1)
  top = isempty(hs) ? "" : hs[1].name
  samples = td.unit == :samples ? round(Int, td.total) : max(length(td.spans), count(n -> n.self_val > 0, td.nodes))
  TraceSummary(td.total, samples, length(td.spans), max(0, length(td.frames) - 1), max_d,
               gc_val / td.total * 100.0, disp_val / td.total * 100.0, top, td.unit)
end

"Non-overlapping total weight of subtrees rooted at frames of `kind`."
match_kind_total(td::TraceData, kind::FrameKind) = begin
  tot = 0.0
  stack = Int[1]
  while !isempty(stack)
    u = pop!(stack)
    if u > 1 && td.frames[td.nodes[u].frame].kind == kind
      tot += td.nodes[u].total_val
      continue
    end
    c = td.nodes[u].first_child
    while c != 0
      push!(stack, c)
      c = td.nodes[c].next_sibling
    end
  end
  tot
end

"Find frame IDs matching `query` (substring or `/regex/`) and their non-overlapping % of total."
matching_frames(td::TraceData, query::AbstractString) = begin
  q = strip(query)
  (isempty(q) || isempty(td.nodes) || td.total <= 0) && return (frames=Set{Int}(), pct=0.0)
  rx = if length(q) >= 2 && startswith(q, '/') && endswith(q, '/')
    try Regex(q[2:end-1], "i") catch; nothing end
  else
    nothing
  end
  low = lowercase(q)
  hits = Set{Int}()
  for (fid, f) in enumerate(td.frames)
    fid == 1 && continue
    matched = if rx !== nothing
      occursin(rx, f.name) || occursin(rx, f.file) || occursin(rx, f.mod)
    else
      occursin(low, lowercase(f.name)) || occursin(low, lowercase(f.file)) || occursin(low, lowercase(f.mod))
    end
    matched && push!(hits, fid)
  end
  isempty(hits) && return (frames=hits, pct=0.0)
  tot = 0.0
  stack = Int[1]
  while !isempty(stack)
    u = pop!(stack)
    if u > 1 && td.nodes[u].frame in hits
      tot += td.nodes[u].total_val
      continue
    end
    c = td.nodes[u].first_child
    while c != 0
      push!(stack, c)
      c = td.nodes[c].next_sibling
    end
  end
  (frames=hits, pct=tot / td.total * 100.0)
end

"Human-readable trace measurement for `val` in `unit` (`:us`, `:ms`, `:samples`, `:bytes`)."
format_trace_value(val::Real, unit::Symbol) = begin
  v = Float64(val)
  if unit == :us
    v >= 1_000_000 ? "$(round(v / 1_000_000, digits=2)) s" :
    v >= 1_000 ? "$(round(v / 1_000, digits=2)) ms" :
    "$(round(v, digits=1)) µs"
  elseif unit == :ms
    v >= 1_000 ? "$(round(v / 1_000, digits=2)) s" :
    v >= 1 ? "$(round(v, digits=2)) ms" :
    "$(round(v * 1_000, digits=1)) µs"
  elseif unit == :bytes
    v >= 1_048_576 ? "$(round(v / 1_048_576, digits=2)) MB" :
    v >= 1_024 ? "$(round(v / 1_024, digits=1)) KB" :
    "$(round(Int, v)) B"
  else
    n = round(Int, v)
    n == 1 ? "1 sample" : "$n samples"
  end
end
