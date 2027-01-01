# The hidden SolidCraft program. A SolidCraft design is a list of steps:
# sketches, extrudes, cuts. SolidCraft works out the solid shapes from them.
# Ladder has no code of its own that does, so it runs the program that
# SolidCraft.app has inside it for this, `solidcraft-cli`, with no window, and
# sends it each change that you make in Ladder's editor:
#
#     e = start("bracket.sc")                 # opens a session on the design
#     ask(e, "document.inspect")              # one of SolidCraft's commands, and its answer
#     run!(e, "solid.box", Dict(...)) do answer, problem ... end   # the same, without waiting
#     stop!(e)
#
# To avoid starting a fresh OS process for every design, render, drawing or
# script run, Ladder keeps a pool of warm headless HTTP servers
# (`solidcraft-cli mcp --headless --http 127.0.0.1:0 --http-session-designs`).
# Each server hosts up to 8 independent design sessions over keep-alive
# loopback HTTP/1.1; opening a 9th concurrent design adds another server to the
# pool. If the CLI doesn't support HTTP or loopback sockets aren't available,
# `start` falls back to one stdio subprocess per design.
#
# The two talk in JSON-RPC, as the Model Context Protocol says: a request with
# a number, and later the answer with that number. A command can take seconds,
# so a window never waits for one. `run!` gives the answer to a function when
# it has come, and `pump!` calls the functions of the answers that have come:
# the editor calls it in each frame.
#
# `available()` says whether this Mac has SolidCraft.app.

@use "github.com/jkroso/JSON.jl" => JSON
@use Sockets

const NAME = "solidcraft-cli"
const MAX_SESSIONS = 8

"A folder that has `solidcraft-cli`, in place of the ones this looks in. A test names one of its own."
const PLACE = Ref("")

"Set to false to force one stdio subprocess per design instead of the warm HTTP server pool."
const USE_HTTP = Ref(true)

"Seconds an idle warm HTTP server stays alive with 0 open sessions before being stopped (<= 0 disables)."
const IDLE_LIMIT = Ref(600.0)

"The path of SolidCraft's program on this Mac, or nothing when SolidCraft isn't installed"
program() = begin
  places = String[]
  isempty(PLACE[]) || push!(places, joinpath(PLACE[], NAME))
  haskey(ENV, "SOLIDCRAFT_CLI") && push!(places, ENV["SOLIDCRAFT_CLI"])
  push!(places, "/Applications/SolidCraft.app/Contents/MacOS/$NAME", joinpath(homedir(), "Applications", "SolidCraft.app", "Contents", "MacOS", NAME))
  i = findfirst(isfile, places)
  i === nothing ? Sys.which(NAME) : places[i]
end

available() = program() !== nothing
"What a page says when there's no SolidCraft. `uses` says what Ladder uses it for."
none_here(uses="") = Sys.isapple() ? rstrip("SolidCraft isn't installed on this Mac. $uses") : "Ladder needs SolidCraft for this, and SolidCraft runs only on a Mac."

# --- warm headless HTTP server pool ---------------------------------------------------------

"A warm headless `solidcraft-cli` HTTP server that hosts up to `MAX_SESSIONS` designs"
mutable struct Server
  cli::String
  scope::String                 # "" for --allow-any-path, or a single --allow-path folder
  process::Any
  pid::Int                      # OS pid of `solidcraft-cli` (from info.json), or 0
  port::Int
  token::String
  info_file::String
  sessions::Int                 # slots currently claimed (including sessions mid-DELETE)
  closing::Int                  # sessions currently sending DELETE to free their slot
  busy_reqs::Int                # HTTP requests currently in flight on this server
  tainted::Bool                 # true while an aborted in-flight request may still hold the server lock
  idle_gen::Int                 # bumped on every acquire/idle transition to guard the idle timer
  reaper::Any                   # Timer that stops this server if it stays idle, or nothing
  dead::Bool
end

const SERVERS = Server[]
const POOL_LOCK = ReentrantLock()
"CLI binaries `(path, mtime)` known not to support HTTP mode (e.g. test fakes or blocked loopback)"
const HTTP_UNAVAILABLE = Set{Tuple{String,Float64}}()
"In-flight `warm!` launches keyed by `(cli, scope)` so concurrent warm calls don't duplicate servers"
const WARMING = Set{Tuple{String,String}}()
"Cached `list_commands` catalog per `(cli, mtime)` so it's fetched at most once per Ladder session"
const COMMANDS_CACHE = Dict{Tuple{String,Float64},Dict{String,JSON.Object}}()
const HOOKED = Ref(false)

__init__() = begin
  empty!(SERVERS)
  empty!(HTTP_UNAVAILABLE)
  empty!(WARMING)
  empty!(COMMANDS_CACHE)
  HOOKED[] = false
  nothing
end

"Cached command catalog for `cli`, or nothing if not yet fetched"
cached_commands(cli::AbstractString) = begin
  key = (String(cli), mtime(cli))
  lock(POOL_LOCK) do
    get(COMMANDS_CACHE, key, nothing)
  end
end

"Remember the command catalog for `cli` across future designs"
cache_commands!(cli::AbstractString, cmds::Dict{String,JSON.Object}) = begin
  isempty(cmds) && return cmds
  key = (String(cli), mtime(cli))
  lock(POOL_LOCK) do
    COMMANDS_CACHE[key] = copy(cmds)
  end
  cmds
end

ensure_atexit!() = begin
  !HOOKED[] && !Base.generating_output() && (HOOKED[] = true; atexit(stop_all!))
end

alive(s::Server) = !s.dead && process_running(s.process)

# Keep a pipe open from Ladder to this wrapper on Unix: when Ladder dies (even on
# SIGKILL or macOS Jetsam), the OS closes the pipe, `read` sees EOF at once, and the
# wrapper terminates `solidcraft-cli` so no headless server is left behind as an orphan.
const WATCHDOG = """
exec 3<&0
"\$@" </dev/null 3<&- &
child=\$!
trap 'kill -TERM "\$child" 2>/dev/null; wait "\$child" 2>/dev/null; exit 0' TERM INT HUP
(
  while IFS= read -r _ <&3; do :; done
  kill -TERM "\$child" 2>/dev/null
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "\$child" 2>/dev/null || exit 0
    sleep 0.2
  done
  kill -KILL "\$child" 2>/dev/null
) &
watcher=\$!
exec 3<&-
wait "\$child"
status=\$?
kill "\$watcher" 2>/dev/null
exit "\$status"
"""

"Stop a launched server process (and its wrapped `solidcraft-cli` child `pid`, while still owned)"
stop_process!(proc, pid::Int=0) = begin
  running = try process_running(proc) catch; false end
  try close(proc.in) catch end
  pid > 0 && running && Sys.isunix() && try ccall(:kill, Cint, (Cint, Cint), pid, 15) catch end
  try kill(proc) catch end
  nothing
end

"Close a server process and remove its info file"
kill_server!(s::Server) = begin
  s.dead = true
  s.reaper === nothing || (try close(s.reaper) catch end; s.reaper = nothing)
  stop_process!(s.process, s.pid)
  isempty(s.info_file) || try rm(s.info_file, force=true) catch end
  nothing
end

"Stop `s` if it is still idle at the same generation `gen`"
reap_server!(s::Server, gen::Int) = begin
  lock(POOL_LOCK) do
    if s.idle_gen == gen && s.sessions == 0 && !s.dead
      kill_server!(s)
      filter!(x -> x !== s, SERVERS)
    end
  end
  nothing
end

"Parse the port out of a loopback URL like `http://127.0.0.1:51026/mcp`"
parse_port(url::AbstractString) = begin
  m = match(r":(\d+)(?:/|$)", url)
  m === nothing ? 0 : parse(Int, m[1])
end

"Launch a new warm HTTP server for `(cli, scope)`, or return nothing if HTTP mode isn't usable"
launch_server(cli::String, scope::String; initial_sessions::Int=1) = begin
  dir = mktempdir()
  info = joinpath(dir, "info.json")
  access = isempty(scope) ? ["--allow-any-path"] : ["--allow-path", scope]
  cmd = `$cli mcp --headless --http 127.0.0.1:0 --http-session-designs --http-info-file $info $access`
  proc = try
    if Sys.isunix()
      wrapped = `/bin/sh -c $WATCHDOG _ $cli mcp --headless --http 127.0.0.1:0 --http-session-designs --http-info-file $info $access`
      open(pipeline(wrapped, stdout=devnull, stderr=devnull), "w")
    else
      open(pipeline(cmd, stdin=devnull, stdout=devnull, stderr=devnull))
    end
  catch
    rm(dir, recursive=true, force=true)
    return nothing
  end
  # Wait up to 5s for the server to write its {url, token, pid} info file
  meta = nothing
  deadline = time() + 5.0
  while time() < deadline
    if isfile(info)
      raw = try read(info, String) catch; "" end
      parsed = isempty(raw) ? nothing : (try JSON.parse_json(raw, JSON.Object) catch; nothing end)
      if parsed isa JSON.Object && haskey(parsed, "url") && haskey(parsed, "token")
        meta = parsed
        break
      end
    end
    process_running(proc) || break
    sleep(0.005)
  end
  if meta === nothing
    stop_process!(proc)
    rm(dir, recursive=true, force=true)
    return nothing
  end
  pid = Int(get(meta, "pid", 0))
  port = parse_port(String(meta["url"]))
  token = String(meta["token"])
  # Verify loopback connect works (e.g. sandboxes may block local sockets)
  probe = try Sockets.connect(Sockets.IPv4(127, 0, 0, 1), port) catch; nothing end
  if probe === nothing
    stop_process!(proc, pid)
    rm(dir, recursive=true, force=true)
    return nothing
  end
  try close(probe) catch end
  try rm(dir, recursive=true, force=true) catch end
  ensure_atexit!()
  Server(cli, scope, proc, pid, port, token, "", initial_sessions, 0, 0, false, 0, nothing, false)
end

"""
Asynchronously start a warm HTTP server for `sandbox` (default: unrestricted) if
none is running yet, so the first design open pays 0 ms server startup.
"""
warm!(; sandbox::Union{Nothing,AbstractString}=nothing) = begin
  USE_HTTP[] || return nothing
  cli = program()
  cli === nothing && return nothing
  scope = sandbox === nothing ? "" : abspath(sandbox)
  key = (cli, mtime(cli))
  wkey = (cli, scope)
  should_launch = lock(POOL_LOCK) do
    (key in HTTP_UNAVAILABLE || wkey in WARMING) && return false
    any(s -> alive(s) && !s.tainted && s.cli == cli && s.scope == scope && s.sessions < MAX_SESSIONS, SERVERS) && return false
    push!(WARMING, wkey)
    true
  end
  should_launch || return nothing
  @async begin
    s = try
      launch_server(cli, scope; initial_sessions=0)
    catch
      nothing
    end
    lock(POOL_LOCK) do
      delete!(WARMING, wkey)
      if s === nothing
        push!(HTTP_UNAVAILABLE, key)
      elseif any(x -> alive(x) && !x.tainted && x.cli == cli && x.scope == scope && x.sessions < MAX_SESSIONS, SERVERS)
        kill_server!(s)
      else
        if IDLE_LIMIT[] > 0
          gen = (s.idle_gen += 1)
          s.reaper = Timer(_ -> reap_server!(s, gen), IDLE_LIMIT[])
        end
        push!(SERVERS, s)
      end
    end
  end
  nothing
end

"Mark a slot claimed on `s` and cancel any pending idle reaper (caller holds `POOL_LOCK`)"
claim_slot!(s::Server) = begin
  s.sessions += 1
  s.idle_gen += 1
  s.reaper === nothing || (try close(s.reaper) catch end; s.reaper = nothing)
  s
end

"Claim a session slot on a matching warm server, starting one if needed. Returns nothing if HTTP is unavailable."
acquire_server(cli::String, scope::String; skip::Union{Nothing,Server}=nothing) = begin
  USE_HTTP[] || return nothing
  key = (cli, mtime(cli))
  lock(POOL_LOCK) do
    key in HTTP_UNAVAILABLE && return :unavailable
    # Drop any dead servers
    filter!(s -> alive(s) || (kill_server!(s); false), SERVERS)
    for s in SERVERS
      s === skip && continue
      if !s.tainted && s.cli == cli && s.scope == scope && s.sessions < MAX_SESSIONS
        return claim_slot!(s)
      end
    end
    # If a matching server is full only because a DELETE is in flight, let it finish briefly
    any(s -> s !== skip && !s.tainted && s.cli == cli && s.scope == scope && s.closing > 0, SERVERS) ? :wait : nothing
  end |> function(found)
    found === :unavailable && return nothing
    found isa Server && return found
    if found === :wait
      deadline = time() + 0.05
      while time() < deadline
        sleep(0.002)
        got = lock(POOL_LOCK) do
          for s in SERVERS
            s === skip && continue
            if alive(s) && !s.tainted && s.cli == cli && s.scope == scope && s.sessions < MAX_SESSIONS
              return claim_slot!(s)
            end
          end
          any(s -> s !== skip && alive(s) && !s.tainted && s.cli == cli && s.scope == scope && s.closing > 0, SERVERS) ? :wait : nothing
        end
        got isa Server && return got
        got === nothing && break
      end
    end
    s = launch_server(cli, scope)
    if s === nothing
      lock(POOL_LOCK) do
        push!(HTTP_UNAVAILABLE, key)
      end
      return nothing
    end
    lock(POOL_LOCK) do
      push!(SERVERS, s)
    end
    s
  end
end

release_server!(s::Server; closing_server::Union{Nothing,Server}=nothing) = begin
  lock(POOL_LOCK) do
    s.sessions = max(0, s.sessions - 1)
    closing_server === nothing || (closing_server.closing = max(0, closing_server.closing - 1))
    if !alive(s)
      kill_server!(s)
      filter!(x -> x !== s, SERVERS)
    elseif s.sessions == 0 && IDLE_LIMIT[] > 0
      gen = (s.idle_gen += 1)
      s.reaper === nothing || (try close(s.reaper) catch end; s.reaper = nothing)
      s.reaper = Timer(_ -> reap_server!(s, gen), IDLE_LIMIT[])
    end
  end
  nothing
end

# --- minimal HTTP/1.1 keep-alive client over loopback Sockets -------------------------------

"Send one HTTP/1.1 request on `sock` and return `(status, headers, body_bytes)`"
http_exchange(sock, port::Int, token::String, method::String, sid::String, body::Vector{UInt8}) = begin
  io = IOBuffer()
  write(io, method, " /mcp HTTP/1.1\r\n")
  write(io, "Host: 127.0.0.1:", string(port), "\r\n")
  write(io, "Authorization: Bearer ", token, "\r\n")
  write(io, "Accept: application/json, text/event-stream\r\n")
  write(io, "Connection: keep-alive\r\n")
  isempty(sid) || write(io, "Mcp-Session-Id: ", sid, "\r\n")
  isempty(body) || write(io, "Content-Type: application/json\r\n")
  write(io, "Content-Length: ", string(length(body)), "\r\n\r\n")
  isempty(body) || write(io, body)
  write(sock, take!(io))
  flush(sock)
  status_line = chomp(readline(sock))
  isempty(status_line) && throw(EOFError())
  parts = split(status_line, ' '; limit=3)
  length(parts) >= 2 || error("Malformed HTTP status line: $status_line")
  status = parse(Int, parts[2])
  headers = Dict{String,String}()
  while true
    line = chomp(readline(sock))
    isempty(line) && break
    idx = findfirst(':', line)
    idx === nothing && continue
    headers[lowercase(strip(line[1:idx-1]))] = strip(line[idx+1:end])
  end
  resp = if status == 204 || status == 304
    UInt8[]
  elseif haskey(headers, "content-length")
    n = parse(Int, headers["content-length"])
    n == 0 ? UInt8[] : read(sock, n)
  elseif occursin("chunked", lowercase(get(headers, "transfer-encoding", "")))
    read_chunked(sock)
  elseif lowercase(get(headers, "connection", "")) == "close"
    read(sock)
  else
    UInt8[]
  end
  (status, headers, resp)
end

read_chunked(sock) = begin
  out = IOBuffer()
  while true
    line = chomp(readline(sock))
    semi = findfirst(';', line)
    hex = strip(semi === nothing ? line : line[1:semi-1])
    sz = parse(Int, hex; base=16)
    if sz == 0
      # Drain trailing CRLF / trailer headers
      while !isempty(chomp(readline(sock))) end
      break
    end
    write(out, read(sock, sz))
    read(sock, 2) # \r\n
  end
  take!(out)
end

"Parse a JSON-RPC reply from either `application/json` or `text/event-stream`"
parse_rpc_body(headers::Dict{String,String}, body::Vector{UInt8}) = begin
  isempty(body) && return nothing
  text = String(body)
  ct = lowercase(get(headers, "content-type", ""))
  if startswith(ct, "text/event-stream")
    last_obj = nothing
    for line in eachline(IOBuffer(text))
      startswith(line, "data:") || continue
      payload = strip(line[6:end])
      isempty(payload) && continue
      m = try JSON.parse_json(payload, JSON.Object) catch; nothing end
      m isa JSON.Object && (last_obj = m)
    end
    return last_obj
  end
  JSON.parse_json(text, JSON.Object)
end

# --- Engine handle (HTTP session or stdio fallback) -----------------------------------------

"One open SolidCraft design session (on a shared warm HTTP server, or a stdio subprocess)"
mutable struct Engine
  path::String                  # the design's file
  process::Any                  # stdio process, or nothing for an HTTP session
  server::Any                   # shared warm HTTP Server, or nothing for stdio
  session::String               # Mcp-Session-Id for HTTP, or ""
  socket::Any                   # persistent HTTP/1.1 TCPSocket, or nothing
  queue::Any                    # Channel{Any} of outgoing HTTP requests, or nothing for stdio
  in_flight::Bool               # true while an HTTP request is waiting on the socket
  closing_server::Any           # Server whose `closing` counter stop! incremented, or nothing
  next::Int                     # the number of the next request
  waiting::Dict{Int,Any}        # the function that gets each answer, by its request's number
  ready::Vector{Any}            # the answers that have come, each with its function
  stopped::String               # why the program isn't running any more, or ""
  sent::Int                     # how many commands that change the design were sent
  lock::ReentrantLock           # the reader/worker and the window both change the request lists
end

"How many requests have no answer yet"
busy(e::Engine) = lock(e.lock) do
  length(e.waiting) + length(e.ready)
end

"The designs that are open now. A design that's open keeps one, until it closes."
const RUNNING = Set{Engine}()

"""
Start a session on the design at `path`. When `sandbox` is given (a folder),
the session uses a warm server confined to `--allow-path sandbox`; otherwise
it shares a warm HTTP server pool (falling back to a stdio subprocess restricted
to `dirname(path)` and `rooms` when HTTP mode isn't available).
"""
start(path::AbstractString; rooms=String[], sandbox::Union{Nothing,AbstractString}=nothing) = begin
  cli = program()
  cli === nothing && error(none_here())
  full = abspath(path)
  scope = sandbox === nothing ? "" : abspath(sandbox)
  srv = acquire_server(cli, scope)
  srv === nothing && return start_stdio(cli, full, rooms)
  start_http(full, srv)
end

"Start a stdio subprocess (fallback when HTTP mode isn't available)"
start_stdio(cli::String, path::String, rooms) = begin
  allowed = vcat(["--allow-path", dirname(path)], reduce(vcat, [["--allow-path", r] for r in rooms], init=String[]))
  # A path with no file yet starts an empty design, which `file.save` with that path then writes
  design = isfile(path) ? ["--in", path] : String[]
  process = open(pipeline(`$cli mcp --headless $design $allowed`, stderr=devnull), "r+")
  e = Engine(path, process, nothing, "", nothing, nothing, false, nothing, 0, Dict{Int,Any}(), Any[], "", 0, ReentrantLock())
  lock(POOL_LOCK) do; push!(RUNNING, e); end
  @async listen(e)
  send(e, "initialize", JSON.Object("protocolVersion" => "2024-11-05", "capabilities" => JSON.Object(),
                                    "clientInfo" => JSON.Object("name" => "Ladder", "version" => "1"))) do _, _
    note(e, "notifications/initialized")
  end
  e
end

"Start a session on a warm HTTP server `srv`"
start_http(path::String, srv::Server) = begin
  open_path = isfile(path) ? path : nothing
  q = Channel{Any}(Inf)
  waiting = Dict{Int,Any}(0 => (_ -> nothing)) # keeps busy(e) > 0 until initialize + doc.open finish
  e = Engine(path, nothing, srv, "", nothing, q, false, nothing, 0, waiting, Any[], "", 0, ReentrantLock())
  lock(POOL_LOCK) do; push!(RUNNING, e); end
  @async work_http(e, open_path)
  e
end

"Ensure `e.socket` is an open loopback connection to `e.server`"
connect_http!(e::Engine) = begin
  s = e.server::Server
  sock = lock(e.lock) do; e.socket; end
  if sock !== nothing && isopen(sock)
    return (sock, true)
  end
  fresh = Sockets.connect(Sockets.IPv4(127, 0, 0, 1), s.port)
  lock(e.lock) do
    if !isempty(e.stopped)
      try close(fresh) catch end
      error(e.stopped)
    end
    e.socket = fresh
  end
  (fresh, false)
end

"Send one HTTP request on `e`, reconnecting once if a keep-alive socket was closed by the server"
http_call!(e::Engine, method::String, sid::String, body::Vector{UInt8}) = begin
  s = e.server::Server
  for attempt in 1:2
    sock, reused = connect_http!(e)
    lock(e.lock) do; e.in_flight = true; end
    lock(POOL_LOCK) do; s.busy_reqs += 1; end
    try
      status, headers, resp = http_exchange(sock, s.port, s.token, method, sid, body)
      if lowercase(get(headers, "connection", "")) == "close"
        try close(sock) catch end
        lock(e.lock) do; e.socket === sock && (e.socket = nothing); end
      end
      return (status, headers, resp)
    catch err
      try close(sock) catch end
      lock(e.lock) do; e.socket === sock && (e.socket = nothing); end
      stopped = lock(e.lock) do; !isempty(e.stopped); end
      (stopped || !reused || attempt == 2) && rethrow(err)
    finally
      lock(e.lock) do; e.in_flight = false; end
      lock(POOL_LOCK) do
        s.busy_reqs = max(0, s.busy_reqs - 1)
        s.busy_reqs == 0 && s.closing == 0 && (s.tainted = false)
      end
    end
  end
end

"Initialize the HTTP MCP session (and open `open_path` if it exists)"
init_http_session!(e::Engine, open_path::Union{Nothing,String}) = begin
  init_body = Vector{UInt8}(line_of(JSON.Object(
    "jsonrpc" => "2.0", "id" => 0, "method" => "initialize",
    "params" => JSON.Object("protocolVersion" => "2024-11-05", "capabilities" => JSON.Object(),
                            "clientInfo" => JSON.Object("name" => "Ladder", "version" => "1")))))
  status, headers, resp = http_call!(e, "POST", "", init_body)
  # If a server raced into 503 (all 8 sessions in use), move to another server once
  if status == 503
    old = e.server::Server
    alt = acquire_server(old.cli, old.scope; skip=old)
    release_server!(old)
    alt === nothing && error("SolidCraft has no free design sessions.")
    lock(e.lock) do
      e.socket !== nothing && (try close(e.socket) catch end; e.socket = nothing)
      e.server = alt
    end
    status, headers, resp = http_call!(e, "POST", "", init_body)
  end
  status == 200 || error("SolidCraft HTTP initialize failed ($status): $(String(resp))")
  sid = get(headers, "mcp-session-id", "")
  isempty(sid) && error("SolidCraft HTTP initialize returned no session id.")
  lock(e.lock) do; e.session = sid; end
  notif_body = Vector{UInt8}(line_of(JSON.Object("jsonrpc" => "2.0", "method" => "notifications/initialized")))
  http_call!(e, "POST", sid, notif_body)
  if open_path !== nothing
    open_body = Vector{UInt8}(line_of(JSON.Object(
      "jsonrpc" => "2.0", "id" => 0, "method" => "tools/call",
      "params" => JSON.Object("name" => "execute",
                              "arguments" => JSON.Object("command" => "doc.open",
                                                         "params" => JSON.Object("path" => open_path))))))
    st, hdrs, rb = http_call!(e, "POST", sid, open_body)
    st == 200 || error("SolidCraft failed to open $(basename(open_path)) ($st).")
    m = parse_rpc_body(hdrs, rb)
    if m isa JSON.Object
      haskey(m, "error") && error(String(get(m["error"], "message", "SolidCraft couldn't open $(basename(open_path)).")))
      if haskey(m, "result")
        _, problem = told(m["result"])
        problem === nothing || error(problem)
      end
    end
  end
  lock(e.lock) do; pop!(e.waiting, 0, nothing); end
  nothing
end

"Send DELETE /mcp to free the design session on the warm server"
delete_http_session!(e::Engine) = begin
  sid = lock(e.lock) do; s = e.session; e.session = ""; s; end
  isempty(sid) && return
  s = e.server::Server
  alive(s) || return
  sock = lock(e.lock) do; sk = e.socket; e.socket = nothing; sk; end
  try
    if sock === nothing || !isopen(sock)
      sock = Sockets.connect(Sockets.IPv4(127, 0, 0, 1), s.port)
    end
    http_exchange(sock, s.port, s.token, "DELETE", sid, UInt8[])
  catch
  finally
    sock === nothing || try close(sock) catch end
  end
  nothing
end

"Fail any remaining waiting requests and mark `e` stopped"
finish_engine!(e::Engine, reason::String) = begin
  lock(e.lock) do
    isempty(e.stopped) && (e.stopped = reason)
    pop!(e.waiting, 0, nothing)
    for (_, f) in e.waiting
      push!(e.ready, (f, JSON.Object("error" => JSON.Object("message" => e.stopped))))
    end
    empty!(e.waiting)
  end
  lock(POOL_LOCK) do; delete!(RUNNING, e); end
  nothing
end

"Worker task for one HTTP session: initializes, then sends queued requests in FIFO order"
work_http(e::Engine, open_path::Union{Nothing,String}) = begin
  try
    init_http_session!(e, open_path)
    for (id, body) in e.queue
      stopped = lock(e.lock) do; !isempty(e.stopped); end
      stopped && break
      sid = lock(e.lock) do; e.session; end
      status, headers, resp = http_call!(e, "POST", sid, body)
      if status == 200
        m = parse_rpc_body(headers, resp)
        m isa JSON.Object || (m = JSON.Object("error" => JSON.Object("message" => "SolidCraft gave an unreadable answer.")))
      else
        msg = isempty(resp) ? "SolidCraft HTTP error ($status)." : String(resp)
        m = JSON.Object("error" => JSON.Object("message" => msg))
      end
      lock(e.lock) do
        f = pop!(e.waiting, id, nothing)
        f === nothing || push!(e.ready, (f, m))
      end
    end
  catch err
    reason = err isa ErrorException ? err.msg : "SolidCraft's program stopped."
    finish_engine!(e, reason)
  finally
    finish_engine!(e, "SolidCraft's program stopped.")
    s, cs = lock(e.lock) do; (e.server, e.closing_server); end
    if s isa Server
      delete_http_session!(e)
      sock = lock(e.lock) do; sk = e.socket; e.socket = nothing; sk; end
      sock === nothing || try close(sock) catch end
      release_server!(s; closing_server=(cs isa Server ? cs : nothing))
    end
  end
end

"Read the stdio program's answers until it ends"
listen(e::Engine) = begin
  try
    while !eof(e.process)
      line = readline(e.process)
      isempty(line) && continue
      m = try JSON.parse_json(line, JSON.Object) catch; continue end
      m isa JSON.Object && haskey(m, "id") || continue
      lock(e.lock) do
        f = pop!(e.waiting, Int(m["id"]), nothing)
        f === nothing || push!(e.ready, (f, m))
      end
    end
  catch
  end
  finish_engine!(e, "SolidCraft's program stopped.")
end

"""
`m` as one line of JSON for SolidCraft's program. A whole number goes as a
whole number, 3 and not 3.0, as Ladder has always sent it: an answer gives
every number as a Float64, and a count that's sent back as 3.0 might be
refused.
"""
line_of(m) = JSON.json(wholes(m))

"`x` with each whole Float64 in it as an Int"
wholes(x::AbstractFloat) = isfinite(x) && x == round(x) && abs(x) < 1e15 ? Int64(x) : x
wholes(x::AbstractDict) = Dict{String,Any}(string(k) => wholes(v) for (k, v) in x)
wholes(x::NamedTuple) = map(wholes, x)
wholes(x::Union{AbstractVector,Tuple}) = Any[wholes(v) for v in x]
wholes(x) = x

write_line(e::Engine, m) = begin
  lock(e.lock) do; !isempty(e.stopped); end && return false
  try
    write(e.process, line_of(m), '\n')
    flush(e.process)
    true
  catch
    lock(e.lock) do; e.stopped = "SolidCraft's program stopped."; end
    false
  end
end

note(e::Engine, method) = e.process === nothing ? true : write_line(e, JSON.Object("jsonrpc" => "2.0", "method" => method))

"Send a request, and give `f` its answer and its problem: one of the two is nothing"
send(f, e::Engine, method, params) = begin
  if e.queue !== nothing
    id = lock(e.lock) do
      if !isempty(e.stopped)
        push!(e.ready, (m -> f(nothing, e.stopped), JSON.Object()))
        return 0
      end
      n = (e.next += 1)
      e.waiting[n] = (m) -> haskey(m, "error") ? f(nothing, String(get(m["error"], "message", "It failed."))) : f(m["result"], nothing)
      n
    end
    id == 0 && return e
    body = Vector{UInt8}(line_of(JSON.Object("jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params)))
    try
      put!(e.queue, (id, body))
    catch
      lock(e.lock) do
        pop!(e.waiting, id, nothing) === nothing ||
          push!(e.ready, (m -> f(nothing, isempty(e.stopped) ? "SolidCraft's program stopped." : e.stopped), JSON.Object()))
      end
    end
    return e
  end
  id = lock(e.lock) do
    n = (e.next += 1)
    e.waiting[n] = (m) -> haskey(m, "error") ? f(nothing, String(get(m["error"], "message", "It failed."))) : f(m["result"], nothing)
    n
  end
  # The reader may already have taken this request if the program stopped while the line was written
  write_line(e, JSON.Object("jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params)) ||
    lock(e.lock) do
      pop!(e.waiting, id, nothing) === nothing ||
        push!(e.ready, (m -> f(nothing, e.stopped), JSON.Object()))
    end
  e
end

"What a tool of the program said: its text read as JSON when it is JSON"
told(result) = begin
  texts = [String(c["text"]) for c in get(result, "content", Any[]) if c isa JSON.Object && get(c, "type", "") == "text"]
  text = join(texts, "\n")
  failed = get(result, "isError", false) === true
  value = try JSON.parse_json(text, JSON.Object) catch; text end
  failed ? (nothing, value isa String ? value : text) : (value, nothing)
end

"Call the tool `tool` of the program, and give `f` its answer and its problem"
call!(f, e::Engine, tool::AbstractString, args=JSON.Object()) =
  send(e, "tools/call", JSON.Object("name" => tool, "arguments" => args)) do result, problem
    problem === nothing ? f(told(result)...) : f(nothing, problem)
  end

"Run SolidCraft's command `command`, like `solid.extrude`, and give `f` its answer and its problem"
run!(f, e::Engine, command::AbstractString, params=JSON.Object()) = begin
  e.sent += 1
  call!(f, e, "execute", JSON.Object("command" => command, "params" => params))
end
run!(e::Engine, command::AbstractString, params=JSON.Object()) = run!((_, _) -> nothing, e, command, params)

"Run `work()` on a background thread and deliver its result to `f(result)` via `pump!`, keeping `busy(e) > 0` meanwhile."
offload!(f, e::Engine, work) = begin
  id = lock(e.lock) do
    isempty(e.stopped) || return 0
    n = (e.next += 1)
    # Placeholder ignores stop-time error JSON so `f` is only invoked with `work()`'s result
    e.waiting[n] = _ -> nothing
    n
  end
  id == 0 && return e
  Threads.@spawn begin
    val = try
      work()
    catch err
      @error "Background work for SolidCraft failed" exception=(err, catch_backtrace())
      nothing
    end
    lock(e.lock) do
      pop!(e.waiting, id, nothing) === nothing || push!(e.ready, (f, val))
    end
  end
  e
end

"Give each answer that has come to its function"
pump!(e::Engine) = begin
  yield()
  while true
    item = lock(e.lock) do
      isempty(e.ready) ? nothing : popfirst!(e.ready)
    end
    item === nothing && break
    f, m = item
    try
      f(m)
    catch err
      @error "An answer of SolidCraft's program wasn't taken" exception=(err, catch_backtrace())
    end
  end
  e
end

"Wait for every answer. A test and a script call this. A window never does."
settle!(e::Engine; limit=60) = begin
  from = time()
  while busy(e) > 0
    time() - from > limit && error("SolidCraft's program didn't answer in $limit seconds.")
    pump!(e)
    busy(e) > 0 && sleep(0.002)
  end
  e
end

"Run `command` and wait for its answer. It throws the problem, if the command has one."
ask(e::Engine, command::AbstractString, params=JSON.Object(); limit=60) = begin
  got = Ref{Any}(nothing)
  run!(e, command, params) do answer, problem
    got[] = (answer, problem)
  end
  settle!(e; limit)
  answer, problem = got[]
  problem === nothing || error(problem)
  answer
end

"Call a tool and wait for its answer"
tell(e::Engine, tool::AbstractString, args=JSON.Object(); limit=60) = begin
  got = Ref{Any}(nothing)
  call!(e, tool, args) do answer, problem
    got[] = (answer, problem)
  end
  settle!(e; limit)
  answer, problem = got[]
  problem === nothing || error(problem)
  answer
end

"End the session (or stdio program). What it didn't save is lost."
stop!(e::Engine) = begin
  srv, abort_sock = lock(e.lock) do
    was = isempty(e.stopped)
    was && (e.stopped = "The design was closed.")
    s = (was && e.queue !== nothing && e.server isa Server) ? (e.closing_server = e.server) : nothing
    sk = (e.in_flight && e.socket !== nothing) ? (sock = e.socket; e.socket = nothing; sock) : nothing
    (s, sk)
  end
  kill_srv = lock(POOL_LOCK) do
    delete!(RUNNING, e)
    srv === nothing || (srv.closing += 1)
    # If we are aborting an in-flight request (e.g. a slow doc.open/export), SolidCraft's HTTP
    # server cannot cancel it mid-call and holds the server lock until it finishes. If this is the
    # only session on the server, kill the server immediately to stop wasted CPU/RAM; otherwise
    # taint it so new designs don't pile behind the abandoned request.
    if abort_sock !== nothing && srv isa Server
      if srv.sessions <= 1
        filter!(x -> x !== srv, SERVERS)
        return srv
      else
        srv.tainted = true
      end
    end
    nothing
  end
  if e.queue !== nothing
    try close(e.queue) catch end
    abort_sock === nothing || try close(abort_sock) catch end
    kill_srv === nothing || kill_server!(kill_srv)
  else
    e.process === nothing || try close(e.process.in) catch end
    e.process === nothing || try kill(e.process) catch end
  end
  nothing
end

"""
End every open session and every warm HTTP server. A build of the app calls it
after its warm-up, which shows a design: Julia doesn't finish writing the app's
image while a program that it started still runs.
"""
stop_all!() = begin
  active = lock(POOL_LOCK) do; collect(RUNNING); end
  foreach(stop!, active)
  lock(POOL_LOCK) do
    foreach(kill_server!, SERVERS)
    empty!(SERVERS)
    empty!(HTTP_UNAVAILABLE)
  end
  nothing
end
