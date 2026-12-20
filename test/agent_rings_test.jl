# Tests that a window whose agent works only paints its turning rings when it
# wakes, and doesn't describe and lay out all of itself for them: see
# `repaint_in!` in UI.jl and `outdated` in agent/pane.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/agent_rings_test.jl`.
#
# The window drew all of itself 30 times a second for the ring of a tab whose
# agent worked, and 20 times a second for the pane of an agent. A frame took
# 43 ms in a long-running window, so typing in a sheet waited for frames.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/MiniFB.jl" => MiniFB
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const alpha = joinpath(dir, "alpha.md")
const beta = joinpath(dir, "beta.md")
write(alpha, "# Alpha\n\nFirst page.\n")
write(beta, "# Beta\n\nSecond page.\n\n```sheet\nPrice = 3\nTotal = price * 2\n```\n")

const e = K.build_editor(alpha)
const w = Window(e, size=(1200px, 800px))
const (; frames) = drive(w, latest=true)
frames(w, 4)
K.open!(e, beta); frames(w, 2)
e.panel = true; frames(w, 2)   # the sidebar shows, with its tabs and their rings

"The tab of the file at `path`"
tab(path) = only(filter(t -> K.tab_path(t) == path, K.tabs(e)))

"Draw frames till the page has run, and what changed has been drawn"
settle() = begin
  t = time()
  while K.page_busy(e) && time() - t < 30
    frames(w, 1)
    sleep(0.01)
  end
  frames(w, 3)
end

"A session of Claude's in the pane `p`, which works on what you said"
working(p) = begin
  s = K.AgentSession(agent="Claude", dir=dir)
  p.session = s
  push!(s.items, K.YouSaid(words="Make the bends rounder"))
  s.busy = true
  s.version += 1
  settle()
  s
end

"The agent of the session `s` says `text`, as the task that reads it does between frames"
says!(s, text; whole=false) = (push!(s.items, K.AgentReply(text=text, whole=whole)); s.version += 1; s)

"Draw a frame of the window as the loop does when its wake time has passed and nothing else happened"
on_time() = begin
  id = objectid(w)
  push!(MiniFB.timed, id)
  try Base.invokelatest(frame, w) finally delete!(MiniFB.timed, id) end
  frame_stats(w)
end

"True when the window goes back to only turning its rings within a few wakes. News is drawn twice: see `SOON`."
turns_again() = any(_ -> on_time().painted, 1:3)

@testset "while the agent of a tab that doesn't show works, the window only turns the tab's ring" begin
  @test e.buf.path == beta
  p = K.own!(e, K.AgentPane())
  tab(alpha).agent = p
  s = working(p)
  @test 0 < w.wake <= K.SPIN_FRAME + 1e-9   # the window wakes for the ring
  stats = on_time()
  @test stats.painted                         # nothing was described or laid out
  @test stats.dirty_rects >= 1 && stats.dirty_area < 0.01
  @test 0 < w.wake <= K.SPIN_FRAME + 1e-9   # and it goes on turning
  @test on_time().painted
  # What the agent says is drawn when the window next wakes
  says!(s, "Half way there")
  @test !on_time().painted
  @test turns_again()
  # When it has done, the tab shows a tick, and nothing turns
  says!(s, "Done", whole=true)
  s.busy = false
  @test !on_time().painted
  settle()
  @test !(0 < w.wake <= K.SPIN_FRAME + 1e-9)
  tab(alpha).agent = nothing
  frames(w, 2)
end

@testset "while the agent of the tab that shows works, the window wakes for its turns and turns the pane's ring" begin
  K.agent_mode!(e); frames(w, 3)
  @test K.agent_shows(e)
  p = K.agent_pane(e)
  s = working(p)
  stats = on_time()
  @test stats.painted && stats.dirty_rects >= 1 && stats.dirty_area < 0.01
  @test 0 < w.wake <= 0.05 + 1e-9
  says!(s, "I'll look at the sheet")
  @test !on_time().painted
  @test turns_again()
  # A key that you type is input, and the window draws all of itself for it
  i = findfirst(==("Price = 3"), e.buf.lines)
  K.edit!(e.buf, (i, 0), (i, length(e.buf.lines[i])), "Price = 4"); K.touch!(e)
  frames(w, 1)
  @test !frame_stats(w).painted
  settle()
  @test turns_again()                        # once the sheet has run again, the window goes back to turning the ring
  s.busy = false
  s.version += 1
  frames(w, 2)
  K.agent_mode!(e); frames(w, 2)
end
