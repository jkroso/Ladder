# A session with an agent: what it holds, how each agent speaks, and the commands and earlier sessions it has
#
# A session is a talk with one agent, in one folder: what you said, what the
# agent replied, each step that it took, and what it asks you before a step.
# It has no window of its own. The agent's pane shows it in agent mode (see
# pane.jl), a session's file shows it in the page, and Ask Agent can
# give a request to it (see ask.jl).
#
# Each agent speaks to Ladder in its own way. Claude Code's program stays for
# the session and prints a line of JSON for each thing that it does.
# Antigravity and Grok speak the Agent Client Protocol (ACP). Codex does one
# thing and ends, so a session with it starts it again for each turn.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" => MiniFB
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe draw scene popups window_tool draw_tool draw_tool_under redraw_in! window_of save_png stop!
@use "./for_agents" => Offer
@use "./for_agents" on_main
@use "../programs" end_program
@use "./repl" => Repls
@use "github.com/jkroso/UI.jl/Interface/draw" _soon
@use "github.com/jkroso/UI.jl/Interface/Web/jsc" => JSC
@use "github.com/jkroso/JSON.jl" JSONObject JSONNumber json_value write_json
@use Dates: Dates
@use Skia
@use Base64: base64encode
@use "../base" exports...
@use "../image/io" => ImageIO
@use "../app/facts" => Facts caches_dir
@use "../files/webpage_view" html_shown html_part
@use "../blocks/calc_async" calcs_run
@use "../blocks/view_block" shown_embed view_named
@use "../blocks/sleep" Sleeper wake!
@use "./kinds" exports...
@use "../markdown" Kind
@use "github.com/jkroso/URI.jl/FS" => FS

export YouSaid, WordsWaiting, AgentReply, AgentStep, AgentWants, SessionNote, RanBeside, agent_newest, AgentSession, SESSION_COMMAND, TOOL_WAIT, PROGRAMS, ends_with_ladder!, end_programs!, BRIEF_SHOWS, skill_file, of_skill, brief_more,
       session_brief, session_command, session_options, running, note!, start!, ended!, tell!, user_message,
       pictures_note, AGENT_PICTURE_KINDS, AGENT_PICTURE_MOST, picture_block, sendable_picture, model!,
       model_note!, close!, step_of, open_reply, agent_state, asks_you, take_line!, model_answer!, stream_event!, step_file,
       tool_words, tool_icon, ACP_COMMAND, AcpTalk, ACP_OPTIONS, speaks_acp, acp_steers, by_turns, acp_call!, acp_reply!,
       acp_start!, acp_session!, acp_model!, acp_ready!, acp_failed!, acp_prompt!, acp_message, acp_stop!,
       acp_line!, acp_answer!, acp_update!, acp_tool, acp_input, acp_step!, acp_asks!, acp_choose!,
       agent_shown, active_block, asleep_told, WAKE_MOST, ActiveDrawing, repl!, AGENT_LOOKS, agent_looks, a_look, LOOK_MOST, window_picture, page_picture, works_on!,
       wait_for_frame!, look_starting!, look_drawn!, look_waits, close_looks!, part_looks!, part_picture, code_asks!,
       release_code!, code_config, code_servers, code_options, CALL_WAIT, code_step, code_tool, guide_once!, BRIEF_CODE, BRIEF_SHOWN,
       mode_said!, TURN_COMMAND, TOOL_NAMES, turn_command, turn_options, fault_line, turn_ended!, more_words!, end_words!,
       tool_step!, step_ended!, turn_step, turn_line!, fault_words, antigravity_input, ANTIGRAVITY_KEYS,
       opening_line, codex_line!, SlashCommand, OWN_COMMANDS, AGENT_COMMANDS, EarlierSession, commands!,
       one_line_of, claude_commands, acp_commands, own_command, slash_commands, slash_named, goes_bare,
       BESIDE_COMMANDS, ANTIGRAVITY_COMMANDS, CODEX_COMMANDS, GROK_COMMANDS, added_commands, goes_beside, beside_command, grok_usage_command,
       run_beside!, lists_command, listed_soon, LIST_WAIT, beside_said, antigravity_beside, antigravity_usage, antigravity_credits,
       remains_line, codex_beside, codex_ask, codex_usage, codex_limit_name, CODEX_WAIT, grok_beside, grok_session_usage, SUGGEST_WAIT, suggesting, unsuggest!,
       ran_note!, your_words, HISTORY_MOST, recent_part, iso_time, ago_words, in_words, CLAUDE_SESSIONS, SESSIONS_MOST,
       TITLE_READS, claude_folders, quick_field, claude_said, claude_title, claude_sessions, claude_history,
       CODEX_FOLDER, codex_folder, codex_names, codex_item, codex_text, codex_first_words, codex_sessions, codex_briefed, codex_history,
       acp_list!, acp_sessions, session_loaded!, resume!, pane_agent, on_page, claude_mode, ASKS_YOU, mode!,
       mode_note, mode_answer!, acp_mode, HELPER_TASKS, helper_tasks

"Words that you gave the agent. `about` is what the window showed then, like the heading that the caret was under. `pictures` are the files of the pictures that went with them, and `changed` is how many of the agent's replies you had changed."
@def mutable struct YouSaid
  words::String = ""
  about::String = ""
  pictures::Vector{String} = String[]
  changed::Int = 0
end

"""
Words that you gave while the agent worked. They wait for the agent, and you
can change them till it takes them: see "words that wait" in pane.jl. `about`
is what the window showed when you gave them, and `told` says it to the
agent, as for `say!`. `bare` is true for a command of the agent's, which goes
as you typed it.
"""
@def mutable struct WordsWaiting
  words::String = ""
  about::String = ""
  told::String = ""
  pictures::Vector{String} = String[]
  bare::Bool = false
end

"""
What the agent said, as Markdown. `whole` is false while its words still
come, and `n` goes up with each change to them. `saw` is what the agent last
saw of it, when you changed it since: see "what you change in a reply".
"""
@def mutable struct AgentReply
  text::String = ""
  whole::Bool = false
  n::Int = 0
  saw::Union{Nothing,String} = nothing
end

"A step that the agent took with a tool, like reading a file. `words` say what it does, and `state` is :going, :done or :failed."
@def mutable struct AgentStep
  id::String = ""
  tool::String = ""
  words::String = ""
  state::Symbol = :going
end

"""
Something that the agent asks to do, which your settings make it ask for.
`detail` is the command of a shell command. `answer` is :none until you
allow it or refuse it.
"""
@def mutable struct AgentWants
  id::String = ""
  tool::String = ""
  words::String = ""
  detail::String = ""
  input::Any = nothing
  answer::Symbol = :none
end

"A line that the session says of itself, like that the agent stopped. `bad` is true for something that went wrong."
@def mutable struct SessionNote
  words::String = ""
  bad::Bool = false
end

"""
A command of the agent's, like /usage, that a program of its own ran beside
the session: see `run_beside!`. `words` are the command, and `reply` is what
it printed, whole once the command has done. `bad` is true when it failed,
and `reply` then says why. It's no part of what the session holds: it shows
over the field till you close it.
"""
@def mutable struct RanBeside
  words::String = ""
  reply::AgentReply = AgentReply()
  bad::Bool = false
end

"""
The newest of `items` that the agent's turns made, or nothing. Words that
you gave while the agent worked come after it, and wait for its turn to end,
so the reply that it was writing goes on over them.
"""
agent_newest(items) = (k = findlast(it -> !(it isa YouSaid), items); k === nothing ? nothing : items[k])

"""
A session of an agent in a window: the program, the folder that it runs in,
and all that you and it said, in order. `page` is the file that the window
showed when it started, which the agent can change without asking. `id` is
the name that the agent gives the session, to go on with it after its
program has stopped. `busy` is true while the agent works on what you said.
`version` goes up with each thing that changes, so the window knows to draw.
"""
@def mutable struct AgentSession
  agent::String = "Claude"
  dir::String = ""
  page::String = ""
  process::Any = nothing
  to::Any = nothing            # the agent reads this: each line is a message
  items::Vector{Any} = Any[]
  busy::Bool = false
  id::String = ""
  version::Int = 0
  closing::Bool = false        # Ladder ended the program itself
  asked::Int = 0               # how many messages of its own Ladder has sent the program
  turns::Bool = false          # the agent's program runs once for each thing that you say: see "an agent that works by turns"
  stopped::Bool = false        # you stopped the turn that's under way
  queue::Vector{String} = String[]   # what the program was given while a turn was under way, for the turns after it
  waiting::Vector{WordsWaiting} = WordsWaiting[]   # what you said while the agent worked, the next first, which you can still change: see `WordsWaiting`
  held::Bool = false           # you stopped the agent, so the words that wait stay till you give it words again
  quiet::Bool = false          # the turn under way shows no notifications, as when an extension asked for it and shows itself what comes of it. Your next words set it back.
  file::String = ""            # the file that keeps the session, or "" for the session of agent mode: see "a session's file"
  sent::String = ""            # the last thing that Ladder gave the program from you
  model::String = ""           # the model that you chose, by the name that the agent's command is given, or "" for the agent's own choice
  running::String = ""         # the model that the agent says it works with now, by its full name, or "" before it says
  was_model::String = ""       # the model before the change that Ladder asked Claude Code for, which comes back if Claude Code says no
  later::Any = nothing         # a note on a new model, with whether it's bad, to show when the agent has done: see `model_note!`
  mode::String = ""            # how much the agent asks you, by Ladder's name for it, or "" for the agent's usual mode: see "how much an agent asks you"
  modes_asked::Vector{Pair{String,Float64}} = Pair{String,Float64}[]   # the modes that Ladder asked Antigravity for, and when, till it says them: see `mode_said!`
  talk::Any = nothing          # Ladder's talk with Antigravity's program: see `AcpTalk`
  repl::Any = nothing          # the Julia code that the agent runs inside Ladder: see "the code that an agent runs"
  brief::String = ""           # what the agent is told of where it is, when it's other than what a pane's session is told
  suggestion::String = ""      # what Claude Code guesses that you'll say next, after its turn: see "words that the agent suggests"
  suggests_till::Float64 = 0.0 # the time() till which Ladder waits for that guess, after a turn ended
  earlier::Any = nothing       # the earlier sessions of the folder, the newest first, once Ladder has looked for them: see "the commands of a session"
  looking::Bool = false        # Ladder waits for the agent's list of its earlier sessions
  loading::Bool = false        # the agent gives what was said in an earlier session, which the session goes on with
  before::Any = nothing        # the session's name and what it showed before it went on with an earlier one, which come back if the agent can't open that one
  unbriefed::Bool = false      # the agent's session was made outside Ladder, so your next words tell it what Ladder says of itself
  beside::Int = 0              # how many of the agent's commands run beside its turn now, each in a program of its own: see `run_beside!`
  ran::Union{Nothing,RanBeside} = nothing   # the last of those commands, whose answer shows over the field till you close it
  helpers::Vector{String} = String[]   # what each agent that this one started in the background works on, while it works: see `HELPER_TASKS`
  reported::Bool = false       # a background task of the program has reported back, so a turn can start that Ladder didn't start
end

"""
The kinds of Claude Code's background tasks that are agents, or a workflow of
them. Claude Code lists its background tasks with each change, and the agent
of a session works while one of these does: it takes up its turn again by
itself when one reports back. A background shell command or a monitor can run
till the session ends, so it isn't one.
"""
const HELPER_TASKS = ("local_agent", "remote_agent", "local_workflow")

"A command that a test puts in the place of the agent's: a program that reads and prints the same lines of JSON. Nothing means the agent that Settings chose."
const SESSION_COMMAND = Ref{Any}(nothing)

"What every session is told of how Ladder shows the agent's words"
const BRIEF_SHOWS = "Ladder draws what you say as a page, not as a terminal's text: Markdown with headings, lists, tables, to-do boxes, maths, `mermaid` diagrams and `chart` blocks. So answer as a short page, and use a table, a diagram or a chart where it says a thing better than words. A chart is a `chart` code block: a line `kind: bars`, `kind: lines` or `kind: pie`, an empty line, then rows with ` | ` between the cells, and the names of the columns in the first row. Ladder draws these kinds of Mermaid diagram and no others: flowchart, sequenceDiagram, stateDiagram-v2, classDiagram, pie, mindmap, erDiagram, gantt and timeline. Your answers can also have the parts of a page that run code, and they work as they do in a page. A sum in a line of text is a `!` and then Julia code between backticks, like !`area = 4m * 2.5m`: Ladder shows what it comes to, the user can drag a number in it, like the 4m, and each sum that uses its name follows. A number can have a unit of Units.jl, like m, kg, hr or USD. Write 70% as 0.7. A `sheet` block is a list of rows, each a name, `=`, and a number or a sum, like `Width = 4m`. A `ui` block holds Julia code that makes one of UI.jl's components, like `ProgressBar(value=0.7)`, and shows it. A block in a language that a Julia file of the folder you started in defines, like `progress` for progress.jl, shows what that file makes. A `julia` block shows as code and doesn't run. To ask the user a question, write an `ask` block: the question on its first lines, then `( ) answer` for each answer when the user picks one, or `[ ] answer` when they can pick many. In an `ask` block, a line like `Size: 48px (16px to 96px)` is a slider, and a line like `Colour: #e8632b` is a colour to pick. The user can change what you said: type in it, drag a number, choose an answer, move a slider or pick a colour. Ladder writes each change into your words. The user's next message then starts with what they changed since you last saw it, between <changes> and </changes>: a diff of each reply that changed, from what you last saw to what it says now. A message can be only that block, when the user sent their changes with no words."

"""
The file that says what a page can show, which every agent is told to read:
the page skill's. Claude Code and Grok can also have it as a skill, but only
when your settings of theirs name Ladder's plugin, and Codex and Antigravity
have no such setting. The built app wrote the file into its own folder when it
started. A run from Ladder's code reads the one in the code.
"""
skill_file() = joinpath(Base.in_sysimage(Base.PkgId(Kip)) ? Facts.skill_dir() : Facts.SKILL_DIR, "SKILL.md")
Offer.SKILL[] = skill_file

"True when `path` is one of the page skill's files, which an agent's program may read without asking"
of_skill(path) = path isa AbstractString && startswith(normpath(path), joinpath(normpath(dirname(skill_file())), ""))

"What every session is told of the file that says more of what a page can show"
brief_more() = "The file `$(skill_file())` says more about what a page can show, from its heading \"What a page can have\" down: a 3D model that code makes, a map, a board, a calendar, a gallery and more, each with how to write it. Read that part of the file before you make such a thing in another way, like in an HTML file. The file's first part is about the `ladder` command, which is for an agent in a terminal: you are in Ladder already."

"""
What the agent is told of where it is, on top of what it's always told: that
its words show as a page, and how to read the block at the start of each
message. With `alone`, the session has the window to itself, and no page is
beside it: see "a session's file".
"""
session_brief(alone::Bool=false) = alone ? """
You are in Ladder, a Markdown app on the user's Mac. The user's window shows this conversation and nothing else, in place of a terminal. $BRIEF_SHOWS $(brief_more()) A link to a file, like [notes.md](notes.md), opens that file in the user's window when the user clicks it. Paths in links are from the folder that you started in.""" : """
You are in Ladder, a Markdown app on the user's Mac. The user's window shows a page, with this conversation beside it. $BRIEF_SHOWS $(brief_more()) Answer a question here, in the conversation, and change the page only when the user asks for a change to it.

Each message of the user starts with a block between <ladder> and </ladder>. Ladder wrote the block, not the user. It says which file the window shows, which section of it is in view, where the caret is, and what is selected. The section in view is the one at the top of the window. A web page that an HTML file makes has no lines or columns. Its block gives the exact text of a selection, and the paragraph that holds it between <paragraph> and </paragraph>. When nothing is selected, the caret is where the user last clicked, and the block gives the words before it and its paragraph. These are the words as the page shows them. Where Ladder can tell, the block also gives their lines and columns in the HTML file, which can have tags and entities between the words. The user can also point at parts of a page, like a button, a picture, or a block on a page. The block then lists them by the numbers that the page shows by them, so "1" in the user's words can mean the first. For an HTML page, each has its tag as the HTML file writes it, with the line and the column where the tag starts; for another page, each names the component and where it is. Lines and columns count from 1. A column is a place between characters: column 1 is before the first character of its line, so a selection ends before the character at its end column. The exact text of a selection is between <selection> and </selection>: it starts after the line break that follows <selection>, and ends before the line break in front of </selection>. Ladder saves the page to its file before each message, so the file has what the window shows, unless the block says otherwise. When the user asks for a change to the page, change its file: Ladder shows the change at once. Don't run `ladder show` or `ladder wait`: the page is open already, and the user talks to you here."""

"What the agent of the session `s` is told of where it is: a session with a file of its own has no page beside it"
session_brief(s::AgentSession) = (isempty(s.brief) ? session_brief(!isempty(s.file)) : s.brief) * "\n\n" * BRIEF_CODE * (isempty(s.file) ? " " * BRIEF_SHOWN : "")

"""
How many milliseconds Claude Code waits for Ladder's tool server to answer
when its program starts. Its own wait is 30 s. The window's thread answers
the tool server, and while Ladder starts and opens a session's page it can be
busy for longer. Claude Code doesn't try again, so the session had no tool.
"""
const TOOL_WAIT = "600000"

"""
The command that starts the program of the session `s`: Claude Code, which
reads and prints lines of JSON. It asks Ladder before anything that your
settings make it ask for, and it changes the session's page without asking.
When the session has a name, it goes on with the session of that name.
Antigravity's is `agy acp` and Grok's is `grok agent stdio`: see
"Antigravity and Grok, which ask you before a step".
"""
session_command(s::AgentSession) = begin
  speaks_acp(s) && return ACP_COMMAND[] === nothing ? kind_command(agent_kind(s.agent), ACP_OPTIONS[agent_kind(s.agent).name]) : ACP_COMMAND[]
  command = SESSION_COMMAND[] === nothing ? kind_command(agent_kind(s.agent), session_options(s)) : `$(SESSION_COMMAND[]) $(session_options(s))`
  addenv(command, "MCP_TIMEOUT" => get(ENV, "MCP_TIMEOUT", TOOL_WAIT))
end

"""
The rule of Claude Code that lets its tool `tool` use the file or the folder
at `path`, with `inside` after it, and without asking. A rule with // names a
file from the top of the disk, and on Windows C:\\ is /c/ in it. A rule can't
hold some characters, so such a path has none, and the agent asks.
"""
allows(tool, path, inside="") = begin
  p = Sys.iswindows() ? replace(slashed(path), r"^([A-Za-z]):" => s -> "/" * lowercase(s[1:1])) : path
  occursin(r"^[\w \-./@+~]+$", p) ? ["$tool(/$p$inside)"] : String[]
end

"The options of the command that starts the program of the session `s`: see `session_command`"
session_options(s::AgentSession) = begin
  page, id = s.page, s.id
  rule = isempty(page) ? String[] : allows("Edit", page)
  # The agent runs Julia code in Ladder without asking, since the sandbox asks you for what could harm, and it reads the pictures that `look()` saves and the file that says what a page can show
  looks = [allows("Read", agent_looks(), "/**"); allows("Read", dirname(skill_file()), "/**")]
  # --allowedTools takes all that comes after it as its list, so it's last
  ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
   "--prompt-suggestions", "--permission-prompt-tool", "stdio", "--append-system-prompt", session_brief(s),
   (isempty(s.model) ? String[] : ["--model", s.model])..., (isempty(id) ? String[] : ["--resume", id])...,
   claude_mode(s)..., "--mcp-config", code_config(s), "--allowedTools", "mcp__ladder__julia", looks..., rule...]
end

"The option that starts Claude Code in the mode of the session `s`, when that's other than its usual one"
claude_mode(s::AgentSession) = (own = isempty(s.mode) ? nothing : mode_name(s.agent, s.mode); own === nothing || own in ("", "default") ? String[] : ["--permission-mode", own])

"True while the program of the session `s` runs"
running(s::AgentSession) = s.process !== nothing && process_running(s.process)

"Put the line `words` in what the session `s` shows, as something that the session says of itself"
note!(s::AgentSession, words, bad=false) = (push!(s.items, SessionNote(words=String(words), bad=bad)); s.version += 1; s)

# --- the programs that end when Ladder does ---
#
# A window that closes ends the programs of its agents. But Ladder can end
# while an agent's program doesn't hear of it, and then the agent works on
# with no window and no tool: an agent went on for 4 minutes, and changed its
# page, after Ladder had quit. So Ladder keeps each program that it starts for
# an agent, and ends each one that still runs as Ladder itself ends.

"The programs of agents that Ladder started: see `ends_with_ladder!`"
const PROGRAMS = Base.Process[]
const PROGRAMS_LOCK = ReentrantLock()
const PROGRAMS_HOOKED = Ref(false)   # does Julia end them as Ladder ends?

"Have the program `process` of an agent end when Ladder ends, and give it"
ends_with_ladder!(process::Base.Process) = begin
  # Julia is told when the first program starts, and not when this file loads: an app that's being built loads it, and Julia takes no such hook then
  Base.generating_output() && return process
  lock(PROGRAMS_LOCK) do
    PROGRAMS_HOOKED[] || (PROGRAMS_HOOKED[] = true; atexit(end_programs!))
    filter!(process_running, PROGRAMS)
    push!(PROGRAMS, process)
  end
  process
end

"End each program of an agent that Ladder started and that still runs: Ladder is ending"
end_programs!() = lock(PROGRAMS_LOCK) do
  for p in PROGRAMS
    try end_program(p) catch end
  end
  empty!(PROGRAMS)
  nothing
end

"""
Start the program of the session `s` with `command`. A task reads each line
that it prints, as the window gives it its turn: see `session_tick!`.
"""
start!(s::AgentSession, command::Cmd) = begin
  to, out, err = Pipe(), Pipe(), Pipe()
  process = ends_with_ladder!(run(pipeline(Cmd(command; dir=s.dir), stdin=to, stdout=out, stderr=err), wait=false))
  close(out.in)   # only the program writes to them now, so reading ends when the program does
  close(err.in)
  close(to.out)
  s.process, s.to, s.closing, s.reported = process, to, false, false
  speaks_acp(s) && acp_start!(s)
  # Claude Code's first answer lists its commands: see "the commands of a session"
  s.turns || speaks_acp(s) || tell!(s, Dict("type" => "control_request", "request_id" => "ladder-start", "request" => Dict("subtype" => "initialize")))
  wrong = @async read(err, String)
  @async begin
    for line in eachline(out)
      s.process === process || break   # the session has another program now: see `resume!`
      try
        take_line!(s, line)
      catch err
        note!(s, "Ladder couldn't read a line that $(s.agent) printed: $(sprint(showerror, err))", true)
      end
    end
    said = try fetch(wrong) catch; "" end
    wait(process)
    # A program that Ladder started since has the session now
    s.process === process && ended!(s, said)
  end
  s
end

"The program of the session `s` has ended, and `wrong` is what it wrote of what went wrong"
ended!(s::AgentSession, wrong) = begin
  was = s.busy
  settle!(s)
  empty!(s.helpers)   # they ran in the program
  s.looking = false
  # An earlier session that the program was still loading isn't there: the one before comes back
  s.loading && ((s.loading = false); s.before === nothing || ((s.id, s.items) = s.before); s.before = nothing)
  s.repl === nothing || Repls.hang_up!(s.repl)   # the program that reached the code has gone
  # The agent no longer has a session that a file kept, like one of another Mac. A new one starts, with the words that you just said.
  if !s.closing && !isempty(s.id) && !isempty(s.sent) && occursin("No conversation found", wrong)
    s.id = ""
    k = something(findlast(it -> it isa YouSaid, s.items), 0)
    deleteat!(s.items, [i for i in k+1:length(s.items) if s.items[i] isa SessionNote])   # what the lost session said of its end
    note!(s, "$(s.agent) doesn't have this session any more, so a new one starts here. It doesn't know what was said before.")
    started = try
      start!(s, session_command(s))
      tell!(s, user_message(s.sent, k == 0 ? String[] : s.items[k].pictures))
      true
    catch err
      note!(s, err isa ErrorException ? err.msg : "Ladder couldn't start $(s.agent): $(sprint(showerror, err))", true)
      false
    end
    s.busy = started
    s.version += 1
    return s
  end
  if !s.closing
    lines = filter(!isempty, strip.(split(wrong, '\n')))
    note!(s, isempty(lines) ? "$(s.agent) stopped. Your next words start it again." : "$(s.agent) stopped: $(last(lines))", was || !success(s.process))
  end
  s.version += 1
  s
end

"The agent has done with what you said: nothing of the session `s` is still under way"
settle!(s::AgentSession) = begin
  s.busy = false
  release_code!(s)
  for it in s.items
    it isa AgentReply && !it.whole && (it.whole = true; it.n += 1)
    it isa AgentStep && it.state == :going && (it.state = :done)
    it isa AgentWants && it.answer == :none && (it.answer = :gone)
  end
  s.later === nothing || (note!(s, s.later...); s.later = nothing)
  s
end

"Write the message `o` to the program of the session `s`, as a line of JSON. A task writes it, so a program that's slow to read holds nothing up."
tell!(s::AgentSession, o) = begin
  to, line = s.to, sprint(write_json, o) * "\n"
  to === nothing || @async try write(to, line) catch end
  nothing
end

"Give the agent of the session `s` the words `words`. `about` is what the window shows, and `told` says it to the agent."
say!(s::AgentSession, words, about="", told=""; pictures=String[], changed=0, bare=false) = begin
  push!(s.items, YouSaid(words=String(words), about=String(about), pictures=copy(pictures), changed=changed))
  # A session that was made outside Ladder doesn't know of Ladder yet. A command of the agent's goes as it is: see `send_words!`.
  if s.unbriefed && !bare
    told = join(filter(!isempty, ["<ladder-brief>\n$(session_brief(s))\n</ladder-brief>", String(told)]), "\n\n")
    s.unbriefed = false
  end
  content = join(filter(!isempty, [String(told), String(words), isempty(pictures) ? "" : pictures_note(s, pictures)]), "\n\n")
  s.sent = content
  s.held = s.quiet = false
  unsuggest!(s)
  if speaks_acp(s)
    acp_prompt!(s, acp_message(content, pictures))
  elseif !s.turns
    tell!(s, user_message(content, pictures))
  elseif s.busy
    push!(s.queue, content)   # the agent's program takes one thing at a time
  else
    turn!(s, content)
  end
  s.busy = true
  s.version += 1
  s
end

"""
What Ladder writes to Claude's program for your words: the message with
`content`, the text, and before it each of `pictures` as a picture, for
Claude to see. A picture that can't be read is left out: its file's path is
in the text.
"""
user_message(content, pictures=String[]) = begin
  shown = filter(!isnothing, [picture_block(path) for path in pictures])
  said = isempty(shown) ? content : Any[shown..., Dict("type" => "text", "text" => content)]
  Dict("type" => "user", "message" => Dict("role" => "user", "content" => said))
end

"The words that say which files the pictures `pictures` are in. An agent that works by turns has only these words, and reads the files."
pictures_note(s::AgentSession, pictures) =
  (s.turns ? "With these words come these pictures, in files that you can read:\n" : "The pictures with these words are also in these files:\n") * join(pictures, "\n")

# The kinds of picture that Claude takes, and how many bytes one can have. Claude takes 5 MB of base64, which is 3.75 MB of bytes.
const AGENT_PICTURE_KINDS = Dict(".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg", ".gif" => "image/gif", ".webp" => "image/webp")
const AGENT_PICTURE_MOST = 3_500_000

"The picture in the file at `path` as a part of a message to Claude, or nothing when it can't be read"
picture_block(path) = try
  file = sendable_picture(path)
  Dict("type" => "image", "source" => Dict("type" => "base64", "media_type" => AGENT_PICTURE_KINDS[lowercase(splitext(file)[2])], "data" => base64encode(read(file))))
catch
  nothing
end

"The picture in the file at `path`, no more than `most` pixels on its longer side, as one of Skia's that the caller lets go of"
smaller_picture(path, most) = begin
  whole = ImageIO.decode_image_file(path)
  whole == C_NULL && error("Ladder can't read the picture $(basename(path))")
  w, h = Int(Skia.sk_image_get_width(whole)), Int(Skia.sk_image_get_height(whole))
  k = min(1, most / max(w, h))
  tw, th = max(1, round(Int, w * k)), max(1, round(Int, h * k))
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(tw), Int32(th)))
  surface = GC.@preserve info Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
  try
    from, to = Ref(Skia.sk_rect_t(0, 0, w, h)), Ref(Skia.sk_rect_t(0, 0, tw, th))
    smooth = Ref(Skia.sk_sampling_options_t(Int32(0), false, Skia.sk_cubic_resampler_t(0f0, 0f0), Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_LINEAR))
    Skia.sk_canvas_draw_image_rect(Skia.sk_surface_get_canvas(surface), whole, from, to, smooth, C_NULL, Skia.SRC_RECT_CONSTRAINT_STRICT)
    Skia.sk_surface_make_image_snapshot(surface)
  finally
    Skia.sk_surface_unref(surface)
    Skia.sk_image_unref(whole)
  end
end

"""
The file at `path`, or a copy of it that Claude takes: a PNG file, or a JPEG
file when the PNG has too many bytes, no more than 1568 pixels on its longer
side. Claude makes a picture that size itself, so nothing is lost. macOS's
`sips` makes the copy, and Skia does on Windows and on Linux.
"""
sendable_picture(path) = begin
  haskey(AGENT_PICTURE_KINDS, lowercase(splitext(path)[2])) && filesize(path) <= AGENT_PICTURE_MOST && return path
  out = joinpath(mktempdir(), "picture.png")
  if !Sys.isapple()
    small = smaller_picture(path, 1568)
    try
      write(out, ImageIO.encode_skimage(small, "png"))
      filesize(out) <= AGENT_PICTURE_MOST && return out
      jpeg = joinpath(dirname(out), "picture.jpg")
      write(jpeg, ImageIO.encode_skimage(small, "jpg", quality=80))
      return jpeg
    finally
      Skia.sk_image_unref(small)
    end
  end
  run(pipeline(`sips -Z 1568 -s format png $path --out $out`, stdout=devnull, stderr=devnull))
  filesize(out) <= AGENT_PICTURE_MOST && return out
  jpeg = joinpath(dirname(out), "picture.jpg")
  run(pipeline(`sips -s format jpeg -s formatOptions 80 $out --out $jpeg`, stdout=devnull, stderr=devnull))
  jpeg
end

"Stop what the agent of the session `s` is doing. The session goes on, and what the agent changed so far stays."
stop!(s::AgentSession) = begin
  s.busy || return s
  s.held = true   # the words that wait in the pane stay there: see "words that wait"
  if s.turns
    # The turn's program ends, and with it what you said after. The session's name stays, so your next words go on from here.
    s.stopped = true
    empty!(s.queue)
    running(s) && try end_program(s.process) catch end
  elseif speaks_acp(s)
    acp_stop!(s)
  else
    tell!(s, Dict("type" => "control_request", "request_id" => "ladder-$(s.asked += 1)", "request" => Dict("subtype" => "interrupt")))
  end
  s
end

"Allow what the agent asks to do with `it`, or with `allow` false refuse it"
answer!(s::AgentSession, it::AgentWants, allow::Bool) = begin
  it.answer == :none || return s
  it.answer = allow ? :allowed : :refused
  if it.input isa Channel
    isready(it.input) || put!(it.input, allow)   # the agent's code waits for this: see `code_asks!`
  elseif speaks_acp(s)
    acp_choose!(s, it, allow ? "allow_once" : "reject_once")
  else
    said = allow ? Dict("behavior" => "allow", "updatedInput" => it.input) : Dict("behavior" => "deny", "message" => "The user refused this in Ladder.")
    tell!(s, Dict("type" => "control_response", "response" => Dict("subtype" => "success", "request_id" => it.id, "response" => said)))
  end
  it.input = nothing
  s.version += 1
  s
end

"""
Make the model `id` the one that the agent of the session `s` works with.
The programs of Claude Code, Antigravity and Grok change their model while
they run, and say when they have: see `take_line!` and `acp_answer!`. Any
other agent, and a program that has stopped, gets the model when it starts
again, with your next words. So does an ACP program while it starts.
"""
model!(s::AgentSession, id::AbstractString) = begin
  id = String(id)
  if speaks_acp(s) && running(s) && s.talk !== nothing && s.talk.ready && !isempty(id)
    was, s.model = s.model, id
    acp_call!(s, "session/set_model", Dict("sessionId" => s.id, "modelId" => id), (:model, id, was))
  elseif !s.turns && !speaks_acp(s) && running(s)
    s.was_model = s.model
    s.model = id
    request = Dict{String,Any}("subtype" => "set_model")
    isempty(id) || (request["model"] = id)   # with no model, Claude Code goes back to its own choice
    tell!(s, Dict("type" => "control_request", "request_id" => "ladder-model-$(s.asked += 1)", "request" => request))
  else
    s.model == id && return s
    s.model, s.running = id, ""
    isempty(s.items) || model_note!(s, "The model is now $(isempty(id) ? "$(s.agent)'s own choice" : model_name(s.agent, id)).")
  end
  s.version += 1
  s
end

"Claude Code's tools that ask you a question, which only you can answer, so Ladder doesn't allow them by itself"
const ASKS_YOU = ("AskUserQuestion",)

"""
Make the mode `id` the one that the session `s` is in, by Ladder's name for
it: see "how much an agent asks you". The programs of Claude Code and
Antigravity change their mode while they run. Any other program, and one
that has stopped or still starts, gets the mode when it starts. In "Never
ask", what the agent asks for now is allowed.
"""
mode!(s::AgentSession, id::AbstractString) = begin
  id = String(id)
  own = mode_name(s.agent, id)
  (own === nothing || s.mode == id) && return s
  was, s.mode = s.mode, id
  if speaks_acp(s) && running(s) && s.talk !== nothing && s.talk.ready
    isempty(own) || own == mode_name(s.agent, was) || ask_mode!(s, own, (:mode, id, was))
  elseif !s.turns && !speaks_acp(s) && running(s)
    tell!(s, Dict("type" => "control_request", "request_id" => "ladder-mode-$(s.asked += 1)", "request" => Dict("subtype" => "set_permission_mode", "mode" => own)))
  end
  if id == "never"
    for it in s.items
      it isa AgentWants && it.answer == :none && !(it.tool in ASKS_YOU) && answer!(s, it, true)
    end
  end
  isempty(s.items) || model_note!(s, mode_note(s.agent, id))
  s.version += 1
  s
end

"Ask the program of the session `s` for the mode that it calls `own`. `about` is what the answer is for: see `acp_call!`."
ask_mode!(s::AgentSession, own, about) = begin
  push!(s.modes_asked, String(own) => time())
  acp_call!(s, "session/set_mode", Dict("sessionId" => s.id, "modeId" => own), about)
end

const MODE_ANSWER = 10.0   # seconds in which the program says a mode that Ladder asked for

"""
The program of the session `s` says that it's in the mode that it calls
`own`. When Ladder asked for that mode, the words are only its answer. You may
have chosen another mode since, so they change nothing. Otherwise the agent
changed its mode by itself, and the session follows.
"""
mode_said!(s::AgentSession, own::AbstractString) = begin
  filter!(asked -> time() - last(asked) < MODE_ANSWER, s.modes_asked)
  k = findfirst(asked -> first(asked) == own, s.modes_asked)
  k === nothing || return (deleteat!(s.modes_asked, 1:k); nothing)
  now = mode_from(s.agent, own, s.mode)
  now === nothing || (s.mode = now)
  nothing
end

"The note that says that the agent called `agent` is now in the mode `id`"
mode_note(agent, id) = (m = mode_of(id); m === nothing ? "" : "$agent is in $(m.name) mode now. It $(lowercasefirst(m.about))")

"""
Take Claude Code's answer `r` to a change of mode that Ladder asked for.
When it says no, it stays in the mode that it was in, which it says in a line
of its own, and the session says why.
"""
mode_answer!(s::AgentSession, r) = begin
  json_field(r, "subtype") == "success" && return s
  why = json_field(r, "error")
  model_note!(s, "$(s.agent) didn't change its mode" * (why isa String && !isempty(why) ? ": $why" : "."), true)
  s
end

"""
Show the note `words` on the model of the session `s`. While the agent
works, it waits for the agent to finish, so it doesn't split what the
agent says.
"""
model_note!(s::AgentSession, words, bad=false) = s.busy ? (s.later = (String(words), bad); s) : note!(s, words, bad)

"End the program of the session `s`"
close!(s::AgentSession) = begin
  s.closing = true
  settle!(s)
  empty!(s.helpers)
  s.to === nothing || try close(s.to) catch end
  s.repl === nothing || Repls.close!(s.repl)
  running(s) && try end_program(s.process) catch end
  s
end

"The step of the session `s` that the agent names `id`, or nothing"
step_of(s::AgentSession, id) = (k = findlast(it -> it isa AgentStep && it.id == id, s.items); k === nothing ? nothing : s.items[k])

"The reply that the agent of the session `s` is writing, or nothing. Your words that wait for its turn to end can come after it, and so can a command that ran beside the turn."
open_reply(s::AgentSession) = (it = agent_newest(s.items); it isa AgentReply && !it.whole ? it : nothing)

"""
What the agent of the session `s` does now, as its tab shows it:

- `:asking` while it waits for you. It asks to take a step and waits for
  Allow or Refuse, or its turn ended with a question for you (an `ask` block).
- `:working` while it works on what you said, and while agents that it
  started in the background work for it: see `HELPER_TASKS`.
- `:done` when it has finished what you last said.
- `:none` before you say anything to it, and when its program stopped with a fault.

A question waits for you until you send your next words, even after you
choose an answer. It shows even while the agent's helpers work, since only
you can answer it.
"""
agent_state(s::AgentSession) = begin
  any(it -> it isa AgentWants && it.answer == :none, s.items) && return :asking
  s.busy && return :working
  k = findlast(it -> it isa YouSaid, s.items)
  k === nothing && return isempty(s.helpers) ? :none : :working
  turn = @view s.items[k+1:end]
  !isempty(turn) && last(turn) isa SessionNote && last(turn).bad && return :none
  any(it -> it isa AgentReply && asks_you(it.text), turn) && return :asking
  isempty(s.helpers) ? :done : :working
end

"True when the Markdown `text` has a question for you: a code block in the language `ask`"
asks_you(text) = occursin(r"^[ \t]*(`{3,}|~{3,})[ \t]*ask(?:[ \t].*)?$"m, text)

"""
Take a line that the program of the session `s` printed. Each line is JSON
with a `type`:

- `stream_event` is a piece of what the agent is writing now: the start of a
  block of words or of a tool's use, or more words of a block.
- `assistant` is a block that's whole: its words, or a tool with what it's given.
- `user` holds what a tool came to, which ends its step.
- `control_request` asks you whether the agent may use a tool.
- `result` ends the agent's work on what you said.
"""
take_line!(s::AgentSession, line::AbstractString) = begin
  o = agent_json(line)
  o === nothing && return s
  # Antigravity's program prints lines of JSON-RPC
  speaks_acp(s) && (acp_line!(s, o); s.version += 1; return s)
  kind = json_field(o, "type")
  # What an agent that this one started says to it is theirs. This session shows only the step that started it.
  json_field(o, "parent_tool_use_id") === nothing || return s
  if kind == "system"
    id, model = json_field(o, "session_id"), json_field(o, "model")
    json_field(o, "subtype") == "init" && id isa String && (s.id = id)
    # Each turn starts with this, and it names the model that works on it
    json_field(o, "subtype") == "init" && model isa String && (s.running = model)
    # The guess at your next words was for the turn before
    json_field(o, "subtype") == "init" && unsuggest!(s)
    # A turn that Ladder didn't start: Claude Code starts one by itself when a task that it started in the background reports back
    json_field(o, "subtype") == "task_notification" && (s.reported = true)
    json_field(o, "subtype") == "init" && s.reported && (s.busy = true)
    # All the background tasks that run now, with each change: see `HELPER_TASKS`
    json_field(o, "subtype") == "background_tasks_changed" && (s.helpers = helper_tasks(json_field(o, "tasks")))
    # Its commands changed, as when a skill was added
    json_field(o, "subtype") == "commands_changed" && commands!(s, claude_commands(json_field(o, "commands")))
    # Its /compact, or Claude Code itself when the session grew long
    json_field(o, "subtype") == "compact_boundary" && note!(s, "$(s.agent) summed up what was said so far, to make room.")
    # Its mode, at the start of each turn and when it changes, as when the agent leaves its plan mode
    own = json_field(o, "permissionMode")
    own isa String && (now = mode_from(s.agent, own, s.mode); now === nothing || (s.mode = now))
  elseif kind == "control_response"
    r = json_field(o, "response")
    asked = json_field(r, "request_id")
    asked == "ladder-start" ? commands!(s, claude_commands(json_field(json_field(r, "response"), "commands"))) :
      asked isa String && startswith(asked, "ladder-mode-") ? mode_answer!(s, r) : model_answer!(s, r)
  elseif kind == "stream_event"
    stream_event!(s, json_field(o, "event"))
  elseif kind == "assistant"
    parts = json_field(json_field(o, "message"), "content")
    for p in (parts isa AbstractVector ? parts : ())
      what = json_field(p, "type")
      if what == "text" && json_field(p, "text") isa String
        # Its words came piece by piece already, when the program sends pieces. This is all of them.
        reply = open_reply(s)
        reply === nothing && (reply = AgentReply(); push!(s.items, reply))
        reply.text, reply.whole = json_field(p, "text"), true
        reply.n += 1
      elseif what == "tool_use"
        id, name = json_field(p, "id"), json_field(p, "name")
        (id isa String && name isa String) || continue
        step = step_of(s, id)
        step === nothing && (step = AgentStep(id=id, tool=name); push!(s.items, step))
        step.words = tool_words(name, json_field(p, "input"))
      end
    end
  elseif kind == "user"
    parts = json_field(json_field(o, "message"), "content")
    for p in (parts isa AbstractVector ? parts : ())
      json_field(p, "type") == "tool_result" || continue
      step = step_of(s, json_field(p, "tool_use_id"))
      step === nothing || (step.state = json_field(p, "is_error") === true ? :failed : :done)
    end
  elseif kind == "control_request"
    r = json_field(o, "request")
    id, name = json_field(o, "request_id"), json_field(r, "tool_name")
    if json_field(r, "subtype") == "can_use_tool" && id isa String && name isa String
      input = json_field(r, "input")
      command = json_field(input, "command")
      # In "Never ask", Ladder allows it. A question for you still shows, as only you can answer it.
      s.mode == "never" && !(name in ASKS_YOU) && return (answer!(s, AgentWants(id=id, tool=name, input=input), true); s.version += 1; s)
      push!(s.items, AgentWants(id=id, tool=name, input=input, words=lowercasefirst(tool_words(name, input)),
                                detail=name == "Bash" && command isa String ? command : ""))
    end
  elseif kind == "result"
    settle!(s)
    said = json_field(o, "result")
    # A turn that you stopped ends with an error of its own, which is no news
    json_field(o, "is_error") === true && json_field(o, "subtype") != "error_during_execution" &&
      note!(s, said isa String && !isempty(said) ? said : "$(s.agent) couldn't do that.", true)
    json_field(o, "subtype") == "error_during_execution" && note!(s, "You stopped $(s.agent).")
    json_field(o, "is_error") === true || ran_note!(s, said isa String ? said : "")
    # Claude Code guesses your next words after a turn that went well
    json_field(o, "is_error") === true || (s.suggests_till = time() + SUGGEST_WAIT)
  elseif kind == "prompt_suggestion"
    said = json_field(o, "suggestion")
    s.suggests_till = 0.0
    # A turn that started since then makes it old
    s.busy || !(said isa String) || (s.suggestion = String(strip(said)))
  end
  s.version += 1
  s
end

# --- words that the agent suggests ---
#
# After each turn, Claude Code guesses what you'll say next, as it does in a
# terminal, and prints it as a line of its own a few seconds after the turn
# ended. It guesses only when your settings let it, and not after a turn that
# failed or in a very short session. The empty box for your words shows the
# guess in place of its hint, and Tab or → puts it in the box, as in Claude's
# own app: see `suggested`. Antigravity, Grok and Codex don't guess.

"How many seconds Ladder waits for Claude Code's guess at your next words, after a turn ends"
const SUGGEST_WAIT = 20.0

"True while Ladder waits for Claude Code's guess at your next words in the session `s`, so the task that reads it needs turns"
suggesting(s::AgentSession) = time() < s.suggests_till && running(s)

"Forget Claude Code's guess at your next words in the session `s`, and stop waiting for it, as when you say something"
unsuggest!(s::AgentSession) = (s.suggestion = ""; s.suggests_till = 0.0; s)

"What each of Claude Code's background tasks `tasks` that is an agent works on, from its list of them: see `HELPER_TASKS`"
helper_tasks(tasks) = String[(d = json_field(t, "description"); d isa String ? d : "")
                             for t in (tasks isa AbstractVector ? tasks : ()) if json_field(t, "task_type") in HELPER_TASKS]

"""
Take Claude Code's answer `r` to a change of model that Ladder asked for: the
model that it works with now. When it says no, the model before stays, and
the session says why.
"""
model_answer!(s::AgentSession, r) = begin
  asked = json_field(r, "request_id")
  (asked isa String && startswith(asked, "ladder-model-")) || return s
  if json_field(r, "subtype") == "success"
    model = json_field(json_field(r, "response"), "model")
    model isa String && (s.running = model)
    isempty(s.items) || model_note!(s, "The model is now $(model_name(s.agent, s.running)).")
  else
    model = json_field(r, "model")
    model isa String && (s.running = model)
    # A new session would start with the model that failed, so it starts with the one before
    chosen_model(s.agent) == s.model && (MODELS_CHOSEN[][s.agent] = s.was_model)
    s.model = s.was_model
    why = json_field(r, "error")
    model_note!(s, "$(s.agent) didn't change its model" * (why isa String && !isempty(why) ? ": $why" : "."), true)
  end
  s
end

"Take a piece of what the agent of the session `s` is writing now: the start of a block, or more of a block's words"
stream_event!(s::AgentSession, ev) = begin
  kind = json_field(ev, "type")
  if kind == "content_block_start"
    block = json_field(ev, "content_block")
    what = json_field(block, "type")
    if what == "text"
      open_reply(s) === nothing && push!(s.items, AgentReply())
    elseif what == "tool_use"
      id, name = json_field(block, "id"), json_field(block, "name")
      id isa String && name isa String && step_of(s, id) === nothing && push!(s.items, AgentStep(id=id, tool=name, words=tool_words(name, nothing)))
    end
  elseif kind == "content_block_delta"
    delta = json_field(ev, "delta")
    more = json_field(delta, "text")
    if json_field(delta, "type") == "text_delta" && more isa String
      reply = open_reply(s)
      reply === nothing && (reply = AgentReply(); push!(s.items, reply))
      reply.text *= more
      reply.n += 1
    end
  end
  s
end

"The name of the file at `path`, for a step's words"
step_file(path) = path isa String ? basename(path) : "a file"

"""
What a step with the tool `name` does, in a few words, from what the tool is
given: "Reading main.jl", "Changing main.jl", "Looking for wide(". `input`
is nothing while the agent still writes it.
"""
tool_words(name::AbstractString, input) = begin
  get(key) = (v = json_field(input, key); v isa String ? replace(strip(v), r"\s+" => " ") : "")
  # Other agents than Claude call a file's place by other names
  file = something(json_field(input, "file_path"), json_field(input, "target_file"), json_field(input, "absolute_path"), json_field(input, "path"), Some(nothing))
  name == "Read" ? "Reading $(step_file(file))" :
  name in ("Edit", "Write", "MultiEdit", "NotebookEdit") ? "Changing $(step_file(something(file, json_field(input, "notebook_path"), Some(nothing))))" :
  name == "Grep" ? "Looking for $(isempty(get("pattern")) ? get("query") : get("pattern"))" :
  name == "List" ? "Listing $(file isa String ? basename(rstrip(file, '/')) : "a folder")" :
  name == "Glob" ? "Looking for files like $(get("pattern"))" :
  name == "Bash" ? (isempty(get("description")) ? (isempty(get("command")) ? "Running a command" : "Running $(get("command"))") : get("description")) :
  name == "WebSearch" ? "Searching the web for $(get("query"))" :
  name == "WebFetch" ? "Reading $(get("url"))" :
  name in ("Task", "Agent") ? (isempty(get("description")) ? "Starting an agent" : "An agent: $(get("description"))") :
  name == "TodoWrite" ? "Planning the work" :
  name == "Skill" ? "Using the skill $(get("skill"))" :
  name == "search_tool" ? "Looking for a tool" :   # Grok looks through the tools of its tool servers before it uses one
  code_tool(name) ? code_step(json_field(input, "code")) :
  startswith(name, "mcp__") ? "Using $(replace(replace(name, r"^mcp__" => ""), "__" => ": ", "_" => " "))" : "Using $name"
end

"The icon of a step with the tool `name`"
tool_icon(name::AbstractString) =
  name == "Read" ? "file-earmark-text" : name in ("Edit", "Write", "MultiEdit", "NotebookEdit") ? "pencil" :
  name in ("Grep", "Glob", "search_tool") ? "search" : name == "List" ? "folder" : name == "Bash" || code_tool(name) ? "terminal" : name in ("WebSearch", "WebFetch") ? "globe" :
  name in ("Task", "Agent") ? "robot" : name == "TodoWrite" ? "list-task" : "gear"

# --- Antigravity and Grok, which ask you before a step ---
#
# Antigravity's program `agy acp` stays for a whole session, as Claude
# Code's does, and so does Grok's, `grok agent stdio`. Each speaks the Agent
# Client Protocol (ACP), which editors like Zed speak with their agents:
# lines of JSON-RPC both ways. Ladder asks the program for a new session, or
# for the one of the session's name, and gives it your words with
# `session/prompt`. The agent tells Ladder each piece of its words and each
# step with `session/update`. Before a step that its settings make it ask
# for, like a shell command, it sends `session/request_permission`, and the
# pane shows Allow and Refuse. Ladder ran `agy -p` and `grok -p` before, which
# have no one to ask, and which can't take a tool from Ladder.
#
# A session with Antigravity is in the mode that you chose, or else in its
# accept-edits mode: it changes files in the session's folder without asking,
# and asks before anything else that its settings don't allow. Grok has no
# modes to set. It asks as its own settings say, unless you chose "Never ask":
# see "how much an agent asks you".
#
# Grok's program also sends lines of its own, whose method starts with
# `_x.ai/`: how its tool servers start, its hooks, its notices. Ladder
# leaves them out.

"A command that a test puts in the place of `agy acp` or `grok agent stdio`: a program that reads and prints the same lines of JSON-RPC"
const ACP_COMMAND = Ref{Any}(nothing)

"""
What Ladder keeps of its talk with the ACP program of a session: the number
of its last request, what each request that has no answer yet is for,
whether the program has the session, so that your words can go to it, and
what you said that waits for that, or for the end of the turn under way.
"""
@def mutable struct AcpTalk
  n::Int = 0
  calls::Dict{String,Any} = Dict{String,Any}()
  ready::Bool = false
  held::Vector{Any} = Any[]
end

"What comes after an agent's command to start its ACP program: `agy acp`, `grok agent stdio`"
const ACP_OPTIONS = Dict("Antigravity" => ["acp"], "Grok" => ["agent", "stdio"])

"True when the agent of the session `s` speaks ACP: Antigravity and Grok do"
speaks_acp(s::AgentSession) = haskey(ACP_OPTIONS, agent_kind(s.agent).name)

"True when the ACP program of the session `s` takes more words while a turn is under way: Antigravity does"
acp_steers(s::AgentSession) = agent_kind(s.agent).name == "Antigravity"

"True when the agent called `name` works by turns: see \"an agent that works by turns\". The programs of Claude Code, Antigravity and Grok stay for the session."
by_turns(name::AbstractString) = !(agent_kind(name).name in ("Claude", "Antigravity", "Grok"))

"Send the ACP program of the session `s` the request `method` with `params`. `what` says what the answer is for: see `acp_answer!`."
acp_call!(s::AgentSession, method, params, what) = begin
  t = s.talk
  id = "ladder-$(t.n += 1)"
  t.calls[id] = what
  tell!(s, Dict("jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params))
  id
end

"Answer the request `id` of the ACP program of the session `s` with `result`"
acp_reply!(s::AgentSession, id, result) = tell!(s, Dict("jsonrpc" => "2.0", "id" => id, "result" => result))

"Start the talk with the ACP program that was just started for the session `s`. Ladder reads no files and runs no terminal for the agent: the agent does those itself."
acp_start!(s::AgentSession) = begin
  s.talk = AcpTalk()
  acp_call!(s, "initialize", Dict("protocolVersion" => 1,
    "clientCapabilities" => Dict("fs" => Dict("readTextFile" => false, "writeTextFile" => false), "terminal" => false)), :start)
  s
end

"""
Ask the ACP program of the session `s` for the session of its name, or for
a new one. What Ladder says of itself goes in the agent's instructions, as
`--append-system-prompt` does for Claude Code. Grok takes it as rules, and
a session of Grok's keeps the rules that it was made with.
"""
acp_session!(s::AgentSession) = begin
  brief = agent_kind(s.agent).name == "Grok" ? Dict("rules" => session_brief(s)) :
          Dict("antigravity" => Dict("systemPrompt" => Dict("append" => session_brief(s))))
  params = Dict{String,Any}("cwd" => s.dir, "mcpServers" => code_servers(s), "_meta" => brief)
  isempty(s.id) && return acp_call!(s, "session/new", params, :new)
  params["sessionId"] = s.id
  # An earlier session that you chose is loaded: the agent then says again all that was said in it. See "the commands of a session".
  s.loading ? acp_call!(s, "session/load", params, :load) : acp_call!(s, "session/resume", params, :resume)
end

"The name that the ACP program of the session `s` has for the session's mode, or \"\" when the agent has no modes of its own, as Grok hasn't"
acp_mode(s::AgentSession) = something(mode_name(s.agent, isempty(s.mode) ? get(USUAL_MODES, agent_kind(s.agent).name, "") : s.mode), "")

"The program of the session `s` has the session. It gets the session's model, when that's another than the one it works with, and then what you said meanwhile."
acp_model!(s::AgentSession) = isempty(s.model) || s.model == s.running ? acp_ready!(s) :
  acp_call!(s, "session/set_model", Dict("sessionId" => s.id, "modelId" => s.model), (:model, s.model, nothing))

"The program of the session `s` has the session: what you said meanwhile goes to the agent"
acp_ready!(s::AgentSession) = begin
  s.talk.ready = true
  s.looking && acp_list!(s)   # you asked for the earlier sessions while the program started
  isempty(s.talk.held) || acp_prompt!(s, popfirst!(s.talk.held))
  s
end

"The ACP program of the session `s` couldn't start the session. The program ends, the session says why, and your next words start it again."
acp_failed!(s::AgentSession, words) = (note!(s, words, true); close!(s))

"""
Give the agent of the session `s` what you said: `message`, the parts of a
message. It waits while the program gets the session, or while an agent that
doesn't take words mid-turn works on what you said before.
"""
acp_prompt!(s::AgentSession, message) = begin
  t = s.talk
  t === nothing && return s
  (t.ready && (acp_steers(s) || !(:prompt in values(t.calls)))) || (push!(t.held, message); return s)
  acp_call!(s, "session/prompt", Dict("sessionId" => s.id, "prompt" => message), :prompt)
  s
end

"The message for the ACP program with `content`, the text, and before it each of `pictures` that can be read, for the agent to see"
acp_message(content, pictures=String[]) = begin
  shown = Any[]
  for path in pictures
    b = picture_block(path)
    b === nothing || push!(shown, Dict("type" => "image", "mimeType" => b["source"]["media_type"], "data" => b["source"]["data"]))
  end
  Any[shown..., Dict("type" => "text", "text" => content)]
end

"""
Stop what the agent of the session `s` does: the turn under way, and what
you said after it. Each request of the agent's that has no answer is
cancelled, as ACP asks. The agent then ends the turn with `cancelled`.
"""
acp_stop!(s::AgentSession) = begin
  t = s.talk
  t === nothing && return s
  empty!(t.held)
  for it in s.items
    it isa AgentWants && it.answer == :none && (acp_choose!(s, it, "cancelled"); it.answer = :gone)
  end
  if :prompt in values(t.calls)
    tell!(s, Dict("jsonrpc" => "2.0", "method" => "session/cancel", "params" => Dict("sessionId" => s.id)))
  else
    # The program was still getting the session, so no turn was under way
    settle!(s)
    note!(s, "You stopped $(s.agent).")
  end
  s
end

"""
Take a line that the ACP program of the session `s` printed, read as JSON:
an answer to a request of Ladder's, an update, or a request of the agent's.
Ladder said that it reads no files and has no terminal, so the agent asks
only for leave to take a step. Another request gets an error, as one with
no answer would hold the agent up.
"""
acp_line!(s::AgentSession, o) = begin
  method, id = json_field(o, "method"), json_field(o, "id")
  if method === nothing
    id isa String && acp_answer!(s, pop!(s.talk.calls, id, nothing), json_field(o, "result"), json_field(o, "error"))
  elseif method == "session/update"
    acp_update!(s, json_field(json_field(o, "params"), "update"))
  elseif method == "session/request_permission"
    acp_asks!(s, id, json_field(o, "params"))
  elseif id !== nothing
    tell!(s, Dict("jsonrpc" => "2.0", "id" => id, "error" => Dict("code" => -32601, "message" => "Ladder doesn't do $method.")))
  end
  s
end

"""
Take the answer of the ACP program of the session `s` to a request of
Ladder's: `result` when the program did it, or `error`. `what` says what
the request was for. Starting takes a request for each step, and each
answer sends the next: the session, its mode, its model, and then what you
said meanwhile. The answer to what you said ends the turn.
"""
acp_answer!(s::AgentSession, what, result, error) = begin
  why = error === nothing ? "" : opening_line(fault_words(error, "it didn't say why."))
  if what == :start
    error === nothing ? acp_session!(s) : acp_failed!(s, "$(s.agent) didn't start: $why")
  elseif what == :resume && error !== nothing
    # The agent no longer has the session of that name, like one of another Mac. A new one starts, and gets the words that wait.
    s.id = ""
    note!(s, "$(s.agent) doesn't have this session any more, so a new one starts here. It doesn't know what was said before.")
    acp_session!(s)
  elseif what == :load && error !== nothing
    # The session before comes back, with what it showed
    s.loading = false
    s.before === nothing || ((s.id, s.items) = s.before)
    s.before = nothing
    note!(s, "$(s.agent) couldn't open that session: $why", true)
    acp_session!(s)
  elseif what == :list
    s.looking = false
    s.earlier = error === nothing ? acp_sessions(s, json_field(result, "sessions")) : EarlierSession[]
  elseif what in (:new, :resume, :load)
    error === nothing || return acp_failed!(s, "$(s.agent) couldn't start a session: $why")
    what == :load && session_loaded!(s)
    id = json_field(result, "sessionId")
    id isa String && (s.id = id)
    model = json_field(json_field(result, "models"), "currentModelId")
    model isa String && (s.running = model)
    # Grok has no modes of its own: it asks as its own settings say
    own = acp_mode(s)
    isempty(own) ? acp_model!(s) : ask_mode!(s, own, :mode)
  elseif what == :mode
    m = mode_of(isempty(s.mode) ? get(USUAL_MODES, agent_kind(s.agent).name, "") : s.mode)
    error === nothing || note!(s, "$(s.agent) didn't change to $(m === nothing ? acp_mode(s) : m.name) mode, so it can ask more than that mode would: $why", true)
    acp_model!(s)
  elseif what isa Tuple && first(what) == :mode
    # A mode that you chose while the program ran. When the agent says no, the session says why, and is in the mode before.
    _, asked, was = what
    error === nothing || s.mode != asked || ((s.mode = was); model_note!(s, "$(s.agent) didn't change its mode: $why", true))
  elseif what isa Tuple && first(what) == :model
    _, asked, was = what
    if error === nothing
      s.running = asked
      was === nothing || isempty(s.items) || model_note!(s, "The model is now $(model_name(s.agent, asked)).")
    else
      # The model before stays, and a new session starts with it
      back = something(was, "")
      chosen_model(s.agent) == asked && (MODELS_CHOSEN[][s.agent] = back)
      s.model == asked && (s.model = back)
      model_note!(s, "$(s.agent) didn't change its model to $(model_name(s.agent, asked)): $why", true)
    end
    was === nothing && acp_ready!(s)
  elseif what == :prompt
    if :prompt in values(s.talk.calls)
      # Another prompt is still under way: Antigravity ends an earlier prompt with `end_turn` as soon as
      # a new one arrives, so the turn stays busy until the last prompt answers. An error on a mid-turn
      # prompt (like asking while a permission prompt waits) is still shown without settling the turn.
      error === nothing || note!(s, why, true)
      return s
    end
    settle!(s)
    stop = json_field(result, "stopReason")
    if error !== nothing
      note!(s, why, true)
    elseif stop == "cancelled"
      note!(s, "You stopped $(s.agent).")
    elseif stop isa String && stop != "end_turn"
      note!(s, "$(s.agent) stopped: $(replace(stop, '_' => ' ')).", true)
    else
      ran_note!(s)
    end
    isempty(s.talk.held) || (acp_prompt!(s, popfirst!(s.talk.held)); s.busy = true)
  end
  s
end

"""
Take an update of the ACP program of the session `s`: a piece of the
agent's words, or a step with a tool, which starts, changes or ends. The
pane doesn't show the agent's thoughts, its plan, its title for the session
or how much of its context it has used.
"""
acp_update!(s::AgentSession, u) = begin
  kind = json_field(u, "sessionUpdate")
  if kind == "agent_message_chunk"
    words = json_field(json_field(u, "content"), "text")
    words isa String && more_words!(s, words)
  elseif kind in ("tool_call", "tool_call_update")
    acp_step!(s, u)
  elseif kind == "available_commands_update"
    commands!(s, acp_commands(json_field(u, "availableCommands")))
  elseif kind == "current_mode_update"
    # The agent changed its mode, or said the mode that Ladder asked for
    own = json_field(u, "currentModeId")
    own isa String && mode_said!(s, own)
  elseif kind == "user_message_chunk" && s.loading
    # What you said in an earlier session, which the agent says again as it loads the session
    words = json_field(json_field(u, "content"), "text")
    end_words!(s)
    words isa String && !isempty(your_words(words)) && push!(s.items, YouSaid(words=your_words(words)))
  end
  s
end

"""
The tool of the step that `u` tells of, by Claude Code's name where it has
one, which `tool_words` and `tool_icon` know. Antigravity gives the tool's
name. Grok gives it in `_meta`, and as the step's first title, which a
later update changes to words like "Execute `ls`". Grok reaches a tool of
a tool server through its own tool `use_tool`, whose input names the tool.
Antigravity does so through `call_mcp_tool`, whose input names the server
too, and the two names together are written as Claude Code writes them.
"""
acp_tool(u) = begin
  name = something(json_field(json_field(json_field(u, "_meta"), "x.ai/tool"), "name"), json_field(u, "name"), json_field(u, "title"), Some(nothing))
  input = json_field(u, "rawInput")
  if name == "use_tool"
    name = something(json_field(input, "tool_name"), Some(name))
  elseif name == "call_mcp_tool"
    server, tool = json_field(input, "ServerName"), json_field(input, "ToolName")
    server isa String && tool isa String && (name = "mcp__$(server)__$tool")
  end
  name isa String ? get(TOOL_NAMES, name, name) : "a tool"
end

"""
What the tool of a step was given, by the names that Claude Code gives them,
which `tool_words` knows. `input` is the step's `rawInput`. For a tool that
Grok reaches through `use_tool`, or Antigravity through `call_mcp_tool`,
it's what that tool is given.
"""
acp_input(input) = begin
  for (name, given) in (("tool_name", "tool_input"), ("ToolName", "Arguments"))
    inner = json_field(input, given)
    json_field(input, name) isa String && inner !== nothing && return antigravity_input(inner)
  end
  antigravity_input(input)
end

"""
The step of the session `s` that the update `u` tells of. Its first update
makes it, and each can say what the tool is given and whether it's done.
The agent's name for a step is its own in the session, so it needs no
turn's number, as the names of an agent that works by turns do.
"""
acp_step!(s::AgentSession, u) = begin
  id = json_field(u, "toolCallId")
  id isa String || return nothing
  step = step_of(s, id)
  if step === nothing
    end_words!(s)
    step = AgentStep(id=id, tool=acp_tool(u))
    push!(s.items, step)
  end
  input = json_field(u, "rawInput")
  (input !== nothing || isempty(step.words)) && (step.words = tool_words(step.tool, acp_input(input)))
  state = json_field(u, "status")
  state == "completed" ? (step.state = :done) : state == "failed" && (step.state = :failed)
  step
end

"""
The agent of the session `s` asks before a step, with the request `id` of
its program. The pane shows what the step does, with Allow and Refuse.
`params` has the step and the answers that the agent takes, which the
request keeps for `acp_choose!`.
"""
acp_asks!(s::AgentSession, id, params) = begin
  call = json_field(params, "toolCall")
  # A request can name a step without saying its tool again: the step that the session shows has it
  step = step_of(s, json_field(call, "toolCallId"))
  tool = step === nothing ? acp_tool(call) : step.tool
  # The agent's Julia code runs in Ladder without this question: the sandbox asks you before a step of it that could harm
  code_tool(tool) && return acp_choose!(s, AgentWants(input=(id, json_field(params, "options"))), "allow_once")
  input = acp_input(json_field(call, "rawInput"))
  # Nor does reading a picture that `look()` saved, or the file that says what a page can show: each is in a folder of Ladder's and not in the session's.
  # In "Never ask", nothing asks you.
  (s.mode == "never" || tool == "Read" && (a_look(json_field(input, "file_path")) || of_skill(json_field(input, "file_path")))) && return acp_choose!(s, AgentWants(input=(id, json_field(params, "options"))), "allow_once")
  command = json_field(input, "command")
  push!(s.items, AgentWants(id=id isa String ? id : sprint(write_json, id), tool=tool, input=(id, json_field(params, "options")),
                            words=lowercasefirst(tool_words(tool, input)), detail=tool == "Bash" && command isa String ? command : ""))
  s
end

"""
Answer the request of the agent of the session `s` that `it` shows, with
the answer of the kind `kind` that the request offers, like allow_once, or
else one like it, such as allow_always. With neither, it's cancelled.
"""
acp_choose!(s::AgentSession, it::AgentWants, kind) = begin
  it.input isa Tuple || return s
  id, options = it.input
  options isa AbstractVector || (options = Any[])
  like = first(split(kind, '_')) * "_"
  k = something(findfirst(o -> json_field(o, "kind") == kind, options),
                findfirst(o -> (x = json_field(o, "kind"); x isa String && startswith(x, like)), options), Some(nothing))
  outcome = k === nothing ? Dict("outcome" => "cancelled") : Dict("outcome" => "selected", "optionId" => json_field(options[k], "optionId"))
  acp_reply!(s, id, Dict("outcome" => outcome))
  s
end

# --- the code that an agent runs --------------------------------------------------------
#
# An agent whose program stays for the session has a tool called `julia`,
# which runs Julia code inside Ladder: see repl.jl. In that code `shown` is
# the thing that the window shows, and the thing itself says what it is and
# gives the functions that change it: see for_agents.jl. So an agent can work
# with a kind of thing that it has never seen, like a SolidCraft design, and
# you watch the thing change.
#
# The first time that a kind of thing shows in a session, what it says of
# itself goes to the agent with your words, between <ladder-guide> tags. What
# it shows now goes with each thing that you say, in the <ladder> block.
#
# The code runs in the sandbox, in a thread of its own. Before a step that
# could harm, the pane asks you, with Allow and Refuse, as it does for a
# command of the shell. The code waits for your answer.

"The drawing block (`SketchView` or `CanvasView`) that the user last interacted with in this window"
@def mutable struct ActiveDrawing
  last::Any = nothing
  path::String = ""
end

drawing_active!(e::Editor, v) = begin
  st = state_of(e, ActiveDrawing)
  st.last = v
  st.path = e.buf.path
  nothing
end

_has_offer(x) = x !== nothing && (!isempty(Offer.about(x)) || !isempty(Offer.tools(x)))

"""
What the block `node` of a page gives an agent to work with: the block itself,
or what a `view` block shows of its file, like the board of a circuit file. It's
nothing when neither has anything for an agent.
"""
offered(node) = begin
  _has_offer(node) && return node
  inside = node isa ViewBlock ? shown_embed(node) : nothing
  _has_offer(inside) ? inside : nothing
end

"Each block of the page of `e` that has something for an agent, with the thing that it gives: see `offered`"
offering_blocks(e) = begin
  found = Tuple{Any,Any}[]
  for (key, node) in e.nodes
    key isa Tuple && length(key) == 4 && key[1] == :block && key[3] == e.buf.path || continue
    thing = offered(node)
    thing === nothing || push!(found, (node, thing))
  end
  found
end

_block_on_page(e, v) = any(((_, thing),) -> thing === v, offering_blocks(e))

"""
The active offered block view on the current Markdown page of `e`, or nothing.
Prefers: (1) fullscreen block, (2) focused block, (3) last interacted block,
(4) block enclosing the caret, or (5) the sole offered block on the page, when
no `view` block of the page shows a file with functions. A page with both is
a page of parts, so that an agent reaches each.
"""
active_block(e) = begin
  e.buf.view == :markdown || return nothing
  fb = full_block(e)
  _has_offer(fb) && return fb
  w = window_of(e)
  if w !== nothing && w.focus !== nothing
    node = w.focus
    for _ in 1:8
      node === nothing && break
      if hasproperty(node, :of) && _has_offer(node.of) && _block_on_page(e, node.of)
        return node.of
      end
      _has_offer(node) && _block_on_page(e, node) && return node
      node = hasproperty(node, :parent) ? getproperty(node, :parent) : nothing
    end
  end
  st = state_of(e, ActiveDrawing)
  st.path == e.buf.path && _has_offer(st.last) && _block_on_page(e, st.last) && return st.last
  found = offering_blocks(e)
  caret_line = e.buf.caret[1]
  for (block, thing) in found
    hasproperty(block, :first) && hasproperty(block, :last) && block.first > 0 && block.first <= caret_line <= block.last && return thing
  end
  length(found) == 1 && isempty(shown_files(e)) ? found[1][2] : nothing
end

"What each block of the page of `e` gives an agent, with the line that the block starts on, or 0 when it doesn't say"
offered_blocks(e) = Tuple{Int,Any}[(hasproperty(block, :first) && block.first isa Integer ? Int(block.first) : 0, thing) for (block, thing) in offering_blocks(e)]

"""
The thing that an agent works with for the file that a `view` block of `e`
names as `name`, when Ladder makes one with no window: see `Offer.part`. It's
nothing for any other file, and for an address of the web.
"""
file_part(e, name::AbstractString) = begin
  (has_scheme(name) || isempty(splitext(name)[2])) && return nothing
  try Base.invokelatest(Offer.part, FS.File(abspath(docdir(e), expanduser(name)))) catch; nothing end
end

"""
The thing of each file that a `view` block of the page of `e` shows, when
Ladder has functions for a file of its kind, like a SolidCraft design: see
`Offer.part`. Each comes with the line of its block. The file need not be
there yet, so an agent can name a new one in a block and then make it.
"""
shown_files(e) = begin
  b = e.buf
  found = Tuple{Int,Any}[]
  (b.view == :markdown && !isempty(b.path) && !in_browser(b.path)) || return found
  ks = kinds(b)
  for i in eachindex(ks)
    (ks[i].kind == Kind.fence && ks[i].level == 0 && lowercase(ks[i].lang) == "view") || continue
    # The block's first line with words names what it shows
    j = i + 1
    while j <= length(ks) && ks[j].kind != Kind.fence && isempty(strip(b.lines[j])); j += 1 end
    (j <= length(ks) && ks[j].kind != Kind.fence) || continue
    thing = file_part(e, strip(b.lines[j]))
    thing === nothing || any(f -> f[2] === thing, found) || push!(found, (i, thing))
  end
  found
end

"""
The parts of the page of `e` that have functions for an agent, in the page's
order: each block that offers some, and the thing of each file that a `view`
block shows.
"""
page_parts(e) = Any[x for (_, x) in sort!(vcat(offered_blocks(e), shown_files(e)), by=first)]

# A costly block, like a board, sleeps behind a picture of itself when its page
# opens again: see blocks/sleep.jl. It has no view then, so it has no functions
# for an agent. An agent's code that asks for `shown` uses the page's parts, as
# a click of yours does, so it wakes them and waits for them. A design in a
# `view` block stays asleep: an agent works on it with no window.

"Seconds that an agent's code waits for a block of its page that woke, from when it woke. Then the code runs, and the block says itself that it isn't ready."
const WAKE_MOST = Ref(30.0)

"True when the block that sleeps in `s` has functions for an agent once it's awake"
wakes_for_agent(e, s::Sleeper) = begin
  T = get(BLOCKS, s.lang, nothing)
  T === ViewBlock && return file_part(e, view_named(s.note.lines)) === nothing
  T isa Type && Base.invokelatest(which, Offer.tools, Tuple{T}) !== which(Offer.tools, Tuple{Any})
end

"The blocks of the page of `e` that sleep, or that wake and aren't ready yet, and that have functions for an agent, each with its line"
agent_sleepers(e) = begin
  found = Tuple{Int,Sleeper}[]
  e.buf.view == :markdown || return found
  for (key, s) in e.nodes
    key isa Tuple && length(key) == 4 && key[1] === :asleep && key[3] == e.buf.path || continue
    s isa Sleeper && s.answers && wakes_for_agent(e, s) || continue
    span = block_lines(e.buf, s.lang, s.n)
    push!(found, (span === nothing ? 0 : span[1], s))
  end
  sort!(found, by=first)
end

"What a message to the agent says of the parts of the page of `e` that sleep, or \"\" when none does"
asleep_told(e) = begin
  asleep = filter(((_, s),) -> s.wake == :none, agent_sleepers(e))
  isempty(asleep) && return ""
  "These parts of the page have functions through the julia tool. They show a saved picture until someone uses them, and `guide(shown)` starts them and lists their functions:\n" *
    join(("- line $line: $(s.lang == VIEW_BLOCK ? view_named(s.note.lines) : "a `$(s.lang)` block")" for (line, s) in asleep), "\n")
end

"""
Wake the parts of the page that `find` gives, before an agent's code that uses
them runs, and wait until they're ready. The user can go to another tab
meanwhile, so each turn asks `find` for the page again.
"""
wake_parts!(find) = begin
  while true
    e = on_main() do
      e = find()
      e === nothing && return nothing
      waits = false
      for (_, s) in agent_sleepers(e)
        s.wake == :none && wake!(s, :agent)
        waits |= time() - s.woke < WAKE_MOST[]
      end
      waits ? e : nothing
    end
    e === nothing && return nothing
    wait_for_frame!(e)
    sleep(0.03)
  end
end

"""
The thing that the page of `e` shows, for an agent: an active offered block
(like a fullscreen or focused `SketchView` / `CanvasView`), or what `page_view`
gives for the page's file or folder, or else the file's or the folder's object.
A page of text with other parts that have functions, like a 3D design in a
`view` block, is an `Offer.Page` of those parts. It's nothing for a plain page
of text, which an agent changes in its file.
"""
agent_shown(e) = begin
  b = active_block(e)
  b === nothing || return b
  if e.buf.view == :markdown
    parts = page_parts(e)
    isempty(parts) || return Offer.Page(e.buf.path, parts)
  end
  html_shown(e) && return html_part(e)
  o = page_object(e)
  o === nothing && return nothing
  v = page_view(e, o)
  v === nothing ? o : v
end

"The Julia code of the session `s`, made when it's first asked for"
repl!(s::AgentSession) = begin
  s.repl === nothing || return s.repl
  s.repl = Repls.Repl(s.agent, s.dir; ask=(action, code) -> code_asks!(s, action, code))
end

Offer.WAKE_MAIN[] = () -> (MiniFB.looping[] && MiniFB.wake!(); nothing)
Offer.LOOKS[] = () -> agent_looks()

"""
Tie the session `s` to the tab of its pane `p`. In the agent's Julia code,
`shown` is what the page of that tab shows, and `look()` is a picture of that
page, whatever tab the window shows: see window/page_behind.jl. A session's
file shows only the talk, so its agent has nothing as `shown`.
"""
beside!(s::AgentSession, p) = works_on!(s, () -> tab_editor(p), e -> on_page(p) ? nothing : agent_shown(e))

"""
Give the Julia code of the session `s` the page of the editor that `find`
gives each time it's asked, or no page when `find` gives nothing. `shows`
gives the thing that such an editor's page shows.
"""
works_on!(s::AgentSession, find, shows=agent_shown) = begin
  r = repl!(s)
  r.ready = () -> begin
    page_ready(find)
    # `shown` is the only way to the page's parts, so code without it wakes nothing
    occursin(r"\bshown\b", r.code) && wake_parts!(find)
    nothing
  end
  r.shown = () -> (e = find(); e === nothing ? nothing : shows(e))
  r.look = (place=nothing, down=0) -> place === nothing ? page_picture(find) : part_picture(find, place, down)
  s
end

"The folder of the pictures that `look()` saves for agents. A test names one of its own."
const AGENT_LOOKS = Ref("")
agent_looks() = isempty(AGENT_LOOKS[]) ? joinpath(caches_dir(), "Agent looks") : AGENT_LOOKS[]

"True when `path` is a file in the folder of the pictures that `look()` saves"
a_look(path) = path isa AbstractString && startswith(normpath(path), joinpath(normpath(agent_looks()), ""))

const LOOK_MOST = 1568                   # px: the longer side of a picture that an agent takes whole

# Callers of `look()` from another thread or an @async task wait here for the window's next
# frame to run on thread 1's main task (where JavaScriptCore can run for HTML pages).
const LOOK_WAITERS = IdDict{Any, Vector{Tuple{Channel{Symbol}, Ref{Symbol}}}}()
const LOOK_LOCK = ReentrantLock()
const PAINTING_PICTURE = Ref(false)

"A picture of its page that an agent's code waits for, from a place of its own: see \"an agent's own view of its page\""
struct PartLook
  place::Union{Int,String}   # a line of the page's file, or words that a line of it has
  down::Float64              # how many pixels under the top of that line's part the picture starts
  box::Channel{Any}          # what the frame gives: a `PartSeen`, an error for a place that the page hasn't got, or why no frame made it
end

"The pictures that agents wait for, by the editor that has the page. `LOOK_LOCK` guards it."
const PART_LOOKS = IdDict{Any,Vector{PartLook}}()

"Note that a new frame of `e` is starting on the main task, so any waiting `look()` takes this frame"
look_starting!(e) = begin
  @lock LOOK_LOCK begin
    list = get(LOOK_WAITERS, e, nothing)
    list === nothing || for (_, state) in list
      state[] == :waiting && (state[] = :drawing)
    end
  end
  nothing
end

"Wake any `look()` waiting on `e` once its fresh frame has finished drawing"
look_drawn!(e) = begin
  PAINTING_PICTURE[] && return nothing
  ready = Channel{Symbol}[]
  @lock LOOK_LOCK begin
    list = get(LOOK_WAITERS, e, nothing)
    if list !== nothing
      keep = Tuple{Channel{Symbol}, Ref{Symbol}}[]
      for entry in list
        entry[2][] == :drawing ? push!(ready, entry[1]) : push!(keep, entry)
      end
      isempty(keep) ? delete!(LOOK_WAITERS, e) : (LOOK_WAITERS[e] = keep)
    end
  end
  for ch in ready
    isready(ch) || put!(ch, :drawn)
  end
  nothing
end

"True while a `look()` waits for a frame of `e`"
look_waits(e) = @lock LOOK_LOCK haskey(LOOK_WAITERS, e) || haskey(PART_LOOKS, e)

"Wake any `look()` waiting on `e` when its window closes, or with `why` as :moved, when its page goes back to the window that it was behind"
close_looks!(e, why::Symbol=:closed) = begin
  ready = Channel[]
  @lock LOOK_LOCK begin
    list = pop!(LOOK_WAITERS, e, nothing)
    list === nothing || for (ch, _) in list
      push!(ready, ch)
    end
    foreach(l -> push!(ready, l.box), pop!(PART_LOOKS, e, PartLook[]))
  end
  for ch in ready
    isready(ch) || put!(ch, why)
  end
  nothing
end

"Paint what the window `w` last laid out: its app, its popups and its tool's marks"
paint_window(ctx, size, w) = begin
  s = scene(w)
  s === nothing && return
  PAINTING_PICTURE[] = true
  try
    draw(ctx, size, s)
    t = window_tool(w)
    t === nothing || draw_tool_under(ctx, w, t, s)
    for popup in popups(w)
      popup.scene === nothing || draw(ctx, popup.scene.size, popup.scene)
    end
    t === nothing || draw_tool(ctx, w, t, s)
  finally
    PAINTING_PICTURE[] = false
  end
end

"""
The name of the file that keeps the picture of the window `w` for an agent.
Each window has one. A page behind a window gets a new window each time that
it goes there, so its file has the name of the window that it's behind, and
its own path.
"""
picture_name(w) = begin
  of = w.ui isa Editor ? behind_of(w.ui) : nothing
  of === nothing ? "window-$(objectid(w) % 100000).png" : "window-$(objectid(window_of(of)) % 100000)-$(hash(w.ui.buf.path) % 100000).png"
end

"Save what the window `w` last laid out as a PNG for an agent, and give the file's path"
paint_window_png(w) = begin
  path = joinpath(mkpath(agent_looks()), picture_name(w))
  k = min(2.0, LOOK_MOST / max(num(w.size[1]), num(w.size[2]), 1))
  save_png(path, w.size; scale=(k, k)) do ctx, size
    paint_window(ctx, size, w)
  end
  path
end

"""
Wait for the next frame of the window of `e` to run on thread 1's main task
(where JavaScriptCore may run for HTML pages), and give the window's root
editor. If `before` is given, it runs on the main thread right before the frame
is requested. On thread 1's main task, runs `before` and `frame(w)` directly.

A page behind a window has no frames of its own: the window draws it in its
own next frame, so that window is asked for one. When the page goes back to
its window meanwhile, this waits for that window's next frame instead.
"""
wait_for_frame!(e; before=nothing) = begin
  if Threads.threadid() == 1 && JSC.athome()
    w = window_of(e)
    w === nothing && error("The session's window is closed.")
    before === nothing || before(w)
    frame(w)
    return w.ui
  end
  ch = Channel{Symbol}(1)
  of = nothing   # the editor of the window that the page is behind, noted now, as the page lets go of it when it goes back
  root = on_main() do
    w = window_of(e)
    (w === nothing || w.ui isa Editor && haskey(w.ui.nodes, :closed)) && return nothing
    r = w.ui
    before === nothing || before(w)
    @lock LOOK_LOCK push!(get!(() -> Tuple{Channel{Symbol}, Ref{Symbol}}[], LOOK_WAITERS, r), (ch, Ref(:waiting)))
    stale!(w)
    redraw_in!(r, 0)
    r isa Editor && (of = behind_of(r))
    if of !== nothing && window_of(of) !== nothing
      stale!(window_of(of))
      redraw_in!(of, 0)
    end
    r
  end
  root === nothing && error("The session's window is closed.")
  Offer.wake_main!()
  said = try
    take!(ch)
  finally
    @lock LOOK_LOCK begin
      list = get(LOOK_WAITERS, root, nothing)
      if list !== nothing
        filter!(entry -> entry[1] !== ch, list)
        isempty(list) && delete!(LOOK_WAITERS, root)
      end
    end
  end
  said == :closed && error("The session's window is closed.")
  said == :moved && return wait_for_frame!(something(of, e); before)
  root
end

const SETTLE_MOST = 1.5   # seconds that a picture of a page behind a window waits for the page to stop changing

"""
Draw the page of `h`, which is behind a window, until it stops changing, and
give the editor that has the page then. The page of a tab that shows is drawn
as it changes, so its sums have run and its pictures have come before an agent looks. A
page behind draws only when it's asked to. So this draws it again while a sum
of it runs, or while it asks for another frame, for no more than `SETTLE_MOST` seconds.
It draws at least two frames, as some parts know their place only from the frame before,
like a design's toolbar, which leaves room for the top bar's buttons.
"""
# Not `settle_page!`: host.jl exports that name, for a page's run of its sums, and its method for an Editor took every call
settle_behind!(h) = begin
  from, frames = time(), 0
  while true
    version = on_main(() -> h.buf.version)
    root = wait_for_frame!(h)
    root === h || return root
    frames += 1
    again = on_main() do
      w = window_of(h)
      w !== nothing && (h.buf.version != version || calcs_run(h) || 0 < w.wake <= 0.3)
    end
    frames < 2 || again && time() - from < SETTLE_MOST || return root
    sleep(0.03)
  end
end

"""
Before a piece of an agent's code runs: bring the page that `find` gives up to
date, when it's behind a window. The agent can have changed its file since its
last frame, and `shown` is made from the blocks that the page has then.
"""
page_ready(find) = begin
  h = on_main(find)
  (h === nothing || behind_of(h) === nothing) && return nothing
  drawn, version = on_main(() -> (state_of(h, Behind).drawn, h.buf.version))
  root = wait_for_frame!(h)
  root === h && (drawn == 0 || on_main(() -> h.buf.version) != version) && settle_behind!(h)
  nothing
end

"""
Save a picture of the page of the editor that `find` gives, for an agent to
read, and give the PNG file's path. You can go to another tab while this waits
for a frame. Then it asks `find` again, so the picture is always of the page
that the agent works on.
"""
page_picture(find) = begin
  for _ in 1:8
    e = on_main(find)
    e === nothing && error("The page of this session doesn't show now, so there's nothing to take a picture of.")
    root = behind_of(e) === nothing ? wait_for_frame!(e) : settle_behind!(e)
    path = on_main() do
      find() === root || return nothing
      w = window_of(root)
      w === nothing && error("The session's window is closed.")
      paint_window_png(w)
    end
    path === nothing || return path
  end
  error("The window went from tab to tab while the picture was taken. Try again.")
end

"""
Save a picture of the window of `e` as it is now, for an agent to read, and
give the PNG file's path. The picture has no more pixels than an agent takes
whole. Each window keeps one picture, so the folder doesn't fill.

From another thread or an `@async` task, this waits for the window's next frame
to run on the main task — where JavaScriptCore may run for HTML pages — and
then paints that frame's laid-out scene to PNG without calling `frame` off the
main task.
"""
window_picture(e) = begin
  root = wait_for_frame!(e)
  on_main() do
    w = window_of(root)
    w === nothing && error("The session's window is closed.")
    paint_window_png(w)
  end
end

# --- an agent's own view of its page ---
#
# `look()` is a picture of the window, with the page where you have it. An
# agent that wrote a long page must see all of it, and it must not scroll the
# page under you. So `look(place)` is a picture of the page alone, from a
# place that the agent names:
#
#     look(120)                    # from line 120 of the page's file down
#     look("The side connector")   # from the first heading that has these words
#     look(120, down=800)          # 800 px further down, for a part that's taller than one picture
#
# The window makes the picture inside its next frame, before it builds the
# page for you (`part_looks!`). There the page is built once more at the
# agent's place, laid out in a box as big as the page's room, and painted to a
# file. Then the page's scroll is yours again, and the frame builds the page
# for you as it always does. So what the page notes of the lines that it shows
# is of your view when the frame ends, and nothing on the screen moves.
#
# A part that the window never showed can still load when it's first built, as
# a diagram or a picture does. So the agent's thread asks for the picture
# again until the page asks for no more frames, as it does for a page behind a
# window: see `settle_behind!`.

"What a frame gives for a `PartLook`: the picture's file, what it shows of the page, and whether the page asked for another frame soon"
struct PartSeen
  path::String
  from::Int       # the first line of the part at the top of the picture
  to::Int         # the last line of the last part that shows whole, or of the part at the top when that one is cut
  lines::Int      # how many lines the page has
  cut::Float64    # how far down the part at the top the picture ends, in px, when that part goes on under the picture. Else 0.
  again::Bool
end

const NOT_LINES = "This page isn't lines of text, so it has no place to look from. `look()` gives a picture of it."

"The line of the page of `e` that `place` names, or an error that says why the page has no such line"
place_line(e, place::Int) = 1 <= place <= length(e.buf.lines) ? place : ErrorException("The page has $(length(e.buf.lines)) lines, so it has no line $place.")
place_line(e, words::String) = begin
  ks, want = kinds(e.buf), lowercase(words)
  has(i) = occursin(want, lowercase(e.buf.lines[i]))
  i = findfirst(i -> ks[i].kind == Kind.heading && has(i), eachindex(e.buf.lines))
  i === nothing && (i = findfirst(has, eachindex(e.buf.lines)))
  i === nothing ? ErrorException("No line of the page has the words \"$words\".") : i
end

"""
Paint the page of `e` from the place of `l` down, as big as `room`, and give
a `PartSeen`, or an error for a place that the page hasn't got. `top` is the
room over the page's first line. The page's scroll, and what the page notes
of the lines that it shows, are afterwards as they were. Call it in a frame of
the window of `e`, before the frame builds the page.
"""
paint_part(e, l::PartLook, room, top) = begin
  (e.buf.view == :file || isempty(e.layout)) && return ErrorException(NOT_LINES)
  line = place_line(e, l.place)
  line isa Exception && return line
  w = window_of(e)
  wide, high = room
  s = e.scroll
  was = (s.offset, s.content_height, s.viewport, e.shown, e.spill, e.origin)
  asked = pop!(_soon, objectid(w), nothing)   # what the frame's own parts asked, apart from what the page asks at the agent's place
  it = item(e, line)
  s.offset, s.viewport = max(0px, it.top + l.down * px), -1px
  try
    laid = describe(Box(width(wide), height(high), Alignment.Start, background(colours.bg), node!(Page, e, :page)), (wide, high))
    s.viewport < 0px && return ErrorException(NOT_LINES)   # the page laid out something that doesn't scroll
    from = s.offset - top                                  # how far down the page's text the picture starts and ends
    to = from + high
    path = joinpath(mkpath(agent_looks()), "part-" * picture_name(w))
    k = min(2.0, LOOK_MOST / max(num(wide), num(high), 1))
    PAINTING_PICTURE[] = true
    save_png((ctx, size) -> draw(ctx, size, laid), path, (wide, high); scale=(k, k))
    cut = it.top + it.tall > to
    last = findlast(o -> o.top >= it.top && o.top + o.tall <= to, e.layout)
    soon = get(_soon, objectid(w), nothing)
    PartSeen(path, it.first, cut || last === nothing ? it.last : e.layout[last].last, length(e.buf.lines), cut ? num(to - it.top) : 0.0,
             calcs_run(e) || (soon !== nothing && soon <= 0.3))
  finally
    PAINTING_PICTURE[] = false
    s.offset, s.content_height, s.viewport, e.shown, e.spill, e.origin = was
    asked === nothing || (_soon[objectid(w)] = min(asked, get(_soon, objectid(w), Inf)))
  end
end

"""
In a frame of the window of `e`, before the page is built: make each picture
of the page that an agent waits for from a place of its own. `room()` gives
how big the page's room is, and `top()` the room over the page's first line.
"""
part_looks!(e, room, top) = begin
  asked = @lock LOOK_LOCK pop!(PART_LOOKS, e, nothing)
  asked === nothing && return nothing
  for l in asked
    # An agent's thread waits for each of them, so each gets an answer, also when the page can't be drawn
    try
      put!(l.box, paint_part(e, l, room(), top()))
    finally
      isready(l.box) || put!(l.box, :failed)
    end
  end
  redraw_in!(e, 0)   # one more frame, in which what reads the last frame's places reads those of your view
  nothing
end

"""
Ask the window of `e` for a picture of its page from `place` down, wait for
the frame that makes it, and give its `PartSeen`. It gives :moved when the
page went back to its window, or behind it, before a frame came.
"""
part_pass(e, place, down) = begin
  l = PartLook(place, down, Channel{Any}(1))
  wants!() = @lock LOOK_LOCK push!(get!(() -> PartLook[], PART_LOOKS, e), l)
  if Threads.threadid() == 1 && JSC.athome()
    w = window_of(e)
    w === nothing && error("The session's window is closed.")
    wants!()
    frame(w)
  else
    open = on_main() do
      w = window_of(e)
      (w === nothing || haskey(e.nodes, :closed)) && return false
      wants!()
      stale!(w)
      redraw_in!(e, 0)
      # A page behind a window has no frames of its own: the window draws it in its own next frame
      of = behind_of(e)
      if of !== nothing && window_of(of) !== nothing
        stale!(window_of(of))
        redraw_in!(of, 0)
      end
      true
    end
    open || error("The session's window is closed.")
    Offer.wake_main!()
  end
  seen = try
    Threads.threadid() == 1 && JSC.athome() && !isready(l.box) ? :failed : take!(l.box)
  finally
    @lock LOOK_LOCK begin
      list = get(PART_LOOKS, e, nothing)
      list === nothing || (filter!(o -> o !== l, list); isempty(list) && delete!(PART_LOOKS, e))
    end
  end
  seen === :closed && error("The session's window is closed.")
  seen === :failed && error("Ladder couldn't draw the page for the picture.")
  seen isa Exception && throw(seen)
  seen
end

"What an agent is told of the picture `seen`: the lines that it shows, and how to see what comes after them"
seen_words(seen::PartSeen, place, down) = begin
  span = seen.from == seen.to ? "line $(seen.from)" : "lines $(seen.from) to $(seen.to)"
  seen.cut > 0 && return "The part at $span is taller than the picture, which shows it from $(round(Int, down)) px down to $(round(Int, seen.cut)) px down. `look($(seen.from), down=$(round(Int, seen.cut - 60)))` shows more of it."
  seen.to >= seen.lines && return "The picture shows $span of the page's file, down to the page's end."
  "The picture shows $span of the $(seen.lines) lines of the page's file. `look($(seen.to + 1))` shows what comes next."
end

"""
Save a picture of the page of the editor that `find` gives, from `place`
down, for an agent to read, and give the PNG file's path. `place` is a line
of the page's file, or words that a heading or a line of it has. `down` starts
the picture that many pixels further down. The picture is of the page alone,
as wide as you see it, and your view of the page stays where it is. It says
to the agent which lines the picture shows.
"""
part_picture(find, place, down=0) = begin
  place = place isa Integer ? Int(place) : String(place)
  from, passes, moves = time(), 0, 0
  while true
    e = on_main(find)
    e === nothing && error("The page of this session doesn't show now, so there's nothing to take a picture of.")
    seen = part_pass(e, place, Float64(down))
    if seen === :moved
      (moves += 1) > 8 && error("The window went from tab to tab while the picture was taken. Try again.")
      continue
    end
    passes += 1
    # At least two, as some parts know their place only from the frame before
    if passes >= 2 && !(seen.again && time() - from < SETTLE_MOST)
      Offer.sayln(seen_words(seen, place, down))
      return seen.path
    end
    sleep(0.03)
  end
end

"""
The sandbox stopped the code `code` of the agent of the session `s` before
the action `action`. The pane asks you, and this waits for your answer on
the code's thread: true when you allow it. In "Never ask", it's allowed. A turn that ends, or that you
stop, answers no.
"""
code_asks!(s::AgentSession, action, code) = begin
  s.mode == "never" && return true   # in "Never ask", nothing asks you
  box = Channel{Bool}(1)
  on_main() do
    push!(s.items, AgentWants(id="ladder-code-$(length(s.items))", tool="Julia", words="$(action.words), with this Julia code", detail=String(code), input=box))
    s.version += 1
  end
  take!(box)
end

"Answer no to each thing that the code of the session `s` waits to be allowed, when nothing will answer it any more"
release_code!(s::AgentSession) = begin
  for it in s.items
    it isa AgentWants && it.answer == :none && it.input isa Channel && !isready(it.input) && put!(it.input, false)
  end
  s
end

"What Claude Code is given to reach the tool of the session `s`: its tool servers, as JSON"
code_config(s::AgentSession) = begin
  program, given = Repls.command(repl!(s))
  sprint(write_json, Dict("mcpServers" => Dict("ladder" => Dict("command" => program, "args" => given))))
end

"The tool servers that an ACP program is given for the session `s`"
code_servers(s::AgentSession) = begin
  program, given = Repls.command(repl!(s))
  Any[Dict("name" => "ladder", "command" => program, "args" => given, "env" => Any[])]
end

"What a step that runs the Julia code `code` in Ladder shows as: the code's first line"
code_step(code) = begin
  lines = code isa String ? filter(!isempty, strip.(split(code, '\n'))) : []
  isempty(lines) ? "Running Julia code" : "Running $(first(lines))"
end

"True when `name` is how an agent's program names the tool that runs Julia code in Ladder"
code_tool(name) = name isa AbstractString && occursin(r"ladder.*julia"i, name)

"""
What the thing that the page of `e` shows says of itself, for the agent of
the session `s`, the first time that a thing of its kind shows in the
session: what it is and the functions that change it, between
<ladder-guide> tags. After that, and for a page of text, it's "".
"""
guide_once!(s::AgentSession, e) = begin
  s.repl === nothing && return ""
  x = agent_shown(e)
  x === nothing && return ""
  # A page says what its parts are when it has a kind of part that the agent wasn't told of
  kind = x isa Offer.Page ? Set{Any}(map(typeof, x.parts)) : typeof(x)
  told = x isa Offer.Page ? any(k -> k isa Set && issubset(kind, k), s.repl.guided) : kind in s.repl.guided
  told && return ""
  (isempty(Offer.about(x)) && isempty(Offer.tools(x))) && return ""
  push!(s.repl.guided, kind)
  "<ladder-guide>\n$(Offer.guide(x))\n</ladder-guide>"
end

"What every session whose agent has the tool is told of it"
const BRIEF_CODE = "You have a tool named julia, from the tool server named ladder, which runs Julia code inside Ladder, in a module that is yours for this session: a name that you give a value keeps it, so hold a long result by a name and look only at the part that you need. `look()` saves a picture of the page that this conversation is about and gives the PNG file's path, which you can read to see what the user sees there. The code runs in a sandbox, and Ladder asks the user before a step that could harm, like changing a file. Do your sums with this tool, and not with another language in a shell. When you write a number in a page or in your answer, and a computation uses it or gives it, make it a real number and not text: a `Number` that the page's code holds by a name, so that each sum that uses it follows it. Which part of the page holds it is yours to choose. A number that no computation uses can be text."

"What a session beside a page is told of the thing that the page shows, after `BRIEF_CODE`"
const BRIEF_SHOWN = "In that code, `shown` is the thing that the page that this conversation is about shows now, `guide(shown)` says what it is and lists the functions that read it and change it, and `status(shown)` says what it shows now. The page is a tab of the user's window, and the user can look at another tab while you work. `shown` and `look()` are still of your own page then, and your changes go into it. `look()` shows a page of text where the user has scrolled it. To see another part, give `look` a place: `look(120)` is a picture of the page from line 120 of its file down, and `look(\"words of a heading\")` is one from that heading down. Such a picture is your own view: the user's view of the page stays where it is. Each one says which lines it shows and how to see the next ones, so you can look at all of a page that you wrote. When the page shows something that isn't text, like a 3D design, the <ladder> block says what it shows now, and the first message with a thing of that kind also has a block between <ladder-guide> and </ladder-guide>: what the thing is, and its functions. A page of text can hold such things too, like a 3D design that a `view` block shows: `shown` is then the page, `parts(shown)` gives those parts, and the <ladder> block lists them. Change such a thing with the julia tool, and change its file only when its guide says to: Ladder can hold changes that the file doesn't have, and the user watches the thing change. A file that a `view` block shows and that has no functions here is a file of the project like any other: change it with your own tools, and the page shows the change. The user doesn't need to open it for you."

# --- an agent that works by turns ---
#
# Claude Code's program stays for a whole session, and so do Antigravity's
# and Grok's: see "Antigravity and Grok, which ask you before a step". The
# program of Codex does one thing and ends. So a session with it starts
# its program again for each thing that you say, with the name that the
# agent gave the session, and the agent goes on from where it was. It
# prints lines of JSON while it works, in a form of its own, and Ladder shows
# them as it shows Claude's: words, steps, and the end of the turn. Such an
# agent can't ask you before a step. It runs with the same options as for a
# change that you ask for in the page: it changes files, and what else it may
# do is in the agent's own settings. Each turn's program reaches the tool of
# the session through the session's socket, so the names that the agent's
# Julia code gave values stay from turn to turn: see `code_options`.

"A command that a test puts in the place of an agent that works by turns. It's given the agent's name, the session's name or \"\", and your words."
const TURN_COMMAND = Ref{Any}(nothing)

"The names that other agents give their tools, as Claude Code's names, which `tool_words` and `tool_icon` know"
const TOOL_NAMES = Dict(
  "read_file" => "Read", "read_many_files" => "Read", "write_file" => "Write", "replace" => "Edit", "search_replace" => "Edit", "edit" => "Edit",
  "run_terminal_command" => "Bash", "run_shell_command" => "Bash", "grep" => "Grep", "grep_search" => "Grep", "search_file_content" => "Grep",
  "glob" => "Glob", "list_dir" => "List", "list_directory" => "List", "web_search" => "WebSearch", "google_web_search" => "WebSearch",
  "web_fetch" => "WebFetch", "todo_write" => "TodoWrite", "write_todos" => "TodoWrite", "spawn_subagent" => "Task",
  # Antigravity's
  "view_file" => "Read", "write_to_file" => "Write", "edit_file" => "Edit", "replace_file_content" => "Edit", "multi_replace_file_content" => "Edit",
  "sed_file" => "Edit", "run_command" => "Bash", "find_by_name" => "Glob", "search_web" => "WebSearch", "read_url_content" => "WebFetch",
  "invoke_subagent" => "Task", "browser_subagent" => "Task", "notebook_edit" => "NotebookEdit")

"""
The command for one turn of the session `s`, with `words` for the agent.
After the first turn it names the session, so the agent goes on with it.
Grok takes what Ladder says of itself as rules. The others get that at the
start of the first words: see `turn!`.
"""
turn_command(s::AgentSession, words::AbstractString) = begin
  TURN_COMMAND[] === nothing || return `$(TURN_COMMAND[]) $(s.agent) $(s.id) $words`
  kind_command(agent_kind(s.agent), [turn_options(s); words])
end

"The options of the command for a turn of the session `s`, which your words go after: see `turn_command`"
turn_options(s::AgentSession) = begin
  again = !isempty(s.id)
  model = isempty(s.model) ? String[] : ["-m", s.model]
  ["exec", "--json", "--sandbox", "workspace-write", "--skip-git-repo-check", model..., code_options(s)..., (again ? ["resume", s.id] : String[])...]
end

"How many seconds Codex waits for one call of the tool. Its own wait is a minute, and the code can wait longer than that for your answer."
const CALL_WAIT = 86400

"""
The options that give a turn of Codex the tool of the session `s`: Ladder's
tool server as a setting of Codex for this turn alone, so its settings file
stays as it is. Codex runs the tool without asking, since the sandbox asks
you for what could harm, and a turn has nobody to ask. It waits as long as
Claude Code does for the tool server to answer: see `TOOL_WAIT`.
"""
code_options(s::AgentSession) = begin
  program, given = Repls.command(repl!(s))
  set(key, value) = ["-c", "mcp_servers.ladder.$key=$(sprint(write_json, value))"]
  [set("command", program); set("args", given); set("default_tools_approval_mode", "approve");
   set("startup_timeout_sec", parse(Int, TOOL_WAIT) ÷ 1000); set("tool_timeout_sec", CALL_WAIT)]
end

"""
Start the program of the session `s` for one turn, with `words` for the
agent. A task reads each line that it prints. When the program ends, the
turn has ended, and the next thing that you said meanwhile starts a turn.
"""
turn!(s::AgentSession, words::AbstractString) = begin
  # The agent reads what Ladder says of itself before your words, until its session has a name to go on with
  first_words = isempty(s.id)
  s.asked += 1
  s.stopped = false
  process = try
    out, err = Pipe(), Pipe()
    command = turn_command(s, first_words ? "<ladder-brief>\n$(session_brief(s))\n</ladder-brief>\n\n$words" : words)
    process = ends_with_ladder!(run(pipeline(Cmd(command; dir=s.dir), stdin=devnull, stdout=out, stderr=err), wait=false))
    close(out.in)
    close(err.in)
    wrong = @async read(err, String)
    @async begin
      for line in eachline(out)
        try
          turn_line!(s, line)
        catch err
          note!(s, "Ladder couldn't read a line that $(s.agent) printed: $(sprint(showerror, err))", true)
        end
      end
      said = try fetch(wrong) catch; "" end
      wait(process)
      # A turn that Ladder started since has the session now
      s.process === process && turn_ended!(s, said)
    end
    process
  catch err
    empty!(s.queue)
    s.busy = false
    note!(s, err isa ErrorException ? err.msg : "Ladder couldn't start $(s.agent): $(sprint(showerror, err))", true)
    return s
  end
  s.process, s.to, s.closing = process, nothing, false
  s
end

"The line of `wrong`, which a program wrote of what went wrong, that says the most: the first that names an error, or the last"
fault_line(wrong) = begin
  lines = filter(!isempty, strip.(split(wrong, '\n')))
  isempty(lines) && return ""
  k = findfirst(l -> occursin(r"^\S*error"i, l), lines)
  String(lines[something(k, length(lines))])
end

"The program of a turn of the session `s` has ended, and `wrong` is what it wrote of what went wrong"
turn_ended!(s::AgentSession, wrong) = begin
  settle!(s)
  s.repl === nothing || Repls.hang_up!(s.repl)   # the program that reached the code has gone
  if s.closing
    empty!(s.queue)
  elseif s.stopped
    note!(s, "You stopped $(s.agent).")
  elseif !success(s.process)
    said = fault_line(wrong)
    empty!(s.queue)
    # An agent that said what went wrong in its last line has it in the session already
    told = !isempty(s.items) && last(s.items) isa SessionNote && last(s.items).bad
    told || note!(s, isempty(said) ? "$(s.agent) stopped before it had done." : "$(s.agent) stopped: $said", true)
  end
  s.stopped = false
  isempty(s.queue) || (turn!(s, popfirst!(s.queue)); s.busy = running(s))
  s.version += 1
  s
end

"More of the words that the agent of the session `s` is saying now"
more_words!(s::AgentSession, text::AbstractString) = begin
  reply = open_reply(s)
  reply === nothing && (reply = AgentReply(); push!(s.items, reply))
  reply.text *= text
  reply.n += 1
  s
end

"The words that the agent of the session `s` was saying are whole: a step comes after them"
end_words!(s::AgentSession) = (reply = open_reply(s); reply === nothing || (reply.whole = true; reply.n += 1); s)

"A step of the agent of the session `s` with the tool `name`, as the agent calls it, on `input`. `id` is the step's name."
tool_step!(s::AgentSession, id, name, input) = begin
  (id isa String && name isa String) || return nothing
  end_words!(s)
  tool = get(TOOL_NAMES, name, name)
  id = turn_step(s, id)
  step = step_of(s, id)
  step === nothing && (step = AgentStep(id=id, tool=tool); push!(s.items, step))
  step.words = tool_words(tool, input)
  step
end

"The step `id` of the session `s` has ended, well or not"
step_ended!(s::AgentSession, id, well::Bool) = (step = id isa String ? step_of(s, turn_step(s, id)) : nothing; step === nothing || (step.state = well ? :done : :failed); s)

"The name of the step that the agent calls `id` in this turn of the session `s`. Codex starts its names again in each turn, so the turn's number goes before."
turn_step(s::AgentSession, id::AbstractString) = "$(s.asked)/$id"

"""
Take a line that the program of a turn of the session `s` printed: JSON with
a `type`, in the form of the session's agent. A notice before the JSON on a
line is left out.
"""
turn_line!(s::AgentSession, line::AbstractString) = begin
  at = findfirst('{', line)
  at === nothing && return s
  o = agent_json(SubString(line, at))
  o === nothing && return s
  kind = json_field(o, "type")
  kind isa String || return s
  codex_line!(s, o, kind)
  s.version += 1
  s
end

"What the line `o` says went wrong, or `other`"
fault_words(o, other) = begin
  for key in ("message", "error", "data")
    v = json_field(o, key)
    v isa String && !isempty(v) && return v
    m = json_field(v, "message")
    m isa String && !isempty(m) && return m
  end
  other
end

"""
What a tool of Antigravity was given, by the names that Claude Code gives
them, which `tool_words` knows: Path is file_path, CommandLine is command.
The others are in small letters.
"""
antigravity_input(input) = input isa JSONObject ?
  JSONObject([get(ANTIGRAVITY_KEYS, k, lowercase(k)) for k in input.keys], copy(input.values)) : input

const ANTIGRAVITY_KEYS = Dict("Path" => "file_path", "AbsolutePath" => "file_path", "TargetFile" => "file_path", "DirectoryPath" => "path",
                              "SearchPath" => "path", "SearchDirectory" => "path", "CommandLine" => "command", "Url" => "url")

"The first line of `words`, as an error that goes on to list what it could be has it"
opening_line(words::AbstractString) = String(strip(first(split(strip(words), '\n'))))

# Codex prints `thread.started` with the session's name, an `item` when each thing starts and ends (its words, a command,
# a change to files, a search), and `turn.completed` or `turn.failed`
codex_line!(s::AgentSession, o, kind) = begin
  if kind == "thread.started"
    id = json_field(o, "thread_id")
    id isa String && (s.id = id)
  elseif kind in ("item.started", "item.updated", "item.completed")
    item = json_field(o, "item")
    id, what = json_field(item, "id"), json_field(item, "type")
    ended = kind == "item.completed"
    if what == "agent_message"
      words = json_field(item, "text")
      ended && words isa String && (end_words!(s); push!(s.items, AgentReply(text=words, whole=true, n=1)))
    elseif what == "command_execution"
      tool_step!(s, id, "Bash", item)
      ended && step_ended!(s, id, json_field(item, "status") != "failed")
    elseif what == "file_change"
      changes = json_field(item, "changes")
      path = changes isa AbstractVector && !isempty(changes) ? json_field(first(changes), "path") : nothing
      tool_step!(s, id, "Edit", JSONObject(["file_path"], Any[path]))
      ended && step_ended!(s, id, json_field(item, "status") != "failed")
    elseif what == "web_search"
      tool_step!(s, id, "WebSearch", item)
      ended && step_ended!(s, id, true)
    elseif what == "mcp_tool_call"
      server, tool = json_field(item, "server"), json_field(item, "tool")
      # What the tool was given says what the step does, like the first line of the Julia code that runs in Ladder
      given = json_field(item, "arguments")
      tool_step!(s, id, "mcp__$(server)__$(tool)", given === nothing ? item : given)
      ended && step_ended!(s, id, json_field(item, "status") != "failed")
    elseif what == "todo_list"
      tool_step!(s, id, "TodoWrite", item)
      ended && step_ended!(s, id, true)
    elseif what == "error"
      note!(s, fault_words(item, "$(s.agent) couldn't do that."), true)
    end
  elseif kind == "turn.completed"
    settle!(s)
  elseif kind == "turn.failed"
    settle!(s)
    s.stopped || note!(s, fault_words(o, "$(s.agent) couldn't do that."), true)
  elseif kind == "error"
    note!(s, fault_words(o, "$(s.agent) couldn't do that."), true)
  end
  s
end

# --- the commands of a session ---
#
# Words that start with a slash are a command, as in the agent's own
# terminal. While you type one, a list of the commands shows over the
# field: the arrows move in it, Tab writes the command out for you to add
# to, and Return runs it.
#
# Ladder does a few commands itself. `/resume` lists the earlier sessions of
# the folder, also the ones that you had in a terminal, and goes on with the
# one that you choose: what was said in it shows in the pane. `/new` ends the
# session and starts with nothing, and `/model` chooses the model.
#
# The rest are the agent's own, as the agent's program lists them: its
# commands, like `/compact`, and its skills. Such a command goes to the agent
# as you typed it, with nothing of Ladder's before it, because the agent
# reads a command only at the start of a message. An agent that works by
# turns lists no commands. Ladder adds the ones that it can run for an agent
# that doesn't list them, like /usage: see "a command beside a turn".

"""
A command that you type after a slash. `about` says what it does in a few
words, `hint` is what can come after its name, and `own` is true for one
that Ladder does itself.
"""
struct SlashCommand
  name::String
  about::String
  hint::String
  own::Bool
end

"The commands that Ladder does itself, in the order that the list shows them"
const OWN_COMMANDS = [
  SlashCommand("resume", "Go on with an earlier session of this folder", "[words of its title]", true),
  SlashCommand("new", "End this session, and start a new one", "", true),
  SlashCommand("clear", "End this session, and start a new one", "", true),
  SlashCommand("model", "Choose the model that the agent works with", "[its name]", true)]

"The commands of each agent in each folder, as the agent's program last listed them, by the agent's name and the folder"
const AGENT_COMMANDS = Dict{Tuple{String,String},Vector{SlashCommand}}()

"An earlier session of an agent: the name that the agent goes on with it by, its title, when it was last used, and for Claude Code and Codex the file that keeps it"
struct EarlierSession
  id::String
  title::String
  at::Float64
  file::String
end

"The session `s` has the list `found` of its agent's commands, or nothing when the agent's program gave none"
commands!(s::AgentSession, found) = (found === nothing || (AGENT_COMMANDS[(s.agent, s.dir)] = found); s.version += 1; s)

"The first line of `words`, with one space where it had more"
one_line_of(words::AbstractString) = String(replace(opening_line(words), r"\s+" => " "))

"The commands in `found`, Claude Code's list: each has a name, what it does and what comes after it. Nothing when it's no list."
claude_commands(found) = begin
  found isa AbstractVector || return nothing
  list = SlashCommand[]
  for c in found
    name, about, hint = json_field(c, "name"), json_field(c, "description"), json_field(c, "argumentHint")
    name isa String && !isempty(name) && push!(list, SlashCommand(name, about isa String ? one_line_of(about) : "", hint isa String ? hint : "", false))
  end
  list
end

"The commands in `found`, the list of an agent that speaks ACP: each has a name, what it does, and a hint of what comes after it. Nothing when it's no list."
acp_commands(found) = begin
  found isa AbstractVector || return nothing
  list = SlashCommand[]
  for c in found
    name, about, hint = json_field(c, "name"), json_field(c, "description"), json_field(json_field(c, "input"), "hint")
    name isa String && !isempty(name) && push!(list, SlashCommand(name, about isa String ? one_line_of(about) : "", hint isa String ? hint : "", false))
  end
  list
end

"The command of Ladder's own called `name` that the pane `p` has, or nothing"
own_command(p::AgentPane, name::AbstractString) = begin
  k = findfirst(c -> c.name == name, OWN_COMMANDS)
  k === nothing ? nothing : OWN_COMMANDS[k]
end

"The commands that the pane `p` lists: Ladder's own, and then the agent's own, each name once"
slash_commands(p::AgentPane) = begin
  e = editor(p)
  s = p.session
  list = SlashCommand[c for c in OWN_COMMANDS if own_command(p, c.name) !== nothing]
  s === nothing && return list
  for c in get(AGENT_COMMANDS, (s.agent, s.dir), SlashCommand[])
    any(o -> o.name == c.name, list) || push!(list, c)
  end
  for c in added_commands(agent_kind(s.agent).name)
    any(o -> o.name == c.name, list) || push!(list, c)
  end
  list
end

"The name of the command that `words` start with, and what comes after it, or nothing when they don't start with a command"
slash_named(words::AbstractString) = begin
  m = match(r"^/([\w:.-]+)(?:\s+(.*))?$"s, words)
  m === nothing ? nothing : (String(m[1]), m[2] === nothing ? "" : String(strip(m[2])))
end

"""
True when `words` go to the agent of the session `s` as they are, with
nothing before them: they start with a command of the agent's. Before the
agent has listed its commands, any words that start like a command do.
"""
goes_bare(s::AgentSession, words::AbstractString) = begin
  named = slash_named(words)
  (named === nothing || s.turns) && return false
  known = get(AGENT_COMMANDS, (s.agent, s.dir), nothing)
  known === nothing || any(c -> c.name == named[1], known)
end

# --- a command beside a turn ---
#
# Claude Code runs a command that you give while it works only when its turn
# has ended, though its terminal shows /usage at once. Some commands show
# the same in each session, like /usage, which shows how much of your plan
# you have used. Ladder runs such a command in a program of its own, as soon
# as you give it, whether the agent works or not. The answer shows over the
# field a few seconds later, where the list of commands does, till you close
# it. The talk and the session's file keep nothing of it, and the agent goes
# on with its turn. The command costs no tokens, as the agent's program
# answers it itself.

"Claude Code's commands that show the same in each session, so a program of their own can run them. /cost and /stats are other names of /usage."
const BESIDE_COMMANDS = ("usage", "cost", "stats")

"Antigravity's commands that `agy acp` doesn't list or run, so Ladder lists them and runs each in a program of its own"
const ANTIGRAVITY_COMMANDS = [
  SlashCommand("usage", "Show remaining model quota and reset times", "", false),
  SlashCommand("quota", "Show remaining model quota and reset times", "", false),
  SlashCommand("credits", "Show remaining AI credits", "", false)]

"Grok's commands that `grok agent stdio` doesn't list or run, so Ladder lists them and runs `grok usage` in a program of its own"
const GROK_COMMANDS = [
  SlashCommand("usage", "Show plan and session token and cost usage", "", false)]

"Codex's command that `codex exec` doesn't list or run, so Ladder lists it and asks `codex app-server` in a program of its own. Codex's own terminal shows the same limits for /status, and Ladder gives it the name that the other agents have."
const CODEX_COMMANDS = [
  SlashCommand("usage", "Show what remains of your plan's limits and when they reset", "", false)]

"The commands that Ladder adds to the list of the agent called `who`, as the agent's program doesn't list them. Each runs in a program of its own."
added_commands(who::AbstractString) =
  who == "Antigravity" ? ANTIGRAVITY_COMMANDS : who == "Codex" ? CODEX_COMMANDS : who == "Grok" ? GROK_COMMANDS : SlashCommand[]

"""
True when `words` are a command that a program of its own runs beside the
session `s`. For Claude Code, that's only when it listed the command (with an
API key it has no /usage), or hasn't listed its commands yet: `run_beside!`
then waits for the list. The commands that Ladder adds for the other agents
always run in a program of their own: see `added_commands`.
"""
goes_beside(s::AgentSession, words::AbstractString) = begin
  named = slash_named(words)
  named === nothing && return false
  who = agent_kind(s.agent).name
  who == "Claude" || return any(c -> c.name == named[1], added_commands(who))
  named[1] in BESIDE_COMMANDS && (!haskey(AGENT_COMMANDS, (s.agent, s.dir)) || lists_command(s, named[1]))
end

"True when the agent of the session `s` has listed a command called `name`"
lists_command(s::AgentSession, name) = any(c -> c.name == name, get(AGENT_COMMANDS, (s.agent, s.dir), SlashCommand[]))

const LIST_WAIT = 15.0   # seconds that a command waits for Claude Code's program to list its commands

"""
Wait till Claude Code has listed the commands of the session `s`, which it
does a moment after it starts. True when `name` is one of them. With an API
key it isn't, and `claude -p` would give the words to the model.
"""
listed_soon(s::AgentSession, name) = begin
  till = time() + LIST_WAIT
  while !haskey(AGENT_COMMANDS, (s.agent, s.dir)) && running(s) && time() < till
    sleep(0.05)
  end
  lists_command(s, name)
end

"The command that runs the agent's command `words` in a program of its own, beside the session `s`. Safe mode starts Claude Code with no plugins, MCP servers or hooks, so it starts quickly."
beside_command(s::AgentSession, words::AbstractString) = begin
  who = agent_kind(s.agent).name
  if who == "Antigravity"
    options = ["-p", String(words), "--output-format", "json"]
    return ACP_COMMAND[] === nothing ? kind_command(agent_kind(s.agent), options) : `$(ACP_COMMAND[]) $options`
  elseif who == "Grok"
    return grok_usage_command(s)
  elseif who == "Codex"
    return TURN_COMMAND[] === nothing ? kind_command(agent_kind(s.agent), ["app-server"]) : `$(TURN_COMMAND[]) app-server`
  end
  options = ["-p", String(words), "--output-format", "json", "--safe-mode", "--no-session-persistence"]
  SESSION_COMMAND[] === nothing ? kind_command(agent_kind(s.agent), options) : `$(SESSION_COMMAND[]) $options`
end

"The command that asks Grok for usage: plan limits with no extra arguments, or a session's persisted tokens and cost with its ID"
grok_usage_command(s::AgentSession, extra::String...) = begin
  options = String["usage", extra...]
  ACP_COMMAND[] === nothing ? kind_command(agent_kind(s.agent), options) : `$(ACP_COMMAND[]) $options`
end

"Run `command` in `dir` with stdin closed, returning `(stdout, stderr, ok)`"
run_capture(command, dir) = begin
  out, err = IOBuffer(), IOBuffer()
  ok = try
    success(pipeline(Cmd(command; dir=dir), stdin=devnull, stdout=out, stderr=err))
  catch e
    print(err, sprint(showerror, e))
    false
  end
  (String(take!(out)), String(take!(err)), ok)
end

"""
Run the agent's command `words`, like /usage, in a program of its own, beside
the program of the session `s`. It's the session's `ran`, which shows over
the field at once, and what the command printed shows there when it has done.
A task waits for the program: the window gives it its turns (see `pane_tick!`).
"""
run_beside!(s::AgentSession, words::AbstractString) = begin
  it = RanBeside(words=String(words))
  s.ran = it
  s.beside += 1
  s.version += 1
  who, sid, dir = agent_kind(s.agent).name, s.id, s.dir
  command = who in ("Codex", "Grok") ? nothing : beside_command(s, words)
  @async begin
    text, bad = if who == "Grok"
      plan_out, plan_err, plan_ok = run_capture(grok_usage_command(s), dir)
      sess_out, sess_err, sess_ok = isempty(sid) ? ("", "", false) : run_capture(grok_usage_command(s, sid), dir)
      grok_beside(plan_out, plan_err, plan_ok, sess_out, sess_err, sess_ok, !isempty(sid))
    elseif who == "Codex"
      codex_beside(codex_ask(s, dir)...)
    elseif who == "Claude" && !listed_soon(s, first(slash_named(words)))
      ("$(s.agent) doesn't list the command $(first(split(words))) here, so Ladder didn't run it.", true)
    else
      out, err, ok = run_capture(command, dir)
      beside_said(out, err, ok)
    end
    it.reply.text, it.bad = isempty(text) ? "$(s.agent) ran $(first(split(words))). It gave nothing to show here." : text, bad
    it.reply.whole = true
    it.reply.n += 1
    s.beside -= 1
    s.version += 1
  end
  s
end

"""
What a command that ran beside a turn printed, from `out`, the line of JSON
that Claude Code or Antigravity printed, and `err`, what it wrote of a fault.
`ok` is false when the program failed. Gives the text and whether it says what
went wrong.
"""
beside_said(out::AbstractString, err::AbstractString, ok::Bool; now::Real=time()) = begin
  o, agy = nothing, nothing
  for line in split(out, '\n')
    x = agent_json(line)
    json_field(x, "type") == "result" && (o = x)
    (json_field(x, "status") !== nothing || json_field(x, "command") !== nothing) && (agy = x)
  end
  o === nothing && agy !== nothing && return antigravity_beside(agy, err, ok; now=now)
  said = json_field(o, "result")
  said = said isa String ? String(strip(said)) : ""
  if o === nothing || !ok || json_field(o, "is_error") === true
    why = isempty(said) ? fault_line(err) : said
    isempty(why) && (why = fault_line(out))
    return (isempty(why) ? "The command didn't run." : why, true)
  end
  (said, false)
end

"What Antigravity printed for a command like /usage or /credits, formatted as Markdown, and whether it says what went wrong"
antigravity_beside(o, err::AbstractString, ok::Bool; now::Real=time()) = begin
  status = json_field(o, "status")
  said = json_field(o, "response")
  said = said isa String ? String(strip(said)) : ""
  if !ok || (status isa String && uppercase(status) != "SUCCESS")
    bad = json_field(o, "error")
    why = bad isa String ? String(strip(bad)) : (m = json_field(bad, "message"); m isa String ? String(strip(m)) : "")
    isempty(why) && (why = said)
    isempty(why) && (why = fault_line(err))
    return (isempty(why) ? "The command didn't run." : why, true)
  end
  cmd = json_field(o, "command")
  name, data = json_field(cmd, "name"), json_field(cmd, "data")
  if name == "usage"
    shown = antigravity_usage(data; now=now)
    isempty(shown) || return (shown, false)
  elseif name == "credits"
    shown = antigravity_credits(data)
    isempty(shown) || return (shown, false)
  end
  (said, false)
end

"A number from JSON as a Float64, or nothing"
json_number(x) = x isa Real ? Float64(x) : x isa JSONNumber ? tryparse(Float64, x.text) : nothing

"The line of a list that says how much of the limit called `label` remains, in percent, and when it resets, at `at` in seconds. A limit that's whole has no time."
remains_line(label, percent::Real, at::Real, now::Real) = begin
  left = clamp(round(Int, percent), 0, 100)
  when = left < 100 ? in_words(at, now) : ""
  "- $label: $left% remaining" * (isempty(when) ? "" : " (resets $when)")
end

"Antigravity's quota groups from `agy -p /usage --output-format json`, as Markdown"
antigravity_usage(data; now::Real=time()) = begin
  groups = json_field(data, "groups")
  groups isa AbstractVector || return ""
  parts = String[]
  for g in groups
    title = json_field(g, "name")
    buckets = json_field(g, "buckets")
    (title isa String && buckets isa AbstractVector) || continue
    lines = String["**$title**"]
    for b in buckets
      label = json_field(b, "name")
      frac = json_number(json_field(b, "remaining_fraction"))
      (label isa String && frac !== nothing) || continue
      push!(lines, remains_line(replace(label, r"\s+Remaining$"i => ""), 100 * frac, iso_time(json_field(b, "reset_time")), now))
    end
    length(lines) > 1 && push!(parts, join(lines, "\n"))
  end
  join(parts, "\n\n")
end

"Antigravity's remaining AI credits from `agy -p /credits --output-format json`, as Markdown"
antigravity_credits(data) = begin
  left = json_field(data, "remaining_credits")
  left = left isa JSONNumber ? left.text : left isa Real ? string(left) : ""
  isempty(left) && return ""
  upgrade = json_field(data, "upgrade_uri")
  "Remaining credits: $left" * (upgrade isa String && !isempty(upgrade) ? "\n\n[Upgrade]($upgrade)" : "")
end

const CODEX_WAIT = 30.0   # seconds that Ladder waits for Codex's app server to answer

"""
Ask Codex's app server for the limits of your plan, in the folder `dir`. It's
a program that reads and prints lines of JSON-RPC, and it answers this with no
turn and no tokens. It ends when its input closes, even with an answer still
to give, so the input stays open till the answer has come. Gives the answer,
or nothing, and what went wrong when none came.
"""
codex_ask(s::AgentSession, dir) = begin
  err = IOBuffer()
  program = try
    ends_with_ladder!(open(pipeline(Cmd(beside_command(s, "/usage"); dir=dir), stderr=err), "r+"))
  catch e
    return (nothing, e isa ErrorException ? e.msg : sprint(showerror, e))
  end
  late = Ref(false)
  limit = Timer(_ -> process_running(program) && (late[] = true; end_program(program)), CODEX_WAIT)
  answer = nothing
  try
    for o in (Dict("id" => "ladder-1", "method" => "initialize", "params" => Dict("clientInfo" => Dict("name" => "ladder", "title" => "Ladder", "version" => "1"))),
              Dict("method" => "initialized"),
              Dict("id" => "ladder-2", "method" => "account/rateLimits/read"))
      println(program, sprint(write_json, o))
    end
    for line in eachline(program)
      o = agent_json(line)
      json_field(o, "id") == "ladder-2" && (answer = o; break)
    end
  catch e
    e isa Base.IOError || rethrow()   # the program ended before it read all of this, and `err` says why
  end
  close(program.in)
  answer === nothing || return (answer, "")   # the program ends by itself now, or `limit` ends it
  wait(program)
  close(limit)
  (nothing, late[] ? "Codex didn't answer in $(round(Int, CODEX_WAIT)) seconds." : fault_line(String(take!(err))))
end

"What Codex's app server answered when it was asked for the limits of your plan, as Markdown, and whether it says what went wrong. `why` is what went wrong when `o`, the answer, is nothing."
codex_beside(o, why::AbstractString=""; now::Real=time()) = begin
  o === nothing && return (isempty(why) ? "The command didn't run." : String(why), true)
  json_field(o, "error") === nothing && return (codex_usage(json_field(o, "result"); now=now), false)
  said = fault_words(o, "The command didn't run.")
  occursin("authentication required", said) && return ("Codex knows only the limits of a ChatGPT plan. To sign in with yours, run codex login in a terminal.", true)
  (said, true)
end

"""
The limits of your plan with Codex, from `account/rateLimits/read` of its app
server, as Markdown. Your plan's limits are first. A model that has limits of
its own comes after them.
"""
codex_usage(o; now::Real=time()) = begin
  each = json_field(o, "rateLimitsByLimitId")
  sets = each isa JSONObject && !isempty(each.values) ? copy(each.values) : Any[json_field(o, "rateLimits")]
  title(x) = (name = json_field(x, "limitName"); name isa String && !isempty(name) ? name : "Plan usage")
  # Codex gives them in no order
  sort!(sets, by=x -> (json_field(x, "limitId") != "codex", title(x)))
  parts = String[]
  for x in sets
    lines = String["**$(title(x))**"]
    limit!(label, percent, at) = percent === nothing || push!(lines, remains_line(label, percent, something(json_number(at), 0.0), now))
    for key in ("primary", "secondary")
      w = json_field(x, key)
      used = json_number(json_field(w, "usedPercent"))
      used === nothing || limit!(codex_limit_name(json_number(json_field(w, "windowDurationMins"))), 100 - used, json_field(w, "resetsAt"))
    end
    # What a company lets one person spend
    own = json_field(x, "individualLimit")
    json_field(own, "limit") == "unlimited" || limit!("Spending Limit", json_number(json_field(own, "remainingPercent")), json_field(own, "resetsAt"))
    credits = json_field(x, "credits")
    balance = json_field(credits, "balance")
    balance = balance isa String ? tryparse(Float64, balance) : nothing
    if json_field(credits, "unlimited") === true
      push!(lines, "- Credits: unlimited")
    elseif json_field(credits, "hasCredits") === true && balance !== nothing
      push!(lines, "- Credits: $(grouped_int(balance)) remaining")
    end
    length(lines) > 1 && push!(parts, join(lines, "\n"))
  end
  join(parts, "\n\n")
end

"The name of a limit of Codex that lasts `minutes`, as Antigravity names its own: \"Five Hour Limit\", \"Weekly Limit\""
codex_limit_name(minutes) = begin
  minutes === nothing && return "Limit"
  hours = round(Int, minutes / 60)
  hours == 5 ? "Five Hour Limit" : hours == 24 ? "Daily Limit" : hours == 7 * 24 ? "Weekly Limit" :
    28 * 24 <= hours <= 31 * 24 ? "Monthly Limit" : hours % 24 == 0 && hours > 0 ? "$(hours ÷ 24) Day Limit" : "$hours Hour Limit"
end

"Whole number `x` with commas between thousands, like \"5,602,270\""
grouped_int(x::Real) = replace(string(round(Int, x)), r"(?<=\d)(?=(\d{3})+$)" => ",")

"An amount in US dollars, like \"\$3.79\" or \"\$0.0042\""
usd_words(usd::Real) = begin
  usd < 0 && return "-" * usd_words(-usd)
  if usd > 0 && usd < 0.01
    d, f = divrem(round(Int, usd * 10_000), 10_000)
    return "\$$(d)." * lpad(f, 4, '0')
  end
  d, c = divrem(round(Int, usd * 100), 100)
  "\$$(d)." * lpad(c, 2, '0')
end

"Grok's persisted session usage from `grok usage <session_id>`, as Markdown"
grok_session_usage(out::AbstractString) = begin
  o = agent_json(strip(out))
  sess = json_field(o, "session")
  sess === nothing && return ""
  model = json_field(sess, "primaryModelId")
  head = model isa String && !isempty(model) ? "**Session usage** (`$model`)" : "**Session usage**"
  lines = String[head]
  turns, calls = json_number(json_field(sess, "turnCount")), json_number(json_field(sess, "modelCalls"))
  if turns !== nothing
    t = round(Int, turns)
    extra = calls !== nothing ? " ($(grouped_int(calls)) model " * (round(Int, calls) == 1 ? "call" : "calls") * ")" : ""
    push!(lines, "- Turns: $(grouped_int(t))$extra")
  end
  total = json_number(json_field(sess, "totalTokens"))
  if total !== nothing
    bits = String[]
    for (key, name) in (("inputTokens", "input"), ("cachedReadTokens", "cached"), ("outputTokens", "output"), ("reasoningTokens", "reasoning"))
      v = json_number(json_field(sess, key))
      v !== nothing && (key in ("inputTokens", "outputTokens") || v > 0) && push!(bits, "$(grouped_int(v)) $name")
    end
    detail = isempty(bits) ? "" : " (" * join(bits, ", ") * ")"
    push!(lines, "- Tokens: $(grouped_int(total)) total$detail")
  end
  ticks = json_number(json_field(sess, "costUsdTicks"))
  ticks !== nothing && push!(lines, "- Cost: $(usd_words(ticks / 1e10))")
  length(lines) > 1 ? join(lines, "\n") : ""
end

"""
What `grok usage` (for plan limits) and `grok usage <session_id>` (for this
session's persisted tokens and cost) printed, formatted as Markdown, and
whether it says what went wrong.
"""
grok_beside(plan_out::AbstractString, plan_err::AbstractString, plan_ok::Bool,
            sess_out::AbstractString, sess_err::AbstractString, sess_ok::Bool, has_session::Bool) = begin
  plan = plan_ok ? String(strip(plan_out)) : ""
  sess = sess_ok ? grok_session_usage(sess_out) : ""
  plan_why = plan_ok ? "" : (w = fault_line(plan_err); isempty(w) ? fault_line(plan_out) : w)
  sess_why = sess_ok ? "" : (w = fault_line(sess_err); isempty(w) ? fault_line(sess_out) : w)
  tui_only = occursin("inside grok", lowercase(plan_why)) || occursin("plan's usage", lowercase(plan_why))
  note = "Plan limits aren't available from `grok usage` yet; run `/usage` inside Grok's terminal to see them."
  !isempty(plan) && !isempty(sess) && return ("$plan\n\n$sess", false)
  !isempty(plan) && return (plan, false)
  !isempty(sess) && return (tui_only ? "$sess\n\n$note" : sess, false)
  if tui_only && (!has_session || occursin("no usage recorded", lowercase(sess_why)))
    return ("No usage recorded for this session yet.\n\n$note", false)
  end
  why = isempty(plan_why) ? sess_why : plan_why
  (isempty(why) ? "The command didn't run." : why, true)
end

"""
The agent of the session `s` has done with what you said. When that was a
command of the agent's and nothing came of it to show, the session says that
the command ran, with `said`, what the agent's program says of it, if
anything. Some commands only show something in the agent's own terminal.
"""
ran_note!(s::AgentSession, said::AbstractString="") = begin
  it = isempty(s.items) ? nothing : last(s.items)
  (it isa YouSaid && isempty(it.about) && slash_named(it.words) !== nothing) || return s
  note!(s, isempty(strip(said)) ? "$(s.agent) ran $(first(split(it.words))). It gave nothing to show here." : String(strip(said)))
end

"""
What you said, from `text`, a message as the agent got it: without what
Ladder put before your words and after them. A command that you typed in a
terminal is the command. What a terminal wrote itself, like what a command
printed, is "".
"""
your_words(text::AbstractString) = begin
  t = replace(text, r"<ladder-brief>.*?</ladder-brief>\s*"s => "", r"<ladder-guide>.*?</ladder-guide>\s*"s => "",
              r"<ladder>.*?</ladder>\s*"s => "", r"<changes>.*?</changes>\s*"s => "")
  t = replace(t, r"\s*(The pictures with these words are also in these files:|With these words come these pictures, in files that you can read:)\n.*\z"s => "")
  m = match(r"<command-name>/?([^<]+)</command-name>", t)
  if m !== nothing
    given = match(r"<command-args>([^<]*)</command-args>", t)
    return String(strip("/" * m[1] * " " * (given === nothing ? "" : given[1])))
  end
  t = strip(t)
  occursin(r"^<[a-z][\w-]*>", t) ? "" : String(t)
end

const HISTORY_MOST = 30   # an earlier session shows no more than this many of the things that you said, the newest, with what came of them

"The newest part of `items`, what was said in an earlier session: a long session shows from one of your later messages on"
recent_part(items) = begin
  yours = findall(it -> it isa YouSaid, items)
  length(yours) <= HISTORY_MOST && return items
  Any[SessionNote(words="What was said before this isn't shown here. The agent still knows it."); items[yours[end-HISTORY_MOST+1]:end]]
end

"When the day and time `text` says was, like 2026-11-26T12:28:58Z, in seconds, or 0.0. It's read as the time at Greenwich, as the agents write it."
iso_time(text) = begin
  m = text isa AbstractString ? match(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d", text) : nothing
  m === nothing ? 0.0 : try Dates.datetime2unix(Dates.DateTime(m.match)) catch; 0.0 end
end

"How long ago `at` was, in a few words: \"5 min ago\", \"3 hr ago\", \"yesterday\", or the day"
ago_words(at::Real, now::Real=time()) = begin
  at <= 0 && return ""
  d = now - at
  d < 90 ? "just now" : d < 3600 ? "$(round(Int, d / 60)) min ago" : d < 86400 ? "$(round(Int, d / 3600)) hr ago" : d < 2 * 86400 ? "yesterday" :
    Dates.format(Dates.unix2datetime(at) + (Dates.now() - Dates.now(Dates.UTC)), "d u")
end

"How long until `at` is, in a few words: \"in 58m\", \"in 3h 20m\", \"in 5d 18h\", or \"\" when it's not ahead"
in_words(at::Real, now::Real=time()) = begin
  d = round(Int, at - now)
  d <= 0 && return ""
  d < 60 && return "in under a minute"
  m = div(d, 60)
  m < 60 && return "in $(m)m"
  h, m = divrem(m, 60)
  h < 24 && return m == 0 ? "in $(h)h" : "in $(h)h $(m)m"
  days, h = divrem(h, 24)
  h == 0 ? "in $(days)d" : "in $(days)d $(h)h"
end

# --- the earlier sessions of Claude Code ---
#
# Claude Code keeps each session of a folder in a file of its own, in a
# folder of ~/.claude/projects that's named for the session's folder. Each
# line of the file is JSON: what you said, what Claude said, a title that
# Claude gave the session. Claude Code's program has no request that lists
# them, so Ladder reads the files.

"A folder that a test puts in the place of the one where Claude Code keeps the sessions of a folder. \"\" means Claude Code's own."
const CLAUDE_SESSIONS = Ref("")
const SESSIONS_MOST = 40        # how many earlier sessions the list has at most
const TITLE_READS = 96 * 1024   # how many bytes of each end of a session's file Ladder reads for its title

"The folders where Claude Code keeps the sessions of the folder `dir`: it names the folder by the path, with a - for each character that's no letter or digit"
claude_folders(dir) = begin
  isempty(CLAUDE_SESSIONS[]) || return [CLAUDE_SESSIONS[]]
  top = joinpath(get(ENV, "CLAUDE_CONFIG_DIR", joinpath(homedir(), ".claude")), "projects")
  unique([joinpath(top, replace(d, r"[^A-Za-z0-9]" => "-")) for d in (dir, truepath(dir))])
end

const QUICK_FIELD_RES = Dict{String,Regex}()

"The text of the JSON string that follows `key` in `line`, or nothing: a quick look, for a line that's too long to read whole"
quick_field(line, key) = begin
  re = get!(QUICK_FIELD_RES, String(key)) do
    Regex("\"" * key * "\"\\s*:\\s*(\"(?:[^\"\\\\]|\\\\.)*\")")
  end
  m = match(re, line)
  m === nothing && return nothing
  v = try json_value(Vector{UInt8}(m[1])) catch; nothing end
  v isa AbstractString ? String(v) : nothing
end

"What you said in the line `o` of a session's file of Claude Code, or \"\" when the line isn't something that you said"
claude_said(o) = begin
  (json_field(o, "type") == "user" && json_field(o, "isMeta") !== true && json_field(o, "isSidechain") !== true &&
   json_field(o, "isCompactSummary") !== true) || return ""
  content = json_field(json_field(o, "message"), "content")
  content isa AbstractString && return your_words(content)
  content isa AbstractVector || return ""
  your_words(join((t for t in (json_field(part, "text") for part in content if json_field(part, "type") == "text") if t isa AbstractString), "\n"))
end

"""
The title of the session that Claude Code keeps in `file`: the one that you
gave it, else the one that Claude gave it, else the first thing that you
said. "" for a file with none of them, like one of a program that ran once
for Ladder. Only the two ends of a long file are read.
"""
claude_title(file) = begin
  size = filesize(file)
  head, tail = open(file) do io
    head = String(read(io, min(size, TITLE_READS)))
    size > 2TITLE_READS ? (seek(io, size - TITLE_READS); (head, String(read(io)))) : (head * String(read(io)), "")
  end
  for (kind, key) in (("custom-title", "customTitle"), ("ai-title", "aiTitle")), part in (tail, head)
    title = ""
    for line in eachsplit(part, '\n')
      occursin("\"$kind\"", line) || continue
      found = quick_field(line, key)
      found === nothing || (title = found)
    end
    isempty(title) || return one_line_of(title)
  end
  for line in eachsplit(head, '\n')
    occursin("\"user\"", line) || continue
    said = claude_said(agent_json(line))
    isempty(said) || return first(one_line_of(said), 90)
  end
  ""
end

"The earlier sessions that Claude Code keeps for the folder of the session `s`, the newest first, without the one that `s` goes on with"
claude_sessions(s::AgentSession) = begin
  files = String[]
  for folder in claude_folders(s.dir)
    isdir(folder) && append!(files, (joinpath(folder, f) for f in readdir(folder) if endswith(f, ".jsonl")))
  end
  # Stat each file once before sorting instead of O(N log N) stat syscalls
  dated = [(mtime(f), f) for f in files]
  sort!(dated, by=first, rev=true)
  found = EarlierSession[]
  for (mt, file) in first(dated, 3SESSIONS_MOST)
    id = String(chop(basename(file), tail=6))
    id == s.id && continue
    title = try claude_title(file) catch; "" end
    isempty(title) || push!(found, EarlierSession(id, title, mt, file))
    length(found) >= SESSIONS_MOST && break
  end
  found
end

"""
What was said in the session that Claude Code keeps in `file`, as the things
that a session shows: your words, Claude's replies, and its steps. What an
agent that Claude started said to it is left out, and so is what Claude
thought.
"""
claude_history(file) = begin
  items = Any[]
  steps = Dict{String,AgentStep}()
  for line in eachline(file)
    (occursin("\"user\"", line) || occursin("\"assistant\"", line)) || continue
    o = agent_json(line)
    kind = json_field(o, "type")
    (kind in ("user", "assistant") && json_field(o, "isSidechain") !== true && json_field(o, "isMeta") !== true) || continue
    content = json_field(json_field(o, "message"), "content")
    if kind == "user"
      if json_field(o, "isCompactSummary") === true
        push!(items, SessionNote(words="Claude summed up what was said before this, to make room."))
        continue
      end
      said = claude_said(o)
      isempty(said) || push!(items, YouSaid(words=said))
      for part in (content isa AbstractVector ? content : ())
        json_field(part, "type") == "tool_result" || continue
        step = get(steps, something(json_field(part, "tool_use_id"), ""), nothing)
        step === nothing || json_field(part, "is_error") !== true || (step.state = :failed)
      end
    else
      for part in (content isa AbstractVector ? content : ())
        what = json_field(part, "type")
        if what == "text"
          text = json_field(part, "text")
          text isa AbstractString && !isempty(strip(text)) && push!(items, AgentReply(text=String(text), whole=true, n=1))
        elseif what == "tool_use"
          id, name = json_field(part, "id"), json_field(part, "name")
          (id isa String && name isa String) || continue
          step = AgentStep(id=id, tool=name, words=tool_words(name, json_field(part, "input")), state=:done)
          steps[id] = step
          push!(items, step)
        end
      end
    end
  end
  items
end

# --- the earlier sessions of Codex ---
#
# Codex keeps each session in a file of its own, in a folder for the day that
# the session started: ~/.codex/sessions/2026/12/14/rollout-…-<its name>.jsonl.
# The sessions of all folders are together there, so the first line of each
# file, which names the session's folder, says which are of this one. Each
# line is JSON, and a line with an `item_completed` holds a thing that was
# said or done: your words, the agent's words, a command, a search. A name
# that you gave a session is in ~/.codex/session_index.jsonl. Codex's
# program has no request that lists the sessions, so Ladder reads the files.

"A folder that a test puts in the place of the one where Codex keeps its sessions and their names. \"\" means Codex's own."
const CODEX_FOLDER = Ref("")
const CODEX_FILES_MOST = 400   # how many of Codex's newest files Ladder looks in for the sessions of a folder

"The folder where Codex keeps its sessions, in `sessions`, and their names, in `session_index.jsonl`"
codex_folder() = isempty(CODEX_FOLDER[]) ? get(ENV, "CODEX_HOME", joinpath(homedir(), ".codex")) : CODEX_FOLDER[]

"The names that you gave Codex's sessions, by the session's name. A later line has a newer name."
codex_names() = begin
  names = Dict{String,String}()
  file = joinpath(codex_folder(), "session_index.jsonl")
  isfile(file) || return names
  for line in eachline(file)
    o = agent_json(line)
    id, name = json_field(o, "id"), json_field(o, "thread_name")
    id isa String && name isa String && !isempty(strip(name)) && (names[id] = one_line_of(name))
  end
  names
end

"The thing in the line `line` of a session's file of Codex, or nothing when the line has no thing that was said or done"
codex_item(line::AbstractString) = begin
  occursin("\"item_completed\"", line) || return nothing
  o = agent_json(line)
  payload = json_field(o, "payload")
  json_field(o, "type") == "event_msg" && json_field(payload, "type") == "item_completed" ? json_field(payload, "item") : nothing
end

"The text of the thing `item` of a session's file of Codex: its parts of text, put together"
codex_text(item) = begin
  content = json_field(item, "content")
  content isa AbstractVector || return ""
  join((t for t in (json_field(part, "text") for part in content) if t isa AbstractString), "\n")
end

"The words that you first said in the session that Codex keeps in `file`, as Codex got them, or \"\""
codex_first_words(file) = begin
  for line in eachline(file)
    occursin("\"UserMessage\"", line) || continue
    item = codex_item(line)
    json_field(item, "type") == "UserMessage" && return codex_text(item)
  end
  ""
end

"The earlier sessions that Codex keeps for the folder of the session `s`, the newest first, without the one that `s` goes on with. A session that Codex started for one of its own agents is left out."
codex_sessions(s::AgentSession) = begin
  top = joinpath(codex_folder(), "sessions")
  isdir(top) || return EarlierSession[]
  files = String[]
  for (folder, _, names) in walkdir(top), f in names
    startswith(f, "rollout-") && endswith(f, ".jsonl") && push!(files, joinpath(folder, f))
  end
  dated = sort!([(mtime(f), f) for f in files], by=first, rev=true)
  here, names = truepath(s.dir), codex_names()
  found = EarlierSession[]
  for (mt, file) in first(dated, CODEX_FILES_MOST)
    meta = json_field(agent_json(open(readline, file)), "payload")
    id, dir = json_field(meta, "id"), json_field(meta, "cwd")
    (id isa String && id != s.id && dir isa String && json_field(meta, "source") isa String && truepath(dir) == here) || continue
    title = get(names, id) do
      said = try your_words(codex_first_words(file)) catch; "" end
      isempty(said) ? "" : first(one_line_of(said), 90)
    end
    isempty(title) || push!(found, EarlierSession(id, title, mt, file))
    length(found) >= SESSIONS_MOST && break
  end
  found
end

"True when the session that Codex keeps in `file` was started in Ladder: its first words have what Ladder says of itself"
codex_briefed(file) = occursin("<ladder-brief>", codex_first_words(file))

"""
What was said in the session that Codex keeps in `file`, as the things that
a session shows: your words, Codex's replies, and its steps. What Codex
thought is left out.
"""
codex_history(file) = begin
  items = Any[]
  for line in eachline(file)
    item = codex_item(line)
    item === nothing && continue
    what, id = json_field(item, "type"), json_field(item, "id")
    id = id isa String ? id : string(length(items))
    failed = json_field(item, "status") == "failed"
    if what == "UserMessage"
      said = your_words(codex_text(item))
      isempty(said) || push!(items, YouSaid(words=said))
    elseif what == "AgentMessage"
      text = codex_text(item)
      isempty(strip(text)) || push!(items, AgentReply(text=text, whole=true, n=1))
    elseif what == "CommandExecution"
      # Codex runs a command as a shell's script: ["/bin/zsh", "-lc", "the script"]
      command = json_field(item, "command")
      command = command isa AbstractVector && !isempty(command) ? last(command) : command
      push!(items, AgentStep(id=id, tool="Bash", words=tool_words("Bash", JSONObject(["command"], Any[command])), state=failed ? :failed : :done))
    elseif what == "Extension" && json_field(item, "kind") == "web.search"
      push!(items, AgentStep(id=id, tool="WebSearch", words=tool_words("WebSearch", item), state=:done))
    elseif what == "McpToolCall"
      tool = "mcp__$(json_field(item, "server"))__$(json_field(item, "tool"))"
      push!(items, AgentStep(id=id, tool=tool, words=tool_words(tool, json_field(item, "arguments")), state=failed ? :failed : :done))
    end
  end
  items
end

# --- the earlier sessions of an agent that speaks ACP ---

"Ask the ACP program of the session `s` for the earlier sessions of its folder. While the program still starts, `acp_ready!` asks."
acp_list!(s::AgentSession) = begin
  t = s.talk
  (t !== nothing && t.ready && !(:list in values(t.calls))) && acp_call!(s, "session/list", Dict("cwd" => s.dir), :list)
  s
end

"The earlier sessions in `found`, the list of the ACP program of the session `s`: those of its folder, the newest first, without the one that `s` has now"
acp_sessions(s::AgentSession, found) = begin
  list = EarlierSession[]
  found isa AbstractVector || return list
  here = truepath(s.dir)
  for o in found
    id, dir, title = json_field(o, "sessionId"), json_field(o, "cwd"), json_field(o, "title")
    (id isa String && id != s.id && dir isa String && truepath(dir) == here) || continue
    push!(list, EarlierSession(id, title isa String && !isempty(strip(title)) ? one_line_of(title) : "A session with no title", iso_time(json_field(o, "updatedAt")), ""))
  end
  first(sort!(list, by=x -> x.at, rev=true), SESSIONS_MOST)
end

"""
The agent of the session `s` has said again all that was said in the earlier
session that it loaded. Each thing of it is whole. A session of Grok's keeps
the rules that it was made with, so one that was made outside Ladder is told
of Ladder with your next words.
"""
session_loaded!(s::AgentSession) = begin
  s.loading, s.before = false, nothing
  for it in s.items
    it isa AgentReply && !it.whole && (it.whole = true; it.n += 1)
    it isa AgentStep && it.state == :going && (it.state = :done)
  end
  s.items = recent_part(s.items)
  s.unbriefed = agent_kind(s.agent).name == "Grok"
  s
end

"""
Make the session `s` go on with the earlier session `x`. Claude Code's
program starts again with that session's name, and Ladder reads what was
said from the session's file. Codex's next turn names that session, and
Ladder reads what was said from its file too. An agent that speaks ACP
loads the session, and says again what was said. The caller starts the
program when this ends it: see `resume_session!`.
"""
resume!(s::AgentSession, x::EarlierSession) = begin
  briefed = true
  if speaks_acp(s)
    live = running(s) && s.talk !== nothing && s.talk.ready && isempty(s.talk.calls)
    live || (close!(s); s.process = s.to = nothing)
    s.before = (s.id, s.items)
    s.id, s.items, s.loading = x.id, Any[], true
    live && (s.talk.ready = false; acp_session!(s))
  else
    close!(s)
    s.process = s.to = nothing
    s.id, s.items = x.id, recent_part(s.turns ? codex_history(x.file) : claude_history(x.file))
    # Codex reads what Ladder says of itself only in a session's first words, so a session that was started outside Ladder gets it with your next words
    s.turns && (briefed = try codex_briefed(x.file) catch; true end)
  end
  s.sent, s.earlier, s.looking, s.unbriefed = "", nothing, false, !briefed
  s.version += 1
  s
end

"The name of the agent of the pane `p`: the one of its session, or the one that Settings chose, which the next session is with"
pane_agent(p::AgentPane, e) = p.session !== nothing ? p.session.agent : SESSION_COMMAND[] === nothing ? agent_kind(e.ai).name : e.ai

"True when the pane `p` is a session's file in the page, and not the pane of agent mode"
on_page(p::AgentPane) = !isempty(p.file)
