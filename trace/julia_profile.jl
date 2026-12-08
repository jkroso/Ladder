# Live Julia profiling via stdlib `Profile`:
#
#   - `trace_from_profile(data, lidict)` converts Julia's raw IP sample buffer
#     into a `TraceData` call tree with automatic GC / runtime-dispatch / C /
#     Base / user frame classification.
#   - `profview(f)` and `@profview expr` sample a Julia call and return a
#     `ProfileResult` that Ladder renders inline as a `FlameView` in `julia`
#     code blocks and `result` blocks.
#   - `start_ladder_profile!` / `stop_ladder_profile!` sample Ladder itself in
#     the background and save a `.jlprof` snapshot for immediate inspection.

@use "github.com/jkroso/Prospects.jl" @def @property
@use Profile
@use Dates
const StackFrame = Base.StackTraces.StackFrame
@use "./profile" FrameKind TraceFrame FlameNode TraceData HotspotRow TraceSummary FramePool intern_frame! TreeBuilder add_stack! layout_flame! hotspots trace_summary save_jlprof format_trace_value classify_frame_name

export ProfileResult, classify_julia_frame, trace_from_profile, profview, @profview,
       resolve_source_path, LadderProfiler, LADDER_PROFILER,
       start_ladder_profile!, stop_ladder_profile!, ladder_profile_active, ladder_profile_elapsed

const PROFILE_LOCK = ReentrantLock()

"Result of a live `profview` / `@profview` run, rendered inline as a `FlameView` in Ladder."
struct ProfileResult
  data::TraceData
  duration_s::Float64
  label::String
end

@property ProfileResult.summary = trace_summary(self.data)
@property ProfileResult.samples = self.summary.samples
@property ProfileResult.gc_pct = self.summary.gc_pct
@property ProfileResult.dispatch_pct = self.summary.dispatch_pct
@property ProfileResult.hotspots = hotspots(self.data; by=:self)

Base.show(io::IO, r::ProfileResult) = begin
  s = r.summary
  dur = r.duration_s >= 1 ? "$(round(r.duration_s, digits=2)) s" : "$(round(r.duration_s * 1000, digits=1)) ms"
  print(io, "ProfileResult(", r.label, ": ", format_trace_value(s.total, s.unit), ", ", dur)
  s.gc_pct >= 0.5 && print(io, ", GC ", round(s.gc_pct, digits=1), "%")
  s.dispatch_pct >= 0.5 && print(io, ", dispatch ", round(s.dispatch_pct, digits=1), "%")
  print(io, ")")
end

# --- frame classification & source resolution --------------------------------------------------

"Classify a Julia `StackFrame` into GC, runtime dispatch, C, stdlib/Base, or user code."
classify_julia_frame(sf::StackFrame) = begin
  name = String(sf.func)
  file = String(sf.file)
  mod = sf.linfo isa Core.MethodInstance ? string(sf.linfo.def.module) : ""
  k = classify_frame_name(name, file, mod; from_c=sf.from_c)
  k != FrameKind.user && return k
  # Base source files often report bare relative names like "sort.jl" or "essentials.jl"
  if !isempty(file) && !isabspath(file) && !startswith(file, "./") && !isfile(file)
    found = try Base.find_source_file(file) catch; nothing end
    if found !== nothing && (occursin("/base/", found) || occursin("/stdlib/", found))
      return FrameKind.stdlib
    end
  end
  FrameKind.user
end

"Resolve a frame's file path to an existing local file (workspace or Julia Base/stdlib), or nothing."
resolve_source_path(file::AbstractString; root::AbstractString="") = begin
  s = strip(String(file))
  isempty(s) && return nothing
  p = expanduser(s)
  isfile(p) && return abspath(p)
  if !isempty(root)
    cand = abspath(root, p)
    isfile(cand) && return cand
  end
  found = try Base.find_source_file(p) catch; nothing end
  found !== nothing && isfile(found) && return abspath(found)
  nothing
end

# --- Profile.fetch() conversion ----------------------------------------------------------------

"Convert Julia's `Profile.fetch()` buffer and `lidict` into a `TraceData` call tree."
trace_from_profile(raw::AbstractVector{<:Integer}, lidict::AbstractDict; source::String="Julia Profile") = begin
  pool = FramePool()
  b = TreeBuilder(pool)
  ip_frames = Dict{UInt64,Vector{Int}}()
  lookup_ip(ip::UInt64) = get!(ip_frames, ip) do
    sfs = get(lidict, ip, nothing)
    (sfs === nothing || isempty(sfs)) && return Int[]
    fids = Int[]
    # StackTraces.lookup returns innermost-inlined frame first; reverse when pushing onto root-to-leaf stack
    for sf in sfs
      name = String(sf.func)
      file = String(sf.file)
      line = Int(sf.line)
      mod = sf.linfo isa Core.MethodInstance ? string(sf.linfo.def.module) : ""
      kind = classify_julia_frame(sf)
      push!(fids, intern_frame!(pool, name, file, line, mod, kind))
    end
    fids
  end

  n = length(raw)
  i = 1
  cur = UInt64[]
  samples = 0
  while i <= n
    w = UInt64(raw[i])
    if w == 0
      if !isempty(cur)
        # Raw sample is leaf-to-root; reverse to root-to-leaf
        stk = Int[]
        for j in length(cur):-1:1
          fids = lookup_ip(cur[j])
          for k in length(fids):-1:1
            push!(stk, fids[k])
          end
        end
        isempty(stk) || (add_stack!(b, stk, 1.0); samples += 1)
        empty!(cur)
      end
      # Skip Julia 1.8+ metadata blocks delimited by `0, 0`
      if i < n && raw[i+1] == 0
        i += 2
        while i <= n && (raw[i] == 0 || !haskey(lidict, UInt64(raw[i])))
          i += 1
        end
        continue
      end
    else
      push!(cur, w)
    end
    i += 1
  end
  if !isempty(cur)
    stk = Int[]
    for j in length(cur):-1:1
      fids = lookup_ip(cur[j])
      for k in length(fids):-1:1
        push!(stk, fids[k])
      end
    end
    isempty(stk) || (add_stack!(b, stk, 1.0); samples += 1)
  end

  td = TraceData(frames=pool.frames, nodes=b.nodes, unit=:samples, source=source, kind=:jlprof)
  layout_flame!(td)
  samples == 0 && (td.problem = "No samples captured (code finished faster than the sampling interval).")
  td
end

"Capture the current contents of Julia's `Profile` buffer as a `TraceData`."
capture_profile_data(; source::String="Julia Profile") = begin
  raw = try
    Profile.fetch(; include_meta=false)
  catch
    Profile.fetch()
  end
  isempty(raw) && return TraceData(source=source, kind=:jlprof, problem="No samples captured (code finished faster than the sampling interval).")
  lidict = Profile.getdict(raw)
  trace_from_profile(raw, lidict; source=source)
end

# --- live profview & @profview -----------------------------------------------------------------

"Run `f()` under Julia's sampling profiler and return a `ProfileResult` (rendered inline in Ladder)."
profview(f::Function; delay::Real=0.001, label::AbstractString="Julia Profile") = lock(PROFILE_LOCK) do
  Profile.clear()
  Profile.init(; delay=Float64(delay))
  t0 = time()
  try
    Profile.@profile f()
  finally
    # Ensure timer is stopped even if `f` throws
    try Profile.stop_timer() catch end
  end
  dt = time() - t0
  td = capture_profile_data(; source=String(label))
  ProfileResult(td, dt, String(label))
end

"Sample an expression with Julia's profiler and return an inline `ProfileResult` flamegraph."
macro profview(ex)
  lbl = first(string(ex), 60)
  :(profview(() -> $(esc(ex)); label=$lbl))
end

# --- background Ladder self-profiler -----------------------------------------------------------

@def mutable struct LadderProfiler
  active::Bool = false
  started::Float64 = 0.0
  seconds::Float64 = 5.0
  out_dir::String = tempdir()
  pending_path::String = ""
  pending_problem::String = ""
end

const LADDER_PROFILER = LadderProfiler()

ladder_profile_active() = LADDER_PROFILER.active
ladder_profile_elapsed() = LADDER_PROFILER.active ? max(0.0, time() - LADDER_PROFILER.started) : 0.0

"Start sampling Ladder itself for `seconds` seconds; finish via `stop_ladder_profile!`."
start_ladder_profile!(; seconds::Real=5.0, delay::Real=0.001, out_dir::AbstractString=tempdir()) = lock(PROFILE_LOCK) do
  LADDER_PROFILER.active && return false
  Profile.clear()
  Profile.init(; delay=Float64(delay))
  LADDER_PROFILER.active = true
  LADDER_PROFILER.started = time()
  LADDER_PROFILER.seconds = Float64(seconds)
  LADDER_PROFILER.out_dir = String(out_dir)
  LADDER_PROFILER.pending_path = ""
  LADDER_PROFILER.pending_problem = ""
  Profile.start_timer()
  true
end

"Stop sampling Ladder, save the `.jlprof` snapshot, and return `(path, td)`."
stop_ladder_profile!() = lock(PROFILE_LOCK) do
  LADDER_PROFILER.active || return ("", TraceData(problem="Ladder profiler is not running."))
  try Profile.stop_timer() catch end
  LADDER_PROFILER.active = false
  td = capture_profile_data(; source="Ladder")
  stamp = Dates.format(Dates.now(), "yyyy-mm-dd-HHMMSS")
  path = joinpath(LADDER_PROFILER.out_dir, "ladder-profile-$stamp.jlprof")
  if isempty(td.problem)
    try
      save_jlprof(path, td)
      LADDER_PROFILER.pending_path = path
    catch err
      LADDER_PROFILER.pending_problem = sprint(showerror, err)
      return ("", TraceData(problem=LADDER_PROFILER.pending_problem))
    end
  else
    LADDER_PROFILER.pending_problem = td.problem
    return ("", td)
  end
  (path, td)
end
