# Two versions of a text compared, and two sets of changes to one text put together.
# A text is its lines, as a document keeps them.
#
#     changes(["a", "b"], ["a", "c"])           # [(2:2, 2:2)]: line 2 of the old text became line 2 of the new
#     combine(base, mine, theirs)               # base with my changes and theirs
#     unified(["a", "b"], ["a", "c"])           # the changes the way `diff -u` shows them
#     follow(changes(old, new), 4)              # the line of `new` that line 4 of `old` became
#
# Ladder uses these when a file changes on the disk while the document has
# changes that aren't saved, and to tell an agent what the user changed.

"A run of lines of the old text, and the run of lines of the new text that took its place. Either can be empty."
const Change = Tuple{UnitRange{Int},UnitRange{Int}}

# Past this many lines that differ, the two texts are taken to have nothing in common between
# their first difference and their last. It keeps the work, and the memory, small.
const MOST = 3000

"""
The places where `b` differs from `a`, first one first. Each is a run of lines
of `a` and the lines of `b` that took its place. `1:0` is no lines, before line 1.
"""
changes(a::AbstractVector{<:AbstractString}, b::AbstractVector{<:AbstractString})::Vector{Change} = begin
  n, m = length(a), length(b)
  # The lines that are the same at the start and at the end need no work
  head = 0
  while head < n && head < m && a[head+1] == b[head+1]
    head += 1
  end
  tail = 0
  while tail < n - head && tail < m - head && a[n-tail] == b[m-tail]
    tail += 1
  end
  (head == n && head == m) && return Change[]
  pairs = matches(view(a, head+1:n-tail), view(b, head+1:m-tail))
  out = Change[]
  i, j = head + 1, head + 1   # the next line of each text that hasn't been placed
  for (x, y) in pairs
    x, y = x + head, y + head
    (x > i || y > j) && push!(out, (i:x-1, j:y-1))
    i, j = x + 1, y + 1
  end
  (i <= n - tail || j <= m - tail) && push!(out, (i:n-tail, j:m-tail))
  out
end

"""
The lines of `a` and `b` that are the same line, as pairs of line numbers that
rise together: the longest such list there is. Uses compact forward Myers for
small diffs (`d <= 256`, preserving canonical tie-breaking in < 270 KB) and
Myers' linear-space divide-and-conquer algorithm for larger diffs.
"""
matches(a, b) = begin
  n, m = length(a), length(b)
  out = Tuple{Int,Int}[]
  (n == 0 || m == 0) && return out
  most = min(n + m, MOST)
  off = most + 2
  vf = zeros(Int, 2most + 3)
  # Pre-hash long inputs so snake comparisons reject mismatches in O(1)
  hashed = n + m > 200
  ha = hashed ? UInt64[hash(s) for s in a] : UInt64[]
  hb = hashed ? UInt64[hash(s) for s in b] : UInt64[]
  eq(i::Int, j::Int) = @inbounds hashed ? (ha[i] == hb[j] && a[i] == b[j]) : (a[i] == b[j])

  # Fast path: compact forward Myers for d <= 256 (exact forward tie-breaking, ~O(d^2/2) flat trace)
  small_limit = min(most, 256)
  trace = Int[]
  @inbounds for d in 0:small_limit
    for k in -d:2:d
      x = (k == -d || (k != d && vf[k - 1 + off] < vf[k + 1 + off])) ? vf[k + 1 + off] : vf[k - 1 + off] + 1
      y = x - k
      while x < n && y < m && eq(x + 1, y + 1)
        x += 1; y += 1
      end
      vf[k + off] = x
      if x >= n && y >= m
        x, y = n, m
        for s in d:-1:1
          k = x - y
          base = (s - 1) * s ÷ 2
          at(kp) = trace[base + ((kp + s - 1) >> 1) + 1]
          prev_k = (k == -s || (k != s && at(k - 1) < at(k + 1))) ? k + 1 : k - 1
          prev_x = at(prev_k)
          prev_y = prev_x - prev_k
          while x > prev_x && y > prev_y
            push!(out, (x, y))
            x -= 1; y -= 1
          end
          x, y = prev_x, prev_y
        end
        while x > 0 && y > 0
          push!(out, (x, y))
          x -= 1; y -= 1
        end
        return reverse!(out)
      end
    end
    if d < small_limit
      for k in -d:2:d
        push!(trace, vf[k + off])
      end
    end
  end
  small_limit == most && return out

  # Large diffs (d > 256): Myers' linear-space divide-and-conquer (O(N+M) memory)
  vb = Vector{Int}(undef, 2most + 3)

  # Find the middle snake for a[a0+1:a0+len_a] vs b[b0+1:b0+len_b] within edit budget `limit`.
  # Returns `(d_ses, x0, y0, x1, y1)` or `nothing` if edit distance exceeds `limit`.
  middle_snake(a0::Int, len_a::Int, b0::Int, len_b::Int, limit::Int) = begin
    delta = len_a - len_b
    odd = isodd(delta)
    dmax = min(cld(len_a + len_b, 2), cld(limit, 2))
    @inbounds vf[1 + off] = 0
    @inbounds vb[1 + off] = 0
    @inbounds for d in 0:dmax
      # Forward step
      for kf in -d:2:d
        x = (kf == -d || (kf != d && vf[kf - 1 + off] < vf[kf + 1 + off])) ? vf[kf + 1 + off] : vf[kf - 1 + off] + 1
        y = x - kf
        x0, y0 = x, y
        while x < len_a && y < len_b && eq(a0 + x + 1, b0 + y + 1)
          x += 1; y += 1
        end
        vf[kf + off] = x
        if odd && delta - (d - 1) <= kf <= delta + (d - 1)
          kb = delta - kf
          if x >= len_a - vb[kb + off]
            ses = 2d - 1
            return ses > limit ? nothing : (ses, x0, y0, x, y)
          end
        end
      end
      2d > limit && return nothing
      # Backward step
      for kb in -d:2:d
        u = (kb == -d || (kb != d && vb[kb - 1 + off] < vb[kb + 1 + off])) ? vb[kb + 1 + off] : vb[kb - 1 + off] + 1
        v = u - kb
        u0, v0 = u, v
        while u < len_a && v < len_b && eq(a0 + len_a - u, b0 + len_b - v)
          u += 1; v += 1
        end
        vb[kb + off] = u
        if !odd && -d <= delta - kb <= d
          kf = delta - kb
          if vf[kf + off] >= len_a - u
            return (2d, len_a - u, len_b - v, len_a - u0, len_b - v0)
          end
        end
      end
    end
    nothing
  end

  lcs!(a0::Int, len_a::Int, b0::Int, len_b::Int, limit::Int) = begin
    while len_a > 0 && len_b > 0 && eq(a0 + 1, b0 + 1)
      push!(out, (a0 + 1, b0 + 1))
      a0 += 1; b0 += 1; len_a -= 1; len_b -= 1
    end
    tail = 0
    while len_a > 0 && len_b > 0 && eq(a0 + len_a, b0 + len_b)
      len_a -= 1; len_b -= 1; tail += 1
    end
    ok = true
    if len_a > 0 && len_b > 0
      mid = middle_snake(a0, len_a, b0, len_b, limit)
      if mid === nothing
        ok = false
      else
        d_ses, x0, y0, x1, y1 = mid
        if d_ses > 1
          lcs!(a0, x0, b0, y0, cld(d_ses, 2))
          for k in 1:(x1 - x0)
            push!(out, (a0 + x0 + k, b0 + y0 + k))
          end
          lcs!(a0 + x1, len_a - x1, b0 + y1, len_b - y1, fld(d_ses, 2))
        else
          for k in 1:(x1 - x0)
            push!(out, (a0 + x0 + k, b0 + y0 + k))
          end
        end
      end
    end
    if ok
      for k in 1:tail
        push!(out, (a0 + len_a + k, b0 + len_b + k))
      end
    end
    ok
  end

  lcs!(0, n, 0, m, most) || empty!(out)
  out
end

"""
The text that has my changes to `base` and theirs. Where both changed the same
lines, it keeps one side's lines: mine, or theirs with `keep=:theirs`. Lines
that one side added beside lines that the other side changed are both kept.
"""
combine(base, mine, theirs; keep::Symbol=:mine) = begin
  cm, ct = changes(base, mine), changes(base, theirs)
  out = String[]
  i = 1          # the next line of base to place
  im = it = 1    # the next change of each side
  dm = dt = 0    # how many lines longer each side is than base, up to line i
  # Where a change starts in base, and the line after its last. They're equal when it only adds lines.
  from(c) = first(c[1])
  upto(c) = last(c[1]) + 1
  # Of two changes that start at the same line, one that only adds lines goes first
  order(c) = (from(c), from(c) == upto(c) ? 0 : 1)
  while im <= length(cm) || it <= length(ct)
    # The change that comes first starts a group. A change of either side that
    # shares a line of base with the group joins it, and so do lines that both
    # sides added at the same place.
    mine_first = it > length(ct) || (im <= length(cm) && order(cm[im]) <= order(ct[it]))
    c = mine_first ? cm[im] : ct[it]
    lo, hi = from(c), upto(c)
    jm, jt = im + mine_first, it + !mine_first
    joins(c) = from(c) < hi || (from(c) == lo == hi && upto(c) == hi)
    while true
      if jm <= length(cm) && joins(cm[jm])
        hi = max(hi, upto(cm[jm])); jm += 1
      elseif jt <= length(ct) && joins(ct[jt])
        hi = max(hi, upto(ct[jt])); jt += 1
      else
        break
      end
    end
    append!(out, @view base[i:lo-1])
    # Each side's lines for lines lo to hi - 1 of base
    grown(cs, a, b) = sum(length(c[2]) - length(c[1]) for c in @view(cs[a:b-1]); init=0)
    gm, gt = grown(cm, im, jm), grown(ct, it, jt)
    my = @view mine[lo+dm:hi-1+dm+gm]
    their = @view theirs[lo+dt:hi-1+dt+gt]
    append!(out, jt == it ? my : jm == im ? their : keep == :theirs ? their : my)
    dm += gm; dt += gt
    im, it = jm, jt
    i = hi
  end
  append!(out, @view base[i:end])
  out
end

"The line of the new text that line `i` of the old text became. `cs` is `changes(old, new)`."
follow(cs::Vector{Change}, i::Int) = begin
  moved = 0
  for (a, b) in cs
    i < first(a) && break
    # A line that was changed goes to the same place in the lines that took its place
    i <= last(a) && return isempty(b) ? max(first(b) - 1, 1) : min(first(b) + i - first(a), last(b))
    moved += length(b) - length(a)
  end
  i + moved
end

"""
The changes from `a` to `b` as text, the way `diff -u` shows them: each group
starts with a line like `@@ -3,4 +3,5 @@`, a line of `a` that's gone starts
with `-`, a line of `b` that's new starts with `+`, and `context` lines that
didn't change show around them. Empty when the texts are the same.
"""
unified(a, b; context::Int=3) = begin
  cs = changes(a, b)
  io = IOBuffer()
  k = 1
  while k <= length(cs)
    # Changes that are close together show as one group
    last_k = k
    while last_k < length(cs) && first(cs[last_k+1][1]) - last(cs[last_k][1]) - 1 <= 2context
      last_k += 1
    end
    alo = max(first(cs[k][1]) - context, 1)
    ahi = min(last(cs[last_k][1]) + context, length(a))
    # The same lines show around the changes in both texts
    blo = first(cs[k][2]) - (first(cs[k][1]) - alo)
    bhi = last(cs[last_k][2]) + (ahi - last(cs[last_k][1]))
    span(lo, hi) = hi < lo ? "$(lo - 1),0" : "$lo,$(hi - lo + 1)"
    println(io, "@@ -", span(alo, ahi), " +", span(blo, bhi), " @@")
    i = alo
    for (x, y) in @view cs[k:last_k]
      foreach(l -> println(io, " ", l), @view a[i:first(x)-1])
      foreach(l -> println(io, "-", l), @view a[x])
      foreach(l -> println(io, "+", l), @view b[y])
      i = last(x) + 1
    end
    foreach(l -> println(io, " ", l), @view a[i:ahi])
    k = last_k + 1
  end
  String(take!(io))
end
