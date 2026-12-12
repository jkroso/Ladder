# Tests for a click on a toast, which shows the tab of the page that the toast
# came from. See "toasts" in window/toasts.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/toast_tab_test.jl`.
# They click in a window that isn't on the screen.

@use "../main" => K
@use Test: @test, @testset
@use "github.com/jkroso/UI.jl" rect cursor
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

@testset "a click on a toast shows the tab that it came from" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    @test e.buf.path == a
    K.say_failure!(e, "The board has a problem", "A trace is too close to a pad.")
    @test only(K.toasts_in(e)).from == a
    frames(w)
    # On its own page, a toast has no other tab to show
    @test K.toast_goes_to(e, :failed) === nothing
    @test cursor(card(e, :failed)) === nothing
    K.choose_tab!(e, b); frames(w)
    @test e.buf.path == b && K.toast_goes_to(e, :failed) == a
    @test cursor(card(e, :failed)) == :hand
    click(w, middle(rect(card(e, :failed))))
    @test e.buf.path == a
    # An error stays until it's closed, so it's still there to read
    @test length(K.toasts_in(e)) == 1
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "a toast whose tab has closed opens its page in a new tab" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.say_result!(e, "Copied the link."; lasts=Inf)
    K.choose_tab!(e, b); frames(w)
    K.close_tab!(e, a); frames(w)
    @test !K.has_tab(e, a) && e.buf.path == b
    click(w, middle(rect(card(e, :said))))
    @test e.buf.path == a && K.has_tab(e, a)
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "a toast that came from no tab, or whose page has gone, goes nowhere" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.toast!(:startup, "The startup page stopped", "UndefVarError: `x` not defined")
    @test only(K.toasts_in(e)).from == ""
    @test K.toast_goes_to(e, :startup) === nothing
    K.untoast!(:startup)
    gone = joinpath(dirname(a), "gone.md")
    K.toast!(:gone, "A page that's gone", ""; in_window=e, from=gone)
    @test K.toast_goes_to(e, :gone) === nothing
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "in a deck, the front card shows its tab, and its count spreads the deck out" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    K.toast!(:first, "The first problem", ""; in_window=e)
    K.choose_tab!(e, b); frames(w)
    K.toast!(:second, "The second problem", ""; in_window=e)
    frames(w)
    t = K.node!(K.Toasts, e, :toasts)
    @test !t.expanded && haskey(t.actions, :more)
    # The front card is the newest toast, which came from b, the tab that shows: a click on it spreads the deck out
    click(w, middle(rect(card(e, :second))))
    @test t.expanded && e.buf.path == b
    # In the list, a click on the card of the first toast shows a, the tab that it came from
    click(w, middle(rect(card(e, :first))))
    @test e.buf.path == a
    # Back in a deck, the front card goes to b, and a click on its count spreads the deck out
    t.expanded = false
    frames(w)
    click(w, middle(rect(card(e, :second))))
    @test e.buf.path == b && !t.expanded
    K.choose_tab!(e, a); frames(w)
    click(w, middle(rect(t.actions[:more])))
    @test t.expanded && e.buf.path == a
  finally
    close(w)
    empty!(K.TOASTS)
  end
end

@testset "a toast from a part of a page names that page, whatever tab shows" begin
  empty!(K.TOASTS)
  e, w, a, b = two_tabs()
  try
    # A view that the window keeps under a key with a's path, as it keeps a file's view or a block's, with the block's language first
    doc = K.node!(K.Document, e, :document)
    view = K.own!(doc, K.ToastAction())
    e.nodes[(:block, "tscircuit", a, 1)] = view
    inner = K.own!(view, K.ToastAction())
    @test K.part_page(view) == a && K.part_page(inner) == a
    # Work that took long ends while b shows: the toast still names a
    K.choose_tab!(e, b); frames(w)
    @test e.buf.path == b
    K.toast!(:check, "A trace is too close to a pad", ""; in_window=e, from=inner)
    @test only(K.toasts_in(e)).from == a
    K.news!(:exported, "Exported the board", ""; in_window=e, from=view)
    @test K.toast_goes_to(e, :exported) == a
    frames(w)
    click(w, middle(rect(card(e, :exported))))
    @test e.buf.path == a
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
  finally
    close(w)
    empty!(K.TOASTS)
  end
end
