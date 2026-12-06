# Streaming byte-offset indexer and query engine for structured `.jsonl` and
# `.ndjson` log files.
#
# Scans raw bytes line-by-line once without materialising a `JSONObject` per
# row, keeping only compact `LogEntry` metadata in memory and parsing full JSON
# rows lazily from `(offset, len)` behind a bounded LRU cache. Supports live
# tailing (`refresh_logs!`), time-bucket histograms, rich search queries, and
# tabular export for Ladder's `filter`, `chart`, and `file_ways`.

@use "github.com/jkroso/Prospects.jl" @def ["Enum" @Enum]
@use "github.com/jkroso/JSON.jl" JSONObject JSONNumber json_value write_json
@use Dates
@use Statistics: quantile

export LOGS, LogLevel, ALL_LEVELS, level_bit, level_name, LogEntry, LogIndex,
       LogHistogramData, LogSummary,
       is_log_file, index_logs, refresh_logs!, read_log_line, read_log_json,
       filter_logs, log_histogram, logs_table, logs_summary, format_log_time,
       load_logs

const LOGS = (".jsonl", ".ndjson")
const MAX_JSON_CACHE = 256
const MAX_PREVIEW_CHARS = 220

@Enum LogLevel trace debug info warn error fatal raw

level_code(l::LogLevel) = l == LogLevel.trace ? UInt8(0) :
                          l == LogLevel.debug ? UInt8(1) :
                          l == LogLevel.info  ? UInt8(2) :
                          l == LogLevel.warn  ? UInt8(3) :
                          l == LogLevel.error ? UInt8(4) :
                          l == LogLevel.fatal ? UInt8(5) : UInt8(6)
Base.UInt8(l::LogLevel) = level_code(l)
Base.Int(l::LogLevel) = Int(level_code(l))

const ALL_LEVELS = UInt8(0x7f)
const LEVEL_NAMES = ("TRACE", "DEBUG", "INFO", "WARN", "ERROR", "FATAL", "RAW")

level_bit(l::LogLevel) = UInt8(1) << UInt8(l)
level_bit(c::UInt8) = UInt8(1) << c
level_name(c::UInt8) = 0 <= c < length(LEVEL_NAMES) ? LEVEL_NAMES[Int(c)+1] : "RAW"
level_name(l::LogLevel) = level_name(UInt8(l))

is_log_file(path::AbstractString) = lowercase(splitext(path)[2]) in LOGS

"Compact indexed metadata for one line of a `.jsonl`/`.ndjson` file."
struct LogEntry
  offset::Int64
  len::Int32
  line_no::Int32
  ts_ms::Float64
  level::UInt8
  service_id::UInt16
  latency_ms::Float64
  preview::String
  is_json::Bool
end

"Bounded LRU cache for lazily parsed `JSONObject` rows."
mutable struct RowCache
  items::Dict{Int,Any}
  order::Vector{Int}
  cap::Int
end
RowCache(cap::Int=MAX_JSON_CACHE) = RowCache(Dict{Int,Any}(), Int[], cap)

cache_get(c::RowCache, k::Int) = begin
  haskey(c.items, k) || return (false, nothing)
  idx = findfirst(==(k), c.order)
  idx !== nothing && (deleteat!(c.order, idx); push!(c.order, k))
  (true, c.items[k])
end

cache_put!(c::RowCache, k::Int, v) = begin
  c.items[k] = v
  idx = findfirst(==(k), c.order)
  idx !== nothing && deleteat!(c.order, idx)
  push!(c.order, k)
  while length(c.order) > c.cap
    delete!(c.items, popfirst!(c.order))
  end
  v
end

cache_clear!(c::RowCache) = (empty!(c.items); empty!(c.order); c)

"Streaming byte-offset index over a `.jsonl`/`.ndjson` file."
@def mutable struct LogIndex
  path::String = ""
  entries::Vector{LogEntry} = LogEntry[]
  services::Vector{String} = String[]
  service_map::Dict{String,UInt16} = Dict{String,UInt16}()
  service_counts::Vector{Int} = Int[]
  level_counts::Vector{Int} = zeros(Int, 7)
  indexed_bytes::Int64 = 0
  mtime::Float64 = 0.0
  min_ts::Float64 = Inf
  max_ts::Float64 = -Inf
  has_ts::Bool = false
  cache::RowCache = RowCache()
  problem::String = ""
end

"Stacked time-bucket counts for the log histogram."
struct LogHistogramData
  t_min::Float64
  t_max::Float64
  buckets::Int
  counts::Vector{Vector{Int}}   # counts[b][lvl_1based]
  totals::Vector{Int}
  max_bucket::Int
end

"High-level log statistics for toolbars, previews, and Ladder sheets."
struct LogSummary
  lines::Int
  errors::Int
  warns::Int
  error_rate::Float64
  has_latency::Bool
  p50_ms::Float64
  p95_ms::Float64
  p99_ms::Float64
  bytes::Int64
end

# --- schema sniffing helpers -------------------------------------------------------------------

const TS_KEYS = ("ts", "timestamp", "time", "@timestamp", "datetime", "created_at", "date", "t")
const LVL_KEYS = ("level", "severity", "lvl", "log.level", "status", "levelname")
const SVC_KEYS = ("service", "logger", "component", "module", "app", "source", "name", "role", "type")
const MSG_KEYS = ("msg", "message", "event", "summary", "text", "error", "err")
const LAT_KEYS = ("duration_ms", "latency_ms", "elapsed_ms", "duration", "latency", "elapsed", "took_ms")

"Normalize a level string or Pino/Bunyan numeric level into `UInt8(LogLevel)`."
parse_level_str(s::AbstractString) = begin
  low = lowercase(strip(s))
  low in ("trace", "trc", "finest", "10") && return UInt8(LogLevel.trace)
  low in ("debug", "dbg", "fine", "20") && return UInt8(LogLevel.debug)
  low in ("info", "inf", "notice", "ok", "30") && return UInt8(LogLevel.info)
  low in ("warn", "warning", "wrn", "40") && return UInt8(LogLevel.warn)
  low in ("error", "err", "fail", "failed", "50") && return UInt8(LogLevel.error)
  low in ("fatal", "crit", "critical", "panic", "emerg", "60") && return UInt8(LogLevel.fatal)
  UInt8(LogLevel.info)
end

parse_level_num(x::Float64) = begin
  x <= 15 && return UInt8(LogLevel.trace)
  x <= 25 && return UInt8(LogLevel.debug)
  x <= 35 && return UInt8(LogLevel.info)
  x <= 45 && return UInt8(LogLevel.warn)
  x <= 55 && return UInt8(LogLevel.error)
  UInt8(LogLevel.fatal)
end

"Parse a numeric Unix timestamp (s, ms, µs, or ns) into epoch milliseconds."
parse_ts_num(x::Float64) = begin
  (!isfinite(x) || x <= 0) && return NaN
  x > 1e17 && return x / 1e6
  x > 1e14 && return x / 1e3
  x > 1e11 && return x
  x > 1e8 && return x * 1e3
  NaN
end

const UNIX_EPOCH_MS = Dates.value(Dates.DateTime(1970, 1, 1))

"Fast parser for ISO-8601 timestamp strings into epoch milliseconds (or `NaN`)."
parse_ts_str(s::AbstractString) = begin
  n = ncodeunits(s)
  n < 10 && return NaN
  # Check YYYY-MM-DD prefix
  (codeunit(s, 5) == UInt8('-') && codeunit(s, 8) == UInt8('-')) || return NaN
  d2(i) = (Int(codeunit(s, i)) - 48) * 10 + (Int(codeunit(s, i+1)) - 48)
  d4(i) = d2(i) * 100 + d2(i+2)
  yr = d4(1); mo = d2(6); dy = d2(9)
  (1970 <= yr <= 2200 && 1 <= mo <= 12 && 1 <= dy <= 31) || return NaN
  hr = 0; mn = 0; sc = 0; ms = 0
  if n >= 19 && (codeunit(s, 11) == UInt8('T') || codeunit(s, 11) == UInt8(' ')) &&
     codeunit(s, 14) == UInt8(':') && codeunit(s, 17) == UInt8(':')
    hr = d2(12); mn = d2(15); sc = d2(18)
    (0 <= hr <= 23 && 0 <= mn <= 59 && 0 <= sc <= 60) || return NaN
    p = 20
    if p <= n && codeunit(s, p) == UInt8('.')
      p += 1
      frac = 0
      scale = 100
      while p <= n && UInt8('0') <= codeunit(s, p) <= UInt8('9')
        if scale >= 1
          frac += (Int(codeunit(s, p)) - 48) * scale
          scale ÷= 10
        end
        p += 1
      end
      ms = frac
    end
    tz_ms = 0
    if p + 5 <= n && (codeunit(s, p) == UInt8('+') || codeunit(s, p) == UInt8('-'))
      sgn = codeunit(s, p) == UInt8('+') ? 1 : -1
      th = d2(p + 1)
      tm = codeunit(s, p + 3) == UInt8(':') ? d2(p + 4) : d2(p + 3)
      tz_ms = sgn * (th * 60 + tm) * 60_000
    end
    dt = try Dates.DateTime(yr, mo, dy, hr, mn, min(sc, 59), ms) catch; return NaN end
    return Float64(Dates.value(dt) - UNIX_EPOCH_MS - tz_ms)
  end
  dt = try Dates.DateTime(yr, mo, dy) catch; return NaN end
  Float64(Dates.value(dt) - UNIX_EPOCH_MS)
end

# --- fast single-pass top-level JSON line sniffer ----------------------------------------------

skip_ws(buf::Vector{UInt8}, i::Int, hi::Int) = begin
  while i <= hi && (buf[i] == 0x20 || buf[i] == 0x09 || buf[i] == 0x0d || buf[i] == 0x0a)
    i += 1
  end
  i
end

"Decode a JSON string starting at opening quote `i`; returns `(str, next_i)` or `(nothing, 0)`."
read_jstr(buf::Vector{UInt8}, i::Int, hi::Int) = begin
  (i <= hi && buf[i] == UInt8('"')) || return (nothing, 0)
  i += 1
  start = i
  has_esc = false
  while i <= hi
    c = buf[i]
    if c == UInt8('\\')
      has_esc = true
      i += 2
      continue
    elseif c == UInt8('"')
      raw = String(buf[start:i-1])
      if !has_esc
        return (raw, i + 1)
      end
      # Unescape via JSON parser on just this string slice
      val = try json_value(buf[start-1:i]) catch; raw end
      return (val isa AbstractString ? String(val) : raw, i + 1)
    end
    i += 1
  end
  (nothing, 0)
end

"Skip any JSON value starting at `i`; returns `(next_i, ok)`."
skip_jval(buf::Vector{UInt8}, i::Int, hi::Int) = begin
  i = skip_ws(buf, i, hi)
  i > hi && return (0, false)
  c = buf[i]
  if c == UInt8('"')
    i += 1
    while i <= hi
      b = buf[i]
      if b == UInt8('\\')
        i += 2
      elseif b == UInt8('"')
        return (i + 1, true)
      else
        i += 1
      end
    end
    return (0, false)
  elseif c == UInt8('{') || c == UInt8('[')
    depth = 0
    in_str = false
    while i <= hi
      b = buf[i]
      if in_str
        if b == UInt8('\\')
          i += 2
          continue
        elseif b == UInt8('"')
          in_str = false
        end
      else
        if b == UInt8('"')
          in_str = true
        elseif b == UInt8('{') || b == UInt8('[')
          depth += 1
        elseif b == UInt8('}') || b == UInt8(']')
          depth -= 1
          depth == 0 && return (i + 1, true)
        end
      end
      i += 1
    end
    return (0, false)
  else
    start = i
    while i <= hi && !(buf[i] in (UInt8(','), UInt8('}'), UInt8(']'), 0x20, 0x09, 0x0d, 0x0a))
      i += 1
    end
    return (i, i > start)
  end
end

truncate_preview(s::AbstractString) = begin
  clean = replace(s, '\n' => ' ', '\r' => ' ', '\t' => ' ')
  length(clean) > MAX_PREVIEW_CHARS ? first(clean, MAX_PREVIEW_CHARS - 1) * "…" : String(clean)
end

"Sniff top-level fields of a JSON object in `buf[lo:hi]` without allocating a `JSONObject`."
sniff_json_line(buf::Vector{UInt8}, lo::Int, hi::Int) = begin
  i = skip_ws(buf, lo, hi)
  (i <= hi && buf[i] == UInt8('{')) || return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
  i = skip_ws(buf, i + 1, hi)
  ts_ms = NaN
  lvl = UInt8(LogLevel.info)
  has_lvl = false
  svc = ""
  lat = NaN
  msg = ""
  fallback = String[]

  if i <= hi && buf[i] == UInt8('}')
    return (true, ts_ms, lvl, svc, lat, "{}")
  end

  while i <= hi
    key, next_i = read_jstr(buf, i, hi)
    key === nothing && return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
    i = skip_ws(buf, next_i, hi)
    (i <= hi && buf[i] == UInt8(':')) || return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
    i = skip_ws(buf, i + 1, hi)
    i > hi && return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")

    lk = lowercase(key)
    c = buf[i]
    val_end = i
    ok = true

    if c == UInt8('"')
      sval, val_end = read_jstr(buf, i, hi)
      sval === nothing && return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
      if isnan(ts_ms) && lk in TS_KEYS
        ts_ms = parse_ts_str(sval)
      elseif !has_lvl && lk in LVL_KEYS
        lvl = parse_level_str(sval)
        has_lvl = true
      elseif isempty(svc) && lk in SVC_KEYS
        svc = sval
      elseif isempty(msg) && lk in MSG_KEYS
        msg = sval
      elseif length(fallback) < 4 && !(lk in TS_KEYS) && !(lk in LVL_KEYS) && !(lk in SVC_KEYS)
        push!(fallback, "$key=$(length(sval) > 40 ? first(sval, 39) * "…" : sval)")
      end
    elseif c == UInt8('{') || c == UInt8('[')
      val_end, ok = skip_jval(buf, i, hi)
      ok || return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
    else
      val_end, ok = skip_jval(buf, i, hi)
      ok || return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
      tok = String(buf[i:val_end-1])
      num = tryparse(Float64, tok)
      if num !== nothing
        if isnan(ts_ms) && lk in TS_KEYS
          ts_ms = parse_ts_num(num)
        elseif !has_lvl && lk in LVL_KEYS
          lvl = parse_level_num(num)
          has_lvl = true
        elseif isnan(lat) && lk in LAT_KEYS
          lat = lk in ("duration", "latency", "elapsed") && num < 10.0 ? num * 1000.0 : num
        elseif length(fallback) < 4 && !(lk in TS_KEYS) && !(lk in LVL_KEYS)
          push!(fallback, "$key=$tok")
        end
      elseif length(fallback) < 4 && tok in ("true", "false", "null")
        push!(fallback, "$key=$tok")
      elseif !(tok in ("true", "false", "null"))
        return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
      end
    end

    i = skip_ws(buf, val_end, hi)
    i > hi && return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
    if buf[i] == UInt8(',')
      i = skip_ws(buf, i + 1, hi)
    elseif buf[i] == UInt8('}')
      i = skip_ws(buf, i + 1, hi)
      i <= hi && return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
      prev = !isempty(msg) ? truncate_preview(msg) : !isempty(fallback) ? truncate_preview(join(fallback, "  ")) : truncate_preview(String(buf[lo:hi]))
      return (true, ts_ms, lvl, svc, lat, prev)
    else
      return (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
    end
  end
  (false, NaN, UInt8(LogLevel.raw), "", NaN, "")
end

intern_service!(idx::LogIndex, name::AbstractString) = begin
  isempty(name) && return UInt16(0)
  s = String(name)
  id = get(idx.service_map, s, UInt16(0))
  if id == 0
    length(idx.services) >= 65534 && return UInt16(0)
    push!(idx.services, s)
    push!(idx.service_counts, 1)
    id = UInt16(length(idx.services))
    idx.service_map[s] = id
  else
    idx.service_counts[id] += 1
  end
  id
end

# --- indexing & incremental live tailing -------------------------------------------------------

scan_range!(idx::LogIndex, buf::Vector{UInt8}, base_offset::Int64) = begin
  n = length(buf)
  pos = 1
  while pos <= n
    nl = something(findnext(==(0x0a), buf, pos), n + 1)
    hi = nl - 1
    while hi >= pos && buf[hi] == 0x0d
      hi -= 1
    end
    if hi >= pos
      # Trim pure whitespace check
      first_nw = skip_ws(buf, pos, hi)
      if first_nw <= hi
        is_j, ts_ms, lvl, svc, lat, prev = sniff_json_line(buf, pos, hi)
        if !is_j
          prev = truncate_preview(String(buf[pos:hi]))
        end
        sid = is_j ? intern_service!(idx, svc) : UInt16(0)
        line_no = Int32(length(idx.entries) + 1)
        off = base_offset + Int64(pos - 1)
        len = Int32(hi - pos + 1)
        push!(idx.entries, LogEntry(off, len, line_no, ts_ms, lvl, sid, lat, prev, is_j))
        idx.level_counts[Int(lvl)+1] += 1
        if isfinite(ts_ms)
          idx.has_ts = true
          ts_ms < idx.min_ts && (idx.min_ts = ts_ms)
          ts_ms > idx.max_ts && (idx.max_ts = ts_ms)
        end
      end
    end
    pos = nl + 1
  end
  idx
end

reset_index!(idx::LogIndex) = begin
  empty!(idx.entries)
  empty!(idx.services)
  empty!(idx.service_map)
  empty!(idx.service_counts)
  fill!(idx.level_counts, 0)
  idx.indexed_bytes = 0
  idx.min_ts = Inf
  idx.max_ts = -Inf
  idx.has_ts = false
  cache_clear!(idx.cache)
  idx.problem = ""
  idx
end

"Scan and index a `.jsonl` or `.ndjson` file from byte 0."
index_logs(path::AbstractString) = begin
  idx = LogIndex(path=String(path))
  isfile(path) || (idx.problem = "File not found: $(basename(path))"; return idx)
  try
    st = stat(path)
    sz = Int64(st.size)
    idx.mtime = Float64(st.mtime)
    if sz > 0
      buf = open(io -> read(io), path)
      scan_range!(idx, buf, Int64(0))
      idx.indexed_bytes = Int64(length(buf))
    end
  catch err
    idx.problem = "Can't read $(basename(path)): $(sprint(showerror, err))"
  end
  idx
end

"Incrementally index newly appended bytes, or reset and re-index on file truncation/rotation. Returns `true` if updated."
refresh_logs!(idx::LogIndex) = begin
  isfile(idx.path) || return false
  st = try stat(idx.path) catch; return false end
  sz = Int64(st.size)
  mt = Float64(st.mtime)
  if sz == idx.indexed_bytes && mt == idx.mtime
    return false
  end
  if sz < idx.indexed_bytes
    reset_index!(idx)
    buf = try open(io -> read(io), idx.path) catch; return false end
    scan_range!(idx, buf, Int64(0))
    idx.indexed_bytes = Int64(length(buf))
    idx.mtime = mt
    return true
  elseif sz > idx.indexed_bytes
    delta = try
      open(idx.path, "r") do io
        seek(io, idx.indexed_bytes)
        read(io)
      end
    catch
      return false
    end
    isempty(delta) && (idx.mtime = mt; return false)
    scan_range!(idx, delta, idx.indexed_bytes)
    idx.indexed_bytes += Int64(length(delta))
    idx.mtime = mt
    return true
  else
    # Same size, newer mtime (possible in-place overwrite of identical length)
    reset_index!(idx)
    buf = try open(io -> read(io), idx.path) catch; return false end
    scan_range!(idx, buf, Int64(0))
    idx.indexed_bytes = Int64(length(buf))
    idx.mtime = mt
    return true
  end
end

# Cached loader for Ladder previews & filter/file_ways
const LOG_INDEX_CACHE = Dict{String,LogIndex}()

"Load (or refresh) the cached `LogIndex` for `path`."
load_logs(path::AbstractString) = begin
  key = String(path)
  kept = get(LOG_INDEX_CACHE, key, nothing)
  if kept !== nothing
    refresh_logs!(kept)
    return kept
  end
  idx = index_logs(key)
  length(LOG_INDEX_CACHE) >= 8 && empty!(LOG_INDEX_CACHE)
  LOG_INDEX_CACHE[key] = idx
end

# --- lazy line & JSON loading ------------------------------------------------------------------

"Read the raw text of entry `i` from disk using its indexed byte offset."
read_log_line(idx::LogIndex, i::Int) = begin
  (1 <= i <= length(idx.entries) && isfile(idx.path)) || return ""
  en = idx.entries[i]
  try
    open(idx.path, "r") do io
      seek(io, en.offset)
      String(read(io, en.len))
    end
  catch
    ""
  end
end

"Lazily parse and LRU-cache entry `i` as a `JSONObject` (or `nothing` if malformed)."
read_log_json(idx::LogIndex, i::Int) = begin
  (1 <= i <= length(idx.entries)) || return nothing
  en = idx.entries[i]
  en.is_json || return nothing
  hit, val = cache_get(idx.cache, i)
  hit && return val
  raw = read_log_line(idx, i)
  parsed = isempty(raw) ? nothing : try json_value(Vector{UInt8}(raw)) catch; nothing end
  cache_put!(idx.cache, i, parsed)
end

# --- search, filtering & histogram -------------------------------------------------------------

struct LogQuery
  levels::UInt8          # 0 = unspecified
  service::String        # "" = unspecified
  terms::Vector{String}  # lowercase substrings to match in raw line
  kv::Vector{Tuple{String,String}}   # key=val pairs
  regex::Union{Nothing,Regex}
end

"Parse a search query supporting plain words, `level:warn`, `service=api`, `key=val`, and `/regex/`."
parse_log_query(q::AbstractString) = begin
  s = strip(q)
  isempty(s) && return LogQuery(0x00, "", String[], Tuple{String,String}[], nothing)
  if length(s) >= 2 && startswith(s, '/') && endswith(s, '/')
    rx = try Regex(s[2:end-1], "i") catch; nothing end
    return LogQuery(0x00, "", rx === nothing ? [lowercase(s)] : String[], Tuple{String,String}[], rx)
  end
  lvl_mask = UInt8(0)
  svc = ""
  terms = String[]
  kv = Tuple{String,String}[]
  for tok in split(s)
    m = match(r"^([A-Za-z0-9_.\-@]+)[:=](.+)$", tok)
    if m !== nothing
      k, v = lowercase(m[1]), lowercase(String(strip(m[2], '"')))
      if k in ("level", "lvl", "severity")
        lvl_mask |= level_bit(parse_level_str(v))
      elseif k in ("service", "svc", "component", "source", "logger")
        svc = v
      else
        push!(kv, (k, v))
      end
    else
      push!(terms, lowercase(tok))
    end
  end
  LogQuery(lvl_mask, svc, terms, kv, nothing)
end

line_matches_query(raw::AbstractString, q::LogQuery) = begin
  if q.regex !== nothing
    return occursin(q.regex, raw)
  end
  low = lowercase(raw)
  for t in q.terms
    occursin(t, low) || return false
  end
  for (k, v) in q.kv
    (occursin("\"$k\"", low) && occursin(v, low)) || return false
  end
  true
end

"Return 1-based indices into `idx.entries` matching level mask, services, time range, and query."
filter_logs(idx::LogIndex; levels::UInt8=ALL_LEVELS, services::Union{Nothing,AbstractSet{UInt16}}=nothing,
            t_min::Float64=-Inf, t_max::Float64=Inf, query::AbstractString="") = begin
  q = parse_log_query(query)
  eff_levels = q.levels != 0 ? (levels & q.levels) : levels
  need_raw = q.regex !== nothing || !isempty(q.terms) || !isempty(q.kv)
  svc_filter_id = UInt16(0)
  if !isempty(q.service)
    # Find matching service IDs by substring
    for (sid, sname) in enumerate(idx.services)
      lowercase(sname) == q.service && (svc_filter_id = UInt16(sid); break)
    end
    svc_filter_id == 0 && return Int[]
  end

  out = Int[]
  has_time_bound = isfinite(t_min) || isfinite(t_max)
  # First pass: fast metadata check
  cands = Int[]
  for (i, en) in enumerate(idx.entries)
    (eff_levels & level_bit(en.level)) == 0 && continue
    if services !== nothing && !isempty(services) && !(en.service_id in services)
      continue
    end
    if svc_filter_id != 0 && en.service_id != svc_filter_id
      continue
    end
    if has_time_bound
      (isfinite(en.ts_ms) && t_min <= en.ts_ms <= t_max) || continue
    end
    if need_raw
      push!(cands, i)
    else
      push!(out, i)
    end
  end
  need_raw || return out
  isempty(cands) && return out

  # Second pass: open file once and check preview / raw bytes for surviving candidates
  isfile(idx.path) || return out
  open(idx.path, "r") do io
    buf = UInt8[]
    for i in cands
      en = idx.entries[i]
      # Fast path: plain substring terms already present in preview skip disk read
      if q.regex === nothing && isempty(q.kv)
        low_p = lowercase(en.preview)
        if all(t -> occursin(t, low_p), q.terms)
          push!(out, i)
          continue
        end
      end
      resize!(buf, en.len)
      seek(io, en.offset)
      nread = readbytes!(io, buf, en.len)
      raw = String(@view buf[1:nread])
      line_matches_query(raw, q) && push!(out, i)
    end
  end
  out
end

"Build stacked per-level time-bucket histogram over `indices`."
log_histogram(idx::LogIndex, indices::AbstractVector{Int}; buckets::Int=80,
              t_min::Float64=idx.min_ts, t_max::Float64=idx.max_ts) = begin
  nb = max(1, buckets)
  counts = [zeros(Int, 7) for _ in 1:nb]
  totals = zeros(Int, nb)
  (!idx.has_ts || !isfinite(t_min) || !isfinite(t_max)) && return LogHistogramData(0.0, 0.0, nb, counts, totals, 0)
  span = max(t_max - t_min, 1.0)
  max_b = 0
  for i in indices
    en = idx.entries[i]
    isfinite(en.ts_ms) || continue
    (t_min <= en.ts_ms <= t_max) || continue
    b = clamp(floor(Int, (en.ts_ms - t_min) / span * nb) + 1, 1, nb)
    counts[b][Int(en.level)+1] += 1
    totals[b] += 1
    totals[b] > max_b && (max_b = totals[b])
  end
  LogHistogramData(t_min, t_max, nb, counts, totals, max_b)
end

# --- summary, tabular export & formatting ------------------------------------------------------

"Compute high-level summary metrics (including latency percentiles when present)."
logs_summary(idx::LogIndex) = begin
  n = length(idx.entries)
  errs = idx.level_counts[Int(LogLevel.error)+1] + idx.level_counts[Int(LogLevel.fatal)+1]
  warns = idx.level_counts[Int(LogLevel.warn)+1]
  rate = n > 0 ? errs / n * 100.0 : 0.0
  lats = Float64[]
  for en in idx.entries
    isfinite(en.latency_ms) && push!(lats, en.latency_ms)
  end
  if isempty(lats)
    return LogSummary(n, errs, warns, rate, false, 0.0, 0.0, 0.0, idx.indexed_bytes)
  end
  sort!(lats)
  LogSummary(n, errs, warns, rate, true,
             quantile(lats, 0.50), quantile(lats, 0.95), quantile(lats, 0.99), idx.indexed_bytes)
end

cell_text(v) = v === nothing ? "" :
               v isa AbstractString ? String(v) :
               v isa JSONNumber ? v.text :
               v isa Bool ? (v ? "true" : "false") :
               sprint(write_json, v, 0)

"Flatten up to `limit` rows of `idx` into a Ladder table (`Vector{Vector{String}}`, headings first)."
logs_table(idx::LogIndex; limit::Int=20_000) = begin
  n = min(length(idx.entries), limit)
  n == 0 && return Vector{String}[["line", "level", "message"]]
  parsed = Vector{Any}(undef, n)
  key_order = String[]
  seen = Set{String}()
  isfile(idx.path) && open(idx.path, "r") do io
    buf = UInt8[]
    for i in 1:n
      en = idx.entries[i]
      if !en.is_json
        parsed[i] = en.preview
        continue
      end
      resize!(buf, en.len)
      seek(io, en.offset)
      nread = readbytes!(io, buf, en.len)
      obj = try json_value(buf[1:nread]) catch; nothing end
      parsed[i] = obj isa JSONObject ? obj : en.preview
      if obj isa JSONObject
        for k in obj.keys
          if !(k in seen) && length(key_order) < 40
            push!(seen, k)
            push!(key_order, k)
          end
        end
      end
    end
  end
  isempty(key_order) && return vcat([["line", "message"]], [[string(i), idx.entries[i].preview] for i in 1:n])
  # Order common log columns first for readability
  prio(k) = (lk = lowercase(k); lk in TS_KEYS ? 1 : lk in LVL_KEYS ? 2 : lk in SVC_KEYS ? 3 : lk in MSG_KEYS ? 4 : 5)
  sort!(key_order, by = k -> prio(k))
  col_idx = Dict(k => j for (j, k) in enumerate(key_order))
  ncols = length(key_order)
  rows = Vector{Vector{String}}(undef, n + 1)
  rows[1] = key_order
  for i in 1:n
    row = fill("", ncols)
    item = parsed[i]
    if item isa JSONObject
      for (k, v) in zip(item.keys, item.values)
        j = get(col_idx, k, 0)
        j > 0 && (row[j] = cell_text(v))
      end
    else
      # Place raw text into message column or last column
      j = something(findfirst(k -> lowercase(k) in MSG_KEYS, key_order), ncols)
      row[j] = String(item)
    end
    rows[i+1] = row
  end
  rows
end

"Format an epoch-ms timestamp compactly for log rows and histogram ticks."
format_log_time(ts_ms::Float64, span_ms::Float64=0.0) = begin
  isfinite(ts_ms) || return ""
  dt = Dates.DateTime(1970, 1, 1) + Dates.Millisecond(round(Int64, ts_ms))
  if span_ms > 86_400_000
    Dates.format(dt, "mm-dd HH:MM:SS")
  else
    Dates.format(dt, "HH:MM:SS.sss")
  end
end
