# Real native macOS AppKit+Metal window integration test for Ladder.
# Verifies Ladder opens, draws, updates IME caret rect, routes focus/close/cmd_keys,
# and closes cleanly on MiniFB's `:macos` backend with GLFW never initialized.
#
# Run with:
#   KIP_FROZEN=1 julia -O0 --project=. test/native_window_test.jl

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" => MiniFB
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "../main" => K
@use "../window/windows" raise!
@use "../pdf/view" => PDFViews

function query_ime_screen_rect(w::Window)
  s = MiniFB.MacOS.resolve()
  s === nothing && return nothing
  x, y, rw, rh = Ref{Float64}(0.0), Ref{Float64}(0.0), Ref{Float64}(0.0), Ref{Float64}(0.0)
  ok = ccall(s.window_get_ime_screen_rect, Bool,
             (Ptr{Cvoid}, Ref{Float64}, Ref{Float64}, Ref{Float64}, Ref{Float64}),
             w.handle, x, y, rw, rh)
  ok ? (x[], y[], rw[], rh[]) : nothing
end

@testset "Ladder native macOS AppKit+Metal window" begin
  if !Sys.isapple() || MiniFB.backend_name() !== :macos
    @test true
  else
    @test MiniFB.backend_name() === :macos
    @test MiniFB.GLFWBackend.GLFW.is_initialized() === false

    dir = mktempdir()
    path = joinpath(dir, "ime_test.md")
    write(path, "# Heading\n\nFirst paragraph with some words.\n\nSecond paragraph further down.\n")

    e = K.build_editor(path)
    w = K.window!(e, title="Ladder Native Test", size=(900px, 650px))
    try
      MiniFB.show!(w)
      @test isopen(w) === true
      @test isempty(w.glfw) === true
      @test MiniFB.is_metal_window(w) === true
      @test nswindow(w) != C_NULL
      @test MiniFB.GLFWBackend.GLFW.is_initialized() === false

      # onopen registers watch_front! (on_focus!) and watch_close! (on_closing!), and re-calling them is idempotent
      @test haskey(MiniFB.focus_callbacks, objectid(w))
      @test haskey(MiniFB.closing_callbacks, objectid(w))
      @test length(MiniFB.focus_callbacks[objectid(w)]) == 1
      @test length(MiniFB.closing_callbacks[objectid(w)]) == 1
      K.watch_front!(e, w)
      K.watch_front!(e, w)
      @test length(MiniFB.focus_callbacks[objectid(w)]) == 1
      K.watch_close!(e, w)
      K.watch_close!(e, w)
      @test length(MiniFB.closing_callbacks[objectid(w)]) == 1

      # PDF file dialogs detect open native macOS windows
      @test PDFViews._has_live_window(w) === true

      # Draw frame with caret at line 1 and verify macOS IME firstRectForCharacterRange:
      focus(e)
      e.blink = time()
      K.move!(e, (1, 0), false)
      MiniFB.redraw(w)
      r1 = query_ime_screen_rect(w)
      @test r1 !== nothing
      @test r1[3] > 0 && r1[4] > 0

      # Move caret to a lower line and further right; redraw and verify IME rect tracks it
      e.blink = time()
      K.move!(e, (5, 10), false)
      MiniFB.redraw(w)
      r2 = query_ime_screen_rect(w)
      @test r2 !== nothing
      @test r2[3] > 0 && r2[4] > 0
      # AppKit screen coordinates have y increasing upward, so moving down decreases y and moving right increases x
      @test r2[1] > r1[1]
      @test r2[2] < r1[2]

      # Focus callbacks (`watch_front!`): focus-in tracks FRONT_WINDOW, focus-out triggers autosave
      MiniFB.fire_focus!(w, true)
      @test K.FRONT_WINDOW[] === e
      e.autosave = true
      MiniFB.ontype(w, MiniFB.Typed('!', w))
      @test K.dirty(e.buf)
      MiniFB.fire_focus!(w, false)
      @test !K.dirty(e.buf)
      @test occursin("!", read(path, String))

      # Close veto callback (`watch_close!`) allows closing when nothing is unsaved
      @test MiniFB.allow_close(w) === true
      # With autosave on, text that isn't saved goes to its file first
      MiniFB.ontype(w, MiniFB.Typed('?', w))
      @test K.dirty(e.buf)
      @test MiniFB.allow_close(w) === true
      @test !K.dirty(e.buf) && occursin("?", read(path, String))
      # With it off, the red button and ⌘Q leave the window open, and it asks
      e.autosave = false
      MiniFB.ontype(w, MiniFB.Typed('~', w))
      @test MiniFB.allow_close(w) === false
      @test !occursin("~", read(path, String))
      MiniFB.MacOS.handle_quit_request!()
      @test !MiniFB.MacOS.should_close(w) && isopen(w)
      close_popup!(w, :close_ask)

      # OS-agnostic cmd_keys, window_front, raise!, see_through!
      @test K.cmd_keys(w) in (:left, :right, :both)
      @test K.window_front(w) isa Bool
      @test raise!(w) === nothing
      @test K.see_through!(e, w, true) === nothing
      @test K.see_through!(e, w, false) === nothing

      # Still zero GLFW initialization
      @test MiniFB.GLFWBackend.GLFW.is_initialized() === false
    finally
      isopen(w) && MiniFB.shut!(w)
      rm(dir; recursive=true, force=true)
    end

    @test isopen(w) === false
    @test PDFViews._has_live_window(w) === false
    @test !haskey(MiniFB.focus_callbacks, objectid(w))
    @test !haskey(MiniFB.closing_callbacks, objectid(w))
    @test MiniFB.GLFWBackend.GLFW.is_initialized() === false
  end
end
