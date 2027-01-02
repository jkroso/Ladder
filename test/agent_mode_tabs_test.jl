# Tests for per-tab agent mode sessions and typed `Tab` paths (`FSPath` / `URI`).
# Run them with `KIP_FROZEN=1 julia -O0 --project=. test/agent_mode_tabs_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/URI.jl" URI
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive
@use "./shell_program" shell_program in_shell

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.trasher[] = p -> (rm(p, recursive=true); true)

const alpha = joinpath(dir, "alpha.md")
const beta = joinpath(dir, "beta.md")
const gamma = joinpath(dir, "gamma.md")
const delta = joinpath(dir, "delta.md")
const epsilon = joinpath(dir, "epsilon.md")
const zeta = joinpath(dir, "zeta.md")
const eta = joinpath(dir, "eta.md")
const theta = joinpath(dir, "theta.md")

write(alpha, "# Alpha\n\nFirst page.\n")
write(beta, "# Beta\n\nSecond page.\n")
write(gamma, "# Gamma\n\nThird page.\n")
write(epsilon, "# Epsilon\n\nFifth page.\n")
write(zeta, "# Zeta\n\nSixth page.\n")
write(eta, "# Eta\n\nSeventh page.\n")
write(theta, "# Theta\n\nEighth page.\n")

const heard = joinpath(dir, "heard.txt")
const fake_agent = joinpath(dir, "fake_agent.sh")
write(fake_agent, """
#!/bin/sh
echo "started \$\$" >> "$(in_shell(heard))"
while IFS= read -r line; do
  printf '%s\\n' "\$line" >> "$(in_shell(heard))"
  case "\$line" in
    *"Now go slow"*)
      printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"$(in_shell(alpha))"}}]}}\\n'
      sleep 0.45
      printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Slow reply done."}]}}\\n'
      printf '{"type":"result","subtype":"success","session_id":"sess-'"\$\$"'","result":"Slow reply done."}\\n' ;;
    *)
      printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Reply from pid '"\$\$"'."}]}}\\n'
      printf '{"type":"result","subtype":"success","session_id":"sess-'"\$\$"'","result":"Reply from pid '"\$\$"'."}\\n' ;;
  esac
done
""")
chmod(fake_agent, 0o755)
K.SESSION_COMMAND[] = shell_program(fake_agent)

const e = K.build_editor(alpha)
const w = Window(e, size=(900px, 700px))
const (; frames) = drive(w, latest=true)
frames(w, 4)

until(f; limit=5.0) = begin
  from = time()
  while time() - from < limit
    frames(w, 1)
    f() && return true
    sleep(0.02)
  end
  false
end

heard_lines() = isfile(heard) ? readlines(heard) : String[]

has_spinner(nodes) = any(n -> nameof(typeof(n)) === :Spinner || (n isa K.GeometricUI && (n.name == "Spinner" || has_spinner(n.children))), nodes)

"The name of the mark that says what a tab's agent does (Working, Asking or Done), or nothing"
agent_mark(nodes) = (k = findfirst(n -> n isa K.GeometricUI && n.name in ("Working", "Asking", "Done"), collect(nodes)); k === nothing ? nothing : collect(nodes)[k].name)

try
  @testset "Tab paths use FSPath for local files, URI for web URLs, and nothing for a new tab" begin
    for p in ("/tmp/a b.md", "/tmp/a#1%20.md", alpha)
      t = K.Tab(p)
      @test t.path isa FSPath && K.tab_path(t) == p
    end
    for u in ("https://example.com/", "https://example.com/?a=1", "https://example.com", "https://example.com/a/b?x=1")
      t = K.Tab(u)
      @test t.path isa URI && K.tab_path(t) == u
    end
    nt = K.Tab("")
    @test nt.path === nothing && K.tab_path(nt) == ""
    @test K.tab_at(e, alpha) isa K.Tab && K.tab_at(e, alpha).path == FSPath(alpha)
  end

  @testset "Each tab in agent mode has its own AgentPane, session, and draft text" begin
    K.open!(e, beta); frames(w, 2)
    K.choose_tab!(e, alpha); frames(w, 2)
    K.agent_mode!(e); frames(w, 3)

    paneA = K.agent_pane(e)
    @test K.tab_at(e, alpha).agent === paneA
    @test K.tab_at(e, beta).agent === nothing

    paneA.field.buf.lines = ["Hello from alpha"]
    K.send_words!(paneA)
    @test until(() -> paneA.session !== nothing && !paneA.session.busy)
    sA = paneA.session
    @test K.running(sA) && K.commit_talk(e) === paneA && K.works_here(e, Val(:end_agent_session))
    paneA.field.buf.lines = ["draft for alpha"]

    # Tab B isn't in agent mode, and the window keeps its size. In agent mode, Tab B has a fresh pane and empty session.
    wide = w.size[1]
    K.choose_tab!(e, beta); frames(w, 3)
    @test !K.agent_mode(e) && !K.agent_shows(e) && w.size[1] == wide
    K.agent_mode!(e); frames(w, 3)
    @test K.agent_shows(e) && w.size[1] == wide
    paneB = K.agent_pane(e)
    @test paneB !== paneA
    @test K.tab_at(e, beta).agent === paneB
    @test paneB.session === nothing && paneB.field.buf.lines == [""]
    @test K.commit_talk(e) === nothing && !K.works_here(e, Val(:end_agent_session))

    paneB.field.buf.lines = ["Hello from beta"]
    K.send_words!(paneB)
    @test until(() -> paneB.session !== nothing && !paneB.session.busy)
    sB = paneB.session
    @test sB !== sA && K.running(sA) && K.running(sB)
    paneB.field.buf.lines = ["draft for beta"]

    # Switching back to Tab A restores Tab A's pane, session, and draft text
    K.choose_tab!(e, alpha); frames(w, 3)
    @test K.agent_shows(e) && K.agent_pane(e) === paneA && paneA.session === sA && paneA.field.buf.lines == ["draft for alpha"]
    @test K.works_here(e, Val(:end_agent_session))
  end

  @testset "Navigating within a tab (in_tab!) and renaming keep the tab's session" begin
    K.choose_tab!(e, beta); frames(w, 2)
    tabB = K.tab_at(e, beta)
    paneB = tabB.agent
    sB = paneB.session

    # Navigate in place from beta.md -> gamma.md
    K.in_tab!(() -> K.open!(e, gamma), e); frames(w, 2)
    @test !K.has_tab(e, beta) && K.has_tab(e, gamma)
    @test K.tab_at(e, gamma) === tabB && tabB.path == FSPath(gamma) && K.agent_mode(e)
    @test K.agent_pane(e) === paneB && paneB.session === sB && K.running(sB)

    # Next message continues on the same session and tells it about gamma.md
    paneB.field.buf.lines = ["Follow up on gamma"]
    K.send_words!(paneB)
    @test until(() -> !sB.busy)
    @test any(l -> occursin("Follow up on gamma", l) && occursin("gamma.md", l), heard_lines())

    # Renaming gamma.md -> delta.md preserves the Tab and its session
    K.move!(e, gamma, delta); frames(w, 2)
    @test !K.has_tab(e, gamma) && K.has_tab(e, delta)
    @test K.tab_at(e, delta) === tabB && tabB.path == FSPath(delta) && K.agent_shows(e)
    @test K.agent_pane(e) === paneB && paneB.session === sB && K.running(sB)
  end

  @testset "A background tab's session keeps running and shows a busy spinner in the sidebar" begin
    K.choose_tab!(e, alpha); frames(w, 2)
    paneA = K.agent_pane(e)
    sA = paneA.session
    paneA.field.buf.lines = ["Now go slow"]
    K.send_words!(paneA)
    @test until(() -> sA.busy)

    # Switch to delta while alpha is still busy
    K.choose_tab!(e, delta); frames(w, 2)
    @test sA.busy
    @test has_spinner(K.tab_marks(e, alpha))
    @test !has_spinner(K.tab_marks(e, delta))

    # Remote URI tab also shows the spinner when its agent session is busy
    url = "https://example.com/"
    rtab = K.Tab(url)
    rp = K.own!(e, K.AgentPane())
    rp.session = K.AgentSession(agent="Claude", dir=dir, busy=true)
    rtab.agent = rp
    push!(K.tabs(e), rtab)
    @test has_spinner(K.tab_marks(e, url))
    rp.session.busy = false
    @test !has_spinner(K.tab_marks(e, url))
    K.close_tab!(e, url)

    # Alpha finishes in the background while delta stays active
    @test until(() -> !sA.busy)
    @test e.buf.path == delta
    @test any(it -> it isa K.AgentReply && occursin("Slow reply done.", it.text), sA.items)
    @test !has_spinner(K.tab_marks(e, alpha))
    @test agent_mark(K.tab_marks(e, alpha)) == "Done"
  end

  @testset "A tab shows what its agent does: a ring while it works, a question mark while it waits for you, a tick when it has done" begin
    url = "https://example.org/"
    rtab = K.Tab(url)
    rp = K.own!(e, K.AgentPane())
    s = K.AgentSession(agent="Claude", dir=dir)
    rp.session = s
    rtab.agent = rp
    push!(K.tabs(e), rtab)

    # Nothing was said yet
    @test K.agent_state(s) == :none && agent_mark(K.tab_marks(e, url)) === nothing

    # It works on what you said
    push!(s.items, K.YouSaid(words="Make a plan"))
    s.busy = true
    @test K.agent_state(s) == :working && agent_mark(K.tab_marks(e, url)) == "Working"

    # It asks to take a step, and waits for Allow or Refuse
    wants = K.AgentWants(id="w1", tool="Bash", words="run a command")
    push!(s.items, wants)
    @test K.agent_state(s) == :asking && agent_mark(K.tab_marks(e, url)) == "Asking"
    wants.answer = :allowed
    @test K.agent_state(s) == :working

    # Its turn ends with a question for you: an `ask` block
    push!(s.items, K.AgentReply(text="Which way?\n\n```ask\nWhich database?\n( ) SQLite\n( ) Postgres\n```\n", whole=true))
    s.busy = false
    @test K.agent_state(s) == :asking && agent_mark(K.tab_marks(e, url)) == "Asking"
    # Choosing an answer isn't enough: the agent waits until you send it
    s.items[end].text = replace(s.items[end].text, "( ) SQLite" => "(x) SQLite")
    @test K.agent_state(s) == :asking

    # You answer, and its next turn ends with no question
    push!(s.items, K.YouSaid(words="SQLite"))
    s.busy = true
    @test agent_mark(K.tab_marks(e, url)) == "Working"
    push!(s.items, K.AgentReply(text="Done with **SQLite**.", whole=true))
    s.busy = false
    @test K.agent_state(s) == :done && agent_mark(K.tab_marks(e, url)) == "Done"
    # A block in another language, or the word ask in a fence's words, is no question
    s.items[end].text = "```julia\nask = 1\n```\n\n```asks\nno\n```"
    @test K.agent_state(s) == :done
    @test K.asks_you("````ask\nWhy?\n````") && K.asks_you("  ~~~ ask\nWhy?\n~~~")

    # Its program stopped with a fault: no tick
    push!(s.items, K.SessionNote(words="Claude stopped: it broke", bad=true))
    @test K.agent_state(s) == :none && agent_mark(K.tab_marks(e, url)) === nothing
    K.close_tab!(e, url)
  end

  @testset "A tab's ring turns while agents that its agent started work for it, after its turn has ended" begin
    url = "https://example.net/"
    rtab = K.Tab(url)
    rp = K.own!(e, K.AgentPane())
    s = K.AgentSession(agent="Claude", dir=dir)
    rp.session = s
    rtab.agent = rp
    push!(K.tabs(e), rtab)
    # The lines that Claude Code 2.1.346 printed, with fewer fields
    line(o) = K.take_line!(s, o)
    init() = line("""{"type":"system","subtype":"init","session_id":"abc","model":"claude-opus-5-5"}""")
    helper(id, what) = """{"task_id":"$id","task_type":"local_agent","subagent_type":"general-purpose","description":"$what","start_time":1797050677074}"""
    tasks(ts...) = """{"type":"system","subtype":"background_tasks_changed","tasks":[$(join(ts, ","))]}"""
    result(words) = line("""{"type":"result","subtype":"success","is_error":false,"result":"$words"}""")

    # Before any task has reported back, the line that starts a turn is no turn of the program's own
    init()
    @test !s.busy

    push!(s.items, K.YouSaid(words="Choose the parts"))
    s.busy = true
    init()
    line(tasks(helper("a1", "Choose the LED driver")))
    # A background shell command is no helper: it can run till the session ends
    line(tasks(helper("a1", "Choose the LED driver"), helper("a2", "Choose the camera"),
               """{"task_id":"b1","task_type":"local_bash","description":"Run the dev server","start_time":1797050677185}"""))
    @test s.helpers == ["Choose the LED driver", "Choose the camera"]
    push!(s.items, K.AgentReply(text="The 2 helpers are working.", whole=true))
    result("The 2 helpers are working.")
    @test !s.busy
    @test K.agent_state(s) == :working && agent_mark(K.tab_marks(e, url)) == "Working"
    @test K.helpers_words(s.helpers) == "2 agents are working"

    # One reports back, and Claude Code starts a turn by itself
    line("""{"type":"system","subtype":"task_notification","task_id":"a1","status":"completed","summary":"Use the AL8860."}""")
    line(tasks(helper("a2", "Choose the camera")))
    init()
    @test s.busy && K.agent_state(s) == :working
    push!(s.items, K.AgentReply(text="The LED driver is chosen.", whole=true))
    result("The LED driver is chosen.")
    @test !s.busy && K.agent_state(s) == :working
    @test K.helpers_words(s.helpers) == "1 agent is working"

    # A question for you shows over the helpers' work, since only you can answer it
    push!(s.items, K.AgentReply(text="```ask\nWhich one?\n( ) A\n( ) B\n```\n", whole=true))
    @test K.agent_state(s) == :asking
    pop!(s.items)

    # The last one reports back
    line(tasks())
    @test isempty(s.helpers)
    @test K.agent_state(s) == :done && agent_mark(K.tab_marks(e, url)) == "Done"

    # Helpers end with the program
    line(tasks(helper("a3", "Price the board")))
    @test K.agent_state(s) == :working
    K.close!(s)
    @test isempty(s.helpers) && K.agent_state(s) == :done
    K.close_tab!(e, url)
  end

  @testset "Closing a tab ends only that tab's session immediately" begin
    paneA = K.tab_at(e, alpha).agent
    sA = paneA.session
    paneB = K.tab_at(e, delta).agent
    sB = paneB.session

    # Close background tab delta via close_tab!
    K.choose_tab!(e, alpha); frames(w, 2)
    K.close_tab!(e, delta); frames(w, 2)
    @test !K.has_tab(e, delta)
    @test until(() -> !K.running(sB))
    @test K.running(sA)

    # Close active tab epsilon via close_file! (⌘W). A new tab starts out of agent mode.
    K.open!(e, epsilon); frames(w, 2)
    @test !K.agent_mode(e)
    K.agent_mode!(e); frames(w, 2)
    paneC = K.agent_pane(e)
    paneC.field.buf.lines = ["Hello epsilon"]
    K.send_words!(paneC)
    @test until(() -> paneC.session !== nothing && !paneC.session.busy)
    sC = paneC.session
    @test K.running(sC)
    K.close_file!(e); frames(w, 2)
    @test !K.has_tab(e, epsilon)
    @test until(() -> !K.running(sC))
    @test K.running(sA)

    # Trashing zeta ends only zeta's session
    K.open!(e, zeta); frames(w, 2)
    K.agent_mode!(e); frames(w, 2)
    paneD = K.agent_pane(e)
    paneD.field.buf.lines = ["Hello zeta"]
    K.send_words!(paneD)
    @test until(() -> paneD.session !== nothing && !paneD.session.busy)
    sD = paneD.session
    @test K.running(sD)
    K.trash!(e, zeta); frames(w, 2)
    @test !K.has_tab(e, zeta)
    @test until(() -> !K.running(sD))
    @test K.running(sA)
  end

  @testset "Each tab is in agent mode on its own: a change of tab keeps the window's size, and closes the hidden pane's popups and focus" begin
    K.choose_tab!(e, alpha); frames(w, 2)
    @test K.agent_shows(e)
    wide = w.size[1]
    @test wide > 900px
    K.open!(e, eta); frames(w, 2)
    @test !K.agent_mode(e) && !K.agent_shows(e) && w.size[1] == wide && !K.state_of(e, K.AgentMode).shown
    # Eta goes into agent mode too. The window is wide for alpha already, so it stays as it is.
    K.agent_mode!(e); frames(w, 2)
    @test K.agent_shows(e) && w.size[1] == wide
    # Open agent menu popup on eta's pane, then switch to alpha
    paneE = K.agent_pane(e)
    K.focus(paneE.field)
    K.choose_agent!(paneE, (20px, 40px, 120px, 24px), w)
    @test any(q -> q.key == K.AGENT_MENU, K.popups(w))
    K.choose_tab!(e, alpha); frames(w, 2)
    @test w.focus !== paneE.field
    @test !any(q -> q.key == K.AGENT_MENU, K.popups(w))
    # The menu opens on alpha's pane too, and stays open. The window keeps one menu, which held eta's pane, so it shut at once.
    paneA = K.agent_pane(e)
    K.choose_agent!(paneA, (20px, 40px, 120px, 24px), w); frames(w, 2)
    @test any(q -> q.key == K.AGENT_MENU, K.popups(w)) && e.nodes[:agent_menu].of === paneA
    K.close_popup!(w, K.AGENT_MENU); frames(w, 2)

    # Alpha leaves agent mode. Eta is still in it, so the window keeps its size, and eta shows its agent again.
    K.agent_mode!(e); frames(w, 3)
    @test !K.agent_mode(e) && !K.agent_shows(e) && w.size[1] == wide && K.tab_at(e, eta).agent_mode
    K.choose_tab!(e, eta); frames(w, 2)
    @test K.agent_shows(e) && K.agent_pane(e) === paneE
    # The last tab in agent mode leaves it, and the window goes back to its size before agent mode
    K.agent_mode!(e); frames(w, 3)
    @test !K.agent_mode(e) && w.size[1] == 900px
    @test !any(t -> t.agent_mode, K.all_tabs(e))
    # The first tab to go into agent mode widens the window again, and the change of tab doesn't narrow it
    K.agent_mode!(e); frames(w, 3)
    @test K.agent_mode(e) && w.size[1] > 900px
    K.choose_tab!(e, alpha); frames(w, 2)
    @test !K.agent_shows(e) && w.size[1] > 900px
    K.choose_tab!(e, eta); frames(w, 2)
    K.agent_mode!(e); frames(w, 3)
    @test !K.agent_mode(e) && w.size[1] == 900px
  end

  @testset "The tabs stay where they are as a tab in agent mode shows, then a tab that isn't" begin
    # Agent mode's top bar is lower than a page's, but the list of tabs under it starts as far down the window
    e.panel || K.toggle_panel!(e)
    @test until(() -> K.opened(e) == 1)
    K.choose_tab!(e, alpha); frames(w, 2)
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    K.choose_tab!(e, eta); frames(w, 2)
    K.agent_mode(e) && (K.agent_mode!(e); frames(w, 3))
    tops() = [K.rect(item).top for item in K.tab_tree(e).children]
    out = tops()
    K.choose_tab!(e, alpha); frames(w, 3)
    @test K.agent_shows(e) && K.bar_height(e) < K.TOPBAR_H
    @test length(out) > 1 && tops() == out
    # A top bar that hides keeps no room over the tabs, in agent mode or out of it
    was = e.hide_bar
    e.hide_bar = :always
    frames(w, 3)
    hidden = tops()
    K.choose_tab!(e, eta); frames(w, 3)
    @test !K.agent_shows(e) && tops() == hidden && hidden != out
    e.hide_bar = was
    frames(w, 3)
    @test tops() == out
    K.choose_tab!(e, alpha); frames(w, 2)
    K.agent_mode!(e); frames(w, 3)
    K.toggle_panel!(e)
    @test until(() -> K.opened(e) == 0) && !K.agent_mode(e)
  end

  @testset "⌘T New Tab promotes its Tab, agent mode and session when a file is chosen, and closes if dismissed" begin
    # ⌘T on a file opens its folder in a new tab (see tabs_test). A window with no file, or a web page, gets an
    # empty New Tab, with no folder in it.
    K.show_no_file!(e)
    K.new_tab!(e); frames(w, 2)
    @test K.new_tab(e) && !K.agent_mode(e)
    K.agent_mode!(e); frames(w, 3)
    nt = K.active_tab(e)
    @test nt isa K.Tab && nt.path === nothing && nt.agent_mode && K.agent_mode(e)
    nt_pane = K.agent_pane(e)
    @test nt.agent === nt_pane
    nt_pane.field.buf.lines = ["Hello from new tab"]
    K.send_words!(nt_pane)
    @test until(() -> nt_pane.session !== nothing && !nt_pane.session.busy)
    sNT = nt_pane.session
    @test K.running(sNT)

    # Opening theta.md promotes the New Tab into tabs(e)
    K.open!(e, theta); frames(w, 2)
    @test !K.new_tab(e) && K.tab_at(e, theta) === nt && nt.path == FSPath(theta) && K.agent_shows(e)
    @test K.agent_pane(e) === nt_pane && nt_pane.session === sNT && K.running(sNT)

    # Dismissing an unused New Tab closes its session immediately
    K.show_no_file!(e)
    K.new_tab!(e); frames(w, 2)
    K.agent_mode!(e); frames(w, 2)
    nt2_pane = K.agent_pane(e)
    nt2_pane.field.buf.lines = ["Hello unused new tab"]
    K.send_words!(nt2_pane)
    @test until(() -> nt2_pane.session !== nothing && !nt2_pane.session.busy)
    sNT2 = nt2_pane.session
    @test K.running(sNT2)
    K.close_file!(e); frames(w, 2)
    @test !K.new_tab(e)
    @test until(() -> !K.running(sNT2))
    @test K.running(sNT)
  end

  @testset "A view block's button in agent mode shows its file in the tab, and the agent stays beside it" begin
    kappa = joinpath(dir, "kappa.md")
    lambda = joinpath(dir, "lambda.md")
    write(lambda, "# Lambda\n\nThe file in the view.\n")
    write(kappa, "# Kappa\n\nWords.\n\n```view\nlambda.md\n```\n")
    "The view block of kappa.md, once the window has made it"
    view_of_kappa() = (until(() -> haskey(e.nodes, (:block, K.VIEW_BLOCK, kappa, 1))); e.nodes[(:block, K.VIEW_BLOCK, kappa, 1)])

    K.open!(e, kappa); frames(w, 2)
    K.agent_mode(e) || K.agent_mode!(e); frames(w, 3)
    tabK = K.tab_at(e, kappa)
    paneK = K.agent_pane(e)
    @test tabK.agent === paneK && K.agent_shows(e)
    count = length(K.tabs(e))

    # The button shows lambda.md in kappa.md's tab, as a click on a link to it does
    K.go_view!(view_of_kappa()); frames(w, 3)
    @test e.buf.path == lambda && K.tab_at(e, lambda) === tabK && !K.has_tab(e, kappa) && length(K.tabs(e)) == count
    @test K.agent_shows(e) && K.agent_pane(e) === paneK

    # ⌘⌥← comes back to kappa.md in the same tab
    K.go_back!(e); frames(w, 3)
    @test e.buf.path == kappa && K.tab_at(e, kappa) === tabK && !K.has_tab(e, lambda) && K.agent_shows(e)

    # lambda.md has a tab of its own, out of agent mode: it closes, and lambda.md takes kappa.md's tab with its agent
    K.open!(e, lambda); frames(w, 2)
    @test K.tab_at(e, lambda) !== tabK && !K.agent_mode(e) && length(K.tabs(e)) == count + 1
    K.choose_tab!(e, kappa); frames(w, 3)
    K.go_view!(view_of_kappa()); frames(w, 3)
    @test e.buf.path == lambda && K.tab_at(e, lambda) === tabK && !K.has_tab(e, kappa) && length(K.tabs(e)) == count
    @test K.agent_shows(e) && K.agent_pane(e) === paneK
    K.go_back!(e); frames(w, 3)
    @test e.buf.path == kappa && K.tab_at(e, kappa) === tabK

    # A tab with an agent of its own stays: the button shows that tab
    K.open!(e, lambda); frames(w, 2)
    K.agent_mode!(e); frames(w, 3)
    tabL = K.tab_at(e, lambda)
    @test tabL !== tabK && tabL.agent_mode
    K.choose_tab!(e, kappa); frames(w, 3)
    K.go_view!(view_of_kappa()); frames(w, 3)
    @test e.buf.path == lambda && K.tab_at(e, lambda) === tabL && K.tab_at(e, kappa) === tabK && K.agent_pane(e) === tabL.agent

    # Out of agent mode, a page with a tab of its own still shows in that tab
    tabL.agent_mode = false
    K.close_tab_agent!(tabL)
    K.choose_tab!(e, kappa); frames(w, 3)
    K.agent_mode!(e); frames(w, 3)
    @test !K.agent_mode(e)
    K.go_view!(view_of_kappa()); frames(w, 3)
    @test e.buf.path == lambda && K.tab_at(e, lambda) === tabL && K.tab_at(e, kappa) === tabK
  end
finally
  K.SESSION_COMMAND[] = nothing
  K.close_agent!(e)
  close(w)
end
