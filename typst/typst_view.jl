# Typst (typst.app) in Ladder: publications, and pages of Typst code. Typst
# is a typesetting language that does the work of LaTeX, and the program
# `typst` sets a few pages in about a tenth of a second, so the pages follow
# what you type.
#
#   - A `typst` block holds Typst code, and shows the pages that it sets. The
#     code can use the names of the page's sums and sheets: typst_block.jl.
#   - A `.typ` file opens as its pages: typst_file.jl.
#   - A `typeset` block shows the page that it's in as a publication, set in
#     one of four templates, and the command Typeset Page adds one:
#     typeset_block.jl. markup.jl turns the page's Markdown into Typst markup,
#     and templates/kit.typ holds the templates.
#
# engine.jl runs `typst`, and paper.jl shows the pages as sheets of paper.
# Ladder doesn't come with `typst`: `brew install typst` installs it, and a
# view without it says so.
#
# This was the extension Typeset.lad until 2026-12-13.

@use "./engine" find_typst
@use "./typst_block" TypstBlock
@use "./typst_file" TypstPages
@use "./typeset_block" TypesetBlock typeset_page! typeset_tick!

export find_typst, TypstBlock, TypstPages, TypesetBlock, typeset_page!, typeset_tick!
