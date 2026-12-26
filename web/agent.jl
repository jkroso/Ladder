# What an HTML page in Ladder's window offers an agent, through the julia tool.
#
# This file holds only what agents may call for an `HTMLPage` (see
# agent/for_agents.jl). Unlike binary editors (CAD, PDF, video, image), an HTML
# page's source lives in plain text files on disk (HTML, CSS, JS, assets) that
# the agent reads and edits with its own file tools. Ladder auto-reloads only
# when the HTML file itself changes, so this gives the agent `reload!(shown)` to
# hard-refresh the rendered page after editing linked CSS, JS, or assets.

@use "github.com/jkroso/MiniFB.jl" flt
@use "../agent/for_agents" => Offer
@use "../agent/for_agents" Tool on_main
@use "../agent/session" wait_for_frame!
@use "../files/webpage_view" HTMLPage
@use "github.com/jkroso/UI.jl/Interface/Web/browser" => Browsers
@use "github.com/jkroso/UI.jl/Interface/Web/files" => Webfiles

"""
Hard-refresh the HTML page `v`: clear its in-memory cache, bypass and overwrite
any HTTP disk cache entries, re-read the HTML and all linked stylesheets,
scripts, and assets, restart JavaScript from scratch on the main task, and wait
for the reloaded page to render. Call this after editing linked CSS, JS, or
assets before calling `look()`.
"""
reload!(v::HTMLPage) = begin
  wait_for_frame!(v; before=_ -> (v.hard = true))
  deadline = time() + Browsers.PATIENCE + 2.0
  waited = false
  while time() < deadline
    busy = on_main() do
      b = v.browser
      b === nothing && return false
      Browsers.loading(b) || Webfiles.coming(b.files) > 0
    end
    busy || break
    waited = true
    wait_for_frame!(v)
  end
  waited && wait_for_frame!(v)
  Offer.status(v)
end

Offer.about(v::HTMLPage) =
  "The window shows the HTML file $(v.path) rendered by Ladder's web engine. " *
  "Read and edit $(v.path) and its linked CSS, JS, and asset files with your own file tools. " *
  "Ladder auto-reloads only when $(basename(v.path)) itself changes, so after editing linked CSS, JS, or assets call `reload!(shown)` to hard-refresh the page (clearing cached files and restarting its scripts), then call `look()` to see the rendered window."

Offer.tools(::HTMLPage) = Tool[
  Tool(reload!, "reload!(shown)", "Hard-refresh the HTML page from disk, clearing cached CSS, JS, and assets and restarting its scripts. Call this after editing linked files, before `look()`."),
]

Offer.status(v::HTMLPage) = on_main() do
  b = v.browser
  b === nothing && return "The window shows the HTML file $(v.path), which hasn't rendered yet."
  lines = String[]
  title = isempty(b.title) ? "" : " (\"$(b.title)\")"
  if b.failed
    push!(lines, "The window shows $(v.path)$title, which failed to load or render.")
  else
    p = b.view.page
    dims = p === nothing ? "" : " ($(round(Int, Float64(flt(b.wide))))×$(round(Int, Float64(flt(b.high)))) px viewport, $(round(Int, p.tall)) px tall, scrolled $(round(Int, Browsers.scrolled(b))) px)"
    push!(lines, "The window shows the HTML page $(v.path)$title$dims.")
  end
  l = Browsers.live(b)
  if l !== nothing && !isempty(l.scripts.log)
    errs = [text for (lvl, text) in l.scripts.log if lvl == :error]
    if !isempty(errs)
      shown_errs = errs[max(1, end - 4):end]
      push!(lines, "Script errors:\n" * join(("- " * e for e in shown_errs), "\n"))
    end
  end
  join(lines, "\n")
end
