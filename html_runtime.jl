# Shared runtime and on-demand CSS/JS registry for live HTML exports.
#
# Components call `need!(:chart)`, `wrap_live("chart", fallback_html, data)`,
# etc. during `page_html(e)`. Only the CSS and JavaScript modules requested by
# components actually present on the page are emitted into the exported HTML.

@use "github.com/jkroso/JSON.jl" json
@use "./html_js_data" DATA_CSS DATA_JS
@use "./html_js_visual" VISUAL_CSS VISUAL_JS
@use "./html_js_ui" UI_CSS UI_JS

export HtmlContext, RawHtml, current_html_ctx, with_html_ctx, need!, next_id!,
       json_safe, json_script, wrap_live, data_table, style!, stepped, with_widened, wide_widths, runtime_css, runtime_js,
       RUNTIME_CSS, RUNTIME_JS, register_table_id!

"HTML that `html.jl` inserts verbatim for an inline live value instead of escaping as text"
struct RawHtml
  html::String
end

"Per-page state collected while exporting a Markdown document to HTML"
mutable struct HtmlContext
  needs::Set{Symbol}
  seq::Int
  tables::Dict{String,String}   # normalized table/heading name => DOM id
  css::Vector{String}           # rules of CSS that parts of this page asked for, each once
end

HtmlContext() = HtmlContext(Set{Symbol}(), 0, Dict{String,String}(), String[])

const CURRENT_HTML_CTX = Ref{Union{Nothing,HtmlContext}}(nothing)

"The active `HtmlContext` during an HTML export, or nothing outside one"
current_html_ctx() = CURRENT_HTML_CTX[]

"Run `f(ctx)` with a fresh `HtmlContext` active (or reuse the outer one when nested)"
with_html_ctx(f) = begin
  prev = CURRENT_HTML_CTX[]
  ctx = prev === nothing ? HtmlContext() : prev
  CURRENT_HTML_CTX[] = ctx
  try
    f(ctx)
  finally
    CURRENT_HTML_CTX[] = prev
  end
end

# --- a drawing that can be wider than the text ---------------------------------------------------
#
# Julia draws a chart or a schedule for one width, and a browser can only
# stretch that picture, which makes its words bigger. So a part with the line
# %%wide%% over it is drawn more than once: for the width of the page's text,
# and for each width that is WIDE_STEP more, up to WIDE_MOST. The page shows the
# widest drawing that its window has room for, and hides the others.

"True while the part that is being written has the line %%wide%% over it and is in no column, so it can be wider than the page's text"
const WIDENED = Ref(false)

"Run `f` as the writer of a part that can be wider than the page's text when `wide` is true"
with_widened(f, wide::Bool) = begin
  was = WIDENED[]
  WIDENED[] = wide
  try f() finally WIDENED[] = was end
end

"How much wider each drawing of a wide part is than the one before it, and how wide the widest is at least, in pixels"
const WIDE_STEP = 160
const WIDE_MOST = 1900
"The room that a wide part leaves at the two sides of the window, and the lines down the two sides of its card, in pixels"
const WIDE_EDGE = 48 + 2

"The widths that a part is drawn at when it can be wider than the page's text, from `text`, the width that it has in the text"
wide_widths(text::Real) = WIDENED[] ? collect(text:WIDE_STEP:max(text, WIDE_MOST)) : [text]

"""
The HTML of a part that Julia draws for a width: `draw(w)` is the part for the
width `w`, and `text` is the width that it has in the page's text. A part that
can be wider than the text is drawn at each of `wide_widths(text)`, and the
page shows the widest one that the window has room for.
"""
stepped(draw, text::Real) = begin
  ws = wide_widths(text)
  length(ws) == 1 && return draw(text)
  name(w) = replace(string(isinteger(w) ? Int(w) : w), "." => "_")
  parts = map(enumerate(ws)) do (k, w)
    from = k == 1 ? "" : "(min-width: $(ceil(Int, w + WIDE_EDGE))px)"
    to = k == length(ws) ? "" : "(max-width: $(ceil(Int, ws[k+1] + WIDE_EDGE) - 0.02)px)"
    style!("@media $(join(filter(!isempty, [from, to]), " and ")) { .ld-at-$(name(w)) { display: block; } }")
    "<div class=\"ld-at ld-at-$(name(w))\">\n$(draw(w))\n</div>"
  end
  join(parts, "\n")
end

"Record that the exported page needs runtime module(s) `syms`"
need!(syms::Symbol...) = begin
  ctx = CURRENT_HTML_CTX[]
  ctx === nothing && return nothing
  for s in syms
    push!(ctx.needs, s)
  end
  nothing
end

"""
Give the exported page the `rule` of CSS, once however many parts ask for it.
It's for a rule that depends on what a part holds, which no fixed style sheet
can have: the width of the window from which a wide sheet's results have room.
"""
style!(rule::AbstractString) = begin
  ctx = CURRENT_HTML_CTX[]
  ctx === nothing && return nothing
  rule in ctx.css || push!(ctx.css, String(rule))
  nothing
end

"Generate a unique DOM id within the current HTML export"
next_id!(prefix::AbstractString="ld") = begin
  ctx = CURRENT_HTML_CTX[]
  ctx === nothing && return string(prefix, "1")
  ctx.seq += 1
  string(prefix, ctx.seq)
end

"Remember the DOM id of a table exported under `name`, for cross-component wiring"
register_table_id!(name::AbstractString, id::AbstractString) = begin
  ctx = CURRENT_HTML_CTX[]
  ctx === nothing && return nothing
  key = lowercase(strip(name))
  isempty(key) || (ctx.tables[key] = String(id))
  nothing
end

"Encode `data` as JSON safe to embed inside a `<script type=\"application/json\">` element"
json_safe(data) = replace(json(data), "</" => "<\\/", "<!--" => "<\\!--", "\u2028" => "\\u2028", "\u2029" => "\\u2029")

"Wrap `data` in a safe inline JSON `<script>` payload"
json_script(data) = "<script type=\"application/json\" class=\"ladder-data\">" * json_safe(data) * "</script>"

"""
Wrap fallback HTML `body` in a progressive-enhancement container for component `kind`.
Registers `needs` in the active `HtmlContext` so only required CSS/JS is emitted.
"""
wrap_live(kind::AbstractString, body::AbstractString, data=nothing;
          id::Union{Nothing,AbstractString}=nothing, attrs::AbstractString="",
          tag::AbstractString="div", class::AbstractString="",
          needs=(Symbol(kind),)) = begin
  need!(needs...)
  lid = id === nothing ? next_id!(kind * "-") : id
  cls = isempty(class) ? "ladder-widget ladder-$kind" : "ladder-widget ladder-$kind $class"
  extra = isempty(attrs) ? "" : " " * strip(attrs)
  payload = data === nothing ? "" : "\n" * json_script(data)
  "<$tag id=\"$lid\" class=\"$cls\" data-ladder=\"$kind\"$extra>$body$payload</$tag>"
end

"`s` as HTML writes it"
esc(s::AbstractString) = replace(s, '&' => "&amp;", '<' => "&lt;", '>' => "&gt;", '"' => "&quot;")

"""
A table of data as HTML, in the card that the editor shows the table of a file
in. The card's bar has `icon`, `title` and, in quiet words, `note`. `rows` holds
the cells of each row, and its first row is the headings. A column whose place
is true in `numbers` has its cells at the right. `after` is HTML that goes
under the table, in the card. A click on a heading puts the rows in its order.
"""
data_table(title::AbstractString, note::AbstractString, rows; numbers=Bool[], after::AbstractString="", icon::AbstractString="") = begin
  need!(:table)
  side(c) = get(numbers, c, false) ? " class=\"num\"" : ""
  row(tag, cells, mark=false) = begin
    key = mark && !isempty(cells) ? " data-mark-key=\"$(esc(cells[1]))\"" : ""
    "<tr$key>" * join("<$tag$(side(c))>$(replace(esc(cell), "\n" => "<br>"))</$tag>" for (c, cell) in enumerate(cells)) * "</tr>"
  end
  bar = "<div class=\"ld-block-bar\">$icon<span>$(esc(title))</span>" * (isempty(note) ? "" : "<span class=\"ld-note\">$(esc(note))</span>") * "</div>"
  body = isempty(rows) ? "" : "<div class=\"ld-data-scroll\"><table>\n<thead>" * row("th", rows[1]) * "</thead>\n<tbody>\n" *
                               join((row("td", cells, true) for cells in rows[2:end]), "\n") * "\n</tbody>\n</table></div>"
  "<div id=\"$(next_id!("table-"))\" class=\"ld-block ld-data\" data-ladder=\"table\" data-name=\"$(esc(title))\">\n$bar\n$body$after\n</div>"
end

# --- On-demand CSS modules ----------------------------------------------------------------

# What every part that JavaScript brings to life shares. The names of the page's colours are in html.jl.
const CSS_CORE = """
.ladder-widget { margin: 1.5em 0; position: relative; font-family: var(--ld-sans); font-size: 14px; line-height: 1.45; }
.ladder-bar { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 6px 10px; background: var(--ld-block); border: 1px solid var(--ld-line); border-bottom: 0; border-radius: 8px 8px 0 0; font-size: 12px; color: var(--ld-dim); }
.ladder-btn { font: 12px/1.2 var(--ld-sans); padding: 4px 9px; border-radius: 6px; border: 1px solid var(--ld-line); background: var(--ld-surface); color: var(--ld-ink); cursor: pointer; display: inline-flex; align-items: center; gap: 4px; }
.ladder-btn:hover { background: var(--ld-hover); border-color: var(--ld-accent); }
.ladder-btn.on, .ladder-btn.primary { background: var(--ld-accent); color: #fff; border-color: var(--ld-accent); }
.ladder-input, .ladder-select { font: 13px/1.3 var(--ld-sans); padding: 4px 8px; border-radius: 6px; border: 1px solid var(--ld-line); background: var(--ld-surface); color: var(--ld-ink); }
.ladder-input:focus, .ladder-select:focus { outline: 2px solid color-mix(in srgb, var(--ld-accent) 35%, transparent); border-color: var(--ld-accent); }
.ladder-card { background: var(--ld-surface); border: 1px solid var(--ld-line); border-radius: 8px; padding: 12px; }
.ladder-marked { outline: 2px solid var(--ld-accent) !important; background: var(--ld-active) !important; }
.ladder-tip { position: fixed; z-index: 9999; pointer-events: none; background: var(--ld-tip); color: var(--ld-tip-ink); font: 12px/1.35 var(--ld-sans); padding: 5px 9px; border-radius: 6px; box-shadow: 0 4px 14px rgba(0,0,0,0.22); max-width: 320px; white-space: pre-wrap; opacity: 0; transition: opacity 0.1s; }
.ladder-tip.show { opacity: 1; }
.ladder-toast { position: fixed; bottom: 18px; right: 18px; z-index: 9999; background: var(--ld-tip); color: var(--ld-tip-ink); font: 13px/1.35 var(--ld-sans); padding: 8px 14px; border-radius: 8px; box-shadow: 0 6px 20px rgba(0,0,0,0.25); opacity: 0; transform: translateY(8px); transition: opacity 0.18s, transform 0.18s; pointer-events: none; }
.ladder-toast.show { opacity: 1; transform: translateY(0); }
@media print { .ladder-bar, .ladder-btn, .ladder-controls, .ladder-tip, .ladder-toast, .ladder-modal { display: none !important; } }
"""

const CSS_TODO = """
li.todo input[type="checkbox"] { cursor: pointer; accent-color: var(--ld-accent); width: 0.95em; height: 0.95em; vertical-align: -0.08em; margin: 0 0.45em 0 0.1em; }
li.todo.done { color: var(--ld-dim); }
"""

const CSS_NOTES = """
.ladder-fn-pop { position: fixed; z-index: 9998; max-width: 340px; padding: 9px 12px; background: var(--ld-surface); color: var(--ld-ink); border: 1px solid var(--ld-line); border-radius: 8px; box-shadow: 0 8px 24px rgba(0,0,0,0.16); font: 13px/1.45 var(--ld-font); pointer-events: none; }
"""

const CSS_COMMENTS = """
.ladder-comment { position: relative; display: inline-block; margin-left: 2px; vertical-align: baseline; cursor: pointer; }
.ladder-comment-pin { display: inline-flex; align-items: center; justify-content: center; font: 11px/1 var(--ld-sans); padding: 1px 5px; border-radius: 10px; background: #f6e3a0; color: #5c4514; border: 1px solid #e0c46c; }
.ladder-comment-pop { display: none; position: absolute; left: 0; top: 1.6em; z-index: 9990; min-width: 180px; max-width: 280px; padding: 8px 10px; background: var(--ld-surface); color: var(--ld-ink); border: 1px solid var(--ld-line); border-radius: 8px; box-shadow: 0 6px 20px rgba(0,0,0,0.14); font: 13px/1.4 var(--ld-sans); white-space: normal; }
.ladder-comment:hover .ladder-comment-pop, .ladder-comment.open .ladder-comment-pop, .ladder-comment:focus .ladder-comment-pop { display: block; }
"""

# --- On-demand JS modules -----------------------------------------------------------------

const JS_CORE = """
window.Ladder = window.Ladder || (() => {
  const listeners = Object.create(null);
  const hydrators = Object.create(null);
  const state = { tables: Object.create(null), vars: Object.create(null), todos: Object.create(null), hover: null, day: null };
  const norm = s => String(s || "").trim().toLowerCase();
  const on = (ev, fn) => { (listeners[ev] ||= []).push(fn); return () => { const a = listeners[ev]; if (a) { const i = a.indexOf(fn); if (i >= 0) a.splice(i, 1); } }; };
  let emitDepth = 0;
  const emit = (ev, data) => {
    if (emitDepth > 6) return;
    const a = listeners[ev]; if (!a) return;
    emitDepth++;
    try { a.slice().forEach(fn => { try { fn(data); } catch (e) { console.error(e); } }); }
    finally { emitDepth--; }
  };
  const esc = s => String(s ?? "").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");
  const dataOf = el => {
    const s = el.querySelector(":scope > script.ladder-data");
    if (!s) return null;
    try { return JSON.parse(s.textContent); } catch (e) { console.error("Ladder JSON parse", e); return null; }
  };
  let tipEl = null, toastEl = null, toastTimer = 0;
  const tip = (html, x, y) => {
    if (!tipEl) { tipEl = document.createElement("div"); tipEl.className = "ladder-tip"; document.body.appendChild(tipEl); }
    tipEl.innerHTML = html;
    tipEl.classList.add("show");
    const r = tipEl.getBoundingClientRect();
    const left = Math.min(window.innerWidth - r.width - 8, Math.max(8, x + 12));
    const top = Math.min(window.innerHeight - r.height - 8, Math.max(8, y - r.height - 10));
    tipEl.style.left = left + "px"; tipEl.style.top = top + "px";
  };
  const hideTip = () => { if (tipEl) tipEl.classList.remove("show"); };
  const toast = msg => {
    if (!toastEl) { toastEl = document.createElement("div"); toastEl.className = "ladder-toast"; document.body.appendChild(toastEl); }
    toastEl.textContent = msg; toastEl.classList.add("show");
    clearTimeout(toastTimer); toastTimer = setTimeout(() => toastEl.classList.remove("show"), 2000);
  };
  const download = (name, text, mime="text/plain;charset=utf-8") => {
    const blob = new Blob([text], { type: mime });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a"); a.href = url; a.download = name;
    document.body.appendChild(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  };
  const setTable = (name, rows, source) => {
    const k = norm(name); if (!k) return;
    state.tables[k] = { name, rows };
    emit("table", { key: k, name, rows, source });
  };
  const getTable = name => state.tables[norm(name)] || null;
  const appendRow = (name, row, source) => {
    const k = norm(name); const t = state.tables[k];
    if (!t) return false;
    t.rows = t.rows.concat([row]);
    emit("table", { key: k, name: t.name, rows: t.rows, source, appended: row });
    return true;
  };
  const setVar = (name, value, raw, source) => {
    const k = norm(name); if (!k) return;
    const prev = state.vars[k];
    if (prev && prev.raw === raw) return;
    state.vars[k] = { name, value, raw };
    emit("var", { key: k, name, value, raw, source });
  };
  const setTodo = (text, patch, source) => {
    const k = norm(text); if (!k) return;
    const prev = state.todos[k];
    if (prev && Object.keys(patch).every(p => prev[p] === patch[p])) return;
    state.todos[k] = Object.assign(prev || { text }, patch);
    emit("todo", { key: k, text: state.todos[k].text, state: state.todos[k], source });
  };
  const setHover = (key, source) => {
    const k = key ? norm(key) : null;
    if (state.hover === k) return;
    state.hover = k;
    document.querySelectorAll(".ladder-marked").forEach(n => n.classList.remove("ladder-marked"));
    if (k) document.querySelectorAll("[data-mark-key]").forEach(n => { if (norm(n.dataset.markKey) === k) n.classList.add("ladder-marked"); });
    emit("hover", { key: k, source });
  };
  const setDay = (iso, source) => {
    if (state.day === iso) return;
    state.day = iso;
    emit("day", { day: iso, source });
  };
  const register = (kind, fn) => { hydrators[kind] = fn; };
  const boot = () => {
    // Register native Markdown tables onto the table bus so forms/charts/saves can target them
    document.querySelectorAll("table[data-ladder-table]").forEach(tbl => {
      const name = tbl.dataset.ladderTable;
      const rows = Array.from(tbl.querySelectorAll("tr")).map(tr => Array.from(tr.children).map(td => td.textContent.trim()));
      setTable(name, rows, tbl);
      on("table", ev => {
        if (ev.key !== norm(name) || ev.source === tbl) return;
        const tbody = tbl.querySelector("tbody") || tbl;
        if (ev.appended) {
          const tr = document.createElement("tr");
          ev.appended.forEach(cell => { const td = document.createElement("td"); td.textContent = String(cell ?? ""); tr.appendChild(td); });
          tbody.appendChild(tr);
        }
      });
    });
    document.querySelectorAll("[data-ladder]").forEach(el => {
      if (el.dataset.ladderBooted) return;
      el.dataset.ladderBooted = "1";
      const fn = hydrators[el.dataset.ladder];
      if (fn) try { fn(el, dataOf(el)); } catch (e) { console.error("Ladder hydrate", el.dataset.ladder, e); }
    });
    emit("ready", {});
  };
  // A part with data-tip says its words in a tooltip over it, while the mouse is on it
  let tipped = null;
  document.addEventListener("mouseover", ev => {
    const m = ev.target instanceof Element ? ev.target.closest("[data-tip]") : null;
    if (m === tipped) return;
    tipped = m;
    if (!m) return hideTip();
    const r = m.getBoundingClientRect();
    tip(esc(m.dataset.tip), 0, 0);
    const t = tipEl.getBoundingClientRect();
    tipEl.style.left = Math.min(window.innerWidth - t.width - 8, Math.max(8, r.left + r.width / 2 - t.width / 2)) + "px";
    tipEl.style.top = (r.top - t.height - 6 < 8 ? r.bottom + 6 : r.top - t.height - 6) + "px";
  });
  document.addEventListener("scroll", () => { tipped = null; hideTip(); }, true);
  document.addEventListener("DOMContentLoaded", boot);
  return { state, norm, on, emit, esc, dataOf, tip, hideTip, toast, download, setTable, getTable, appendRow, setVar, setTodo, setHover, setDay, register, boot };
})();
"""

const JS_TODO = """
(() => {
  const L = window.Ladder;
  const initTodos = () => {
    document.querySelectorAll('li.todo input[type="checkbox"][data-ladder-todo]').forEach(cb => {
      const li = cb.closest("li.todo");
      const text = cb.dataset.ladderTodo || (li ? li.textContent.trim() : "");
      if (cb.checked && li) li.classList.add("done");
      L.setTodo(text, { done: cb.checked }, cb);
      cb.addEventListener("change", () => {
        if (li) li.classList.toggle("done", cb.checked);
        L.setTodo(text, { done: cb.checked }, cb);
      });
      L.on("todo", ev => {
        if (ev.source === cb || ev.key !== L.norm(text)) return;
        if (typeof ev.state.done === "boolean") {
          cb.checked = ev.state.done;
          if (li) li.classList.toggle("done", cb.checked);
        }
      });
    });
  };
  L.on("ready", initTodos);
})();
"""

const JS_NOTES = """
(() => {
  const L = window.Ladder;
  let pop = null;
  const hide = () => { if (pop) { pop.remove(); pop = null; } };
  L.on("ready", () => {
    document.querySelectorAll('a[id^="fnref-"]').forEach(a => {
      const targetId = (a.getAttribute("href") || "").replace(/^#/, "");
      const li = targetId ? document.getElementById(targetId) : null;
      if (!li) return;
      a.addEventListener("mouseenter", () => {
        hide();
        pop = document.createElement("div");
        pop.className = "ladder-fn-pop";
        const clone = li.cloneNode(true);
        clone.querySelectorAll('a[href^="#fnref-"]').forEach(back => back.remove());
        pop.innerHTML = clone.innerHTML;
        document.body.appendChild(pop);
        const r = a.getBoundingClientRect();
        const pr = pop.getBoundingClientRect();
        pop.style.left = Math.min(window.innerWidth - pr.width - 10, Math.max(10, r.left)) + "px";
        pop.style.top = Math.min(window.innerHeight - pr.height - 10, r.bottom + 8) + "px";
      });
      a.addEventListener("mouseleave", hide);
    });
  });
})();
"""

const JS_COMMENTS = """
(() => {
  window.Ladder.register("comments", el => {
    el.addEventListener("click", ev => { ev.stopPropagation(); el.classList.toggle("open"); });
    document.addEventListener("click", () => el.classList.remove("open"));
  });
})();
"""

# Ordered module registry: `:core` is always emitted first when any module is needed.
const MODULE_ORDER = Symbol[
  :core, :todo, :notes, :comments,
  :formula, :sheet, :spreadsheet, :sum,
  :table, :form, :save, :sparkline, :chart,
  :board, :calendar, :schedule, :day, :timelog,
  :panzoom, :gallery, :signature, :map, :takeoff,
  :ask, :changes, :check, :find, :contact,
  :ui, :media, :tree, :inspector, :page_controls,
  :mesh3d, :flame, :logs, :json
]

const RUNTIME_CSS = merge(
  Dict{Symbol,String}(
    :core => CSS_CORE,
    :todo => CSS_TODO,
    :notes => CSS_NOTES,
    :comments => CSS_COMMENTS,
  ),
  DATA_CSS, VISUAL_CSS, UI_CSS
)

const RUNTIME_JS = merge(
  Dict{Symbol,String}(
    :core => JS_CORE,
    :todo => JS_TODO,
    :notes => JS_NOTES,
    :comments => JS_COMMENTS,
  ),
  DATA_JS, VISUAL_JS, UI_JS
)

"All runtime CSS needed for the feature set `needs` (empty when `needs` is empty)"
runtime_css(needs::AbstractSet{Symbol}) = begin
  isempty(needs) && return ""
  parts = String[]
  wanted = union(Set([:core]), needs)
  for m in MODULE_ORDER
    m in wanted && haskey(RUNTIME_CSS, m) && push!(parts, RUNTIME_CSS[m])
  end
  for m in wanted
    !(m in MODULE_ORDER) && haskey(RUNTIME_CSS, m) && push!(parts, RUNTIME_CSS[m])
  end
  join(parts, "\n")
end

"All runtime JS needed for the feature set `needs` (empty when `needs` is empty)"
runtime_js(needs::AbstractSet{Symbol}) = begin
  isempty(needs) && return ""
  parts = String[]
  wanted = union(Set([:core]), needs)
  for m in MODULE_ORDER
    m in wanted && haskey(RUNTIME_JS, m) && push!(parts, RUNTIME_JS[m])
  end
  for m in wanted
    !(m in MODULE_ORDER) && haskey(RUNTIME_JS, m) && push!(parts, RUNTIME_JS[m])
  end
  join(parts, "\n")
end
