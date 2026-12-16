# The tool of a window: omnibar clicks, block drag handles, HTML element
# pointing in agent mode, and the labels of requests over the window. It is the
# window's tool (see `code_tick!`), so it has the mouse before the page does.
# Its type, `CodePicker`, is in editor_type.jl, and what it shows the code of
# is in code_thing.jl.

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe rect draw_tool draw_tool_under tool_draws tool_input tool_cursor redraw_in! popup_at focus
@use "../base" exports...
@use "./run_code" exports...
@use "../agent/kinds" exports...
@use "../agent/page" exports...
@use "./code_thing" exports...
@use "./code_thing" handle_lines
@use "../agent/ask" exports...
@use "./check_fails" exports...
@use "../agent/window" agent_shows current_agent_pane
@use "../agent/pointing" WebPart PointedUI point_at! pointing stop_pointing! draw_points draw_inspected POINT_COLOUR pointed_at
@use "../window/palette" PaletteState CommandPalette
@use "../page/block_band" page_band stop_band!

"True while the window of `t` is pointing at parts of the page for the agent: only after the Point command (⌘⌥P), not while ⌘⌥ are held"
pointing_now(t::CodePicker, w) = pointing(t.editor)

"True when the window point `pos` lies inside the agent's pane"
in_agent_pane(e, pos) = begin
  p = current_agent_pane(e)
  p === nothing && return false
  r = try rect(p) catch; nothing end
  r !== nothing && r.left <= pos[1] <= r.left + r.width && r.top <= pos[2] <= r.top + r.height
end

"A non-HTML UI component `node` (drawn by `m`) packaged as a `PointedUI` for the agent"
pointed_ui(e, node, m) = begin
  place = code_place(m)
  file, line = place === nothing ? ("", 0) : place
  lines = on_page_lines(e, node)
  words = lines === nothing ? join(shown_words(node), " ") : ""
  length(words) > 200 && (words = first(words, 199) * "…")
  PointedUI(node, pick_name(node), file, line, lines, words)
end

"The hover label for a non-HTML UI component `node` drawn by `m`"
point_label(e, node, m) = begin
  lines = on_page_lines(e, node)
  where = lines === nothing ? code_label(m) : lines[1] == lines[2] ? "line $(lines[1])" : "lines $(lines[1])–$(lines[2])"
  "$(pick_name(node))  ·  $where"
end

tool_input(t::CodePicker, w, ::KeyPress{Keys.mouse_left}) = begin
  # The palette's chip that a click chooses for takes the click first
  palette_click!(t.editor, w) && (t.swallow = true; return true)
  # While pointing (after the Point command in agent mode), clicking inside the agent pane leaves pointing
  # mode and lets the click focus it; clicking outside pins or unpins the UI component under the mouse.
  if pointing_now(t, w) && popup_at(w, w.mouse) === nothing
    if in_agent_pane(t.editor, w.mouse)
      pointing(t.editor) && stop_pointing!(t.editor)
      return false
    end
    found = code_under(w)
    if found !== nothing
      t.swallow = true   # the window's parts see neither the press nor the release
      point_at!(t.editor, found[1] isa WebPart ? found[1].element : pointed_ui(t.editor, found[1], found[2]))
      return true
    end
    pointing(t.editor) && (t.swallow = true; return true)
  end
  # A press on the handle of the blocks that are selected as whole blocks starts a drag of them: see "blocks that a drag in the margin selects"
  grab_selected!(t, num(w.mouse[1]), num(w.mouse[2])) && (t.swallow = true; return true)
  # A click on the card of an agent's answer takes it away, and does nothing else. A click anywhere else leaves
  # it, so that an answer stays until you've read it.
  q = t.about
  if q !== nothing && q.card !== nothing
    x, y = num(w.mouse[1]), num(w.mouse[2])
    left, top, wide, tall = q.card
    if left <= x <= left + wide && top <= y <= top + tall
      t.about = nothing
      t.swallow = true
      redraw_in!(t.editor, 0)
      # Its button Ask More asks again about the same things
      if q.button !== nothing
        left, top, wide, tall = q.button
        left <= x <= left + wide && top <= y <= top + tall && follow_up_on!(t.editor, q)
      end
      return true
    end
  end
  # The labels of requests and the buttons of checks are under the window's popups, as the field of a request in
  # place is. A click on a popup goes to the popup, and never to a label that it covers.
  popup_at(w, w.mouse) === nothing || return false
  # The × at the end of the label of a request takes it away, with the field of its words. A click on the rest of the
  # label of one that an agent works on opens the field, with the questions and answers about its words. One on the
  # label of a request that waits opens a field to change it, and one on the label of a change that ended shows it.
  x, y = num(w.mouse[1]), num(w.mouse[2])
  on(r) = r !== nothing && r[1] <= x <= r[1] + r[3] && r[2] <= y <= r[2] + r[4]
  for a in labelled_requests(t)
    on(a.label) || continue
    t.swallow = true
    on(close_spot(a.label)) ? drop_request!(t.editor, a, w) :
      waiting(t.editor, a) ? edit_request!(t.editor, a) : a.ended > 0 && a.changed ? show_change!(t.editor) : open_about!(t.editor, a)
    return true
  end
  # So does the label of the box round the words of a field: the × takes the field away, and the rest opens it
  for o in ask_boxes(t.editor)
    on(o.label) || continue
    t.swallow = true
    on(close_spot(o.label)) ? close_ask!(o, w) : reopen_ask!(o)
    return true
  end
  # A button of a check of a file of Julia code, like Fix It: see "a check that fails"
  check_button!(t.editor, w) && (t.swallow = true; return true)
  false
end

tool_input(t::CodePicker, w, ::KeyRelease{Keys.mouse_left}) = (dropped = drop_block!(t, w); was = t.swallow; t.swallow = false; was || dropped)

# While a block is dragged by its handle, the mouse selects no text, and the line where the block would go follows it.
# Over the × of a label, a tooltip says what a click on it does.
tool_input(t::CodePicker, w, ::MouseMove) = dragging(t) ? (redraw_in!(t.editor, 0); true) : close_tip!(t, w)

# Esc stops the drag of a block, ends a block selection, and hides Show Steps while no
# popup and no search shows. It does nothing to an agent or to its answer, as it's easy to press by mistake: the ×
# on the label stops an agent, and a click on the card takes an answer away. The field of a request in place takes
# its own Esc: see "a request in place".
tool_input(t::CodePicker, w, ::KeyPress{Keys.escape}) = begin
  unmodified(w) && pointing(t.editor) && (stop_pointing!(t.editor); return true)
  (unmodified(w) && t.editor.popup == :none && !finding(t.editor) && !typing_ask(t.editor, w)) || return false
  dragging(t) && (block_drag(t.editor).lines = nothing; redraw_in!(t.editor, 0); return true)
  # Esc ends a selection of whole blocks, and the drag in the margin that makes one. The caret stays at its end.
  b = t.editor.buf
  block_selection(b) === nothing || (b.anchor = b.caret; stop_band!(t.editor); touch!(t.editor); redraw_in!(t.editor, 0); return true)
  # The values of Show Steps go: see "the steps of a check"
  shown_steps(t.editor) === nothing || (hide_steps!(t.editor); redraw_in!(t.editor, 0); return true)
  false
end

# Return while pointing leaves pointing mode and puts the keyboard in the agent's input field
tool_input(t::CodePicker, w, ::KeyPress{Keys.enter}) = begin
  unmodified(w) && pointing(t.editor) || return false
  stop_pointing!(t.editor)
  p = current_agent_pane(t.editor)
  p === nothing || p.field === nothing || focus(p.field)
  true
end

tool_draws(t::CodePicker, w) = begin
  e = t.editor
  (t.asked !== nothing || t.about !== nothing || dragging(t) || pointing_now(t, w) ||
   !isempty(ask_boxes(e)) || !isempty(ask_queue(e)) || !isempty(asks_ended(e)) ||
   !isempty(pointed_at(e)) || handle_lines(t) !== nothing) && return true
  p = state_of(e, PaletteState).palette
  p isa CommandPalette && e.popup == :commands && p.command !== nothing
end

# A thing or a block of code that an agent is changing keeps its line, with what was asked, and then what the agent said.
# These lines and labels are under the window's popups, so that the field of a request and its answers cover them.
draw_tool_under(ctx, w, t::CodePicker, scene) = begin
  mark_chips(ctx, w, t.editor)
  draw_points(ctx, w, t.editor)   # the parts of a web page that you pointed at, with their numbers
  mark_preview(ctx, w, t.editor)
  # The words that each request in place is about, while you type it and while its answers show. A label that would
  # cover one drawn before it goes a row higher.
  placed = NTuple{4,Float64}[]
  for k in copy(ask_boxes(t.editor))
    ask_box_tick!(ctx, w, t.editor, k, placed)
  end
  a = t.asked
  if a !== nothing
    # Each thing has its letter, and the first has what was asked, then what the agent said
    for (n, c) in enumerate(a.places)
      n == 1 && continue
      r = asked_rect(t.editor, c)
      r === nothing || pick_mark(ctx, w, r, string('A' + n - 1); colour=CHIP_MARKS[mod1(n, length(CHIP_MARKS))])
    end
  end
  # The request that an agent works on, those that wait, with their places in the queue, and those that ended while
  # others waited: see "a queue of requests". Each label has an × at its end, that takes the request away.
  shown = Any[]
  # The request that an agent works on has a ring that turns, and a colour that pulses. One that waits for the page's agent to wait again has neither.
  busy = a !== nothing && a.ended == 0 && (isempty(a.by) || a.sent)
  a === nothing || push!(shown, (a, asked_label(a, open=!box_shows(t.editor, w, a)), a.failed ? PICK_FAILED : PICK_LINE, busy))
  for (n, (q, _)) in enumerate(ask_queue(t.editor))
    push!(shown, (q, queued_label(n, q.words), QUEUED_LINE, false))
  end
  foreach(d -> push!(shown, (d, asked_label(d), d.failed ? PICK_FAILED : PICK_LINE, false)), asks_ended(t.editor))
  for (x, words, colour, turns) in shown
    r = asked_rect(t.editor, isempty(x.places) ? nothing : first(x.places))
    x.label = pick_mark(ctx, w, r, label_words(words); colour, busy=turns, avoid=placed, close=true)
  end
  busy && redraw_in!(t.editor, SPIN_FRAME)   # the ring turns, and the colour pulses
  nothing
end

# The card of an agent's answer, block handles and drags, and in agent mode the
# hover inspector overlay while pointing (after the Point command).
# These are over the window's popups.
draw_tool(ctx, w, t::CodePicker, scene) = begin
  draw_answer(ctx, w, t)
  draw_selected_handle(ctx, w, t)
  draw_drag(ctx, w, t)
  pointing_now(t, w) && popup_at(w, w.mouse) === nothing && !in_agent_pane(t.editor, w.mouse) || return nothing
  redraw_in!(t.editor, 1/30)   # the line follows the mouse
  found = code_under(w)
  found === nothing && return nothing
  if found[1] isa WebPart
    draw_inspected(ctx, w, found[1], code_label(found[2]))
  else
    r = drawn_rect(found[1])
    r === nothing || pick_mark(ctx, w, r, point_label(t.editor, found[1], found[2]); colour=POINT_COLOUR)
  end
end

"""
A crosshair while pointing outside the agent pane; otherwise a hand over the
handle of selected blocks, while a block is dragged by its handle, and over
the label of a request or of the box round the words of a field where no popup
covers it: a click on it does something.
"""
tool_cursor(t::CodePicker, w, pos) = begin
  pointing_now(t, w) && popup_at(w, pos) === nothing && !in_agent_pane(t.editor, pos) && return :crosshair
  x, y = num(pos[1]), num(pos[2])
  on(left, top, wide, tall) = left <= x <= left + wide && top <= y <= top + tall
  d = block_drag(t.editor)
  own = page_band(t.editor).handle                                # the handle of the blocks that are selected as whole blocks
  handle = d.lines !== nothing || (own !== nothing && on(own...))
  label = popup_at(w, pos) === nothing && any(r -> r !== nothing && on(r...), mark_labels(t))
  handle || label ? :hand : nothing
end
