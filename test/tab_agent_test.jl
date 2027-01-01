# Tests that an agent works on the page of its own tab, whatever tab the window
# shows: see window/page_behind.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/tab_agent_test.jl`. No real agent
# runs: the test calls the code as the agent's tool would, from a thread of its
# own, while the window draws its frames. The design's checks need SolidCraft.app
# on this Mac.

@use Test: @test, @testset
@use "../main" => K
@use "../agent/repl" => Repls
@use "../cad/engine" => Engines
@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" window_of px SemanticUI ConcreteRect
@use "github.com/jkroso/UI.jl/Interface/draw" index_rects!
@use "./drive" drive

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.AGENT_LOOKS[] = joinpath(dir, "looks")
K.trasher[] = p -> (rm(p, recursive=true); true)
K.SESSION_COMMAND[] = `sh -c 'cat > /dev/null'`   # a program that stays and says nothing, like an agent that thinks for long

at(name) = joinpath(dir, name)
put(name, text) = (write(at(name), text); at(name))
const drawn = put("drawn.md", "# Drawn\n\nWords over the drawing.\n\n```sketch\nbox 10,10 80,60\n```\n\nWords under it.\n")
const other = put("other.md", "# Other\n\nNothing of the agent's is here.\n\n```sketch\noval 200,20 300,90\n```\n")
const plain = put("plain.md", "# Plain\n\nOnly words.\n")
const site = put("site.html", "<!doctype html><title>Counter</title><body style='margin:0;background:#e84855'><p id=n>0</p><script>window.n = 41; window.more = () => { window.n += 1; document.getElementById('n').textContent = window.n; return window.n }</script></body>")

const e = K.build_editor(drawn)
const w = Window(e, size=(1100px, 800px))
push!(K.editors, e)
const (; frames) = drive(w, latest=true)
frames(3)

"Draw frames until `f()` is true, for `limit` seconds at the most"
until(f; limit=20) = begin
  from = time()
  while time() - from < limit
    frames(1)
    f() && return true
    sleep(0.01)
  end
  false
end

"The agent of the tab that shows: its pane, with a session whose agent has a turn"
agent!() = begin
  K.agent_mode(e) || K.agent_mode!(e)
  frames(2)
  p = K.agent_pane(e)
  K.session!(p, e)
  p.session.busy = true
  p
end

"What the code `code` comes to for the agent of the pane `p`, from a thread of its own while the window draws"
run(p, code) = begin
  t = Threads.@spawn Repls.run_code($(p.session.repl), $code)
  @test until(() -> istaskdone(t); limit=60)
  fetch(t)
end

behind() = K.state_of(e, K.PagesBehind).kept
text(path) = join(e.buffers[path].lines, "\n")
sketch(path, n=1) = e.nodes[(:block, "sketch", path, n)]

"The components that the last frame of the window `win` has"
shows(win) = (index = IdDict{SemanticUI,ConcreteRect}(); index_rects!(index, K.scene(win)); collect(keys(index)))

"True when each component that the window drew last is its own, and not one of a page behind it"
ours() = (all = shows(w); length(all) > 5 && Base.all(x -> window_of(x) === w, all))

"True when the last frame of the window `win` has the thing `v` in it"
draws(win, v) = any(x -> x === v, shows(win))

const p = agent!()
const v = sketch(drawn)

@testset "While the tab of an agent shows, its code has the window's page" begin
  @test run(p, "d = shown; info(d)[\"shapes\"]") == ("1", false)
  @test K.tab_editor(p) === e && isempty(behind())
end

@testset "When you go to another tab, the agent still has its own page, and its changes go into that page" begin
  room = K.page_room(e)[1]
  K.open!(e, other); frames(3)
  h = K.tab_editor(p)
  @test h !== e && h.buf.path == drawn && e.buf.path == other
  @test collect(keys(behind())) == [drawn]
  @test h.size[1] == room && K.page_room(e)[1] != room   # it's as wide as it was beside its agent
  # It's on the screen only when the window that it's behind is, and a test's window isn't
  @test K.behind_of(h) === e && K.behind_of(e) === nothing && !K.on_screen(h) && !K.on_screen(e)
  # The thing that the agent holds by a name is the one in its own page
  @test K.editor(v) === h && window_of(v) !== w
  @test run(p, "(d === shown, info(shown)[\"shapes\"])") == ("(true, 1)", false)
  was, lines = text(other), count("\n", text(drawn))
  @test !last(run(p, "line!(d, 100, 20, 200, 20; colour=\"red\")"))
  @test !last(run(p, "oval!(shown, 100, 40, 160, 90)"))
  @test count("\n", text(drawn)) == lines + 2 && length(v.data.shapes) == 3
  @test text(other) == was && length(sketch(other).data.shapes) == 1
  # A step back takes back the agent's last change, in the agent's page
  @test !last(run(p, "undo!(d)"))
  @test count("\n", text(drawn)) == lines + 1 && text(other) == was
  @test run(p, "info(d)[\"shapes\"]") == ("2", false) && length(v.data.shapes) == 2
  # The window goes on showing the other tab, and each thing in it is its own
  @test e.buf.path == other && K.tab_path(K.active_tab(e)) == other
  @test w.focus === e && ours()
  @test !K.agent_mode(e)   # the other tab isn't in agent mode
end

@testset "A picture is of the agent's page, and the window shows your tab meanwhile" begin
  path, failed = run(p, "look()")
  @test !failed && isfile(path) && startswith(path, K.agent_looks()) && filesize(path) > 5_000
  haskey(ENV, "LADDER_SHOTS") && cp(path, joinpath(ENV["LADDER_SHOTS"], "behind.png"), force=true)
  @test draws(window_of(K.tab_editor(p)), v) && !draws(w, v)
  # The second picture takes the place of the first
  again, _ = run(p, "look()")
  @test again == path && length(readdir(K.agent_looks())) == 1
end

@testset "A window at rest draws the page behind it that an agent's code waits for" begin
  K.open!(e, plain)
  # With nothing new to show, the window shows its last frame again
  @test until(() -> K.inputs(e) !== nothing)
  t = Threads.@spawn Repls.run_code($(p.session.repl), "sleep(1)")
  @test timedwait(() -> islocked(p.session.repl.lock), 10; pollint=0.01) == :ok
  @test K.inputs(e) === nothing
  @test until(() -> istaskdone(t)) && until(() -> K.inputs(e) !== nothing)
  path, failed = run(p, "look()")
  @test !failed && isfile(path) && e.buf.path == plain
  K.open!(e, other); frames(3)
end

@testset "A change that the agent made to its file shows in its page before its code runs" begin
  K.save!(e.buffers[drawn])
  sleep(0.05)   # Windows gives two writes in one tick of its clock the same time
  write(drawn, replace(read(drawn, String), "Words under it." => "Words under it, and one more:\n\n```sketch\nbox 5,5 50,50\n```"))
  @test run(p, "length(parts(shown))") == ("2", false)
  @test run(p, "info(parts(shown)[2])[\"shapes\"]") == ("1", false)
  @test haskey(e.nodes, (:block, "sketch", drawn, 2))
end

@testset "When you come back, the page is as the agent left it, and it's the window's again" begin
  kept = text(drawn)
  K.open!(e, drawn); frames(3)
  @test isempty(behind()) && K.tab_editor(p) === e
  @test text(drawn) == kept && sketch(drawn) === v && length(v.data.shapes) == 2
  @test K.editor(v) === e && window_of(v) === w && ours() && draws(w, v)
  @test run(p, "(d === parts(shown)[1], length(parts(shown)))") == ("(true, 2)", false)
  # You go on with the drawing where the agent left it
  @test !last(run(p, "line!(d, 1, 1, 9, 9)")) && length(v.data.shapes) == 3
  @test K.agent_mode(e)
end

@testset "A picture that waits as you change tabs is still of the agent's page" begin
  for to in (other, drawn)
    t = Threads.@spawn Repls.run_code($(p.session.repl), "look()")
    sleep(0.2)   # the code waits for a frame now
    K.open!(e, to)
    @test until(() -> istaskdone(t))
    path, failed = fetch(t)
    @test !failed && isfile(path)
  end
  @test e.buf.path == drawn
end

@testset "The page of an agent that has done lets go of its own window" begin
  K.open!(e, plain); frames(2)
  @test haskey(behind(), drawn)
  p.session.busy = false
  @test until(() -> isempty(behind()); limit=K.BEHIND_STAYS + 5)
  @test K.editor(v) === e && e.buf.path == plain && ours()
  # Its next code has the page again, with the same drawing, and as wide as it was
  @test run(p, "(d === parts(shown)[1], info(d)[\"shapes\"])") == ("(true, 3)", false)
  @test haskey(behind(), drawn) && behind()[drawn].size[1] != K.page_room(e)[1]
  @test until(() -> isempty(behind()); limit=K.BEHIND_STAYS + 5)
end

@testset "The live page of an HTML file goes on as it was, while its agent works" begin
  K.open!(e, site); frames(3)
  q = agent!()
  page = K.html_part(e)
  live() = K.html_browser(page).view.live
  @test until(() -> K.html_browser(page) !== nothing && live() !== nothing)
  first_live = live()
  @test occursin("Counter", first(run(q, "g = shown; status(shown)")))
  K.open!(e, plain); frames(3)
  # Two agents have a page behind when both work
  p.session.busy = true
  @test until(() -> sort(collect(keys(behind()))) == sort([drawn, site]))
  @test run(q, "g === shown") == ("true", false)
  @test run(p, "d === parts(shown)[1]") == ("true", false)
  @test live() === first_live && isopen(first_live)
  path, failed = run(q, "look()")
  @test !failed && isfile(path) && live() === first_live
  haskey(ENV, "LADDER_SHOTS") && cp(path, joinpath(ENV["LADDER_SHOTS"], "behind-html.png"), force=true)
  K.open!(e, site); frames(3)
  @test K.html_part(e) === page && live() === first_live
  # With no turn, the page that you leave ends with its scripts, as before
  q.session.busy = false
  K.open!(e, plain); frames(3)
  @test !haskey(behind(), site) && !haskey(e.nodes, (:html, site))
  p.session.busy = false
  @test until(() -> isempty(behind()); limit=K.BEHIND_STAYS + 5)
end

@testset "A file that gets a new name, or goes, takes its agent's page with it" begin
  moved = at("moved.md")
  p.session.busy = true
  @test until(() -> haskey(behind(), drawn))
  K.move!(e, drawn, moved); frames(3)
  @test collect(keys(behind())) == [moved] && K.tab_editor(p).buf.path == moved
  @test run(p, "length(parts(shown))") == ("2", false)
  shapes = count("\n", text(moved))
  @test !last(run(p, "line!(parts(shown)[1], 3, 3, 30, 30)")) && count("\n", text(moved)) == shapes + 1
  # Its tab closes: the session ends, and nothing is left behind
  K.close_tab!(e, moved); frames(2)
  @test isempty(behind()) && !K.has_tab(e, moved)
  @test K.tab_editor(p) === nothing
end

@testset "The agent of a request from Ask Agent has the page that you asked about" begin
  K.open!(e, other); frames(3)
  asked = String[]
  K.queue_ask!(e, "Make it round", Any[], said -> push!(asked, said))
  @test asked == ["Make it round"]
  s = K.ask_session!(e, dir)
  s.busy = true
  @test K.asked_page(e) == (other, s)
  K.open!(e, plain); frames(3)
  @test collect(keys(behind())) == [other]
  t = Threads.@spawn Repls.run_code($(s.repl), "info(shown)[\"shapes\"]")
  @test until(() -> istaskdone(t))
  @test fetch(t) == ("1", false)
  s.busy = false
  @test until(() -> isempty(behind()); limit=K.BEHIND_STAYS + 5)
  K.close_asks!(e)
  @test K.asked_page(e) === nothing
end

@testset "An agent with no page is told so" begin
  lost = K.own!(e, K.AgentPane())
  @test K.tab_editor(lost) === nothing
  s = K.beside!(K.AgentSession(agent="Claude", dir=dir), lost)
  t = Threads.@spawn Repls.run_code($(K.repl!(s)), "look()")
  @test until(() -> istaskdone(t))
  said, failed = fetch(t)
  @test failed && occursin("The page of this session doesn't show now", said)
  K.close!(s)
end

if !Engines.available()
  @info "SolidCraft isn't on this Mac, so the checks of a design are skipped."
else
  @testset "A design stays open while its agent works, and its changes aren't lost" begin
    made = Engines.start(at("new.sc"))
    Engines.tell(made, "new_design")
    Engines.ask(made, "solid.box", JSON.Object("length" => "8 mm", "width" => "8 mm", "height" => "8 mm", "name" => "Block"))
    Engines.ask(made, "file.save", JSON.Object("path" => at("part.sc")))
    Engines.stop!(made)
    K.open!(e, at("part.sc")); frames(3)
    @test until(() -> (m = e.nodes[(:design, at("part.sc"))].model; m !== nothing && !isempty(m.shapes)); limit=60)
    q = agent!()
    @test run(q, "c = shown; length(bodies(c))") == ("1", false)
    view = e.nodes[(:design, at("part.sc"))]
    K.open!(e, plain); frames(3)
    @test run(q, "(c === shown, length(bodies(shown)))") == ("(true, 1)", false)
    @test !last(run(q, "run!(c, \"parameters.add\"; name=\"tall\", expression=\"10 mm\")"))
    @test e.nodes[(:design, at("part.sc"))] === view && length(K.unsaved_designs(e)) == 1
    path, failed = run(q, "look()")
    @test !failed && filesize(path) > 5_000
    haskey(ENV, "LADDER_SHOTS") && cp(path, joinpath(ENV["LADDER_SHOTS"], "behind-design.png"), force=true)
    q.session.busy = false
    @test until(() -> isempty(behind()); limit=K.BEHIND_STAYS + 5)
    @test length(K.unsaved_designs(e)) == 1   # the window still asks before it closes
    K.open!(e, at("part.sc")); frames(3)
    @test e.nodes[(:design, at("part.sc"))] === view && K.editor(view) === e && window_of(view) === w
    # A tab that closes while its agent works ends the program of its design
    cp(at("part.sc"), at("twin.sc"))
    K.open!(e, at("twin.sc")); frames(3)
    agent!()
    K.open!(e, plain); frames(3)
    @test haskey(behind(), at("twin.sc")) && haskey(e.nodes, (:design, at("twin.sc")))
    K.close_tab!(e, at("twin.sc")); frames(2)
    @test !haskey(behind(), at("twin.sc")) && !haskey(e.nodes, (:design, at("twin.sc")))
  end
end

@testset "A window that closes takes its agents' pages with it" begin
  K.open!(e, other); frames(2)
  q = agent!()
  K.open!(e, plain); frames(2)
  h = behind()[other]
  t = Threads.@spawn Repls.run_code($(q.session.repl), "look()")
  sleep(0.2)
  K.onclose(e, w)
  for _ in 1:300
    istaskdone(t) && break
    sleep(0.01)
  end
  @test istaskdone(t)
  said, failed = istaskdone(t) ? fetch(t) : ("", false)
  @test failed && occursin("doesn't show now", said) || occursin("window is closed", said)
  @test isempty(h.buffers) && haskey(h.nodes, :closed)
end
