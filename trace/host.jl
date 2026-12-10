# Native Ladder wiring for profiles/traces and structured logs:
#
#   - `view` block embeds (`file_embed`, `embed_tables`, `embed_names`, `embed_names_version`, `embed_html`)
#   - Palette commands: `Profile Expression`, `Profile Ladder`, `Stop Profiling Ladder`
#   - Frame tick (`profile_tick!`) that finishes timed Ladder self-profiles and opens the `.jlprof` tab

@use "github.com/jkroso/URI.jl/FS" => FS
@use "../base" exports...
@use "../additions" add_command! each_frame!
@use "../code/run_code" julia_code julia_lines statements outcome!
@use "./profile" TRACES is_trace_json is_trace_file hotspots_table trace_summary format_trace_value layout_flame!
@use "./logs" LOGS is_log_file logs_table logs_summary level_name format_log_time read_log_line
@use "./julia_profile" LADDER_PROFILER start_ladder_profile! stop_ladder_profile! ladder_profile_active ladder_profile_elapsed
@use "./flame_view" FlameView flame_view_for flame_data frame_fill
@use "./logs_view" LogsView logs_view_for
@use "../html_runtime" wrap_live

export TraceFile, LogFile, profile_expression!, profile_ladder!, stop_profiling_ladder!, profile_tick!

const TraceFile = Union{(FS.File{Symbol(x)} for d in TRACES for x in (d[2:end], uppercase(d[2:end])))...}
const LogFile = Union{(FS.File{Symbol(x)} for d in LOGS for x in (d[2:end], uppercase(d[2:end])))...}
const JsonFile = Union{FS.File{:json}, FS.File{:JSON}}

# --- `view` block embeds & sheet/table integration ---------------------------------------------

file_embed(v, o::TraceFile) = flame_view_for(string(o.path); compact=true)
file_embed(v, o::LogFile) = logs_view_for(string(o.path); compact=true)
file_embed(v, o::JsonFile) = (p = string(o.path); is_trace_json(p) ? flame_view_for(p; compact=true) : nothing)

embed_names_version(fv::FlameView) = hash((fv.path, fv.mtime, fv.hide_c))
embed_names_version(lv::LogsView) = hash((lv.path, lv.index.indexed_bytes, lv.index.mtime))

embed_tables(fv::FlameView) = begin
  td = flame_data(fv)
  isempty(td.problem) ? [("Hotspots", hotspots_table(td))] : Tuple{String,Vector{Vector{String}}}[]
end

embed_tables(lv::LogsView) = begin
  isempty(lv.index.problem) ? [("Logs", logs_table(lv.index; limit=5_000))] : Tuple{String,Vector{Vector{String}}}[]
end

embed_names(fv::FlameView, stem) = begin
  td = flame_data(fv)
  isempty(td.problem) || return Tuple{String,String}[]
  s = trace_summary(td)
  gc = round(s.gc_pct, digits=1)
  disp = round(s.dispatch_pct, digits=1)
  out = Tuple{String,String}[
    (stem, "(total = $(round(s.total, digits=2)), samples = $(s.samples), gc_pct = $gc, dispatch_pct = $disp)"),
    ("$stem total", string(round(s.total, digits=2))),
    ("$stem samples", string(s.samples)),
    ("$stem gc pct", string(gc)),
    ("$stem dispatch pct", string(disp)),
  ]
  out
end

embed_names(lv::LogsView, stem) = begin
  isempty(lv.index.problem) || return Tuple{String,String}[]
  s = logs_summary(lv.index)
  rate = round(s.error_rate, digits=1)
  fields = ["lines = $(s.lines)", "errors = $(s.errors)", "warns = $(s.warns)", "error_rate = $rate"]
  out = Tuple{String,String}[
    ("$stem lines", string(s.lines)),
    ("$stem errors", string(s.errors)),
    ("$stem warns", string(s.warns)),
    ("$stem error rate", string(rate)),
  ]
  if s.has_latency
    p50, p95, p99 = round(s.p50_ms, digits=1), round(s.p95_ms, digits=1), round(s.p99_ms, digits=1)
    append!(fields, ["p50_ms = $p50", "p95_ms = $p95", "p99_ms = $p99"])
    push!(out, ("$stem p50 ms", string(p50)), ("$stem p95 ms", string(p95)), ("$stem p99 ms", string(p99)))
  end
  pushfirst!(out, (stem, "(" * join(fields, ", ") * ")"))
  out
end

embed_html(fv::FlameView) = begin
  td = flame_data(fv)
  isempty(td.problem) || return nothing
  s = trace_summary(td)
  summary = "$(basename(fv.path)) — $(format_trace_value(s.total, s.unit)) ($(s.frame_count) frames)"
  fallback = "<p><strong>Trace:</strong> $(escaped(summary))</p><div class=\"ld-flame-stage\"></div>"
  isempty(td.nodes) && return fallback
  # Ensure x0/x1 layout is computed
  td.nodes[1].x1 == 0 && layout_flame!(td)
  nodes = Dict{String,Any}[]
  for (i, nd) in enumerate(td.nodes)
    i == 1 && continue
    (nd.x1 - nd.x0) < 0.001 && continue
    fr = 1 <= nd.frame <= length(td.frames) ? td.frames[nd.frame] : nothing
    nm = fr === nothing ? "frame" : fr.name
    col = fr === nothing ? "#e07b53" : css_colour(frame_fill(fr, fv.colour_by))
    push!(nodes, Dict("x0" => round(nd.x0, digits=5), "x1" => round(nd.x1, digits=5), "d" => nd.depth - 1,
                      "name" => nm, "total" => nd.total_val, "self" => nd.self_val,
                      "totalText" => format_trace_value(nd.total_val, td.unit),
                      "selfText" => format_trace_value(nd.self_val, td.unit), "color" => col))
    length(nodes) >= 1500 && break
  end
  wrap_live("flame", fallback, Dict("nodes" => nodes, "total" => max(td.total, 1.0), "unit" => string(td.unit), "summary" => summary))
end

embed_html(lv::LogsView) = begin
  isempty(lv.index.problem) || return nothing
  s = logs_summary(lv.index)
  summary = "$(basename(lv.path)) — $(commas(s.lines)) lines, $(commas(s.errors)) errors"
  fallback = "<p><strong>Logs:</strong> $(escaped(summary))</p>"
  entries = Dict{String,Any}[]
  for idx in 1:min(length(lv.index.entries), 500)
    en = lv.index.entries[idx]
    raw = try read_log_line(lv.index, idx) catch; "" end
    push!(entries, Dict("time" => isnan(en.ts_ms) ? "" : format_log_time(en.ts_ms),
                        "level" => lowercase(level_name(en.level)), "msg" => en.preview, "raw" => raw))
  end
  wrap_live("logs", fallback, Dict("entries" => entries, "summary" => summary))
end

# --- Palette commands & Ladder self-profiler tick ----------------------------------------------

"Profile the Julia expression at the caret and show its flamegraph in the outcome box."
profile_expression!(e) = begin
  b = e.buf
  if caretless(b) || readonly(b)
    say_result!(e, "Put the caret in a Julia code block or .jl file to profile an expression.")
    return false
  end
  found = julia_code(b, b.caret[1])
  if found === nothing || julia_code(b, b.anchor[1]) != found
    say_result!(e, "Put the caret in a Julia code block or .jl file to profile an expression.")
    return false
  end
  from, to = found
  lo, hi = minmax(b.caret, b.anchor)
  rng, code = if lo != hi
    c = excerpt(b, lo, hi)
    until = hi[2] == 0 && hi[1] > lo[1] ? hi[1] - 1 : hi[1]
    (lo[1]:until, c)
  else
    runs = [r .+ (from - 1) for r in statements(julia_lines(b, from, to))]
    i = b.caret[1]
    k = findfirst(r -> i in r, runs)
    k === nothing && (k = findlast(r -> last(r) < i, runs))
    k === nothing ? (0:0, "") : (runs[k], join(b.lines[runs[k]], "\n"))
  end
  if isempty(strip(code)) || first(rng) < from || last(rng) > to
    say_result!(e, "No Julia expression found at the caret.")
    return false
  end
  lbl = first(replace(strip(code), '\n' => ' '), 50)
  wrapped = "profview(() -> begin\n" * code * "\nend; label=$(repr(lbl)))"
  outcome!(e, rng, wrapped)
  touch!(e)
  true
end

"Start sampling Ladder itself for 5 seconds and open the captured `.jlprof` flamegraph."
profile_ladder!(e) = begin
  if ladder_profile_active()
    say_result!(e, "Ladder is already being profiled ($(round(ladder_profile_elapsed(), digits=1)) s).")
    return false
  end
  start_ladder_profile!(; seconds=5.0)
  say_result!(e, "Profiling Ladder for 5 seconds…")
  true
end

"Stop profiling Ladder early and open the captured `.jlprof` flamegraph."
stop_profiling_ladder!(e) = begin
  if !ladder_profile_active()
    say_result!(e, "Ladder isn't being profiled right now.")
    return false
  end
  path, td = stop_ladder_profile!()
  if !isempty(path) && isfile(path)
    show_path!(e, path)
    say_result!(e, "Opened $(basename(path)).")
    return true
  end
  say_result!(e, isempty(td.problem) ? "No profile samples were captured." : td.problem)
  false
end

"Check if a timed Ladder self-profile has finished and open its `.jlprof` in `e`."
profile_tick!(e) = begin
  ladder_profile_active() || return
  if ladder_profile_elapsed() >= LADDER_PROFILER.seconds
    path, td = stop_ladder_profile!()
    if !isempty(path) && isfile(path)
      show_path!(e, path)
      say_result!(e, "Profile ready: $(basename(path)).")
    else
      say_result!(e, isempty(td.problem) ? "No profile samples were captured." : td.problem)
    end
  end
end

works_here(e, ::Val{:profile_expression}) = begin
  b = e.buf
  !caretless(b) && !readonly(b) && (found = julia_code(b, b.caret[1]); found !== nothing && julia_code(b, b.anchor[1]) == found)
end
works_here(e, ::Val{:stop_profiling_ladder}) = ladder_profile_active()
add_command!(profile_expression!, name=:profile_expression, title="Profile the Julia expression at the caret and show its flamegraph")
add_command!(profile_ladder!, name=:profile_ladder, title="Profile Ladder for 5 seconds and open the flamegraph")
add_command!(stop_profiling_ladder!, name=:stop_profiling_ladder, title="Stop profiling Ladder now and open the flamegraph")
each_frame!(profile_tick!)
