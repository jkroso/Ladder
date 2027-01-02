# Tests for the words that Claude Code suggests, in agent/session.jl and
# agent/pane.jl: after a turn, Claude Code guesses what you'll say next, and
# the empty box for your words shows the guess in place of its hint. Tab or →
# puts it in the box. Run them with
# `julia -O0 --project=. test/agent_suggestion_test.jl`. No real agent runs:
# the agent here is a small script that reads and prints the lines of JSON
# that Claude Code does. They draw a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype onfiledrop
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive
@use "./shell_program" shell_program in_shell

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "plan.md")
write(page, "# The plan\n\nBuy paint.\n")

# The agent writes down its options and each line that Ladder gives it. After a turn on words with "guess"
# in them, it prints its guess at your next words a little later, as Claude Code does.
const heard = joinpath(dir, "heard.txt")
const options = joinpath(dir, "options.txt")
const agent = joinpath(dir, "test-agent")
write(agent, replace(raw"""
#!/bin/sh
say() { printf '%s\n' "$1"; }
printf '%s\n' "$@" > "OPTIONS"
say '{"type":"system","subtype":"init","session_id":"test-session","model":"claude-opus-5-5"}'
while IFS= read -r line; do
  case "$line" in *'"initialize"'*) continue ;; esac
  printf '%s\n' "$line" >> "HEARD"
  say '{"type":"system","subtype":"init","session_id":"test-session","model":"claude-opus-5-5"}'
  say '{"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}'
  say '{"type":"result","subtype":"success","is_error":false,"result":""}'
  case "$line" in *'guess'*)
    sleep 0.3
    say '{"type":"prompt_suggestion","suggestion":"add a length check","uuid":"u1","session_id":"test-session"}' ;;
  esac
done
""", "HEARD" => in_shell(heard), "OPTIONS" => in_shell(options)))
chmod(agent, 0o755)
K.SESSION_COMMAND[] = shell_program(agent)
# Claude Code's models, so no real agent is asked for them
K.AGENT_MODELS["Claude"] = K.model_list([K.AgentModel("opus", "Opus 5.5", "", "claude-opus-5-5")], K.AgentModel[], "claude-opus-5-5")

const e = K.build_editor(page)
const w = Window(e, size=(900px, 700px))
const (; frames, click, press, release, typed, key, shot) = drive(w, latest=true)
frames(w, 4)
K.focus(e)
K.agent_mode!(e)
frames(w, 3)
const pane = K.agent_pane(e)

"Draw frames until `f()` is true, for 5 seconds at the most. The agent's lines are read between frames."
until(f) = begin
  from = time()
  while time() - from < 5
    frames(w, 1)
    f() && return true
    sleep(0.02)
  end
  false
end

"Every rectangle in `r`, as it was last drawn"
flat(r, out=Any[]) = (push!(out, r); try foreach(c -> flat(c, out), r.children) catch end; out)
"The words of each `Text` that the window drew"
drawn() = [r.from.content for r in flat(K.rect(e)) if r.from isa K.Text]
heard_lines() = isfile(heard) ? readlines(heard) : String[]
"Give the agent `words`, and wait till its turn ends"
send(words) = (pane.field.buf.lines = [words]; pane.field.buf.caret = pane.field.buf.anchor = (1, length(words)); K.send_words!(pane); until(() -> !pane.session.busy))
"Empty the box for your words"
empty_box() = (pane.field.buf.lines = [""]; pane.field.buf.caret = pane.field.buf.anchor = (1, 0))

try
  @testset "Claude Code is asked for its guesses" begin
    @test "--prompt-suggestions" in K.session_options(K.AgentSession())
  end

  @testset "The empty box shows the guess after a turn, in place of its hint" begin
    @test send("Make a guess")
    @test occursin("--prompt-suggestions", read(options, String))
    s = pane.session
    empty_box()
    # The guess comes after the turn, and Ladder keeps reading the agent till it does
    @test K.suggesting(s) || s.suggestion == "add a length check"
    @test until(() -> s.suggestion == "add a length check")
    @test !K.suggesting(s)
    frames(w, 2)
    @test K.suggested(pane) == "add a length check"
    @test "add a length check" in drawn()
    @test !any(t -> startswith(t, "Ask Claude"), drawn())
  end

  @testset "Return before Tab sends nothing" begin
    n = length(heard_lines())
    K.focus(pane.field)
    key(Keys.enter)
    frames(w, 2)
    @test length(heard_lines()) == n && pane.field.buf.lines == [""]
  end

  @testset "Tab puts the guess in the box, and Return sends it" begin
    K.focus(pane.field)
    key(Keys.tab)
    @test pane.field.buf.lines == ["add a length check"]
    @test pane.field.buf.caret == (1, length("add a length check"))
    # While the box has words, it shows them and no guess
    @test K.suggested(pane) == ""
    key(Keys.enter)
    @test until(() -> !pane.session.busy)
    @test occursin("add a length check", last(heard_lines()))
    # That turn made no guess, so the box shows its hint again
    @test pane.session.suggestion == ""
    frames(w, 2)
    @test any(t -> startswith(t, "Ask Claude"), drawn())
  end

  @testset "→ puts the guess in the box too" begin
    @test send("Another guess")
    empty_box()
    @test until(() -> K.suggested(pane) == "add a length check")
    K.focus(pane.field)
    key(Keys.right)
    @test pane.field.buf.lines == ["add a length check"]
    empty_box()
  end

  @testset "With no guess, Tab and → are the box's own" begin
    K.unsuggest!(pane.session)
    K.focus(pane.field)
    key(Keys.right)
    @test pane.field.buf.lines == [""]
  end

  @testset "A guess shows only while the agent waits for you" begin
    s = K.AgentSession()
    K.take_line!(s, """{"type":"result","subtype":"success","is_error":false,"result":""}""")
    # No program runs, so Ladder doesn't wait
    @test s.suggests_till > time() && !K.suggesting(s)
    K.take_line!(s, """{"type":"prompt_suggestion","suggestion":"  run the tests \\n"}""")
    @test s.suggestion == "run the tests" && s.suggests_till == 0.0
    # A new turn makes it old
    K.take_line!(s, """{"type":"system","subtype":"init","session_id":"x"}""")
    @test s.suggestion == ""
    # A guess that comes after a turn started is for the turn before
    s.busy = true
    K.take_line!(s, """{"type":"prompt_suggestion","suggestion":"too late"}""")
    @test s.suggestion == ""
    # A turn that failed brings none
    s.busy = false
    K.take_line!(s, """{"type":"result","subtype":"error_during_execution","is_error":true}""")
    @test s.suggests_till == 0.0
    # Words that you give the agent make it old too
    s.suggestion, s.suggests_till = "a guess", time() + 5
    K.unsuggest!(s)
    @test s.suggestion == "" && s.suggests_till == 0.0
  end

  @testset "A picture in the box hides the guess" begin
    pane.session.suggestion = "add a length check"
    empty_box()
    @test K.suggested(pane) == "add a length check"
    pic = joinpath(dir, "pic.png")
    write(pic, "x")
    push!(K.attached(pane), pic)
    @test K.suggested(pane) == ""
    empty!(K.attached(pane))
    pane.session.busy = true
    @test K.suggested(pane) == ""
    pane.session.busy = false
  end
finally
  K.SESSION_COMMAND[] = nothing
  pane.session === nothing || K.close!(pane.session)
end
