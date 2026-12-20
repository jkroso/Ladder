# Blocks of code that are wider than the page's text
#
# The lines of a block of code are as wide as the page's text, and a long line
# goes on under itself. The setting `wide` on the line that opens the block, as
# in ```js wide, lets its lines take the room at each side of the text, as a
# wide table does: see `widened`. The block is then as wide as its longest line
# needs, and no wider than the window has room for. It's in the middle of the
# text, so it sticks out as far at each side.
#
# This is for a block whose lines the page shows as they're written: a block of
# code in a language that Ladder only colours, and any other block while the
# caret is in it, or while it's down at the level of its text. With the same
# setting, what such a block makes of its lines, like a video, is wider too: see
# `widen_part`.
#
# `layout!` finds these blocks: see `widen_code!`. Each of their lines is laid
# out for the block's width, and placed at the block's left edge, which is left
# of the text's: see `wide_code_flow`. So the caret, a selection and the mouse
# find each character where it's drawn, as they do in a column of the page.
# The button beside the block that puts the setting in, or takes it out, is with
# the block's ladder: see code/block_ladder.jl.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" px
@use "../markdown" Kind
@use "../base" exports...
@use "../blocks/columns_view" shifted

export CodeSpan, WideCode, widen_code!, code_need, no_wide_code!

"A block of code that's wider than the page's text: its first and last line, how far its left edge is from the text's, which is less than 0, and how wide it is"
struct CodeSpan
  first::Int
  last::Int
  left::px
  wide::px
end

"The blocks of code that are wider than the text of a page, as the page's last layout found them"
@def mutable struct WideCode
  spans::Vector{CodeSpan} = CodeSpan[]
  path::String = ""    # the file of the page that they're in
  busy::Bool = false   # a line of one is laid out now, for the block's width
end

"So wide that no line of code goes on under itself"
const FAR = 100000px

"""
How wide the block of code on the lines `s` to `t` of the page of `e` needs to
be, for its longest line to be on one line, with the room that a block has at
each side of its code. A block with no code needs none.
"""
code_need(e, s::Int, t::Int) = begin
  b = e.buf
  ks = kinds(b)
  need = 0px
  for i in s:min(t, length(b.lines))
    ks[i].kind == Kind.code || continue
    text = b.lines[i]
    isempty(text) && continue
    slot = (:code_need, text, ks[i])
    across = get(e.flows, slot, nothing)
    if !(across isa px)
      f = laid(e, text, ks[i], true, i, FAR)
      across = maximum(vl -> isempty(vl.segs) ? 0px : vl.segs[end].x + vl.segs[end].w, f.lines, init=0px)
      e.flows[slot] = across
    end
    need = max(need, across)
  end
  need == 0px ? 0px : px(ceil(num(need))) + BLOCK_X
end

"Forget the blocks of code that the last layout of the page of `e` found to be wider than its text: a new layout starts"
no_wide_code!(e) = (s = get(e.states, WideCode, nothing); s === nothing || empty!(s.spans); nothing)

"""
The layout of the page of `e` has come to line `i`, the first line of a block
of code that shows as its lines, and that `widened` says is wide. The page's
text is `e.width` wide and the window has `room` across. When the block's
longest line needs more than the text's width, note the block as one that's
wider than the text, and give its last line. Else give 0.
"""
widen_code!(e, i::Int, room::px) = begin
  b = e.buf
  t = codeblock(b, i)[2]
  # It sticks out a whole number of px at each side, so its text is as sharp as the page's
  out = min(ceil(num(code_need(e, i, t) - e.width) / 2), floor(num(room - e.width) / 2))
  out >= 1 || return 0
  s = state_of(e, WideCode)
  s.path = b.path
  span = CodeSpan(i, t, px(-out), e.width + px(2out))
  idx = searchsortedfirst(s.spans, span; by=sp -> sp.first)
  if idx <= length(s.spans) && s.spans[idx].first == i
    s.spans[idx] = span
  else
    insert!(s.spans, idx, span)
  end
  t
end

wide_code_at(e, i::Int) = begin
  s = get(e.states, WideCode, nothing)
  (s === nothing || s.busy || isempty(s.spans)) && return nothing
  b = e.buf
  s.path == b.path || return nothing
  for sp in s.spans
    sp.first > i && break
    i <= sp.last || continue
    # The page can have changed since its layout found the block
    return i <= length(b.lines) && widened(b, sp.first) ? sp : nothing
  end
  nothing
end

# The line is laid out while the page's text is as wide as the block, as a part that's wider than the text is
# made: see `at_width`. Then it's moved to the block's left edge.
wide_code_flow(e, sp::CodeSpan, i::Int, raw::Bool) = begin
  s = state_of(e, WideCode)
  was, flows = e.width, e.flows
  s.busy = true
  e.width, e.flows = sp.wide, get!(() -> FlowStore(false), flows, (:wide, sp.wide))
  f = try
    flow(e, i, raw)
  finally
    e.width, e.flows, s.busy = was, flows, false
  end
  shifted(f, sp.left)
end
