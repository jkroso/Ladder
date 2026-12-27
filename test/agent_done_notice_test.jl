# Tests for the notification of the Mac that tells you when the agent of a tab
# has finished: see "a notification when an agent has finished" in
# window/windows.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/agent_done_notice_test.jl`.
#
# No test asks the Mac to show a notification. A test sees what would show.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const W = parentmodule(K.agents_done_tick!)   # the module of windows.jl, for the names that it doesn't export

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const alpha = joinpath(dir, "alpha.md")
const beta = joinpath(dir, "beta.md")
write(alpha, "# Alpha\n\nFirst page.\n")
write(beta, "# Beta\n\nSecond page.\n")

const posted = []
K.Notices.poster[] = (args...) -> push!(posted, args)

const e = K.build_editor(alpha)
const w = Window(e, size=(900px, 700px))
const (; frames) = drive(w, latest=true)
frames(w, 4)
K.open!(e, beta); frames(w, 2)

"The tab of the file at `path`"
tab(path) = only(filter(t -> K.tab_path(t) == path, K.tabs(e)))

"A new session of Claude's in the tab of the file at `path`, which works on what you said"
working_in(path) = begin
  p = K.own!(e, K.AgentPane())
  s = K.AgentSession(agent="Claude", dir=dir)
  p.session = s
  tab(path).agent = p
  push!(s.items, K.YouSaid(words="Make the bends rounder"))
  s.busy = true
  frames(w, 1)
  s
end

"The agent of the session `s` ends its turn with the words `text`"
ends!(s, text) = (push!(s.items, K.AgentReply(text=text, whole=true)); s.busy = false; s)

@testset "an agent that finishes in a tab that doesn't show tells you" begin
  @test e.buf.path == beta
  s = working_in(alpha)
  frames(w, 2)
  @test isempty(posted)   # it still works
  ends!(s, "# Done\n\nThe bends have a **radius** of 3 mm now. See [the drawing](bends.md).\n")
  frames(w, 1)
  @test posted == [(:agent, alpha, "Claude has finished", "alpha.md", "Done. The bends have a radius of 3 mm now. See the drawing.", "agents", :agent_done)]
  # It tells you once
  frames(w, 2)
  @test length(posted) == 1
  # Its next turn tells you again
  push!(s.items, K.YouSaid(words="And the holes"))
  s.busy = true
  frames(w, 1)
  ends!(s, "The holes are 6.5 mm.")
  frames(w, 1)
  @test length(posted) == 2 && posted[2][5] == "The holes are 6.5 mm."
  tab(alpha).agent = nothing
  empty!(posted)
end

@testset "the tab that shows tells you only while its window isn't in front" begin
  @test e.buf.path == beta
  s = working_in(beta)
  ends!(s, "All done.")
  # A test's window is always in front
  frames(w, 1)
  @test isempty(posted)
  # Another app, or another window of Ladder, is in front
  push!(s.items, K.YouSaid(words="Again"))
  s.busy = true
  frames(w, 1)
  ends!(s, "Done again.")
  K.agents_done_tick!(e, false)
  @test posted == [(:agent, beta, "Claude has finished", "beta.md", "Done again.", "agents", :agent_done)]
  tab(beta).agent = nothing
  empty!(posted)
end

@testset "a step that waits for you to allow it tells you, and so does a question at the end of a turn" begin
  s = working_in(alpha)
  wants = K.AgentWants(id="w1", tool="Bash", words="run the tests", detail="npm test\nnpm run lint")
  push!(s.items, wants)
  frames(w, 1)
  @test K.agent_state(s) == :asking
  @test posted == [(:agent, alpha, "Claude asks to do this", "alpha.md", "Run the tests\nnpm test", "agents", :agent_asks)]
  # It tells you once
  frames(w, 2)
  @test length(posted) == 1
  wants.answer = :allowed
  frames(w, 1)
  @test length(posted) == 1   # it works again
  # Its command is in its words already, so it isn't said twice
  push!(s.items, K.AgentWants(id="w2", tool="Bash", words="running ls -la", detail="ls -la"))
  frames(w, 1)
  @test posted[2][3:5] == ("Claude asks to do this", "alpha.md", "Running ls -la")
  s.items[end].answer = :refused
  # A tool that asks you a question gives its question
  push!(s.items, K.AgentWants(id="w3", tool="AskUserQuestion", words="using AskUserQuestion",
                              input=K.agent_json("""{"questions":[{"question":"Which **database**?","header":"Database","options":[]}]}""")))
  frames(w, 1)
  @test posted[3][3:5] == ("Claude has a question", "alpha.md", "Which database?") && posted[3][7] == :agent_asks
  s.items[end].answer = :allowed
  frames(w, 1)
  @test length(posted) == 3
  ends!(s, "Which way?\n\n```ask\nWhich **database**?\n( ) SQLite\n( ) Postgres\n```\n")
  frames(w, 1)
  @test posted[4] == (:agent, alpha, "Claude has a question", "alpha.md", "Which way? Which database?", "agents", :agent_asks)
  tab(alpha).agent = nothing
  empty!(posted)
end

@testset "a step that you saw it ask tells you nothing when you leave its tab" begin
  @test e.buf.path == beta
  s = working_in(beta)
  wants = K.AgentWants(id="w4", tool="Bash", words="run a command")
  push!(s.items, wants)
  frames(w, 1)
  @test isempty(posted)
  K.choose_tab!(e, alpha); frames(w, 2)
  @test e.buf.path == alpha && isempty(posted)
  wants.answer = :allowed
  K.choose_tab!(e, beta); frames(w, 2)
  tab(beta).agent = nothing
  K.close!(s)
end

@testset "a fault that stops the agent tells you, and a turn that you stopped doesn't" begin
  s = working_in(alpha)
  push!(s.items, K.SessionNote(words="Claude stopped: the network went down", bad=true))
  s.busy = false
  frames(w, 1)
  @test posted == [(:agent, alpha, "Claude stopped", "alpha.md", "The network went down", "agents", :agent_done)]
  empty!(posted)
  # You stop it
  push!(s.items, K.YouSaid(words="Try again"))
  s.busy = true
  frames(w, 1)
  K.stop!(s)
  push!(s.items, K.SessionNote(words="You stopped Claude."))
  s.busy = false
  frames(w, 2)
  @test isempty(posted)
  tab(alpha).agent = nothing
end

@testset "a quiet turn tells you only when it asks to do something, or a fault stops it" begin
  s = working_in(alpha)
  s.quiet = true
  ends!(s, "The post is about bends.")
  frames(w, 2)
  @test isempty(posted)
  # Its last words can end with a question, which isn't for you
  s.busy = true
  frames(w, 1)
  ends!(s, "What do the replies ask?")
  frames(w, 2)
  @test isempty(posted)
  s.busy = true
  wants = K.AgentWants(id="w5", tool="Bash", words="run the tests")
  push!(s.items, wants)
  frames(w, 1)
  @test length(posted) == 1 && posted[1][7] == :agent_asks
  wants.answer = :allowed
  frames(w, 1)
  push!(s.items, K.SessionNote(words="Claude stopped: the network went down", bad=true))
  s.busy = false
  frames(w, 1)
  @test length(posted) == 2 && posted[2][3] == "Claude stopped"
  # What you say next isn't quiet
  s.turns, s.busy = true, true   # so that the words wait in the queue, and no program starts
  K.say!(s, "And the holes")
  @test !s.quiet
  s.busy = false
  tab(alpha).agent = nothing
  empty!(posted)
end

@testset "a click on the notification shows the agent's tab" begin
  @test e.buf.path == beta
  K.Notices.click!(:agent, alpha)
  frames(w, 2)
  @test e.buf.path == alpha && !K.Notices.waiting()
  # A tab that has closed opens again
  K.close_tab!(e, beta); frames(w, 2)
  @test !W.has_tab(e, beta)
  K.Notices.click!(:agent, beta)
  frames(w, 2)
  @test e.buf.path == beta && W.has_tab(e, beta)
  # A notification of the pane that a window has while no tab shows has no tab to show
  K.Notices.click!(:agent, "")
  frames(w, 2)
  @test e.buf.path == beta
end

@testset "each agent of a window, and where it shows" begin
  s = working_in(alpha)
  chat = K.own!(e, K.AgentPane(file=joinpath(dir, "talk.chat")))
  push!(K.chats(e), chat)
  places = W.agent_places(e)
  @test any(((p, at),) -> p === tab(alpha).agent && at === tab(alpha), places)
  @test any(((p, at),) -> p === chat && at == chat.file, places)
  @test W.place_shows(tab(beta), W.active_tab(e)) && !W.place_shows(tab(alpha), W.active_tab(e))
  @test W.place_shows(beta, W.active_tab(e)) && !W.place_shows(chat.file, W.active_tab(e)) && !W.place_shows(nothing, W.active_tab(e))
  filter!(p -> p !== chat, K.chats(e))
  tab(alpha).agent = nothing
  K.close!(s)
end

@testset "what the agent said, in plain words" begin
  @test W.plain_start("Plain words.") == "Plain words."
  @test W.plain_start("## The plan\n\n- Cut the plate\n- Bend it, then **weld**\n") == "The plan. Cut the plate. Bend it, then weld."
  # Code, tables and rules are left out, and a name keeps its _
  @test W.plain_start("Run `make_part`:\n\n```julia\nmake_part(3)\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n---\n\n_Ready_.") == "Run make_part: Ready."
  long = join(fill("word", 60), " ")
  cut = W.plain_start(long)
  @test endswith(cut, "word…") && length(cut) <= 181
  @test W.plain_start("") == "" && W.plain_start("```ask\n( ) A\n( ) B\n```") == ""
end

@testset "the settings page lists the two kinds of an agent's notification, to turn them off or choose their sounds" begin
  @test K.Notices.KINDS[1:2] == [:agent_done => "An agent finished", :agent_asks => "An agent asks you"]
end

K.Notices.poster[] = nothing
