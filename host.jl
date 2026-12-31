# What the part of a page asks of the window that shows it: the window's
# editor, the object of the file or the folder that the page shows, and the
# things that the window does with a folder or a file. This file only names
# them. main.jl gives each its methods for its Editor, so a view in a file of
# its own, like the page of a kind of folder, can call them without main.jl.
#
#     e = editor(node)               # the window's editor that a node of a page is part of
#     go_folder!(e, "/Users/sam")    # list that folder in the sidebar
#     open_folder!(e, "/Users/sam")  # show it in the page

export page_runs, in_background, page_tick!, run_now!, page_gave, sum_came, run_shown, run_sheet, sheet_waits, rerun_below!, step_state, waits_for, run_at, own_code_names, page_busy, settle_page!,
       editor, page_object, object, list_files!, go_folder!, open_folder!, show_path!, free_path,
       folder_kind, page_top, file_act!, several_act!, show_in_finder, above_page, under_bar, page_crumb,
       bar_corner, touch!, show_line!, page_day, save_settings!, rerun!, page_room, page_tables,
       layout!, command_of, click_page!, text_object, say_result!, say_failure!, lowered, rewrap!, loaded_module,
       fillable, diagram_html, outcome_face, calendar_today, marked, chat_page, scroll_page!,
       keep_talk!, follow_host!, lowest, component, unscaled, command_kind, another_day, blocks, blocks_before, keep_blocks!,
       chat_shown, code_offered, code_start, complete!, design_field_of, escaped, folder_pages,
       follow_wiki!, hiding_named, same_settings!, ispicture, mark_colour, markdown_app, name_at,
       name_notes, page_covered, page_given, page_text, page_then, part_lines, part_texts,
       plain_name, planned_tasks, redraw_windows!, run_in, run_sum, running_code, as_running, selected,
       sheet_given, sheet_html, sheet_work, shown_buffers, standing, text_left, tick!, tick_page!,
       tip_code, todos_then, value_parts, visit!, wiki_offered, wiki_path, worked, write_blocks!,
       item_room, pick_look, pick_room, own_card, own_line, shown_picked, gallery_buttons, gallery_edges, view_name, side_w, look_key, theme_item, theme_ticked, theme_act!, player, show_crumb!,
       textview, model, terminal, design, make_default!, zoom_for, bar_bottom, chart_sources,
       isfilterable, filter_file, filter_write!, key_panel, server_said, keep_key, toggle_source!,
       tick_item!, block_end, type!, web_browser, sum_name, given_text, follows, given_and_sums, follow_remote!,
       run_place, value_text, usual_module, own_units, remote_src, finding, todo_at, link_on,
       close_find!, took, keep_got!, get_page!, site_shows!, link_shows!, browser_path, page_online,
       changed_here, fetched, email_head!, email_shows, ismouse, file_menu!, page_html, new_page!,
       build_editor, news_look, web_page_kind, rename!, renaming, making_link, copy_text!, renamer, right_w, side_inner, side_band,
       lens_shapes, theirs, right_opened, in_focus, right_view, commit_talk, ask_talk!, page_module,
       detail_view, type_brief, line_rect, declared, detail_wide, sandbox, coloured, show_method!,
       code_blocks, select_all!, add_block!, sources_tick!, from_pick_tick!, page_span, isword,
       places, run!, as_app, bar_tint, right_panel, side_part, each_selection!, nofile, scrub_tick!, scrubbing, scrub_preview, scrub_deferring, scrub_measure!, number_moved!, settle_number!, drop_number!, preview_shown,
       end_companions!, eased, omni_arc, tabs, tab_at, active_tab, all_tabs, has_tab, tab_paths, clear_tabs!, close_tabs_inside!, tab_before, preferred_agent!, inline_tick!, unused, is_companion, outline,
       companion_pane, screen_room, palette_click!, show_window!, shown_parts, window!,
       paper_window, todo_box, go_chip!, palette_chips, palette, under_palette, startup_page,
       command_focus, copied!, mark_chips, mark_preview, text_width, code_module!, page_value,
       page_code, show_opened!, toast!, untoast!, news!, part_page, site_code_changed!, go_heading!, known_lang,
       reset_module!, bar_parts, bar_sliding, bar_top, blank_editor, block, callable_methods,
       close_file!, close_file_or_window!, code_module, delete_lines!, directory, ended_rename!,
       enter_part!, file_tree, file_tree_view, fill_selection, fill_tree!, find!, finder_key!, folder_trail,
       inside_path, issettings, ladder_runs, load_settings!, mark, mark_pointed,
       move_old_folders!, new_window!, node_name!, off, omni_label, open_finder!, open_on_folder!,
       open_projects!, page_window, palette_key!, palette_plan, panel_theme, paste!, peek!,
       rename_key!, ring_part, run_startup!, object_menu, node_groups, start_startup_async!, refresh_after_startup!, scrub!, settings_page, show_no_file!, startup_page!,
       toggle_palette!, toggle_settings!, show_settings!, transclusion_item, watch_front!, whole_node, window_object,
       pdf_shown, pdfs, unsaved_pdfs, save_unsaved_pdf!, close_pdfs!, leave_pdf!, pdf_tick!, pdf_text_look, pdf_level!, pdf_save_page!,
       cut_page, video_shown, videos, unsaved_videos, close_videos!, leave_video!, video_tick!, video,
       art_page, art_shown, image_shown, images, unsaved_images, close_images!, leave_image!, image_tick!, art_preview,
       folder_pages!, find_object_again!, folder_preview_path,
       file_object, unmade_object, has_file_view, file_view_label, file_preview, file_embed, embeds_unmade, embed_names, embed_names_version, embed_waits, embed_will_give, embed_tables, embed_html, embed_fills, embed_costly, embed_reads, embed_files, embed_ready, embed_state, embed_state!,
       leave_file_view!, reload_file_view!, file_view_bytes, file_view_at!, file_view_history, file_view_history!, file_prints, file_pdf,
       drawing_active!, drawing_live_send!, drawing_agent_ready, drawing_full_size, drawing_snapshot,
       tab_editor, page_editor, bring_back!, bring_all_back!, end_left!

"The editor of the window that `node`, a part of a page, is part of"
function editor end

"The object of the file or the folder that the page of the editor `e` shows, or nothing"
function page_object end

"The object of the folder or the file at `path`, as the sidebar of the editor `e` lists it, or nothing when nothing is there"
function object end

"Read the folder of the sidebar of the editor `e` again"
function list_files! end

"Show the folders and the files of `folder` in the sidebar of the editor `e`"
function go_folder! end

"Open the folder at `path` in the page of the editor `e`"
function open_folder! end

"Show the file or the folder at `path` the way that a click on a link to it does, in the window of the editor `e`"
function show_path! end


"A path in the folder `dir` for something new called `base`, with the ending `ending`, that no file and no page of the editor `e` has yet"
function free_path end

"The kind of the folder at `path`: the type under AbstractDirectory that its object has"
function folder_kind end

"How far down the page of the editor `e` its text starts, under the top bar and what the page shows over its text"
function page_top end

"Do to the file or the folder at `path` what the item `name` of its menu says, in the editor `e`"
function file_act! end

"Do to each of the files and folders at `paths` what the item `name` of the menu of several says, in the editor `e`"
function several_act! end

"Open a Finder window on the folder of the file at `path`, with the file selected"
function show_in_finder end

"How much room the top bar of the editor `e` keeps at the top of the window, over the page"
function above_page end

"How much room the page of the editor `e` leaves at its top for the top bar: none when the page shows the file's path itself"
function under_bar end

"The path of the file, for a page of the editor `e` that shows the path itself, in `room` at most, on the colour `ground`"
function page_crumb end

"How far past the sidebar's edge the left end of the top bar of the editor `e` reaches over the page, with its buttons"
function bar_corner end

"The caret of the editor `e` moved or its text changed, so show the caret"
function touch! end

"Put the caret of the editor `e` at the end of line `i` of the page, and bring the line in sight"
function show_line! end

"The day that the page of the editor `e` shows itself on: today, unless a `day` block says another"
function page_day end

"Give the other windows the settings of the editor `e`, and write them to their file if `e` keeps them"
function save_settings! end

"Give `new`, the editor of a window that's about to open, each setting of `e` that every window has the same"
function same_settings! end

"Run again the live blocks of the editor `e` that asked for `setting`"
function rerun! end

"How wide and how tall the page's space in the window of the editor `e` is"
function page_room end

"Every table of the page of the editor `e` that shows, with its lines, its heading and the text of its cells"
function page_tables end

"Work out what the page of the editor `e` shows and how tall each part is, for text that's `width` wide"
function layout! end

"The command that the key `K` runs by itself in the window `w` of the editor `e`, or nothing"
function command_of end

"Give a click on `node`, a part of a page, to the page, as a click on its text is given"
function click_page! end

"The object of the page of text that the editor `e` shows, or nothing"
function text_object end

"Say `words` in a toast in the window of the editor `e`, which goes by itself after a few seconds"
function say_result! end

"Say in a toast in the window of the editor `e` that something failed: `title`, and why in `words`. It stays until it's closed."
function say_failure! end

"The first and the last line of the block whose lines fill the window of the editor `e` as text, or nothing"
function lowered end

"Wrap the page's text of the editor `e` again, for a live block that changed a setting"
function rewrap! end


"The module that Kip made from the Julia file at `path`, or nothing when Ladder hasn't loaded that file"
function loaded_module end

"`content`, a part of the page that `owner` shows, with a button beside it that makes `what` fill the window"
function fillable end

"The `mermaid` code block from line `s` to line `t` as HTML"
function diagram_html end

"The font of what code came to, which is the font of the code, at `size` and in the colour `ink`"
function outcome_face end

"The day that counts as today: the real one, unless a test names another"
function calendar_today end

"True while the mouse is on a thing called `name`, in any part of the page"
function marked end

"True when the page shows a session's file at one of its levels"
function chat_page end

"Scroll the page by `by`, as far as it goes"
function scroll_page! end

"Write the session of the pane `p` to its file, when the file doesn't have all of it yet"
function keep_talk! end

"Give the editor of a part the choices of the editor of the page that shows it"
function follow_host! end


"How far down the page the lowest of `items` ends"
function lowest end

"The name and the icon of what a block of `ui` code shows"
function component end

"The theme `t` at the usual size, in which a length in pixels is that many pixels, as it is on a page"
function unscaled end

"What kind of command the command `name` is"
function command_kind end

"True when the page shows a day that isn't today"
function another_day end

"The items as the nodes of the document"
function blocks end

"The blocks that the page of the document `d` showed in the frame before, for `items` of its layout to use again, or nothing"
function blocks_before end

"Keep `parts`, the blocks that `items` of the layout of the document `d` came to in this frame, for the next frame: see `blocks_before`"
function keep_blocks! end

"True when the page shows a session's file as the session"
function chat_shown end

"The names that the text before the caret could be the start of, in a code block"
function code_offered end

"The first line of code from line `i` of `lines` on, after blank lines, comments and documentation, or `i` when there's none"
function code_start end

"Type `name` in place of the text from column `start` of line `i` to the caret, as the list of names does"
function complete! end



"The field of a SolidCraft design that the editor `e` is the text of, or nothing for any other editor"
function design_field_of end

"`path` as a link writes it"
function escaped end

"The pages of `folder`, with when the file of each last changed"
function folder_pages end

"Follow a wiki link to `target`"
function follow_wiki! end

"How the top bar hides, from its name on the settings page"
function hiding_named end

"True when the name of the file at `path` ends as one of `kinds` does, like .png"
function ispicture end




"The colour `back` with the accent colour over it, as strong as a mark is"
function mark_colour end

"The app that opens a Markdown file when you double-click one, or an empty string when macOS can't say"
function markdown_app end

"The name that's written at the place `at` of the page's Julia code"
function name_at end

"What each of `names` is, for the list of names that shows at line `i`"
function name_notes end


"True when the folder or the file that shows covers the page's whole space with a view of its own"
function page_covered end

"The names that the parts of the page over line `upto` give, each with an expression for its value"
function page_given end


"The lines of the page at `path`, what each line is, and a mark that changes when the page's text does"
function page_text end

"The page as git has it for the page's day, when that day is before today"
function page_then end

"The first and the last line of the part of the code of `lines` that line `i` is in, without the blank lines after it"
function part_lines end

"The text of each part of the Julia code of `lines`, with the line that the part starts on"
function part_texts end


"A name as two parts of the page compare it"
function plain_name end

"The tasks of the page's schedule, when the page shows another day than today"
function planned_tasks end

"Draw each window again with the methods that Julia has now, after code gave a function a new one"
function redraw_windows! end


"Run the code `code` of the page at `path` in the page's module `m`, as `include_string` does, and give the value that it comes to"
function run_in end

"Run the code of a sum in a line of text in the module `m`, as `run_in` does"
function run_sum end

"Run `f` with the module of the page's code, for code that the window `e` runs in it now"
function running_code end

"Run `f`, which runs code of the page that the window `e` shows, with `e` as `RUNNING_WINDOW[]`. It can run in any thread."
function as_running end

"The part of line `i` that's selected, as columns, and whether the selection goes on past it"
function selected end

"What the sheet whose block opens on line `upto` has from the parts of the page over it"
function sheet_given end

"The sheet between lines `s` and `t`, as an HTML table, or nothing while the sheet shows as code"
function sheet_html end

"Work out a sheet of the page of `e` with `f`"
function sheet_work end

"The pages whose lines the parts on `e`'s page edit, with the pages that parts of those edit, and so on"
function shown_buffers end

"How the task `t` of a schedule stands on the page's day"
function standing end

"How far the left edge of the page's text is from the left edge of the window"
function text_left end


"Tick the box of the to-do item on line `i`, or take its tick away"
function tick! end

"Tick the to-do item `m` in its own page when `done` is true, or take its tick away"
function tick_page! end

"Lines of code in a tooltip, each a row `high` tall, with the colours that code has in the page"
function tip_code end


"The to-do items of the page as they stand on the page's day"
function todos_then end

"The parts of the row that `value_row` makes for `text`, in the font `face`"
function value_parts end

"Show the page at `path`, with the caret at the end of the line that `m` is on now"
function visit! end

"The pages that the name being typed in a wiki link could be"
function wiki_offered end

"The file that the wiki link to `name` names"
function wiki_path end

"The minutes that the page's time logs have for the task called `name`"
function worked end

"Write the lines of every block of the page that a file defines"
function write_blocks! end

"How far the left edge of `it` is from the left edge of the page's text, and how wide it is"
function item_room end

"What the bar under a file of a gallery starts with"
function gallery_buttons end

"The arrows at the left and the right edge of a file of a gallery that fills the window, in the middle of the window's height"
function gallery_edges end

"What a tooltip calls the file or the page at `target`"
function view_name end

"How wide the sidebar is now, or the side menu that a kind of folder has in its place"
function side_w end

"What the window's colours are called now, for what's kept with them"
function look_key end

"The Theme item of the menu of the folder at `path`: the themes that the folder can have of its own. See \"a folder's own theme\"."
function theme_item end

"The place in the Theme item of the menu of the folder at `path` that has a tick: the folder's own theme, or the last for none"
function theme_ticked end

"Give the folder at `path` the `j`th theme of its menu's Theme item, for the window of `e`"
function theme_act! end

"The player of the sound or the video file at `path`"
function player end

"Show the file or the folder at `path` in the window, as the path in the top bar does"
function show_crumb! end

"The text of a file"
function textview end


"The viewer of the model in the STL, 3MF or glTF file at `path`, or nothing if the file can't be read as a model"
function model end

"What shows the terminal's file at `path` under a path and in a `view` block"
function terminal end


"What shows the SolidCraft design at `path` under a path and in a `view` block"
function design end



"Ask macOS to make Ladder the app that opens Markdown files"
function make_default! end

"The zoom that makes the page's text `size` pixels tall"
function zoom_for end

"How far down the window the top bar reaches now"
function bar_bottom end

"The tables that the `from` of the chart `c` names, with commas between them"
function chart_sources end

"True when the file at `path` is one that a filter reads"
function isfilterable end

"The rows of the file at `path`, for a filter"
function filter_file end

"Write `f` as the lines of the filter `v`"
function filter_write! end

"Ask for the key called `name`, in a panel that hides what you type"
function key_panel end



"What a server said with an answer that says no"
function server_said end

"Keep `key` in the login Keychain as the password called `name`, in place of one that's there"
function keep_key end

"Add the table of row `k` of the list to the tables that the chart of `c` draws, or take it away when the chart draws it already"
function toggle_source! end

"Tick the to-do item on line `i` of `b` when `done`, or take its tick away, in one edit, so one ⌘Z takes it back"
function tick_item! end

"The last line of the block that line `i` is in"
function block_end end

"Put `new` where the selection is, or at the caret"
function type! end

"The Browser of the `view` block `v`, for an HTML file or a page of the web"
function web_browser end

# A page runs its sums, sheets and blocks from the top down: see code/page_run.jl.
# These have their methods there, for the window's editor.

"True when the sums, sheets and blocks of the page of `e` run: in a page of Markdown that isn't an email"
page_runs(e) = false

"True when the page of `e` runs in a thread of its own, as it does in a window on the screen. Any other page runs at once, when something asks for what it gives."
in_background(e) = false

"What the run of a page in a window on the screen does in each frame"
function page_tick! end

"Work out the page of `e` on this thread, as far as it goes now. It does nothing when the page is as it was, unless `look` is true."
function run_now! end

"The value of the name that the `n`th sum `code` of the page of `e` gives, as `Some`, or nothing when it gives none, went wrong or hasn't run"
function sum_came end

"What the parts of the page of `e` gave, each with its first line, in the order that they ran: see `Gave` in code/page_gave.jl"
function page_gave end

"What the page's run has for the `n`th sum `code` of the page of `e`: what the sum shows, and true while a newer value is on its way"
function run_shown end

"What the page's run worked out for the `n`th sheet of the page of `e`, whose rows are `texts`: the results, and true when they're for these rows and up to date. Nothing when it has none."
function run_sheet end

"True when the `n`th sheet of the page of `e` shows the results that it had, while the page's run works it out again"
sheet_waits(e, n::Int) = false

"Run again each step of the page of `e` under line `line`, as after code on the lines over it ran"
rerun_below!(e, line::Int) = nothing

"The state of the step of the `n`th block in `lang` of the page of `e`, as code/page_run.jl has it: :waits, :runs, :works or :done. It's nothing for a block that's no step."
step_state(e, lang, n::Int) = nothing

"""
A function that runs code as `run(m, code, path)` does, with the names that
the `nth` sum of line `line` of the page of `e` has when the page runs: what
the parts over it gave, and nothing that a part under it gives.
"""
run_at(e, line::Int, nth::Int, run) = run

"The names that the code of the page of `e` makes that runs with ⌘Return, as its `julia` blocks do"
own_code_names(e) = Set{Symbol}()

"The name that the `n`th block in `lang` of the page of `e` waits for, as a part over it, like a board, hasn't given it yet, or nothing"
waits_for(e, lang, n::Int) = nothing

"True while the page of `e` still has steps to run"
page_busy(e) = false

"Run the page of `e` until it has nothing more to run, as a test does. False when it's still running after `timeout` seconds."
settle_page!(e; timeout::Real=20) = true

"The name that the code of a sum gives, like `:farm` for `farm = 2GW`, or nothing"
function sum_name end
function given_text end

"True when the code of a sum uses one of `names` for its value"
function follows end

"`page_given`, and where each name that a sum gives is"
function given_and_sums end


"Follow the link `url` of the page from a web server that `e` shows"
function follow_remote! end

"The path that the page's code runs as, and the folder that it runs in"
function run_place end

"`value` as the text that Julia shows for it, with the middle of a long list or a big table left out"
function value_text end

"A new module called `name`, with what a Julia file that Kip loads has, like `@use`, and the names that the window `e` gives a page's code"
function usual_module end

"The expression `ex` of a page's code, with `function bar end` before it for each unit, like `bar`, that it defines a function of"
function own_units end

"The whole web address that `src` means in the page from a web server that `e` shows, or nothing when it names no place on the web, as a path of the Mac written `file:` doesn't"
function remote_src end

"True while the find bar of the editor `e` is open"
function finding end


"The line of the to-do item whose box is under a point in the window, or nothing"
function todo_at end

"The link that's drawn under a point in the window, or nothing"
function link_on end

"Close the find bar of the editor `e`, and give the keyboard back to the page"
function close_find! end

"True when the node that has the keyboard is something other than the text, and the click that is happening now is on that node, or on a part of it, or on a node that holds it"
function took end

"Put `bytes`, what the server sent for `address`, in the file at `path` of the browser folder, marked with the address and the fingerprint of the bytes"
function keep_got! end

"Ask the server for the page at `address`, and show it in the window of `e`"
function get_page! end

"Show the page at `address` in the window of `e` as the viewer of its site shows it: true when the site has a viewer, and it showed the page"
function site_shows! end

"Show the link `url` in the window of `e` as the viewer of its site shows it: true when the site has a viewer that takes links, and it showed the page"
function link_shows! end

"The file of the browser folder that keeps what's at `address`, or nothing when no file can, as for a name that starts with a dot"
function browser_path end

"True when the window of `e` may ask a web server for a page"
function page_online end

"True when the file at `path` of the browser folder isn't what the server last sent"
function changed_here end

"The file that holds the picture at the web address `url`"
function fetched end

"The top of the email that the page shows"
function email_head! end

"True when the page that shows is an email that came or went, so that its front matter shows as the top of an email"
function email_shows end

"True when the key `k` is a button of the mouse"
function ismouse end

"Show the menu of the file or the folder at `path`"
function file_menu! end

"The items of the menu of what's at the mouse on the page: see page/object_menu.jl"
function object_menu end

"The groups of items of the nodes at the mouse, and of the values that they show: see page/object_menu.jl"
function node_groups end

"The document as a page of HTML"
function page_html end

"Make a new empty page in the folder `dir` and show it"
function new_page! end

"Open the editor on a file, or on the first Markdown file in a folder"
function build_editor end

"True when the window shows a front page of a folder of news, or an article of one, which have a newspaper's look"
function news_look end

"The kind that the .ladder page of the web folder at `f` gives the folder, or nothing"
function web_page_kind end

"Start to rename the file or the folder at `path`"
function rename! end

"The path of the file that's being renamed in `at`, the `:sidebar` or the `:title`"
function renaming end

"The path that the link that's being made in `at` will have, while what it leads to is typed, or \"\""
function making_link end

"Put `text` on the clipboard"
function copy_text! end

"The text field that a file's new name is typed in"
function renamer end

"How wide the panel at the right is when it's open"
function right_w end

"How wide the inside of the card of the panel at the right is, when it's open"
function side_inner end

"How tall the band at the top of the card of the panel at the right is, level with the top bar's buttons, where the panel puts its first row"
function side_band end

"The outline of a list and what it hangs over, as the places along it, and the outline of what's filled with the list's colour"
function lens_shapes end

"The runs of lines of the page that were changed from outside, by an agent, since you last sent the page, or since it was opened"
function theirs end


"How far the panel at the right is open, from 0 to 1"
function right_opened end

"The things in focus in the window of `e`, from the nearest"
function in_focus end

"What the panel at the right shows for the page, or nothing when the page has no panel"
function right_view end

"The pane of the conversation beside the page of the editor `e`, whose agent writes the message of a commit, or nothing"
function commit_talk end

"Give the agent of the pane `p` words that the pane shows, with words that it doesn't before them, and give back its reply, once it has said it all"
function ask_talk! end

"The module of the page at `path`, which the window `e` asks for"
function page_module end

"What the open box of a function or a module shows"
function detail_view end

"What the box of the type `T` says"
function type_brief end

"Where line `i` of the page is in the window of `e`, across the whole page"
function line_rect end

"True when the box of the value `v` opens to show the type that `v` is"
function declared end

"How wide the open box of a function or a module is"
function detail_wide end

"The names that the window gives the code of its pages, with no line that loads them, in a module of the window"
function sandbox end

"One part of a line of code in a chip, in the colour of its kind, as the parts of a row"
function coloured end

"Show the code of the method `m`"
function show_method! end

"The blocks of Julia code in the window of `e`, in the order of its lines"
function code_blocks end


"What `select_all!` gives"
function select_all! end

"Add a block of `lines` to the document, and put the caret at `at`"
function add_block! end

"The list of the block `v`, in each frame"
function sources_tick! end

"When a file has been clicked in the file picker of `v`, it's where the rows of `v` come from, as a path from the page's folder"
function from_pick_tick! end


"Where the page's space is across the window"
function page_span end

"What `isword` gives"
function isword end

"The columns of each place in `line` that has `text`"
function places end

"Run the command called `name` in the window `w` of `e`"
function run! end

"True when the window of `e` shows its page as an app"
function as_app end

"The colour of the web page that the window shows, which the top bar takes, or nothing"
function bar_tint end

"The panel at the right of the window, while the page has one"
function right_panel end

"What's at the left of the window of `e`"
function side_part end

"Do `f` at each selection"
function each_selection! end

"True when the window shows no file, because ⌘W closed the page that it showed"
function nofile end

"What happens in each frame to a number that the mouse holds"
function scrub_tick! end

"True while the mouse holds a number of the page of `e`"
function scrubbing end

"What shows in the place of a number while a drag changes it or while it's typed, as `(line, lo, hi, text, display, field)`, or nothing"
function scrub_preview end

"The number that ended at column `hi` of line `i` has a new text, `by` characters longer"
function number_moved! end

"Write the number that's typed into the page's text, and take its field away. It's false when what's typed can't be read."
function settle_number! end

"Take away the field that a number is typed in, and leave the number as it was"
function drop_number! end

"True while an active scrub drag is deferring downstream side effects"
function scrub_deferring end

"Record the duration of a scrub-triggered frame so heavy pages automatically defer during active drags"
function scrub_measure! end

"Format a scrubbed preview number into its previous display string without evaluating code"
function preview_shown end

"The reading companions of the window of `e` end with it"
function end_companions! end

"How far a slide from `from` to `to` that started at the time `at` has gone"
function eased end

"The places along a quarter of a circle round `(cx, cy)`, from the angle `from` to the angle `to`"
function omni_arc end

"The tabs that are open in the window of `e`, in the order that they opened"
function tabs end

"The open tab whose address matches `path`, or nothing"
function tab_at end

"The open tab that currently shows in the window of `e`, including a ⌘T New Tab, or nothing"
function active_tab end

"Every `Tab` of the window of `e`, including a ⌘T New Tab when open"
function all_tabs end

"True when the window of `e` has an open tab for `path`"
function has_tab end

"The string paths of the open tabs of the window of `e`, in order"
function tab_paths end

"Close every tab's agent mode session and remove all tabs of the window of `e`"
function clear_tabs! end

"Close and remove every tab of the window of `e` whose local path is inside `path`"
function close_tabs_inside! end

"The open tab that showed last in the window of `e`, other than the tab `not`, or nothing"
function tab_before end

"Make the agent called `name` the one that Ladder starts for a change or a question"
function preferred_agent! end

"Run again the sums in a line of text that come after a sum that changed, so that a sum which uses a name follows the sum that gives the name its value"
function inline_tick! end

"A path in `dir` that no file has yet"
function unused end

"True when the pane `p` is the session's file of a reading companion that runs"
function is_companion end

"The headings and the components among `lines`, from the top"
function outline end

"The pane of the reading companion of the file at `path`"
function companion_pane end

"How tall the part of the main screen is that a window can use, under the menu bar and over the Dock"
function screen_room end

"A click on the window while the palette shows a chip that a click chooses for"
function palette_click! end

"Put the window `w` on the screen, if the window `by` that asked for it is on the screen"
function show_window! end

"Each part of the page that shows"
function shown_parts end

"Make a window for the editor `e`"
function window! end

"The size that a new window opens at"
function paper_window end

"The box of a to-do item"
function todo_box end

"Put the keyboard in chip `k`"
function go_chip! end

"The chips of a command whose function has the methods `sigs`, when `values` are what's said so far"
function palette_chips end

"The command palette of the window of `e`"
function palette end

"The deepest part of the window `w` under its mouse, leaving out what the palette `p` draws"
function under_palette end

"The page that Ladder opens when no file is named and it has no place to open from the last time (see `take_place!`), and whose Julia code it runs when it starts"
function startup_page end

"What's in focus in the window of `e` for a command"
function command_focus end

"Note what was just copied"
function copied! end

"Draw a line round the thing of each chip that's for a thing in the window, in the chip's colour, with the chip's letter, for as long as the command shows"
function mark_chips end

"While the window shows a row of the list, a line round the thing of that row, as for a place that Find Uses found"
function mark_preview end

"How wide the page's text is in the window"
function text_width end

"A new module for the code of the startup page, or of a folder's page, at `path`, for Ladder to run the page in now."
function code_module! end

"Run the code of the Markdown page at `path` in the module `m`, as `run_page!` does."
function page_value end

"The code of each `julia` block of the Markdown page at `path`, with the line of the page that it starts on."
function page_code end

"Show the folder that the window was opened on in the page, when it's of a kind that shows there, as a desktop is."
function show_opened! end

"Show a toast in each window that says `title`, and why in `words`."
function toast! end

"Close the toast about `key` in every window, if there's one"
function untoast! end

"Show a toast of news in each window, which goes by itself after a few seconds: what came of something that you did"
function news! end

"The path of the page that `x`, a part of a window, is on, or \"\" for a part of no page, like the sidebar"
function part_page end

"Run the code of each page of `site` that a window shows again, from the start, in a new module: after you trust the site, put it back in the sandbox, or let its code do something more."
function site_code_changed! end

"Show the page at `path` with its heading `name` near the top of the window."
function go_heading! end

"True when Ladder itself says what a code block in the language `lang` shows"
function known_lang end

"Give the file that the window `e` shows a new, empty module for its code, in place of the one it had."
function reset_module! end

"The buttons that code from the startup page adds to the top bar for the page that shows"
function bar_parts end

"True while the top bar slides into the window or out of it"
function bar_sliding end

"Where the top bar's top is: 0 while the bar shows, and as far above the window as the bar is tall while it hides"
function bar_top end

"An editor that shows no file yet"
function blank_editor end

"The kind of block that line `i` is in."
function block end

"The methods of `f` that the palette can call when the things in `focus` are in focus, each as its arguments, in the order that they're written in."
function callable_methods end

"Close the file that the window shows, and its tab, and show the tab that you were on before it."
function close_file! end

"What ⌘W does: close the file that the window shows, or the window when it shows a page of the settings, or no file and no tab is open."
function close_file_or_window! end

"A new module for the code of the startup page, or of a folder's page, at `path`."
function code_module end

"Take away each line that the selection touches"
function delete_lines! end

"The object of the sidebar's folder, or nothing when no folder is there"
function directory end

"A click somewhere else while a file is renamed gives the file the name that's typed"
function ended_rename! end

"What Return does while the caret is on a part of the page as a whole: it gives the part the keyboard, in the way that suits the part."
function enter_part! end

"The sidebar's tree"
function file_tree end

"The rows of the sidebar that are in view."
function file_tree_view end

"Fill the selection."
function fill_selection end

"Make the sidebar's tree show the folder's files and the headings of each file that's open in it"
function fill_tree! end

"⌘F, and Find… in the page's menu."
function find! end

"What the key `K` does while the file finder or the project picker is open, or nothing when it does nothing there"
function finder_key! end

"The folder at the top of the sidebar, as a trail of names"
function folder_trail end

"True when `p` is the path `at`, or the path of something in the folder at `at`"
function inside_path end

"True when the page at `path` is a page of the settings, or when the window of the editor `e` shows one."
function issettings end

"True when Ladder runs the code of the page at `path` itself: the startup page, and a folder's page"
function ladder_runs end

"Give `e` the settings that were kept the last time one changed"
function load_settings! end

"The icon that a file, a heading or a component starts with in the sidebar, in the place a tree has its arrow"
function mark end

"Mark the thing that the mouse is on where the page's text has it too: a soft box behind each to-do item and each row of a table that has its name."
function mark_pointed end

"Give the app's folders in `home`'s Library the name Ladder, if they still have the old name Kaydown"
function move_old_folders! end

"⌘N: open a new window on the folder that the window of `e` is in."
function new_window! end

"The name of the block of `b` from line `s` to line `t`, which a link from another page uses, like `prices` in ![[costs#^prices]]."
function node_name! end


"True for a button of the top bar that does nothing now: the ones that go back and forward, when they have no file to go to, and one that code from the startup page added, when that code says so"
function off end

"A line of words in the command palette's font, at the size and in the colour that it's given"
function omni_label end

"Open the file finder"
function open_finder! end

"Show the folder at `path` in a window that's opened on it: its first Markdown file, or the folder's own page when it has no Markdown file."
function open_on_folder! end

"Open the project picker."
function open_projects! end


"A window that shows the Markdown file or the folder at `path`, with the settings of the editor `like`."
function page_window end

"What a key does while the palette shows."
function palette_key! end

"Where each part of the palette is in the window in this frame, in pixels: the strip along the bottom, the bar in it, each thing in the bar, and the list with what it hangs over."
function palette_plan end

"The colours of the sidebar's tree"
function panel_theme end

"Put what the clipboard holds into the text at the caret."
function paste! end


"Show the card of the words `found` when the mouse has rested on them for a moment while ⌘ is held, and take it away when the mouse is on other words."
function peek! end

"Return gives the file the name that's typed, and esc leaves it with the name it has"
function rename_key! end

"Show which part of the page the caret is on as a whole, as `pick_look` says"
function ring_part end

"""
How `node`, a part of a page that the caret is on as a whole, shows that it's
selected. `high` is how tall the part is, in px.

  - `:shadow`, a little shadow round the line that the part draws round
    itself, as if it were a card lifted from the page. The line gets sharper,
    so that it shows beside the shadow. A part that's taller
    than two lines of text and has a line round it, like a chart or a table of
    loaded rows, looks so. So does a video, round its picture. A `result`
    block and a `render` block look so however short they are.
  - `:corners`, a short mark in the colour of links at each of its four
    corners, a little out from it. Nothing changes in the part itself. Every
    other part looks so.
  - `:own`, nothing: the part shows it itself. Its `describe` or `draw` asks
    `shown_picked(node)` to know when.

A kind of part gives this a method to choose, as an extension's view can:

    pick_look(v::MyView, high) = :own
    describe(v::MyView) = Row(border(1px, :solid, shown_picked(v) ? colours.accent : colours.line), ...)
"""
function pick_look end

"""
Where the marks at the corners of `node` go while it's selected, as (left,
top, width, height) in px in the window. `room` is where they go by default:
a little out from the part's room on the page. A part that doesn't fill its
room, or that draws a line round itself, gives this a method.

A part that chose the shadow and has no line round it has the shadow there
too. `room` is then the part's room itself, with nothing added.
"""
pick_room(node, room) = room

"""
How round the corners of the card that `node` is are, when no `border` makes
it one: it draws a line round itself, like the frame of a table, or it's a
picture. It's nothing for any other node. A tall part that holds such a card
shows as a card lifted from the page while it's selected, as a part with a
`border` round it does: see `pick_look`.
"""
own_card(node) = nothing

"""
How wide the line is that `node` draws round itself, for a card that `own_card`
says it is. The line gets sharper while the card is selected, so that it shows
beside the shadow. It's nothing for a card with no line, like a picture.
"""
own_line(node) = nothing

"True while the page shows `node`, or the part of the page that `node` is in, as selected as a whole"
function shown_picked end

"Run the code of the startup page: each of its `julia` blocks, from the top, in one module, which this gives."
function run_startup! end

"Run the code of the startup page on a background worker thread so the window opens immediately."
function start_startup_async! end

"Refresh open windows on thread 1 once background startup has finished loading extensions."
function refresh_after_startup! end

"Take hold of the number at `found`, which `scrub_at` gave, with the mouse at `pos`"
function scrub! end

"Where the page of the settings is whose file is called `name`."
function settings_page end

"Show no file in the window: an empty page that nothing can be typed in"
function show_no_file! end

"Write the startup page, if there's none."
function startup_page! end

"Show the command palette, or close it when it shows"
function toggle_palette! end

"Show the settings in their tab of the window, or close that tab while a page of the settings shows."
function toggle_settings! end

"Show a page of the settings in their tab of the window, opening the tab if it isn't open."
function show_settings! end

"What line `i` shows when it holds a link to a part of another page."
function transclusion_item end


"Have macOS tell `e` when its window `w` comes to the front, and when it stops being the front window."
function watch_front! end

"The block of `b` that lines `s` to `t` are the whole of, or nothing: a block of the page, a heading with the lines under it, or an item of a list with the lines indented under it."
function whole_node end

"The object that the window is about: the file or the folder that it shows."
function window_object end

"True when the page currently shows a `.pdf` file in the PDF editor"
function pdf_shown end

"The PDF editors that are open in the window of `e`"
function pdfs end

"The PDF editors of the window of `e` that have unsaved changes"
function unsaved_pdfs end

"Commit and save an unsaved PDF editor or `:text` buffer item returned by `unsaved_pdfs`"
function save_unsaved_pdf! end

"Close every PDF editor of the window of `e`: the window has closed"
function close_pdfs! end

"Release a PDF editor when the window leaves its file, or clear its tile caches if dirty/busy"
function leave_pdf! end

"Poll background tasks and maintain open PDF editors in each frame"
function pdf_tick! end

"Build an editable structured `:text` buffer for the PDF at `path`"
function pdf_text_look end

"Switch a PDF buffer between `:file`, `:text`, `:hex`, and `:bits` levels"
function pdf_level! end

"Handle `⌘S` for a PDF in `:text` or `:file` mode; returns `true` when handled"
function pdf_save_page! end

"True when the page shows a `.cut` video project file at one of its levels"
function cut_page end

"True when the page shows a video project in the video editor"
function video_shown end

"The video editors that are open in the window of `e`"
function videos end

"The video editors of the window of `e` that have changes that aren't in their files"
function unsaved_videos end

"Close every video editor of the window of `e`: the window has closed"
function close_videos! end

"Release a video editor when the window leaves its file, or clear its players/image cache if dirty/busy"
function leave_video! end

"See to the video editors that the window doesn't show now, and poll background jobs"
function video_tick! end

"What shows the `.cut` video project at `path` under a path and in a `view` block"
function video end

"True when the page shows a `.art` image project file at one of its levels"
function art_page end

"True when the page shows a `.art` image project in the image editor"
function art_shown end

"True when the page shows an image editor (`ImageDirectory`, `.art`, or raster image)"
function image_shown end

"The image editors that are open in the window of `e`"
function images end

"The image editors of the window of `e` that have changes that aren't in their files"
function unsaved_images end

"Close every image editor of the window of `e`: the window has closed"
function close_images! end

"Release an image editor when the window leaves its file, or clear its cached Skia images if dirty"
function leave_image! end

"See to the image editors that the window doesn't show now"
function image_tick! end

"What shows the `.art` image project at `path` under a path and in a `view` block"
function art_preview end

"Run the `.ladder` page of the folder at `path`, and of each folder that it's in, when it waits"
function folder_pages! end

"Find the object of what the page of `e` shows again, the next time that something asks for it"
function find_object_again! end

"The file inside a special folder that a `view` block previews instead of listing the folder, or nothing."
folder_preview_path(::Any) = nothing

"The `FS.File` object for `path`, or nothing when `path` isn't a regular file."
function file_object end

"The `FS.File` object for `path`, where nothing is yet, when its kind shows itself in a `view` block all the same: see `embeds_unmade`. Else nothing."
function unmade_object end

"True when an extension provides a `:file` page view for `o` on top of its text/bytes levels."
has_file_view(@nospecialize(_)) = false

"Tooltip label for the `:file` level on the Ladder of Abstraction slider for `o`, or empty for the default."
file_view_label(@nospecialize(_)) = ""

"Breadcrumb preview node for `o`, or nothing to fall back to Ladder's built-in previews."
file_preview(l, @nospecialize(o), note) = nothing

"""
What the `view` block `v` shows of the file `o`, when the file's kind shows
itself in a page in its own way: a node, which the block keeps while it names
the file. The block adds no frame round it, and keeps its button that goes to
the file. Nothing, as for most files, shows what the file shows under a path.

A kind with a level above its text (`has_file_view`) whose lines a block can
also show should give the node that the block shows, drawn as the block draws
it, with its changes going into the file. Then a view of the file and a block
that holds the same lines look and work alike. A node that has the fields
`full`, `pinned` and `tall` of a block can fill the window by itself: give
`embed_fills(node) = (:block, node)`.
"""
file_embed(v, @nospecialize(o)) = nothing

"""
True when a `view` block shows the file `o` with `file_embed` while the file
isn't there yet, like a project that the block's own lines say how to make.
For most kinds it's false, and the block says that the file isn't there.
"""
embeds_unmade(@nospecialize(o)) = false

"""
The names that `node`, made by `file_embed`, gives the sums of the page, as
(name, code) pairs like those of `block_names`. `stem` is the name of its
file as Julia knows it, like roof_truss for roof-truss.beam.
"""
embed_names(node, stem) = Tuple{String,String}[]

"A number that changes when the names that `node`, made by `file_embed`, gives the page change"
embed_names_version(node) = UInt(0)

"""
True while `node`, made by `file_embed`, still works on the names that it
gives the page, like a board that its compiler still makes. The steps of the
page under its `view` block that use one of those names wait for it, so they
never fail only because it isn't done: see code/page_run.jl.
"""
embed_waits(node) = false

"""
The names, as Julia knows them, that `node`, made by `file_embed`, gives the
page once it's done, while `embed_waits` is true. Nothing when those are the
names that `embed_names` gives now. A board gives the name of its title, which
its code says before the compiler is done with it.
"""
embed_will_give(node, stem) = nothing

"""
The tables that `node`, made by `file_embed`, gives the page, as (name, rows)
pairs, with the headings of the columns as the first row. A `filter` or `chart`
block reads one as the heading over the `view` block and then its name, like
`Packets conversations`. A table with no name goes by the heading alone.
"""
embed_tables(node) = Tuple{String,Vector{Vector{String}}}[]

"`node`, made by `file_embed`, in the HTML of the page, or nothing for a link to its file"
embed_html(node) = nothing

"""
True when `node`, made by `file_embed`, costs a lot to start, as a board that
its compiler makes does. Its `view` block then sleeps behind a picture of
itself when its page opens, and starts when it's used: see blocks/sleep.jl.
"""
embed_costly(node) = false

"The names of the page, as Julia knows them, that `node`, made by `file_embed`, reads by itself, as a board reads its parameters"
embed_reads(node) = String[]

"The whole paths of the files, besides its own, that what `node`, made by `file_embed`, shows comes from, as a board's imports"
embed_files(node) = String[]

"True when `node`, made by `file_embed`, shows what it's made to show, as a board does once its 3D model has loaded"
embed_ready(node) = true

"""
How `node`, made by `file_embed`, is seen, that its file doesn't say: where
its camera is, which side of a board shows. A Dict of numbers, strings, true
and false, and lists of them, as JSON keeps them, or nothing. A sleeping block
keeps it with its picture: see `block_state`.
"""
embed_state(node) = nothing

"""
Give `node`, made by `file_embed` as its page opened, the `state` that
`embed_state` gave last time, so it looks as its picture did. True when it took
it, and false when it can't yet, so that Ladder gives it again in the next frame.
"""
embed_state!(node, state) = true

"""
What fills the window when you click the button beside the `view` block that
shows `node`, made by `file_embed`: `(:node, part)` for a part of it that has
a field `height`, which the window sets while the part fills it, or a model
viewer. While the part fills the window, the node shows `held_room(e)` in its
place in the page: see `zoomed_node`. Nothing, as for most kinds, leaves the
block with its one button, which goes to the file.
"""
embed_fills(node) = nothing

"Called before stepping down from `:file` to `:text`/`:hex`/`:bits` so an extension can save edits."
leave_file_view!(e, @nospecialize(o)) = nothing

"Called after returning to `:file` from `:text`/`:hex`/`:bits` so an extension can reload edits."
reload_file_view!(e, @nospecialize(o)) = nothing

"""
The steps that ⌘Z and ⇧⌘Z take in the `:file` view of `o`, as `(text, undo,
redo)`, or nothing for a view that keeps none. `text` is the file's text as
the view has it. `undo` and `redo` hold the file's text at each step, the
nearest step last. A step down to the file's text gives them to the text, so
⌘Z there takes back a change that the view made.
"""
file_view_history(e, @nospecialize(o)) = nothing

"""
Give the `:file` view of `o` the steps that ⌘Z and ⇧⌘Z take in the file's
text, as `file_view_history` gives them, so that ⌘Z in the view takes back a
change to the text. Called on a step from the file's text to another level,
for a view that keeps steps.
"""
file_view_history!(e, @nospecialize(o), text, undo, redo) = nothing

"""
The bytes of the file of `o` that its `:file` view has selected, counted from
0, or nothing. A step down to the file's bytes or bits selects them there, as
a field of a packet that's selected shows as its bytes.
"""
file_view_bytes(e, @nospecialize(o)) = nothing

"""
Called after a step up from the bytes or the bits of the file of `o` to its
`:file` view, with the byte that the caret was on, counted from 0. The view
can select what that byte is part of.
"""
file_view_at!(e, @nospecialize(o), at::Int) = nothing

"True when ⌘P prints the `:file` view of `o`, as it prints a drawing: `file_pdf` then makes what goes on the paper"
file_prints(@nospecialize(o)) = false

"""
The bytes of a PDF of the `:file` view of `o`, or nothing when there's nothing
to print. Its pages have the size `room` in points, (wide, tall), or that size
on its side: it's the part of the paper that the printer can print on, so what
reaches the edge of a page still prints.

The Mac's print panel shows the PDF at the size that it has, so a drawing
keeps its scale. `pdf_of` in page/printing.jl makes a PDF of what a function
draws. This is only asked of a file for which `file_prints` is true.
"""
file_pdf(e, @nospecialize(o), room) = nothing

"Record `v` as the last interacted drawing block (`SketchView` or `CanvasView`) on editor `e`."
drawing_active!(e, v) = nothing

"Send a Live-watch turn for drawing block `v` on editor `e` with `summary` and optional `snapshot_path`."
drawing_live_send!(e, v, summary::AbstractString, snapshot_path::Union{Nothing,AbstractString}=nothing) = false

"Status of the agent pane beside `e`: `:off` (not in agent mode), `:idle` (ready), or `:busy` (mid-turn)."
drawing_agent_ready(e) = :off

"Available `(width, height)` in px for a fullscreen block on editor `e` (respecting PageCard in agent mode)."
function drawing_full_size end

"Render a clean offscreen PNG snapshot of drawing block `v`, returning its metadata Dict."
function drawing_snapshot end

"The editor that has the page that the agent of the pane `p` works on: the page of the pane's tab, whatever tab the window shows. It's nothing when the pane has no page."
function tab_editor end

"The editor that has the page at `path` of the window of `e`: the window's own while it shows the page, or the one of the page behind the window"
function page_editor end

"Give the page at `path` back to the window of `e`, when it's behind the window for its agent. It gives true when it was."
function bring_back! end

"Give each page that's behind the window of `e` back to it, or only the file or the folder at `inside` and what's in it"
function bring_all_back! end

"Let go of what the window of `e` holds for the page at `path`, which has left and no agent works on, like a design's program"
function end_left! end

