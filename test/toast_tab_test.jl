# Tests for toasts in tabs: a toast that a page made shows only in the tab of
# that page. See "toasts" in window/toasts.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/toast_tab_test.jl`.
# They click in a window that isn't on the screen.

@use "../main" => K
@use Test: @test, @testset
@use "github.com/jkroso/UI.jl" rect cursor popups
@use "./drive" drive middle

const px = K.px

const dir = mktempdir()
# The settings and the place that these tests keep go to files of their own, not to the ones that Ladder uses
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.PLACE_FILE[] = joinpath(dir, "place")

const (; frames, click) = drive(moved=2)

"The pages a.md and b.md in a folder of their own, in a window that isn't on the screen with a tab for each, on a.md"
two_tabs() = begin
  f = mktempdir(dir)
  a, b = joinpath(f, "a.md"), joinpath(f, "b.md")
  foreach(p -> write(p, "# $(basename(p))\n\nThe text of $(basename(p)).\n"), (a, b))
  e = K.build_editor(a)
  w = K.window!(e, size=(900px, 700px))
  frames(w)
  K.open!(e, b); frames(w)
  K.choose_tab!(e, a); frames(w)
  e, w, a, b
end

"The card of the toast about `key` in the window of `e`"
card(e, key) = K.node!(K.Toasts, e, :toasts).cards[key]
"The × of the toast about `key` in the window of `e`"
cross(e, key) = K.node!(K.Toasts, e, :toasts).closes[key]
"True when the window `w` shows toasts"
toasts_show(w) = any(pop -> pop.key == :toasts, popups(w))
"The titles of the toasts that the window of `e` shows, the oldest first"
titles(e) = [it.title for it in K.toasts_in(e)]

@testset "a toast shows only in the tab of the page that it came from" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    @test e.buf.path == a
    K.say_failure!(e, "The board has a problem", "A trace is too close to a pad.")
    @test only(K.toasts_in(e)).from == a
    frames(w)
    @test toasts_show(w)
    # On a click, its card doesn't take you anywhere
    @test cursor(card(e, :failed)) === nothing
    K.choose_tab!(e, b); frames(w)
    @test e.buf.path == b && isempty(K.toasts_in(e)) && !toasts_show(w)
    # An error stays until it's closed, so it's there again in its tab
    K.choose_tab!(e, a); frames(w)
    @test titles(e) == ["The board has a problem"] && toasts_show(w)
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "a toast that came from no page shows in every tab" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.toast!(:startup, "The startup page stopped", "UndefVarError: `x` not defined")
    @test only(K.toasts_in(e)).from == ""
    K.choose_tab!(e, b); frames(w)
    @test titles(e) == ["The startup page stopped"] && toasts_show(w)
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "each tab keeps its own toast about the same thing, and the × closes only the one that shows" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.say_failure!(e, "a didn't export", "")
    K.choose_tab!(e, b); frames(w)
    K.say_failure!(e, "b didn't export", "")
    frames(w)
    @test titles(e) == ["b didn't export"] && length(K.TOASTS) == 2
    click(w, middle(rect(cross(e, :failed))))
    @test isempty(K.toasts_in(e)) && !toasts_show(w)
    K.choose_tab!(e, a); frames(w)
    @test titles(e) == ["a didn't export"]
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "Clear all closes the toasts of the tab that shows, and those of every tab" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.toast!(:of_a, "A problem of a", ""; in_window=e)
    K.choose_tab!(e, b); frames(w)
    K.toast!(:first, "The first problem of b", ""; in_window=e)
    K.toast!(:second, "The second problem of b", ""; in_window=e)
    K.toast!(:everywhere, "A problem of every tab", "")
    @test length(K.toasts_in(e)) == 3
    K.clear_toasts!(e)
    @test isempty(K.toasts_in(e))
    K.choose_tab!(e, a); frames(w)
    @test titles(e) == ["A problem of a"]
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "news that a page made while its tab didn't show waits for the tab" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    # Work on a ends while b shows
    K.choose_tab!(e, b); frames(w)
    K.news!(:exported, "Exported the board", ""; in_window=e, from=a, lasts=0.3)
    @test isinf(K.TOASTS[end].until)
    sleep(0.4); frames(w)
    @test length(K.TOASTS) == 1 && isinf(K.TOASTS[end].until)
    # Its seconds start when its tab shows
    K.choose_tab!(e, a); frames(w)
    @test titles(e) == ["Exported the board"] && isfinite(K.TOASTS[end].until)
    sleep(0.4); frames(w)
    @test isempty(K.TOASTS) && !toasts_show(w)
    # News of the page that shows starts at once, and goes on while another tab shows
    K.news!(:copied, "Copied the link", ""; in_window=e, lasts=0.3)
    @test isfinite(K.TOASTS[end].until)
    K.choose_tab!(e, b); frames(w)
    sleep(0.4); frames(w)
    @test isempty(K.TOASTS)
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "a toast follows its page to its new name" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.say_failure!(e, "The board has a problem", "")
    c = joinpath(dirname(a), "c.md")
    K.move!(e, a, c); frames(w)
    @test e.buf.path == c && only(K.TOASTS).from == c
    @test titles(e) == ["The board has a problem"]
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "in a deck, the front card and its count spread the deck out, and another tab's toasts start in a deck" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.toast!(:first, "The first problem", ""; in_window=e)
    K.toast!(:second, "The second problem", ""; in_window=e)
    frames(w)
    t = K.node!(K.Toasts, e, :toasts)
    @test !t.expanded && haskey(t.actions, :more)
    @test cursor(card(e, :second)) == :hand
    click(w, middle(rect(card(e, :second))))
    @test t.expanded && e.buf.path == a
    t.expanded = false
    frames(w)
    click(w, middle(rect(t.actions[:more])))
    @test t.expanded
    K.choose_tab!(e, b); frames(w)
    K.toast!(:third, "The third problem", ""; in_window=e)
    K.toast!(:fourth, "The fourth problem", ""; in_window=e)
    frames(w)
    @test titles(e) == ["The third problem", "The fourth problem"] && !t.expanded
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "a toast from a part of a page shows in that page's tab, whatever tab shows when it's made" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    # A view that the window keeps under a key with a's path, as it keeps a file's view or a block's, with the block's language first
    doc = K.node!(K.Document, e, :document)
    view = K.own!(doc, K.ToastAction())
    e.nodes[(:block, "tscircuit", a, 1)] = view
    inner = K.own!(view, K.ToastAction())
    @test K.part_page(view) == a && K.part_page(inner) == a
    # Work that took long ends while b shows: the toast names a, and shows only there
    K.choose_tab!(e, b); frames(w)
    @test e.buf.path == b
    K.toast!(:check, "A trace is too close to a pad", ""; in_window=e, from=inner)
    K.news!(:exported, "Exported the board", ""; in_window=e, from=view)
    @test isempty(K.toasts_in(e))
    K.choose_tab!(e, a); frames(w)
    @test titles(e) == ["A trace is too close to a pad", "Exported the board"]
    # A toast of every window can come from a part too
    K.news!(:wrote, "Wrote board.png", ""; from=view)
    @test K.TOASTS[end].from == a
    # A part of no page, like a part of the sidebar, names none
    @test K.part_page(K.own!(e, K.ToastAction())) == ""
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "a part of a page inside another page, or of a page behind the window, names the page of its tab" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    # A part of another page that a shows, as a transclusion does: its small editor is in a's view
    doc = K.node!(K.Document, e, :document)
    view = K.own!(doc, K.ToastAction())
    e.nodes[(:transclusion, a, 1)] = view
    sub = K.small_editor(view)
    K.host!(sub, e)
    inner = K.own!(sub, K.ToastAction())
    sub.nodes[(:block, "d2", b, 1)] = inner
    @test K.part_page(inner) == a
    # While an agent works on a's page in the background, its parts are behind the window, in an editor of their own
    K.choose_tab!(e, b); frames(w)
    h = K.send_behind!(e, a)
    @test K.editor(view) === h
    @test K.part_page(view) == a
    K.toast!(:behind, "A trace is too close to a pad", ""; in_window=h, from=view)
    @test K.TOASTS[end].from == a
    # In the window, news from behind waits for a's tab, since nobody saw it behind the window
    K.news!(:checked, "Checked the board", ""; in_window=h, from=view)
    frames(w)
    @test all(it -> it.in_window === e, K.TOASTS) && isinf(K.TOASTS[end].until) && isempty(K.toasts_in(e))
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "the button of a toast closes it, and does its work once in the window that was clicked" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  button(key) = K.node!(K.Toasts, e, :toasts).buttons[key]
  try
    did = Any[]
    K.news!(:filed, "Archived", "Lunch?", in_window=e, button="Undo" => o -> push!(did, (o, length(K.TOASTS))))
    frames(w)
    @test toasts_show(w) && cursor(button(:filed)) == :hand
    click(w, middle(rect(button(:filed))))
    # The toast had gone when the work started, so the work can show another
    @test did == [(e, 0)] && !toasts_show(w)
    # In a deck of toasts, a click on the front one's button spreads no deck out
    K.news!(:other, "Pushed", "main", in_window=e, lasts=Inf)
    K.news!(:filed, "Archived", "Lunch?", in_window=e, button="Undo" => o -> push!(did, :again))
    frames(w)
    click(w, middle(rect(button(:filed))))
    @test did[2:end] == [:again] && titles(e) == ["Pushed"] && !K.node!(K.Toasts, e, :toasts).expanded
    # A toast that takes the place of one with a button has only its own
    K.news!(:filed, "Archived", "Lunch?", in_window=e, button="Undo" => identity)
    frames(w)
    K.news!(:filed, "Deleted for good", "Lunch?", in_window=e)
    frames(w)
    @test !haskey(K.node!(K.Toasts, e, :toasts).buttons, :filed)
  finally
    close(w)
    empty!(K.TOASTS)
  end
end
