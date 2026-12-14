# Tests for the box that you type to an agent in, in agent/pane.jl: editing in
# it is as editing a page. Words taller than the box scroll in it with their
# lines as far apart as ever, the caret's line stays in sight, a right-click
# shows a menu for text, and your words have their spelling marked. Run them
# with `KIP_FROZEN=1 julia -O0 --project=. test/typed_words_test.jl`. No agent
# runs. They draw a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl" popups px
@use "./drive" drive

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "plan.md")
write(page, "# The plan\n\nFirst words.\n")

const e = K.build_editor(page)
const w = Window(e, size=(1100px, 800px))
const (; frames, typed, key, at) = drive(w)
frames(4)
K.agent_mode!(e)
frames(4)
const pane = K.agent_pane(e)
K.focus(pane.field)
frames()

"The top of each line of the box's words on the screen, from the top of their text"
line_tops(sub) = [K.num(it.top + K.line_top(it.content, k)) for it in sub.layout if it.content isa K.Flow for k in eachindex(it.content.lines)]
"The box that you type in, as it was last drawn"
slot() = K.rect(K.pane_slot(pane))
"Where the line with the caret is on the screen, from its top to its bottom"
caret_line() = begin
  sub = pane.field
  it = K.item(sub, sub.buf.caret[1])
  k, _ = K.spot(it.content, sub.buf.caret[2])
  top = sub.origin[2] + it.top + K.line_top(it.content, k)
  (top, top + it.content.lines[k].high)
end
"True when the line with the caret is inside the box"
caret_shows() = ((top, bottom) = caret_line(); r = slot(); r.top <= top && bottom <= r.top + r.height)

@testset "Words taller than the box scroll in it, with their lines as far apart as in a short message" begin
  typed("First line"); key(Keys.enter, Keys.shft); typed("Second line")
  gap = only(diff(line_tops(pane.field)))
  short = slot().height
  for i in 3:25
    key(Keys.enter, Keys.shft)
    typed("Line $i of a long message")
  end
  frames(3)
  @test length(pane.field.buf.lines) == 25
  # The layout keeps every line where the editor put it: none is squeezed onto the one before it
  @test all(g -> isapprox(g, gap, atol=0.01), diff(line_tops(pane.field)))
  # The box grows no taller than about nine lines of words, and the newest line, where the caret is, shows in it
  @test short < slot().height < 12gap
  @test caret_shows()
  # The caret goes to the top: the first line comes into sight, and the last goes out of it
  key(Keys.up, Keys.cmd); frames(3)
  @test pane.field.buf.caret == (1, 0)
  @test caret_shows()
  key(Keys.down, Keys.cmd); frames(3)
  @test pane.field.buf.caret[1] == 25 && caret_shows()
  # A message taller than the window: its last lines are built where the box has scrolled to, and not left blank
  for i in 26:60
    key(Keys.enter, Keys.shft)
    typed("Line $i of a long message")
  end
  frames(3)
  @test caret_shows() && last(pane.field.shown) == length(pane.field.layout)
  key(Keys.up, Keys.cmd); frames(3)
  @test caret_shows() && first(pane.field.shown) == 1
  # A short message again shows from its first line
  K.field!(pane, "Short"); frames(3)
  @test slot().height < short
  typed(" words"); frames(2)
  @test caret_shows() && pane.field.origin[2] > slot().top
end

@testset "A right-click in the box shows a menu for its text, not the page's" begin
  K.field!(pane, "Some words to send"); frames(2)
  @test K.is_field_text(pane.field) && !K.is_field_text(e)
  r = slot()
  at((K.num(r.left) + 40, K.num(r.top + r.height / 2)))
  w.keys |= Keys.mouse_right; onkey(w, KeyPress{Keys.mouse_right}(0, w)); frames()
  w.keys ⊻= Keys.mouse_right; onkey(w, KeyRelease{Keys.mouse_right}(0, w)); frames()
  i = findfirst(q -> q.key == :menu, popups(w))
  @test i !== nothing
  # Nothing is selected, so Cut and Copy don't show
  @test popups(w)[i].content.items == ["Paste", "Select All"]
  K.hide_menu!(w); frames()
  # Select All from it selects the box's words, and not the page's
  K.page_act!(pane.field, findfirst(==("Select All"), K.PAGE_MENU))
  @test K.selection(pane.field.buf) == ((1, 0), (1, length("Some words to send")))
  @test e.buf.caret == e.buf.anchor
end

@testset "Your words have their spelling marked, as a page's do. What the agent says doesn't." begin
  e.spelling = true
  K.field!(pane, "A wrod here"); frames(2)
  @test pane.field.spelling
  @test (2, 6) in K.misspellings(pane.field, 1)
  e.spelling = false; frames()
  @test !pane.field.spelling && isempty(K.misspellings(pane.field, 1))
  e.spelling = true
end

close(w)
