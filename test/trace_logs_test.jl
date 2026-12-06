# Unit tests for trace/logs.jl (streaming byte-offset .jsonl/.ndjson indexer,
# schema sniffing, live tailing, search/filter queries, histogram, and tabular export).
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/trace_logs_test.jl`.

@use Test: @test, @testset
@use "../trace/logs" => L

const dir = mktempdir()

@testset "log file detection" begin
  @test ".jsonl" in L.LOGS
  @test ".ndjson" in L.LOGS
  @test L.is_log_file("app.jsonl")
  @test L.is_log_file("events.NDJSON")
  @test !L.is_log_file("data.json")
end

@testset "streaming indexer, schema sniffing and malformed lines" begin
  path = joinpath(dir, "app.jsonl")
  write(path, join([
    """{"timestamp":"2026-12-06T10:00:00.000Z","level":"info","service":"api","msg":"Server started","port":8080,"duration_ms":12.5}""",
    """{"ts":1796551205000,"lvl":"WARN","component":"auth","message":"Slow token check","latency_ms":145.0,"user":{"id":42,"role":"admin"}}""",
    """{"time":"2026-12-06T10:00:10.500Z","level":50,"service":"db","msg":"Connection timeout","duration_ms":512.0}""",
    """Traceback (most recent call last): not json""",
    """{"timestamp":"2026-12-06T10:00:15.000Z","level":"debug","service":"api","msg":"Health ok","duration_ms":2.0}""",
    """{"timestamp":"2026-12-06T10:00:20.000Z","level":"error","service":"api","msg":"Unhandled nil","duration_ms":88.0}""",
  ], "\n") * "\n")

  idx = L.index_logs(path)
  @test isempty(idx.problem)
  @test length(idx.entries) == 6
  @test idx.has_ts
  @test idx.min_ts < idx.max_ts

  # Sniffed levels (including Pino 50 -> error and raw non-JSON line)
  @test idx.entries[1].level == UInt8(L.LogLevel.info)
  @test idx.entries[2].level == UInt8(L.LogLevel.warn)
  @test idx.entries[3].level == UInt8(L.LogLevel.error)
  @test idx.entries[4].level == UInt8(L.LogLevel.raw) && !idx.entries[4].is_json
  @test idx.entries[5].level == UInt8(L.LogLevel.debug)
  @test idx.entries[6].level == UInt8(L.LogLevel.error)

  # Services interned with counts
  @test "api" in idx.services
  @test "auth" in idx.services
  @test "db" in idx.services

  # Lazy JSON loading from byte offset
  obj = L.read_log_json(idx, 2)
  @test obj !== nothing
  @test "user" in obj.keys
  @test L.read_log_json(idx, 4) === nothing   # malformed line returns nothing

  # Summary metrics & latency percentiles
  s = L.logs_summary(idx)
  @test s.lines == 6
  @test s.errors == 2
  @test s.warns == 1
  @test isapprox(s.error_rate, 2 / 6 * 100.0; atol=0.1)
  @test s.has_latency
  @test s.p50_ms > 0 && s.p95_ms >= s.p50_ms && s.p99_ms >= s.p95_ms
end

@testset "search, level/service/time filtering and histogram" begin
  path = joinpath(dir, "app.jsonl")
  idx = L.index_logs(path)

  # Level filter (errors only)
  errs = L.filter_logs(idx; levels=L.level_bit(L.LogLevel.error))
  @test errs == [3, 6]

  # Service filter
  api_id = idx.service_map["api"]
  apis = L.filter_logs(idx; services=Set([api_id]))
  @test apis == [1, 5, 6]

  # Nested JSON search via raw bytes ("admin" is nested inside user object, not in msg preview)
  nested = L.filter_logs(idx; query="admin")
  @test nested == [2]

  # Structured token query
  q_lvl = L.filter_logs(idx; query="level:warn")
  @test q_lvl == [2]
  q_kv = L.filter_logs(idx; query="service=db")
  @test q_kv == [3]

  # Regex query (and invalid regex resilience)
  q_rx = L.filter_logs(idx; query="/timeout|nil/")
  @test q_rx == [3, 6]
  @test L.filter_logs(idx; query="/[invalid/") isa Vector{Int}

  # Time brush window
  mid = (idx.min_ts + idx.max_ts) / 2
  early = L.filter_logs(idx; t_min=idx.min_ts, t_max=mid)
  @test 1 in early && 2 in early && !(6 in early)

  # Stacked time-bucket histogram
  hist = L.log_histogram(idx, collect(1:length(idx.entries)); buckets=10)
  @test length(hist.counts) == 10
  @test sum(sum, hist.counts) == 5   # 5 entries have timestamps (line 4 is raw)
  @test hist.max_bucket >= 1
end

@testset "live tailing: incremental append and log rotation reset" begin
  path = joinpath(dir, "tail.jsonl")
  write(path, """{"ts":1700000001000,"level":"info","service":"web","msg":"first"}\n""")
  idx = L.index_logs(path)
  @test length(idx.entries) == 1
  prev_bytes = idx.indexed_bytes

  # Append two more lines
  open(path, "a") do io
    write(io, """{"ts":1700000002000,"level":"error","service":"web","msg":"boom"}\n""")
    write(io, """{"ts":1700000003000,"level":"warn","service":"worker","msg":"retry"}\n""")
  end
  changed = L.refresh_logs!(idx)
  @test changed
  @test length(idx.entries) == 3
  @test idx.indexed_bytes > prev_bytes
  @test idx.entries[2].level == UInt8(L.LogLevel.error)

  # No-op refresh when unchanged
  @test !L.refresh_logs!(idx)

  # Truncate / rotate to smaller file
  write(path, """{"ts":1700000099000,"level":"info","service":"web","msg":"rotated"}\n""")
  changed2 = L.refresh_logs!(idx)
  @test changed2
  @test length(idx.entries) == 1
  @test idx.entries[1].preview == "rotated"
end

@testset "tabular extraction for filter, chart and file_ways" begin
  path = joinpath(dir, "app.jsonl")
  idx = L.index_logs(path)
  rows = L.logs_table(idx; limit=100)
  @test length(rows) == 7   # header + 6 rows
  @test "level" in rows[1]
  @test "msg" in rows[1] || "message" in rows[1]
  @test all(r -> length(r) == length(rows[1]), rows)
end
