# Tests that a toast's words are level with its × and that a toast of news has room around its words.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/toast_look_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/UI.jl" frame rect px save_png

middle_y(r) = K.num(r.top + r.height / 2)
# The middle of the capitals of the first line of words
caps_middle(t) = K.num(t.top + K.skia_cap_height(t.from) / 2)
# The laid out Texts in `r`, the first one first
texts(r) = r.from isa K.Text ? [r] : hasproperty(r, :children) ? reduce(vcat, texts.(r.children); init=[]) : []

dir = mktempdir()
empty!(K.TOASTS)
path = joinpath(dir, "note.md")
write(path, "# Hello\n")
e = K.build_editor(path)
w = K.window!(e, title="toast look test", size=(900px, 600px))
t = K.node!(K.Toasts, e, :toasts)
# Two frames: the toasts are laid out in the frame after the one that adds them
show!() = (K.toasts_tick!(e); frame(w); K.toasts_tick!(e); frame(w); rect(t).children[1])
cross(key) = rect(t.closes[key])
# With LADDER_SHOTS set to a folder, a picture of the window goes in it
shot(name) = haskey(ENV, "LADDER_SHOTS") && save_png(joinpath(ENV["LADDER_SHOTS"], name), w)

try
  @testset "a toast of news with no title has its words in the middle" begin
    K.say_result!(e, "Installed Geo.lad."; lasts=Inf)
    card = show!()
    words, x = texts(card)[1], cross(:said)
    @test abs(caps_middle(words) - middle_y(x)) < 0.5
    @test abs(caps_middle(words) - middle_y(card)) < 0.5
    # Room above the capitals and at the left, so the toast stands out
    @test K.num(words.top - card.top) >= 20
    @test K.num(words.left - card.left) >= 18
    @test K.num(card.height) >= 50
    shot("news toast.png")
    # The × is round when the mouse is over it, and in the middle of its circle
    @test K.num(x.width) == K.num(x.height) == 20
    icon = x.children[1]
    @test abs(middle_y(icon) - middle_y(x)) < 0.5
    @test abs(K.num(icon.left + icon.width / 2 - (x.left + x.width / 2))) < 0.5
  end

  @testset "the first line of a long toast of news is level with its ×" begin
    K.say_result!(e, "Pushed main to origin, and GitHub has every commit that this folder has, so there's nothing more to push."; lasts=Inf)
    card = show!()
    words = texts(card)[1]
    @test K.num(words.height) > 2 * K.num(K.skia_cap_height(words.from))   # it wraps
    @test abs(caps_middle(words) - middle_y(cross(:said))) < 0.5
    shot("long news toast.png")
    K.unsay_result!(e)
  end

  @testset "the title of a toast of news is level with its ×" begin
    K.news!(:pushed, "Pushed", "main is on GitHub"; lasts=Inf, in_window=e)
    card = show!()
    title = texts(card)[1]
    @test abs(caps_middle(title) - middle_y(cross(:pushed))) < 0.5
    shot("titled news toast.png")
    K.untoast!(:pushed)
  end

  @testset "the button of a toast is level with its title and its ×" begin
    K.news!(:filed, "Archived", "Your Google Play Order Receipt from Dec 29, 2026"; lasts=Inf, in_window=e, button="Undo" => identity)
    card = show!()
    title, button, x = texts(card)[1], rect(t.buttons[:filed]), cross(:filed)
    @test abs(middle_y(button) - middle_y(x)) < 0.5 && abs(caps_middle(title) - middle_y(button)) < 0.5
    @test button.left > title.left + title.width && button.left + button.width < x.left
    @test [r.from.content for r in texts(card)] == ["Archived", "Undo", "Your Google Play Order Receipt from Dec 29, 2026"]
    shot("news toast with a button.png")
    K.untoast!(:filed)
  end

  @testset "the title of a toast of an error is level with its ×" begin
    K.toast!(:failed, "The startup page failed", "UndefVarError: `x` not defined"; in_window=e)
    card = show!()
    title = texts(card)[1]
    @test abs(caps_middle(title) - middle_y(cross(:failed))) < 0.5
    shot("error toast.png")
    @test texts(card)[1].from.color == K.toast_colours(:error).ink
    K.untoast!(:failed)
  end

  @testset "a toast of a warning is amber, and stays until it's closed" begin
    K.toast!(:check, "D3 has no pin with requires_power=true", ""; kind=:warning, in_window=e)
    card = show!()
    title = texts(card)[1]
    @test title.from.color == K.toast_colours(:warning).ink
    @test K.toast_colours(:warning).ink != K.toast_colours(:error).ink
    @test K.toast_colours(:warning).bg in (K.TOAST_WARN_LIGHT.bg, K.TOAST_WARN_DARK.bg)
    @test abs(caps_middle(title) - middle_y(cross(:check))) < 0.5
    @test isinf(only(filter(it -> it.key == :check, K.TOASTS)).until)
    shot("warning toast.png")
    K.untoast!(:check)
  end
finally
  close(w)
  empty!(K.TOASTS)
  rm(dir; recursive=true, force=true)
end
