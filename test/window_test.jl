# Tests for Ladder's windows: the settings' tab that ⌘, opens, ⌘W, and the
# settings that every window shares. See "windows" in windows.jl and "settings"
# in settings.jl.
# Run them with `julia -O0 --project=. test/window_test.jl`. They press keys in windows
# that aren't on the screen, and they don't write the settings file.

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease Keys onkey
@use "github.com/jkroso/UI.jl"...

@use "../main" => K
@use "./drive" drive

const dir = mktempdir()
const page = joinpath(dir, "notes.md")
write(page, "# Notes\n\n" * join(("Line $i of the notes." for i in 1:200), "\n\n") * "\n")
write(joinpath(dir, "other.md"), "# Other\n\nAnother page.\n")
const settings_page = K.settings_page()

const (; key) = drive()

"A window that shows `path`, made the way Ladder makes its first window"
window(path) = begin
  e = K.build_editor(path)
  w = K.window!(e, title="test", size=(1100px, 800px))
  frame(w)
  e, w
end

"Close every window that a test left open"
close_all() = foreach(e -> close(window_of(e)), copy(K.editors))

"The paths of the tabs of `e`"
tab_paths(e) = K.tab_paths(e)

@testset "⌘, opens the settings in a tab of the window" begin
  e, w = window(page)
  key(w, Keys.comma, Keys.cmd)
  @test e.buf.path == settings_page              # the settings show in the page's window
  @test K.editors == [e]                         # and no other window opened
  @test K.issettings(e)
  @test tab_paths(e) == [page, settings_page]    # the page keeps its tab, and the settings have one at the bottom
  # In the settings' tab, ⌘, closes it, and the page shows again
  key(w, Keys.comma, Keys.cmd)
  @test e.buf.path == page
  @test tab_paths(e) == [page]
  @test !K.issettings(e)
  close_all()
  @test isempty(K.editors)
end

@testset "⌘, on the settings' tab shows the page that you were on" begin
  other = joinpath(dir, "other.md")
  e, w = window(page)
  K.open!(e, other); frame(w)
  K.choose_tab!(e, page); frame(w)
  @test tab_paths(e) == [page, other] && e.buf.path == page
  key(w, Keys.comma, Keys.cmd)
  @test tab_paths(e) == [page, other, settings_page]
  # The tab above the settings' is other.md's, but ⌘, goes back to the page that showed
  key(w, Keys.comma, Keys.cmd)
  @test e.buf.path == page
  @test tab_paths(e) == [page, other]
  # ⌘W on the settings' tab does the same
  key(w, Keys.comma, Keys.cmd)
  key(w, Keys.w, Keys.cmd)
  @test e.buf.path == page && tab_paths(e) == [page, other]
  close_all()
end

@testset "⌘, twice in a window with no file leaves it with no file" begin
  e, w = window(page)
  key(w, Keys.w, Keys.cmd); key(w, Keys.w, Keys.cmd)   # the file, then its folder
  @test K.nofile(e) && isempty(tab_paths(e))
  key(w, Keys.comma, Keys.cmd)
  @test e.buf.path == settings_page && tab_paths(e) == [settings_page]
  key(w, Keys.comma, Keys.cmd)
  @test K.nofile(e) && isempty(tab_paths(e))   # not the folder of the settings
  @test K.editors == [e]
  close_all()
end

@testset "the pages of the settings share one tab" begin
  e, w = window(page)
  key(w, Keys.comma, Keys.cmd)
  code = K.settings_page("code-editor.md")
  K.follow!(e, "code-editor.md"); frame(w)
  @test e.buf.path == code
  @test tab_paths(e) == [page, code]             # the link's page took the place of the main page in the settings' tab
  # Another tab shows, and ⌘, shows the settings' tab again, with the page that it had
  K.choose_tab!(e, page); frame(w)
  key(w, Keys.comma, Keys.cmd)
  @test e.buf.path == code && tab_paths(e) == [page, code]
  # A page of the settings that opens some other way goes to that tab too
  K.choose_tab!(e, page); frame(w)
  K.open!(e, K.settings_page("key-bindings.md")); frame(w)
  @test tab_paths(e) == [page, K.settings_page("key-bindings.md")]
  # A page that isn't one of the settings gets a tab of its own
  K.open!(e, joinpath(dir, "other.md")); frame(w)
  @test tab_paths(e) == [page, K.settings_page("key-bindings.md"), joinpath(dir, "other.md")]
  @test !K.issettings(e)
  close_all()
end

@testset "a setting that changes in one window changes in the other" begin
  e, w = window(page)
  o, ow = window(joinpath(dir, "other.md"))
  key(w, Keys.comma, Keys.cmd)
  @test K.issettings(e) && !K.issettings(o)
  K.theme!(e, :night)
  @test o.theme == :night
  K.font!(e, "Georgia")
  @test o.font == "Georgia"
  K.text_size!(e, 24)
  @test o.zoom == e.zoom
  K.page_width!(e, 600)
  @test o.widest == 600px
  K.spelling!(e, false)
  @test !o.spelling
  frame(w); frame(ow)
  # And the other way: ⌘+ in the other window makes the text of the settings bigger too
  before = e.zoom
  key(ow, Keys.equal, Keys.cmd)
  @test o.zoom > before
  @test e.zoom == o.zoom
  frame(w)
  close_all()
end

@testset "a page keeps its place when a setting changes in another window" begin
  e, w = window(page)
  e.scroll.offset = 2000px
  frame(w)
  y = e.scroll.offset
  top = findfirst(it -> it.top + it.tall > y, e.layout)
  line, gap = e.layout[top].first, e.layout[top].top - y
  s, sw = window(joinpath(dir, "other.md"))
  key(sw, Keys.comma, Keys.cmd)
  K.text_size!(s, 30)
  frame(w)
  # The line that was at the top of the window is still there
  @test isapprox((K.item(e, line).top - e.scroll.offset).value, gap.value, atol=0.01)
  close_all()
end

@testset "⌘W closes a window" begin
  # A plain W doesn't close the window. test/close_test.jl has what ⌘W does in a window with a file.
  e, w = window(page)
  key(w, Keys.w)
  @test K.editors == [e]
  close_all()
end

@testset "⌘W and ⌘, work while something else has the keyboard" begin
  e, w = window(page)
  key(w, Keys.comma, Keys.cmd)
  # The file finder's text field, as a stand-in for a slider that took the keyboard
  focus(K.input(e))
  @test w.focus !== e
  key(w, Keys.comma, Keys.cmd)
  @test e.buf.path == page
  # The bar that finds text has the keyboard in the page's window. ⌘F opens that bar for a file of code. On a
  # page of Markdown ⌘F opens the search in the top bar instead, so the test opens the bar itself.
  K.open_find!(e); frame(w)
  @test w.focus === K.find_input(e)
  key(w, Keys.w, Keys.cmd)
  @test e.buf.path == dirname(page)
  key(w, Keys.w, Keys.cmd)
  @test K.nofile(e)
  key(w, Keys.w, Keys.cmd)
  @test isempty(K.editors)
end

@testset "a file from the Finder opens in the window, while the settings show there" begin
  e, w = window(page)
  key(w, Keys.comma, Keys.cmd)
  other = joinpath(dir, "other.md")
  K.inbox[] = [other]
  frame(w)
  @test e.buf.path == other
  @test isempty(K.inbox[])
  @test tab_paths(e) == [page, settings_page, other]
  close_all()
end

@testset "a window that a test makes keeps its settings to itself" begin
  e, w = window(page)
  lone = K.build_editor(page)
  Window(lone, title="alone", size=(1100px, 800px))
  K.theme!(lone, :night)
  @test e.theme != :night
  K.theme!(e, :paper)
  @test lone.theme == :night
  close_all()
  @test isempty(K.editors)
end

rm(dir, recursive=true)
