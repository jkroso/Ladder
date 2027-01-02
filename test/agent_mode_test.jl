# Tests for agent mode, in main.jl: the command Agent Mode puts an agent's
# session at the left of the page and the page's outline at its right, in a
# wider window, with the page between them on a card. Run them with
# `julia -O0 --project=. test/agent_mode_test.jl`. No real agent runs: the
# agent here is a small script that reads and prints the lines of JSON that
# Claude Code does. They draw a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype onfiledrop
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring
@use "./drive" drive
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux
@use "./shell_program" shell_program in_shell in_address in_json

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "plan.md")
write(page, """
# The plan

Words before the first section.

## Paint

Buy paint.

### Colours

Red and blue.

## Brushes

$(join(("Line $i of the brushes." for i in 1:60), "\n\n"))

## Done

The end.
""")

# A page that the agent links to, with a space in its name, which a file:// address writes as %20
const notes = joinpath(dir, "my notes.md")
write(notes, "# Notes\n\n" * join(("Note $i." for i in 1:60), "\n\n") * "\n")

# The agent writes down each line that Ladder gives it, and answers by what your words hold
const heard = joinpath(dir, "heard.txt")
const agent = joinpath(dir, "test-agent")
write(agent, replace(raw"""
#!/bin/sh
say() { printf '%s\n' "$1"; }
done_() { say '{"type":"result","subtype":"success","is_error":false,"result":""}'; }
# It's given Claude Code's options. A model like sonnet is claude-sonnet-5-5, and with none it's Opus.
model=opus
mode=default
session=test-session
# Ladder runs /usage beside a turn in a program of its own, which prints one line of JSON and ends, as `claude -p /usage --output-format json` does
case " $* " in *' /usage '*)
  say '{"type":"result","subtype":"success","is_error":false,"num_turns":0,"result":"Current week (all models): 50% used\nCurrent week (Fable): 11% used","local_command":"usage"}'
  exit 0 ;;
esac
while [ $# -gt 0 ]; do [ "$1" = "--model" ] && model="$2"; [ "$1" = "--resume" ] && session="$2"; [ "$1" = "--permission-mode" ] && mode="$2"; shift; done
say '{"type":"system","subtype":"init","session_id":"'"$session"'","model":"claude-'"$model"'-5-5","permissionMode":"'"$mode"'"}'
while IFS= read -r line; do
  # Ladder's first line asks what the program can do. Its answer lists Claude Code's commands.
  case "$line" in *'"initialize"'*)
    say '{"type":"control_response","response":{"subtype":"success","request_id":"ladder-start","response":{"commands":[{"name":"compact","description":"Free up context by summarizing the conversation so far","argumentHint":"<optional custom summarization instructions>"},{"name":"clear","description":"Start a new session with empty context","argumentHint":"[name]"},{"name":"context","description":"Show current context usage","argumentHint":""},{"name":"ladder:page","description":"(ladder) Show the user a page in Ladder.\nUse it for a plan.","argumentHint":""}]}}}'
    continue ;;
  esac
  printf '%s\n' "$line" >> "HEARD"
  case "$line" in
  *'"interrupt"'*)
    say '{"type":"result","subtype":"error_during_execution","is_error":true}' ;;
  *'"set_model"'*)
    asked=$(printf '%s' "$line" | sed 's/.*"request_id":"\([^"]*\)".*/\1/')
    wants=$(printf '%s' "$line" | sed -n 's/.*"model":"\([^"]*\)".*/\1/p')
    case "$wants" in
    bad-model)
      say '{"type":"control_response","response":{"subtype":"error","request_id":"'"$asked"'","error":"Model '"'"'bad-model'"'"' not found","model":"claude-'"$model"'-5-5"}}' ;;
    *)
      model=${wants:-opus}
      say '{"type":"control_response","response":{"subtype":"success","request_id":"'"$asked"'","response":{"model":"claude-'"$model"'-5-5"}}}' ;;
    esac ;;
  *'"set_permission_mode"'*)
    # It says its new mode in a line of its own, as Claude Code 2.1.332 does
    asked=$(printf '%s' "$line" | sed 's/.*"request_id":"\([^"]*\)".*/\1/')
    mode=$(printf '%s' "$line" | sed -n 's/.*"mode":"\([^"]*\)".*/\1/p')
    say '{"type":"control_response","response":{"subtype":"success","request_id":"'"$asked"'","response":{"mode":"'"$mode"'"}}}'
    say '{"type":"system","subtype":"status","status":null,"permissionMode":"'"$mode"'","session_id":"'"$session"'"}' ;;
  *'"control_response"'*)
    case "$line" in
    *'"allow"'*)
      say '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","is_error":false}]}}'
      say '{"type":"assistant","message":{"content":[{"type":"text","text":"It ran."}]}}' ;;
    *)
      say '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","is_error":true}]}}'
      say '{"type":"assistant","message":{"content":[{"type":"text","text":"I left it."}]}}' ;;
    esac
    done_ ;;
  *'a table'*)
    say '{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}}'
    say '{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"## Paint\n\n| Colour | Litres |\n"}}}'
    say '{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"|---|---|\n| Red | 2 |\n"}}}'
    say '{"type":"assistant","message":{"content":[{"type":"text","text":"## Paint\n\n| Colour | Litres |\n|---|---|\n| Red | 2 |\n\n```ui\nerror(1)\n```\n\nSee `!1+1` too."}]}}'
    done_ ;;
  *'run it'*)
    say '{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t2","name":"Bash","input":{}}}}'
    say '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"make paint","description":"Make the paint"}}]}}'
    say '{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"make paint","description":"Make the paint"},"tool_use_id":"t2"}}' ;;
  *'go slow'*)
    say '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t3","name":"Read","input":{"file_path":"/tmp/notes.md"}}]}}' ;;
  *'wait your turn'*)
    ;;   # Claude Code says nothing of words that come while it works, till its turn has ended
  *'many steps'*)
    for n in 4 5 6 7 8; do
      say '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t'$n'","name":"Grep","input":{"pattern":"paint'$n'"}}]}}'
      say '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t'$n'","is_error":false}]}}'
    done
    say '{"type":"assistant","message":{"content":[{"type":"text","text":"Five looks."}]}}'
    done_ ;;
  *'keep at it'*)
    # Five steps, and the agent is still at work on the last of them
    for n in 10 11 12 13 14; do
      say '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t'$n'","name":"Grep","input":{"pattern":"brush'$n'"}}]}}'
      [ $n = 14 ] || say '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t'$n'","is_error":false}]}}'
    done ;;
  *'a link'*)
    # Antigravity names a file and its lines with a file:// address
    say '{"type":"assistant","message":{"content":[{"type":"text","text":"Updated [plan.md](file://PAGE):\n\n- **[Paint](file://PAGE#L5-L7):** more paint.\n- **[A note](file://NOTES#L41):** a note."}]}}'
    done_ ;;
  *'the Commit button'*)
    # With no blank line after the first line, as Antigravity wrote one on 27 November 2026
    say '{"type":"assistant","message":{"content":[{"type":"text","text":"```\nBuy less paint\nThe plan says why.\n```"}]}}'
    done_ ;;
  *)
    say '{"type":"assistant","message":{"content":[{"type":"text","text":"Plain **words**."}]}}'
    done_ ;;
  esac
done
""", "HEARD" => in_shell(heard), "PAGE" => in_address(page), "NOTES" => replace(in_address(notes), ' ' => "%20")))
chmod(agent, 0o755)
K.SESSION_COMMAND[] = shell_program(agent)

# The models of the agents, as Ladder would get them from Claude Code, Grok and Codex. No agent is asked for them.
const said_models = """{"type":"control_response","response":{"subtype":"success","request_id":"ladder-models","response":{"models":[
  {"value":"default","resolvedModel":"claude-opus-5-5","displayName":"Default (recommended)","description":"Opus 5.5 · Best for everyday, complex tasks"},
  {"value":"opus","resolvedModel":"claude-opus-5-5","displayName":"Opus 5.5","description":"For complex work and everyday tasks"},
  {"value":"sonnet","resolvedModel":"claude-sonnet-5-5","displayName":"Sonnet 5.5","description":"Most efficient for simpler tasks"},
  {"value":"haiku","resolvedModel":"claude-haiku-5-5","displayName":"Haiku 5.5","description":"Fastest for quick answers"},
  {"value":"claude-opus-4-8","resolvedModel":"claude-opus-4-8","displayName":"Opus 4.8","description":"Best for everyday, complex tasks"}]}}}"""
K.AGENT_MODELS["Claude"] = K.claude_list(replace(said_models, '\n' => ""))
K.AGENT_MODELS["Grok"] = K.grok_list("You are not authenticated.\n\nDefault model: grok-4.7\n\nAvailable models:\n  * grok-4.7 (default)\n  - grok-4.6\n")
K.AGENT_MODELS["Codex"] = K.model_list([K.AgentModel("gpt-5.5", "GPT-5.5"), K.AgentModel("gpt-5.4-mini", "GPT-5.4-Mini")])
# Some of what `agy models` printed on 27 November 2026: a model with each effort is a line for each, in no order of effort
K.AGENT_MODELS["Antigravity"] = K.antigravity_list("""
  gemini-4-neon-high	Gemini 4 Neon (High)
  gemini-4-neon-xhigh	Gemini 4 Neon (XHigh)
  gemini-4-neon-medium	Gemini 4 Neon (Medium)
  gemini-4-neon-low	Gemini 4 Neon (Low)
  gemini-4-carbon-medium	Gemini 4 Carbon (Medium)
  gemini-4-carbon-high	Gemini 4 Carbon (High)
  gemini-4-carbon-low	Gemini 4 Carbon (Low)
  gemini-pro-orchestrator-neon	Orchestrator (Neon)
  gemini-3.8-flash-high	Gemini 3.8 Flash (High)
  gemini-3.8-flash-low	Gemini 3.8 Flash (Low)
  gpt-oss-120b-medium	GPT-OSS 120B (Medium)
  """)

# An agent that works by turns: it's started for each thing that you say, with the agent's name, the session's name and your words.
# It prints the lines that Codex prints, as its source says.
const turns = joinpath(dir, "turns.txt")
const served = joinpath(dir, "served.txt")   # what Ladder asks Codex's app server
const turner = joinpath(dir, "turn-agent")
write(turner, replace(raw"""
#!/bin/sh
say() { printf '%s\n' "$1"; }
# Ladder asks Codex for /usage with `codex app-server`, which reads and prints lines of JSON-RPC, and ends when its input closes.
# These are lines like those that Codex 0.180.0 printed on 31 December 2026.
if [ "$1" = "app-server" ]; then
  while IFS= read -r line; do
    printf '%s\n' "$line" >> "SERVED"
    case "$line" in
    *'"initialize"'*)
      say '{"id":"ladder-1","result":{"userAgent":"ladder/0.180.0","platformOs":"macos"}}'
      say '{"method":"remoteControl/status/changed","params":{"status":"disabled"}}' ;;
    *'"account/rateLimits/read"'*)
      say '{"id":"ladder-2","result":{"rateLimits":{"limitId":"codex","limitName":null,"primary":{"usedPercent":88,"windowDurationMins":300,"resetsAt":4070908800},"secondary":{"usedPercent":29,"windowDurationMins":10080,"resetsAt":4070908800},"credits":{"hasCredits":false,"unlimited":false,"balance":"0"},"individualLimit":null,"planType":"plus"},"rateLimitsByLimitId":null}}' ;;
    esac
  done
  exit 0
fi
agent="$1"; id="$2"; words="$3"
printf '%s|%s|%s\n' "$agent" "$id" "$(printf '%s' "$words" | tr '\n' ' ')" >> "TURNS"
case "$words" in
*'fail please'*) echo "warning: something small" >&2; echo "Error: no key for $agent" >&2; echo "at line 3" >&2; exit 1 ;;
*'go slow'*) exec sleep 30 ;;
esac
  say '{"type":"thread.started","thread_id":"sess-Codex"}'
  say '{"type":"turn.started"}'
  say '{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"I will read it."}}'
  say '{"type":"item.started","item":{"id":"item_1","type":"command_execution","command":"cat plan.md","aggregated_output":"","status":"in_progress"}}'
  say '{"type":"item.completed","item":{"id":"item_1","type":"command_execution","command":"cat plan.md","aggregated_output":"x","exit_code":0,"status":"completed"}}'
  say '{"type":"item.completed","item":{"id":"item_2","type":"agent_message","text":"It has paint."}}'
  say '{"type":"turn.completed","usage":{}}'
""", "TURNS" => in_shell(turns), "SERVED" => in_shell(served)))
chmod(turner, 0o755)

# Antigravity's program for a session, `agy acp`: it reads the lines of JSON-RPC that Ladder writes, writes each down, and
# answers by what they hold, with lines like those that `agy acp` 1.5.18 printed on 27 November 2026.
# A session that comes with rules is Grok's, and "make it taller" gets lines like those that `grok agent stdio` 1.0.94 printed that day.
const acp_heard = joinpath(dir, "acp-heard.txt")
const acp_agent = joinpath(dir, "acp-agent")
write(acp_agent, replace(raw"""
#!/bin/sh
say() { printf '%s\n' "$1"; }
# Ladder runs Antigravity's /usage, /quota and /credits in a program of their own, as `agy -p /usage --output-format json` does
case " $* " in
*' /usage '*|*' /quota '*)
  say '{"conversation_id":"","status":"SUCCESS","response":"Gemini Models\tWeekly Limit Remaining\t42%\t2099-01-01T00:00:00Z\n","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"name":"Weekly Limit Remaining","remaining_fraction":0.42,"reset_time":"2099-01-01T00:00:00Z"},{"name":"Five Hour Limit Remaining","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}'
  exit 0 ;;
*' /credits '*)
  say '{"conversation_id":"","status":"SUCCESS","response":"Remaining credits\t0\n","num_turns":0,"command":{"name":"credits","data":{"remaining_credits":0,"upgrade_uri":"https://antigravity.google/g1-upgrade"}}}'
  exit 0 ;;
esac
# Ladder runs Grok's /usage via `grok usage` and `grok usage <session_id>`
if [ "$1" = "usage" ]; then
  if [ -n "$2" ]; then
    printf '{\n  "sessionId": "%s",\n  "session": {\n    "inputTokens": 5562962,\n    "outputTokens": 39308,\n    "cachedReadTokens": 5045760,\n    "reasoningTokens": 26565,\n    "totalTokens": 5602270,\n    "modelCalls": 76,\n    "costUsdTicks": 37931320000,\n    "turnCount": 12,\n    "primaryModelId": "grok-4.7-build"\n  }\n}\n' "$2"
    exit 0
  fi
  echo "Error: \`grok usage\` can't show your plan's usage here yet. Run /usage inside grok instead." >&2
  exit 1
fi
answer() { say '{"jsonrpc":"2.0","result":'"$2"',"id":"'"$1"'"}'; }
update() { say '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"'"$sid"'","update":'"$1"'}}'; }
run() { printf '{"sessionUpdate":"%s","toolCallId":"call_2","name":"run_command","status":"%s","kind":"execute","title":"make paint","rawInput":{"CommandLine":"make paint","toolSummary":"Make the paint"}}' "$1" "$2"; }
sum() { printf '{"sessionUpdate":"%s","toolCallId":"call_4","name":"call_mcp_tool","status":"%s","kind":"execute","title":"MCP Tool julia","rawInput":{"Arguments":{"code":"6 * 7"},"ServerName":"ladder","ToolName":"julia"}}' "$1" "$2"; }
model=gemini-4-neon-low
sid=""
prompt=""
asking=""
while IFS= read -r line; do
  printf '%s\n' "$line" >> "HEARD"
  id=$(printf '%s' "$line" | sed -n 's/.*"id":"\(ladder-[0-9]*\)".*/\1/p')
  case "$line" in
  *'"id":"9"'*)
    asking=""
    update "$(sum tool_call_update completed)"
    update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"It is 42."}}'
    answer "$prompt" '{"stopReason":"end_turn"}'; prompt="" ;;
  *'"optionId":"allow"'*)
    asking=""
    update "$(run tool_call_update completed)"
    update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"It ran."}}'
    answer "$prompt" '{"stopReason":"end_turn"}'; prompt="" ;;
  *'"optionId":"deny"'*)
    asking=""
    update "$(run tool_call_update failed)"
    update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"I left it."}}'
    answer "$prompt" '{"stopReason":"end_turn"}'; prompt="" ;;
  *'"outcome":"cancelled"'*) asking="" ;;
  *'"initialize"'*)
    answer "$id" '{"protocolVersion":1,"agentCapabilities":{"loadSession":true},"agentInfo":{"name":"Antigravity ACP Server","version":"1.5.18"}}' ;;
  *'"session/list"'*)
    answer "$id" '{"sessions":[{"sessionId":"old-1","cwd":"DIR","title":"Paint prices","updatedAt":"2026-11-26T12:28:58Z"},{"sessionId":"far","cwd":"/somewhere/else","title":"Elsewhere","updatedAt":"2026-11-27T02:00:00Z"},{"sessionId":"old-2","cwd":"DIR","title":"Brush sizes","updatedAt":"2026-11-27T01:00:00.944933+00:00"},{"sessionId":"bad","cwd":"DIR","title":"A lost one","updatedAt":"2026-11-20T01:00:00Z"}]}' ;;
  *'"session/load"'*)
    case "$line" in
    *'"sessionId":"bad"'*) say '{"jsonrpc":"2.0","error":{"code":-32002,"message":"Resource not found: bad"},"id":"'"$id"'"}' ;;
    *)
      sid=$(printf '%s' "$line" | sed -n 's/.*"sessionId":"\([^"]*\)".*/\1/p')
      update '{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"<ladder>\nThe window shows the file /tmp/plan.md.\nNothing is selected.\n</ladder>\n\nWhat does paint cost?"}}'
      update '{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"Prices need a look."}}'
      update '{"sessionUpdate":"tool_call","toolCallId":"call_9","name":"view_file","status":"completed","kind":"read","title":"prices.md","rawInput":{"AbsolutePath":"/tmp/prices.md"}}'
      update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Paint costs **40**."}}'
      update '{"sessionUpdate":"session_info_update","title":"Paint prices"}'
      answer "$id" '{"models":{"currentModelId":"'"$model"'"}}' ;;
    esac ;;
  *'"session/new"'*'"rules":'*)
    sid=grok-1
    answer "$id" '{"sessionId":"grok-1","models":{"availableModels":[{"modelId":"grok-4.7","name":"Grok 4.7"},{"modelId":"grok-4.6","name":"Grok 4.6"}],"currentModelId":"grok-4.7"},"configOptions":[]}'
    update '{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"context","description":"Show context window usage and session stats","input":null}]}' ;;
  *'"session/new"'*)
    sid=acp-1
    answer "$id" '{"sessionId":"acp-1","models":{"availableModels":[{"modelId":"gemini-4-neon-low","name":"Gemini 4 Neon (Low)"}],"currentModelId":"'"$model"'"},"modes":{"currentModeId":"default"}}'
    update '{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"goal","description":"Run until the specified goal is completely finished.","input":{"hint":"<objective>"}},{"name":"compact","description":"Compact the conversation now.","input":null},{"name":"goal","description":"A skill with the same name","input":null}]}' ;;
  *'"session/resume"'*)
    case "$line" in
    *'"sessionId":"gone"'*) say '{"jsonrpc":"2.0","error":{"code":-32002,"message":"Resource not found: gone"},"id":"'"$id"'"}' ;;
    *) sid=$(printf '%s' "$line" | sed -n 's/.*"sessionId":"\([^"]*\)".*/\1/p'); answer "$id" '{"sessionId":"'"$sid"'","models":{"currentModelId":"'"$model"'"}}' ;;
    esac ;;
  *'"session/set_mode"'*)
    answer "$id" '{}'
    update '{"sessionUpdate":"current_mode_update","currentModeId":"'"$(printf '%s' "$line" | sed -n 's/.*"modeId":"\([^"]*\)".*/\1/p')"'"}' ;;
  *'"session/set_model"'*)
    case "$line" in
    *'"modelId":"bad-model"'*) say '{"jsonrpc":"2.0","error":{"code":-32602,"message":"invalid model selection: model bad-model is not recognized\nAvailable models:\n  Gemini 4 Neon (High)"},"id":"'"$id"'"}' ;;
    *) model=$(printf '%s' "$line" | sed -n 's/.*"modelId":"\([^"]*\)".*/\1/p'); answer "$id" '{}' ;;
    esac ;;
  *'"session/cancel"'*) asking=""; answer "$prompt" '{"stopReason":"cancelled"}'; prompt="" ;;
  *'"session/prompt"'*)
    if [ -n "$prompt" ]; then
      if [ -n "$asking" ]; then
        say '{"jsonrpc":"2.0","error":{"code":-32603,"message":"the running prompt is waiting for a permission or question answer"},"id":"'"$id"'"}'
        continue
      fi
      # As `agy acp` 1.6.0 does when a second prompt arrives mid-turn: the earlier prompt answers at once, and the new one owns the turn.
      answer "$prompt" '{"stopReason":"end_turn"}'
    fi
    prompt=$id
    case "$line" in
    *'run it'*)
      asking=1
      update "$(run tool_call in_progress)"
      update "$(run tool_call_update pending)"
      say '{"jsonrpc":"2.0","method":"session/request_permission","params":{"sessionId":"'"$sid"'","toolCall":'"$(run tool_call pending)"',"options":[{"optionId":"allow","name":"Allow","kind":"allow_once"},{"optionId":"deny","name":"Deny","kind":"reject_once"}]},"id":"7"}' ;;
    *'do a sum'*)
      asking=1
      update "$(sum tool_call in_progress)"
      update "$(sum tool_call_update pending)"
      say '{"jsonrpc":"2.0","method":"session/request_permission","params":{"sessionId":"'"$sid"'","toolCall":'"$(sum tool_call pending)"',"options":[{"optionId":"allow","name":"Allow","kind":"allow_once"},{"optionId":"deny","name":"Deny","kind":"reject_once"}]},"id":"9"}' ;;
    *'make it taller'*)
      say '{"jsonrpc":"2.0","method":"_x.ai/mcp/init_progress","params":{"total":19,"connected":0,"sessionId":"grok-1"}}'
      say '{"jsonrpc":"2.0","method":"_x.ai/ask_user_question","params":{"sessionId":"grok-1"},"id":"g9"}'
      update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"I will make it taller."}}'
      say '{"jsonrpc":"2.0","method":"_x.ai/session_notification","params":{"sessionId":"grok-1","update":{"sessionUpdate":"tool_call_delta_chunk","tool_call_id":"c1","tool_index":0,"name":"use_tool"}}}'
      update '{"sessionUpdate":"tool_call","toolCallId":"c1","title":"use_tool","rawInput":{"tool_name":"ladder__julia","tool_input":{"code":"tall = 25"}},"_meta":{"x.ai/tool":{"version":1,"name":"use_tool","kind":"use_tool","namespace":"grok_build","label":"Use Tool","read_only":false}}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"c1","kind":"other","title":"ladder__julia","locations":[],"rawInput":{"variant":"UseTool","tool_name":"ladder__julia","tool_input":{"code":"tall = 25"}},"_meta":{"x.ai/tool":{"version":1,"name":"use_tool","kind":"use_tool","namespace":"grok_build","label":"Use Tool","read_only":false}}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed","rawOutput":{"type":"MCP","tool_name":"julia","server_name":"ladder","output":{"OkayOutput":"25"}}}'
      update '{"sessionUpdate":"tool_call","toolCallId":"c2","title":"read_file","rawInput":{"target_file":"/tmp/plan.md"},"_meta":{"x.ai/tool":{"version":1,"name":"read_file","kind":"read","namespace":"grok_build","label":"Read","read_only":true}}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"c2","kind":"read","title":"Read `/tmp/plan.md`","locations":[{"path":"/tmp/plan.md"}],"rawInput":{"variant":"ReadFile","target_file":"/tmp/plan.md"},"_meta":{"x.ai/tool":{"version":1,"name":"read_file","kind":"read","namespace":"grok_build","label":"Read","read_only":true,"input":{"path":"/tmp/plan.md"}}}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"c2","status":"completed","content":[{"type":"content","content":{"type":"text","text":"paint"}}],"rawOutput":{"type":"ReadFile"}}'
      update '{"sessionUpdate":"tool_call","toolCallId":"c3","title":"run_terminal_command","rawInput":{"command":"ls -la","description":"List the files"},"_meta":{"x.ai/tool":{"version":1,"name":"run_terminal_command","kind":"execute","namespace":"grok_build","label":"Run Command","read_only":false}}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"c3","kind":"execute","title":"Execute `ls -la`","content":[],"locations":[],"rawInput":{"variant":"Bash","command":"ls -la","description":"List the files","is_background":false},"_meta":{"x.ai/tool":{"version":1,"name":"run_terminal_command","kind":"execute","namespace":"grok_build","label":"Run Command","read_only":false,"input":{"command":"ls -la"}}}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"c3","status":"in_progress","content":[],"rawOutput":{"type":"Bash","exit_code":0,"command":"ls -la"}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"c3","status":"completed","content":[],"rawOutput":{"type":"Bash","exit_code":0,"command":"ls -la"}}'
      update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"It is 25 tall."}}'
      answer "$id" '{"stopReason":"end_turn","_meta":{"sessionId":"grok-1","modelId":"grok-4.7"}}'; prompt="" ;;
    *'go slow'*)
      slow_call="call_3_$id"
      update '{"sessionUpdate":"tool_call","toolCallId":"'"$slow_call"'","name":"view_file","status":"in_progress","kind":"read","title":"notes.md","rawInput":{"AbsolutePath":"/tmp/notes.md"}}' ;;
    *'steer slow'*)
      update '{"sessionUpdate":"tool_call_update","toolCallId":"'"$slow_call"'","name":"view_file","status":"completed","kind":"read","title":"notes.md","rawInput":{"AbsolutePath":"/tmp/notes.md"}}'
      update '{"sessionUpdate":"tool_call","toolCallId":"call_5_'"$id"'","name":"view_file","status":"in_progress","kind":"read","title":"urgent.md","rawInput":{"AbsolutePath":"/tmp/urgent.md"}}' ;;
    *'steer now'*)
      update '{"sessionUpdate":"tool_call_update","toolCallId":"'"$slow_call"'","name":"view_file","status":"completed","kind":"read","title":"notes.md","rawInput":{"AbsolutePath":"/tmp/notes.md"}}'
      update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Got it."}}'
      answer "$id" '{"stopReason":"end_turn"}'; prompt="" ;;
    *)
      update '{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"The plan needs reading."}}'
      update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"I will read"}}'
      update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":" it."}}'
      update '{"sessionUpdate":"tool_call","toolCallId":"call_1","name":"view_file","status":"in_progress","kind":"read","title":"plan.md","rawInput":{"AbsolutePath":"/tmp/plan.md"}}'
      update '{"sessionUpdate":"tool_call_update","toolCallId":"call_1","name":"view_file","status":"completed","kind":"read","title":"plan.md","rawInput":{"AbsolutePath":"/tmp/plan.md"}}'
      update '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"It has paint."}}'
      update '{"sessionUpdate":"usage_update","used":12679,"size":1048576}'
      answer "$id" '{"stopReason":"end_turn","usage":{"inputTokens":1}}'; prompt="" ;;
    esac ;;
  esac
done
""", "HEARD" => in_shell(acp_heard), "DIR" => in_shell(dir)))
chmod(acp_agent, 0o755)
K.ACP_COMMAND[] = shell_program(acp_agent)
"Say that the file at `path` changed at `when`, like 202611200900"
changed_at(path, when) = begin
  at = Libc.time(Libc.strptime("%Y%m%d%H%M", when))
  f = Base.Filesystem.open(path, Base.Filesystem.JL_O_RDWR)
  try Base.Filesystem.futime(f, at, at) finally close(f) end
end

"The lines of JSON-RPC that Antigravity's stand-in has heard"
acp_lines() = isfile(acp_heard) ? readlines(acp_heard) : String[]

const e = K.build_editor(page)
const w = Window(e, size=(900px, 700px))
const (; frames, click, press, release, typed, key, shot) = drive(w, latest=true)
frames(w, 4)
K.focus(e)

"Draw frames until `f()` is true, for 5 seconds at the most. The agent's lines are read between frames."
until(f) = begin
  from = time()
  while time() - from < 5
    frames(w, 1)
    f() && return true
    sleep(0.02)
  end
  false
end

"Every rectangle in `r`, as it was last drawn"
flat(r, out=Any[]) = (push!(out, r); try foreach(c -> flat(c, out), r.children) catch end; out)
"The rectangle with the name `name` in the window, or nothing"
named(name) = (k = findfirst(r -> hasproperty(r.from, :name) && r.from.name == name, flat(K.rect(e))); k === nothing ? nothing : flat(K.rect(e))[k])
heard_lines() = isfile(heard) ? readlines(heard) : String[]
"How far the file's name in the top bar is from the middle of the page's card. The name is in the middle of its node: the headings after it have as much empty room before it."
off_card_middle() = (c = named("Page card"); t = K.rect(e.nodes[:title]); abs(K.num(t.left + t.width / 2) - K.num(c.left + c.width / 2)))
const pane = K.agent_pane(e)
items() = pane.session.items
"Move the mouse to `x`, `y`"
mouse_to(x, y) = (w.mouse = typeof(w.mouse)(x, y); onmouse(w, MouseMove(w.mouse, w)); frames())
"Move the mouse onto the box that you type in, at its left end, where no button is"
on_slot() = (r = K.rect(K.pane_slot(pane)); mouse_to(r.left + 12px, r.top + r.height / 2))
"Move the mouse onto the send button, so the buttons of the mode and the model show at its left, and wait while the send button opens"
on_send() = (r = K.rect(K.pane_buttons(pane)); mouse_to(r.left + r.width - 14px, r.top + 14px); sleep(2K.SEND_GROWS); frames())
"Click the model's button, which shows only while the mouse is on the send button or on it, or always under the words"
model_click() = (named("Model") === nothing && on_send(); b = named("Model"); click((b.left + 10px, b.top + 10px)); frames())

try
  @testset "Agent Mode widens the window, with the agent at the left, the page on a card and the outline at the right" begin
    @test haskey(K.COMMANDS, :agent_mode)
    @test !K.agent_mode(e) && named("Agent") === nothing
    K.agent_mode!(e)
    frames(w, 3)
    @test K.agent_mode(e) && K.agent_shows(e)
    @test w.size[1] > 900px && w.size[2] == 700px
    left, card, right = named("Agent"), named("Page card"), named("Outline")
    @test left !== nothing && card !== nothing && right !== nothing
    # The outline ends at the window's right edge, the card is beside it, and the pane has all the rest
    @test right.left + right.width == w.size[1]
    @test card.left + card.width + K.PAGE_CARD_GAP == right.left
    @test left.left == 0px && left.left + left.width + K.PAGE_CARD_GAP == card.left
    @test abs(left.width - K.AGENT_W) <= 8px
    @test card.top == K.PAGE_CARD_GAP && card.top + card.height == w.size[2] - K.PAGE_CARD_GAP
    # Each corner of the card is beside a pane, so all four have the card's own radius
    @test (card.from.radius.tl, card.from.radius.tr, card.from.radius.br, card.from.radius.bl) == ntuple(_ -> K.PAGE_CARD_ROUND, 4)
    # The card has the shape of a sheet of paper that stands up, and the page's text is on it
    @test isapprox(K.num(card.height) / K.num(card.width), √2, atol=0.01)
    @test e.origin[1] >= card.left + K.PAGE_X && e.origin[1] + e.width <= card.left + card.width - K.PAGE_X
    # The file's name in the top bar is in the middle of the card
    @test off_card_middle() <= 1
    # The words that you type have the keyboard
    @test w.focus === pane.field
    # A wider window gives the agent's pane the new room. The card keeps its width, beside the outline.
    was = (left.width, card.width, right.width)
    w.size = typeof(w.size)(w.size[1] + 300px, w.size[2])
    frames(w, 3)
    left, card, right = named("Agent"), named("Page card"), named("Outline")
    @test left.width == was[1] + 300px - (right.width - was[3]) && card.width == was[2]
    @test card.left + card.width + K.PAGE_CARD_GAP == right.left && left.width + K.PAGE_CARD_GAP == card.left
    w.size = typeof(w.size)(w.size[1] - 300px, w.size[2])
    frames(w, 3)
  end

  @testset "The outline lists the page's headings, and a click goes to one" begin
    rows = [r.from.from for r in flat(K.rect(e)) if hasproperty(r.from, :from) && r.from.from isa K.OutlineRow]
    @test [r.title for r in rows] == ["Paint", "Colours", "Brushes", "Done"]
    @test [r.depth for r in rows] == [0, 1, 0, 0]
    @test rows[1].opens && !rows[2].opens
    # The page's one biggest heading is the pane's title, and its sections are the headings a level down
    words = [r.from.content for r in flat(named("Outline")) if hasproperty(r.from, :content)]
    @test "The plan" in words && "3 sections" in words
    # The page is at its top, so you're reading the first section, and none of it yet
    line = K.outline_line(e)
    @test rows[1].now && line.now == 1 && line.part == 0.0
    # The outline has no foot that names the section: the dot shows it
    @test !any(r -> hasproperty(r.from, :content) && r.from.content == "Reading", flat(named("Outline")))
    # A click on a heading glides the page to it: it starts at once and takes a moment. The glide
    # starts as the button goes down, and the page hasn't moved yet. It's looked at before any frame,
    # since a slow frame of the first scroll can take longer than the whole glide.
    brushes = rows[3]
    at = K.rect(brushes)
    press((at.left + 60px, at.top + at.height / 2))
    @test e.buf.caret[1] == findfirst(==("## Brushes"), e.buf.lines)
    @test K.state_of(e, K.PageGlide).line == brushes.line && e.scroll.offset == 0px
    release()
    @test until(() -> K.state_of(e, K.PageGlide).line == 0)
    frames(w, 2)
    # The heading is where you read, so the dot is on its row, and the rows over it are read
    @test brushes.now && line.now == 3 && line.part < 0.01 && e.scroll.offset > 0px
    @test K.top_of_line(e, brushes.line) - K.num(e.scroll.offset) ≈ K.num(K.READ_AT)
    # A scroll of yours ends a glide where it is
    K.glide_page!(e, rows[1].line)
    frames(w, 1)
    e.scroll.offset += 5px
    frames(w, 2)
    @test K.state_of(e, K.PageGlide).line == 0 && !rows[1].now
    K.glide_page!(e, brushes.line)
    @test until(() -> K.state_of(e, K.PageGlide).line == 0)
    # The head says how long the rest of the page takes to read
    @test any(r -> hasproperty(r.from, :content) && endswith(r.from.content, "min left"), flat(named("Outline")))
    # A click on the arrow at the right of a heading hides the headings under it
    paint = K.rect(rows[1])
    click((paint.left + paint.width - 12px, paint.top + paint.height / 2))
    rows = [r.from.from for r in flat(K.rect(e)) if hasproperty(r.from, :from) && r.from.from isa K.OutlineRow]
    @test [r.title for r in rows] == ["Paint", "Brushes", "Done"] && rows[1].folded
    # The folded heading runs to the next row that shows, and you're still reading Brushes
    @test rows[2].now
  end

  @testset "You read a little under the window's top, and near the foot of the page the place goes down to the page's end" begin
    # You read READ_AT under the top, or at the foot of a window that's shorter than that
    @test K.read_lead(600.0) == K.num(K.READ_AT) && K.read_lead(10.0) == 10.0
    # A window 600px tall can go 2000px down a page whose words end at 2440px, with 160px of room under them
    place(top) = K.read_through(top, 600.0, 2000.0, 2440.0)
    @test place(100.0) == 100.0 + K.num(K.READ_AT)
    # It's still there on most of the last window
    @test place(1500.0) == 1500.0 + K.num(K.READ_AT) && place(1800.0) == 1800.0 + K.num(K.READ_AT)
    # In the last third of a window it goes down faster, till at the foot of the page it's at the words' end
    @test 1900.0 + K.num(K.READ_AT) < place(1900.0) < 2440.0
    @test place(2000.0) == 2440.0 && issorted(place.(0.0:10.0:2000.0))
    # A page that scrolls only a little starts at the top of the window too, and one that doesn't scroll stays there
    @test K.read_through(0.0, 600.0, 50.0, 490.0) == K.num(K.READ_AT) && K.read_through(50.0, 600.0, 50.0, 490.0) == 490.0
    @test K.read_through(0.0, 600.0, 0.0, 300.0) == K.num(K.READ_AT)
    # The last line of a file of code can come up to the top of the window, so there's nowhere further to go
    @test K.read_through(2000.0, 600.0, 2000.0, 2020.0) == 2000.0 + K.num(K.READ_AT)
    # Which row you're reading and how much of it. The last runs to the page's end.
    @test K.reading_now(10.0, [100.0, 300.0], 500.0) == (1, 0.0)
    @test K.reading_now(200.0, [100.0, 300.0], 500.0) == (1, 0.5)
    @test K.reading_now(400.0, [100.0, 300.0], 500.0) == (2, 0.5)
    @test K.reading_now(600.0, [100.0, 300.0], 500.0) == (2, 1.0)
  end

  @testset "A long outline is in place of the page's scroll bar, so it scrolls with the page" begin
    long = joinpath(dir, "long.md")
    write(long, join(("## Part $k\n\n" * join(fill("Words to read in part $k, as many as a page of a long article has. ", 12)) * "\n\n" for k in 1:60)))
    el = K.build_editor(long)
    el.right = false   # the outline is hidden till agent mode, so it's first laid out with the page far down
    wl = Window(el, size=(900px, 700px))
    frames(wl, 3)
    # Agent mode starts with the page far down: the outline shows the row you're reading, though it wasn't laid out yet
    el.scroll.offset = px(round(K.num(el.scroll.content_height - el.scroll.viewport) * 0.8))
    frames(wl, 2)
    @test el.scroll.scrollbar == ScrollbarMode.hover
    el.right = true
    K.agent_mode!(el)
    frames(wl, 4)
    o, l = el.nodes[:outline_pane], K.outline_line(el)
    view() = (r = flat(K.rect(el)); r[findfirst(x -> x.from === o.scroll, r)])
    in_view() = begin
      s = view()
      r = K.rect(l.rows[l.now])
      # Virtualized rows far outside the viewport have no rectangle.
      if r === nothing
        top = 6px + (l.now - 1) * K.OUTLINE_ROW - o.scroll.offset
        @test top + K.OUTLINE_ROW <= 0px || top >= s.height
        return false
      end
      s.top <= r.top && r.top + r.height <= s.top + s.height
    end
    @test K.outline_shows(el) && el.scroll.scrollbar == ScrollbarMode.never
    @test l.now * K.OUTLINE_ROW > o.scroll.viewport   # the row would be under the outline's foot if it didn't scroll
    @test o.scroll.offset > 0px && in_view()
    # As the page goes up and down, the row that you're reading stays in view
    seen = Bool[]
    for f in (0.0:0.05:1.0..., 0.5, 0.1)
      el.scroll.offset = px(round(K.num(el.scroll.content_height - el.scroll.viewport) * f))
      frames(wl, 1)
      push!(seen, in_view())
    end
    @test all(seen)
    # While the mouse is on the outline, it stays still, so a row doesn't move out from under the mouse
    s = view()
    wl.mouse = typeof(wl.mouse)(s.left + 60px, s.top + 100px); onmouse(wl, MouseMove(wl.mouse, wl)); frames(wl, 2)
    still = o.scroll.offset
    el.scroll.offset = px(round(K.num(el.scroll.content_height - el.scroll.viewport) * 0.9)); frames(wl, 2)
    @test K.ishovered(o) && o.scroll.offset == still && !in_view()
    # The mouse leaves, and the outline stays till the page moves again
    wl.mouse = typeof(wl.mouse)(300px, 300px); onmouse(wl, MouseMove(wl.mouse, wl)); frames(wl, 2)
    @test o.scroll.offset == still
    el.scroll.offset -= 30px; frames(wl, 2)
    @test in_view()
    # With the outline hidden, the page has its scroll bar again
    K.toggle_right!(el); frames(wl, 30)
    @test !K.outline_shows(el) && el.scroll.scrollbar == ScrollbarMode.hover
    K.toggle_right!(el); frames(wl, 30)
    @test el.scroll.scrollbar == ScrollbarMode.never
    K.close_agent!(el)
  end

  @testset "The outline of an HTML file lists the headings of its page, and the agent is told the one in view" begin
    html = joinpath(dir, "shop.html")
    write(html, """<!DOCTYPE html><title>Our shop</title>
      <body style="margin:0;font:16px/20px Helvetica">
      <h2 style="position:absolute;left:-9999px;width:1px;height:1px;overflow:hidden">Skip to the words</h2>
      <h1 style="margin:0">The shop <a href="#">#</a></h1><p style="height:200px">Words.</p>
      <h2>Paint</h2><div style="height:900px"></div>
      <h3>Colours</h3><div style="height:900px"></div>
      <h2>Brushes</h2><p>Buy <b>soft</b> brushes for the walls.</p><div style="height:900px"></div>
      <h2> </h2>
      <h2>Done</h2><div style="height:900px"></div></body>""")
    eh = K.build_editor(html)
    wh = Window(eh, size=(900px, 700px))
    frames(wh, 3)
    K.agent_mode!(eh)
    frames(wh, 3)
    @test K.html_shown(eh) && K.agent_shows(eh)
    b = eh.nodes[(:html, html)].browser
    all_rects = flat(K.rect(eh))
    rows = [r.from.from for r in all_rects if hasproperty(r.from, :from) && r.from.from isa K.OutlineRow]
    # A heading as small as a dot and one with no words are left out, and so is the # that links to a heading
    @test [r.title for r in rows] == ["Paint", "Colours", "Brushes", "Done"]
    @test [r.depth for r in rows] == [0, 1, 0, 0] && rows[1].opens
    words = [r.from.content for r in all_rects if hasproperty(r.from, :content)]
    @test "The shop" in words && "3 sections" in words
    # At the top of the page, the section in view is the page's title. The agent hears no caret: the page has none.
    @test K.page_context(eh) == ("The shop", "<ladder>\nThe window shows the file $html.\nThe section in view is \"The shop\".\nNothing is selected.\n</ladder>")
    # A click on a heading glides the page till the heading is near the top of the window, and the outline marks it
    brushes = rows[3]
    at = K.rect(brushes)
    wh.mouse = typeof(wh.mouse)(at.left + 60px, at.top + at.height / 2)
    onkey(wh, KeyPress{Keys.mouse_left}(0, wh))
    from = time()
    while K.state_of(eh, K.PageGlide).line != 0 && time() - from < 5
      frames(wh, 1); sleep(0.02)
    end
    frames(wh, 3)
    top = K.html_outline(eh)[2][brushes.line]   # the page's title is the first of its headings
    @test abs(K.Browsers.scrolled(b) - (top - K.num(K.READ_AT))) < 1 && brushes.now && !rows[1].now
    @test K.page_context(eh) == ("Brushes", "<ladder>\nThe window shows the file $html.\nThe section in view is \"Brushes\".\nNothing is selected.\n</ladder>")
    # Two clicks on a word select it, and the agent gets its exact text and the paragraph that holds it, as the page shows them
    ws = K.Browsers.page_words(b)
    t = String(reduce(vcat, [w.letters for w in ws]))
    soft = length(SubString(t, 1, prevind(t, first(findfirst("soft", t)))))   # the place before "soft" in the page's words
    spot(place) = (w = ws[K.Browsers.Select.words_at(ws, place)]; r = K.rect(b);
                   (r.left + px(w.edges[place - w.from + 1] + 0.5), r.top + px(w.top + w.tall / 2 - K.Browsers.scrolled(b))))
    hit((x, y)) = begin
      wh.mouse = typeof(wh.mouse)(x, y)
      onmouse(wh, MouseMove(wh.mouse, wh))
      wh.keys |= Keys.mouse_left; onkey(wh, KeyPress{Keys.mouse_left}(0, wh))
      wh.keys ⊻= Keys.mouse_left; onkey(wh, KeyRelease{Keys.mouse_left}(0, wh))
    end
    hit(spot(soft + 2)); hit(spot(soft + 2))
    frames(wh, 2)
    @test K.Browsers.selected_words(b) == "soft"
    # It goes with where it is in the file, as the file's line and columns
    L = findfirst(l -> occursin("<b>soft", l), readlines(html))
    line = readlines(html)[L]
    C = length(SubString(line, 1, prevind(line, first(findfirst("soft", line))))) + 1
    @test K.page_context(eh) == ("Brushes · selection", "<ladder>\nThe window shows the file $html.\nThe section in view is \"Brushes\".\n" *
      "In the file, the selection goes from line $L, column $C to line $L, column $(C + 4). Its exact text, as the page shows it:\n" *
      "<selection>\nsoft\n</selection>\nIt's in this paragraph:\n<paragraph>\nBuy soft brushes for the walls.\n</paragraph>\n</ladder>")
    # One click puts the caret there: the agent gets the words before it, and its paragraph
    sleep(0.5)
    hit(spot(soft))
    frames(wh, 2)
    @test K.Browsers.selected_words(b) == ""
    @test endswith(K.page_context(eh)[2], "\nThe caret is where the user last clicked, at line $L, column $C of the file, after \"Buy\" in this paragraph:\n" *
      "<paragraph>\nBuy soft brushes for the walls.\n</paragraph>\nNothing is selected.\n</ladder>")
    # What the agent is told at the start says how to read these
    @test occursin("<paragraph>", K.session_brief()) && occursin("where the user last clicked", K.session_brief()) && occursin("lines and columns in the HTML file", K.session_brief())
    # The wheel moves the page on, and the outline follows it
    K.Browsers.scroll!(b, K.html_outline(eh)[2][rows[4].line] - 10)
    frames(wh, 3)
    @test rows[4].now && !brushes.now && first(K.page_context(eh)) == "Done"
    # A page with no headings still has its outline, which says so, with the title that its HTML gives it
    write(html, "<title>Bare</title><p>Words.</p>")
    for _ in 1:250
      frames(wh, 1)
      isempty(K.html_outline(eh)[1]) && break
      sleep(0.02)
    end
    frames(wh, 2)
    words = [r.from.content for r in flat(K.rect(eh)) if hasproperty(r.from, :content)]
    @test "Bare" in words && "No headings" in words
    @test K.page_context(eh) == ("shop.html", "<ladder>\nThe window shows the file $html.\nNothing is selected.\n</ladder>")
    K.close_agent!(eh)
  end

  @testset "Point and a click on the page of an HTML file point at a part of it, which goes to the agent with the next message; ⌘⌥ alone does not" begin
    html = joinpath(dir, "site.html")
    write(html, """<!DOCTYPE html><title>Site</title>
      <body style="margin:0;font:16px/20px Helvetica">
      <h1 style="margin:0;height:40px">Ladder</h1>
      <p>Words before the button.</p>
      <a class="buy" href="#"
         style="display:block;width:200px;height:40px">Download</a>
      <p id="note" style="margin:10px;padding:5px;border:2px solid black;width:100px">Note</p>
      <div id="more" style="height:1500px"></div>
      </body>""")
    eh = K.build_editor(html)
    wh = Window(eh, size=(900px, 700px))
    (; frames, click, at) = drive(wh, latest=true)
    frames(3)
    K.agent_mode!(eh)
    frames(3)
    b = eh.nodes[(:html, html)].browser
    tagged(name) = only(unique(q.element for q in b.view.page.list.places if q.element.tag == name))
    a, h1 = tagged("a"), tagged("h1")
    middle(x) = (r = K.part_box(b, x); (r.left + r.width / 2, r.top + r.height / 2))
    lines = readlines(html)
    L, H = findfirst(l -> startswith(l, "<a class"), lines), findfirst(l -> startswith(l, "<h1"), lines)
    # Holding ⌘ and ⌥ without the Point command points at nothing: the mouse is no crosshair, and a click doesn't point
    at(middle(a))
    wh.keys |= HOLD_CMD | Keys.opt
    @test K.tool_cursor(K.code_picker(eh), wh, middle(a)) !== :crosshair
    wh.keys ⊻= HOLD_CMD | Keys.opt
    click(middle(a), Keys.cmd, Keys.opt)
    @test isempty(K.pointed_at(eh)) && !K.pointing(eh)
    # After Point, the line goes round the element under the mouse, not the whole page. Its label names it as CSS does, with its line in the file.
    K.point!(eh)
    at(middle(a))
    @test K.tool_cursor(K.code_picker(eh), wh, middle(a)) == :crosshair
    found = K.code_under(wh)
    @test found !== nothing && found[1] isa K.WebPart && found[1].element === a
    @test K.pick_name(found[1]) == "a.buy" && K.code_label(found[2]) == "site.html:$L"
    @test K.rect(found[1]) == K.part_box(b, a)
    frames(1)   # it's lit while you point
    # It's lit as a browser's inspector lights it: its margin, its border, its padding and its content, and a label with its size
    note = K.Browsers.named(b, "note")
    z = b.view.page.zoom
    margin, edge, inner, content = only(K.inspect_layers(b, note))
    across(q) = q[3] - q[1]
    down(q) = q[4] - q[2]
    @test across(margin) ≈ 134z && across(edge) ≈ 114z && across(inner) ≈ 110z && across(content) ≈ 100z
    @test down(content) ≈ 20z && down(edge) ≈ 34z && margin[2] ≈ edge[2] - 10z && content[1] ≈ edge[1] + 7z
    @test K.inspect_words(b, note, "site.html:9") == ("p#note", "114 × 34", "site.html:9")
    # One with no margin, border or padding is all content
    @test allequal(only(K.inspect_layers(b, a)))
    # In agent mode, a click points at it, and it goes with the next message, with its tag as the file writes it
    @test isempty(K.pointed_at(eh)) && K.page_context(eh)[1] == "Ladder"
    click(middle(a))
    @test K.pointed_at(eh) == [a]
    about, told = K.page_context(eh)
    @test about == "Ladder · 1 point"
    @test endswith(told, "Nothing is selected.\nThe user pointed at a part of the page, which shows the number 1 by it:\n" *
      "1. <a class=\"buy\" href=\"#\" style=\"display:block;width:200px;height:40px\">, at line $L, column 1 of the file. " *
      "Its words, as the page shows them: \"Download\".\n</ladder>")
    click(middle(h1))
    @test K.pointed_at(eh) == [a, h1] && K.page_context(eh)[1] == "Ladder · 2 points"
    @test occursin("The user pointed at 2 parts of the page, which show these numbers by them:\n1. <a class=", K.page_context(eh)[2])
    @test occursin("\n2. <h1 style=\"margin:0;height:40px\">, at line $H, column 1 of the file. Its words, as the page shows them: \"Ladder\".", K.page_context(eh)[2])
    # A click on a part again stops pointing at it, and the rest count again from 1
    click(middle(a))
    @test K.pointed_at(eh) == [h1] && occursin("\n1. <h1 style=", K.page_context(eh)[2])
    click(middle(a))
    @test K.pointed_at(eh) == [h1, a]
    # Once you stop pointing, a click on the page goes to the page, and leaves them
    K.stop_pointing!(eh)
    click(middle(a))
    @test K.pointed_at(eh) == [h1, a]
    # Their lines follow the page as it scrolls
    top = K.part_box(b, a).top
    K.Browsers.scroll!(b, 20)
    frames()
    @test K.part_box(b, a).top == top - 20px
    K.Browsers.scroll!(b, 0)
    frames()
    # They go to the agent with your words, and then they're gone
    ph = K.agent_pane(eh)
    ph.field.buf.lines = ["Make 2 smaller"]
    K.send_words!(ph)
    for _ in 1:250
      frames(1)
      ph.session !== nothing && !ph.session.busy && break
      sleep(0.02)
    end
    said = last(heard_lines())
    @test occursin("Make 2 smaller", said) && occursin("The user pointed at 2 parts of the page", said)
    @test occursin("\\n2. <a class=\\\"buy\\\"", said)
    @test isempty(K.pointed_at(eh))
    rm(heard)   # the tests after this one read what the agent heard from their own first message
    # What the agent is told at the start says how to read them
    @test occursin("point at parts of a page", K.session_brief())
    # Out of agent mode, ⌘⌥ click does not point at the part, and Show Code via the omnibar shows the line of the file where its tag starts
    K.agent_mode!(eh)
    frames(3)
    click(middle(a), Keys.cmd, Keys.opt)
    @test isempty(K.pointed_at(eh)) && eh.buf.view != :text
    (; key) = drive(wh, latest=true, slide=false)
    K.focus(eh)
    key(Keys.p, Keys.cmd, Keys.shft)
    foreach(c -> ontype(wh, Typed(c, wh)), "show code"); frames()
    key(Keys.enter)
    click(middle(a))
    @test eh.buf.view == :text && eh.buf.caret[1] == L
    K.close_agent!(eh)
  end

  @testset "Point command enters pointing mode in agent mode on HTML and Markdown pages" begin
    # HTML page: Point is unavailable outside agent mode, and available in agent mode (replacing Ask Agent)
    html = joinpath(dir, "point_site.html")
    write(html, """
      <!doctype html><html><body style="margin:0;padding:16px">
      <h1 style="margin:0;height:40px">Ladder</h1>
      <a class="buy" href="#" style="display:block;width:200px;height:40px">Download</a>
      </body></html>
      """)
    eh = K.build_editor(html)
    wh = Window(eh, size=(1200px, 700px))
    (; frames, click, at, key) = drive(wh, latest=true, slide=false)
    frames(3)
    @test !K.works_here(eh, Val(:point)) && !haskey(K.COMMANDS, :ask_agent) && haskey(K.COMMANDS, :point) && K.COMMANDS[:point].keys == "cmd+opt+p"
    # ⌘⌥P outside agent mode does nothing
    K.focus(eh)
    key(Keys.p, Keys.cmd, Keys.opt)
    @test !K.pointing(eh)
    K.agent_mode!(eh)
    frames(3)
    @test K.works_here(eh, Val(:point)) && !K.pointing(eh)
    # Running Point from the command palette closes the palette and enters pointing mode
    K.focus(eh)
    key(Keys.p, Keys.cmd, Keys.shft)
    foreach(c -> ontype(wh, Typed(c, wh)), "point"); frames()
    key(Keys.enter)
    frames(2)
    @test eh.popup == :none && K.pointing(eh)
    b = eh.nodes[(:html, html)].browser
    tagged(name) = only(unique(q.element for q in b.view.page.list.places if q.element.tag == name))
    a, h1 = tagged("a"), tagged("h1")
    middle(x) = (r = K.part_box(b, x); (r.left + r.width / 2, r.top + r.height / 2))
    # Crosshair cursor over the page, not over the agent pane
    ph = K.agent_pane(eh)
    pr = K.rect(ph)
    pane_pt = (pr.left + pr.width / 2, pr.top + pr.height - 20px)
    @test K.tool_cursor(K.code_picker(eh), wh, middle(a)) == :crosshair
    @test K.tool_cursor(K.code_picker(eh), wh, pane_pt) !== :crosshair
    # Plain clicks in pointing mode pin and unpin HTML elements without holding ⌘⌥
    click(middle(a))
    @test K.pointed_at(eh) == [a] && K.pointing(eh)
    click(middle(h1))
    @test K.pointed_at(eh) == [a, h1] && K.page_context(eh)[1] == "Ladder · 2 points"
    click(middle(a))
    @test K.pointed_at(eh) == [h1]
    # Esc exits pointing mode while keeping existing pins
    key(Keys.escape)
    @test !K.pointing(eh) && K.pointed_at(eh) == [h1]
    # Return in pointing mode exits pointing mode and focuses the agent pane input
    K.point!(eh)
    @test K.pointing(eh)
    K.focus(eh)
    key(Keys.enter)
    @test !K.pointing(eh) && wh.focus === ph.field && K.pointed_at(eh) == [h1]
    # Clicking inside the agent pane exits pointing mode and passes the click through
    K.point!(eh)
    K.focus(eh)
    @test K.pointing(eh)
    click(pane_pt)
    @test !K.pointing(eh) && wh.focus === ph.field
    # ⌘⌥P toggles pointing mode on and off, including when the agent's input field has focus
    K.focus(ph.field)
    key(Keys.p, Keys.cmd, Keys.opt)
    @test K.pointing(eh)
    key(Keys.p, Keys.cmd, Keys.opt)
    @test !K.pointing(eh)
    # Sending a message sends the pointed element and clears pins and pointing mode
    K.point!(eh)
    ph.field.buf.lines = ["Make 1 bigger"]
    K.send_words!(ph)
    for _ in 1:250
      frames(1)
      ph.session !== nothing && !ph.session.busy && break
      sleep(0.02)
    end
    said = last(heard_lines())
    @test occursin("Make 1 bigger", said) && occursin("The user pointed at a part of the page", said)
    @test isempty(K.pointed_at(eh)) && !K.pointing(eh)
    rm(heard)
    K.close_agent!(eh)

    # Markdown page: Point also works in agent mode and pins Markdown UI blocks into <ladder>
    md = joinpath(dir, "point_notes.md")
    write(md, "# Overview\n\nFirst paragraph to focus on.\n\nSecond paragraph below.\n")
    em = K.build_editor(md)
    wm = Window(em, size=(1200px, 700px))
    md_drive = drive(wm, latest=true, slide=false)
    md_drive.frames(3)
    @test !K.works_here(em, Val(:point))
    K.agent_mode!(em)
    md_drive.frames(3)
    @test K.works_here(em, Val(:point))
    K.point!(em)
    @test K.pointing(em)
    # Find the rendered rect of line 3 ("First paragraph to focus on.") and click it
    it = K.item(em, 3)
    pt = (em.origin[1] + 40px, em.origin[2] + it.top + it.tall / 2)
    md_drive.at(pt)
    md_drive.frames(1)
    md_drive.click(pt)
    @test length(K.pointed_at(em)) == 1 && only(K.pointed_at(em)) isa K.PointedUI
    ui = only(K.pointed_at(em))
    @test ui.page_lines == (3, 3) && K.point_rect(em, ui) !== nothing
    about, told = K.page_context(em)
    @test occursin(" · 1 point", about)
    @test occursin("The user pointed at a part of the page, which shows the number 1 by it:\n1. A ", told)
    @test occursin("First paragraph to focus on.", told)
    md_drive.frames(2)   # draws the numbered pin on the Markdown block cleanly
    # Clicking the same block again unpins it
    md_drive.click(pt)
    @test isempty(K.pointed_at(em))
    # Re-pin, send to agent, verify it went in <ladder> and cleared
    md_drive.click(pt)
    @test length(K.pointed_at(em)) == 1
    pm = K.agent_pane(em)
    pm.field.buf.lines = ["Tighten 1"]
    K.send_words!(pm)
    for _ in 1:250
      md_drive.frames(1)
      pm.session !== nothing && !pm.session.busy && break
      sleep(0.02)
    end
    said_md = last(heard_lines())
    @test occursin("Tighten 1", said_md) && occursin("First paragraph to focus on.", said_md)
    @test isempty(K.pointed_at(em)) && !K.pointing(em)
    rm(heard)
    # Leaving agent mode stops pointing mode and hides the Point command
    K.point!(em)
    @test K.pointing(em)
    K.agent_mode!(em)
    md_drive.frames(2)
    @test !K.pointing(em) && !K.works_here(em, Val(:point))
    K.close_agent!(em)
  end

  @testset "A file of a kind that has no outline, like a table, has nothing at the right, and the window grows only for the agent and the card" begin
    csv = joinpath(dir, "sizes.csv")
    write(csv, "name,size\nsmall,1\nbig,2\n")
    ec = K.build_editor(csv)
    wc = Window(ec, size=(1200px, 700px))
    frames(wc, 3)
    @test ec.right   # the setting shows the panel at the right, so only the missing outline hides it
    K.agent_mode!(ec)
    frames(wc, 3)
    @test K.agent_shows(ec) && K.page_outline(ec) === nothing && K.right_view(ec) === nothing
    rects = flat(K.rect(ec))
    card = rects[findfirst(r -> hasproperty(r.from, :name) && r.from.name == "Page card", rects)]
    @test !any(r -> hasproperty(r.from, :name) && r.from.name == "Outline", rects)
    @test card.left + card.width + K.PAGE_CARD_GAP == wc.size[1]
    @test card.from.radius.tr == card.from.radius.br == K.WINDOW_ROUND - K.PAGE_CARD_GAP
    # The top bar has no button for an outline
    @test !any(r -> hasproperty(r.from, :from) && r.from.from isa K.ToolButton && r.from.from.action == :right_panel, rects)
    # The agent's pane and a card in the shape of a sheet of paper fit in 1200px, so the window stays as wide as it was
    @test K.AGENT_W + K.page_shape_wide(700px) + 2K.PAGE_CARD_GAP <= 1200px && wc.size[1] == 1200px
    # The table's text, a level down, has no outline either
    K.level!(ec, 2)
    frames(wc, 3)
    @test ec.buf.view == :text && K.page_outline(ec) === nothing && K.right_view(ec) === nothing
    K.close_agent!(ec)
  end

  @testset "A page of text with no headings yet has its outline, which says so" begin
    blank = joinpath(dir, "blank.md")
    write(blank, "Words with no heading.\n")
    eb = K.build_editor(blank)
    wb = Window(eb, size=(900px, 700px))
    frames(wb, 3)
    K.agent_mode!(eb)
    frames(wb, 3)
    @test K.page_outline(eb) == K.Entry[] && K.right_view(eb) isa K.OutlinePane
    rects = flat(K.rect(eb))
    @test any(r -> hasproperty(r.from, :name) && r.from.name == "Outline", rects)
    @test "No headings yet" in [r.from.content for r in rects if hasproperty(r.from, :content)]
    # The window grew for the outline too
    @test wb.size[1] > 900px
    K.close_agent!(eb)
  end

  @testset "Return gives your words to the agent, with what the window shows, and its answer shows as a page" begin
    K.focus(pane.field)
    # The field is one line tall, with the round send button at its right
    foot, send = named("Agent foot"), named("Send")
    @test foot.height < 70px && send.width == 28px && named("About") === nothing
    # It's a slot, as in a session's file: its ends are half circles, and the button has the same middle as its round end
    slot = foot.children[1]
    @test K.num(slot.from.radius.tl) ≈ K.num(slot.from.radius.br) ≈ K.num(slot.height) / 2
    @test abs(K.num(send.top + send.height / 2 - (slot.top + slot.height / 2))) < 0.5
    @test abs(K.num(slot.left + slot.width - (send.left + send.width / 2) - slot.height / 2)) < 0.5
    typed("Make a table")
    @test pane.field.buf.lines == ["Make a table"]
    # The words are laid out as wide as the box that shows them, less part of a pixel, so the box doesn't cut off the end of a full line
    @test 0px <= named("Typed words").width - pane.field.width < 1px
    sleep(2K.SEND_GROWS); frames()
    @test named("About") === nothing && named("Agent foot").height == foot.height
    # With the mouse on the button, it opens to the left over the words, to show what goes with them. Nothing else moves.
    words = (pane.field.width, length(pane.field.layout))
    w.mouse = typeof(w.mouse)(send.left + 14px, send.top + 14px)
    onmouse(w, MouseMove(w.mouse, w)); frames(w, 3); sleep(2K.SEND_GROWS); frames()
    about, pill = named("About"), named("Send pill")
    # The send button is where it was, or a hair from it: the buttons at its left now place it
    same(a, b) = abs(K.num(a) - K.num(b)) < 0.01
    @test about !== nothing && pill.width > 28px + about.width - 1px && pill.left < send.left && same(pill.left + pill.width, send.left + send.width)
    # The buttons of the mode and the model show at its left, and they moved left with its open part
    model, mode = named("Model"), named("Mode")
    @test model !== nothing && same(model.left + model.width + K.SEND_ROOM - 28px, pill.left) && model.top == send.top
    @test mode !== nothing && same(mode.left + mode.width + K.MODE_GAP, model.left)
    @test same(named("Send").left, send.left) && (named("Send").width, named("Agent foot").height) == (28px, foot.height)
    @test (pane.field.width, length(pane.field.layout)) == words && pill.left < send.left - 40px
    # The tooltip says that the words go with what the button shows
    tip = only(p for p in K.popups(w) if p.key == :tooltip)
    @test occursin("Send with context  ⏎", join(string(r.from.content) for r in flat(tip.scene) if r.from isa K.Text))
    # It shuts when the mouse leaves
    w.mouse = typeof(w.mouse)(send.left - 200px, send.top - 300px)
    onmouse(w, MouseMove(w.mouse, w)); frames(w, 3); sleep(2K.SEND_GROWS); frames()
    @test named("About") === nothing && named("Send pill").width == 28px && named("Model") === nothing
    key(Keys.enter)
    @test pane.session !== nothing && pane.field.buf.lines == [""]
    @test w.focus === pane.field
    ok = until(() -> !pane.session.busy)
    @test ok
    said = heard_lines()
    @test length(said) == 1 && occursin("\"type\":\"user\"", said[1]) && occursin("Make a table", said[1])
    # The outline's click put the section Brushes at the top of the window
    @test occursin("<ladder>\\nThe window shows the file $(in_json(page)).\\nThe section in view is \\\"Brushes\\\".\\nThe caret is on line", said[1]) && occursin("under the heading \\\"Brushes\\\".\\nNothing is selected.\\n</ladder>\\n\\nMake a table", said[1])
    @test pane.session.id == "test-session"
    # The pane's heading is in the top bar, after the window's own buttons, so the talk starts right under the bar
    head, plus = named("Agent head"), named("New session")
    @test head !== nothing && head.top >= 0px && head.top + head.height <= K.TOPBAR_H && (!Sys.isapple() || head.left >= 70px)
    @test plus !== nothing && plus.top + plus.height <= K.TOPBAR_H && head.left + head.width <= plus.left < named("Agent").width
    @test items()[1] isa K.YouSaid && items()[1].words == "Make a table" && items()[1].about == "Brushes"
    # The words came in pieces, and they're one reply
    @test length(items()) == 2 && items()[2] isa K.AgentReply && items()[2].whole
    sub = pane.parts[(:reply, objectid(items()[2]))]
    @test sub.buf.lines[1] == "## Paint"
    # The table is a table, not its text
    @test any(it -> !(it.content isa K.Flow), sub.layout)
    @test named("Reply") !== nothing && named("You said") !== nothing
    # What the agent says runs as a page does: a sum in a line shows what it comes to. agent_session_test has more.
    @test !K.foreign(sub.buf.path)
    @test K.run_code(sub, "1 + 1")[1] == 2
  end

  @testset "The panes are dark whatever colours the page has, and the page keeps its own" begin
    sub = pane.parts[(:reply, objectid(items()[2]))]
    # A line's colours have an alpha, and the theme's have none, so they're compared as the theme's
    inks(ed) = unique(convert(typeof(K.NIGHT.ink), seg.face.color) for it in ed.layout if it.content isa K.Flow for vl in it.content.lines for seg in vl.segs)
    @test e.theme == :sepia
    @test K.NIGHT.ink in inks(sub) && !(K.SEPIA.ink in inks(sub))
    @test K.SEPIA.ink in inks(e) && !(K.NIGHT.ink in inks(e))
    # After a frame, the page's colours are in use again
    @test K.colours.ink == K.SEPIA.ink && !K.pane_dark[]
    # Lines that were laid out in the page's colours, as before the pane was dark, are laid out again in the pane's
    empty!(sub.flows)
    K.layout!(sub, sub.width)
    @test K.SEPIA.ink in inks(sub)
    frames(w, 2)
    @test K.NIGHT.ink in inks(sub) && !(K.SEPIA.ink in inks(sub))
    # The agent's name and the outline's lines have the pane's colours, and the file's name in the top bar has the page's
    colour(words) = (k = findfirst(r -> hasproperty(r.from, :content) && r.from.content == words, flat(K.rect(e))); flat(K.rect(e))[k].from.color)
    @test colour("Claude") == K.NIGHT.ink
    @test colour("3 sections") == K.NIGHT.dim
    @test colour("plan.md") in (K.SEPIA.ink, K.SEPIA.dim)
  end

  @testset "Over the outline, the ladder and the menu that drops down from it are dark, as the outline is" begin
    @test K.right_view(e) isa K.OutlinePane && K.right_opened(e) == 1
    m = K.rect(e.nodes[:mode])
    mouse_to(m.left + m.width / 2, m.top + m.height / 2)
    sleep(2K.OPENS_IN)
    frames(w, 2)
    l = e.nodes[K.LEVELS_KEY]
    @test l.open && K.openness(l) == 1 && any(p -> p.key == K.LEVELS_KEY, K.popups(w))
    drawn = flat(K.rect(l))
    fill_of(r) = r.from isa Container ? r.from.background.color : nothing
    named_in(name) = [r for r in drawn if hasproperty(r.from, :name) && r.from.name == name]
    # The tag of the page's graphics is filled with the panes' accent colour, and the others with what floats on them
    tags = sort!(map(fill_of, named_in("Tag")), by=c -> c == K.NIGHT.accent ? 0 : 1)
    @test tags == [K.NIGHT.accent, K.NIGHT.float, K.NIGHT.float, K.NIGHT.float]
    # The names on the tags have the panes' colours too
    ink(words) = (k = findfirst(r -> hasproperty(r.from, :content) && r.from.content == words, drawn); drawn[k].from.color)
    @test ink("Graphics") == K.NIGHT.float && ink("Text") == ink("Hex") == K.NIGHT.dim
    # Nothing in the menu has the page's colours
    page = (K.SEPIA.bg, K.SEPIA.float, K.SEPIA.line, K.SEPIA.accent, K.SEPIA.dim, K.SEPIA.ink)
    @test !any(r -> fill_of(r) in page, drawn)
    # The ladder in the bar is dark as well, and the page's colours are in use again after the frame
    @test !any(r -> fill_of(r) in page, flat(K.rect(e.nodes[:mode]))) && !K.pane_dark[]
    shot("agent-ladder-menu")
    # The mouse leaves the ladder, and the menu closes
    c = named("Page card")
    mouse_to(c.left + c.width / 2, c.top + c.height / 2)
    sleep(2K.OPENS_IN)
    frames(w, 2)
    @test !any(p -> p.key == K.LEVELS_KEY, K.popups(w))
  end

  @testset "The agent gets the caret's column, and the selection with where it starts and ends" begin
    b = e.buf
    i = findfirst(==("Buy paint."), b.lines)
    b.anchor, b.caret = (i, 4), (i, 9)
    pane.field.buf.lines = ["What is this?"]
    K.send_words!(pane)
    ok = until(() -> !pane.session.busy)
    said = last(heard_lines())
    @test ok && occursin("The caret is on line $i, column 10, under the heading \\\"Paint\\\".", said)
    @test occursin("The selection goes from line $i, column 5 to line $i, column 10. Its exact text:\\n<selection>\\npaint\\n</selection>\\n</ladder>\\n\\nWhat is this?", said)
    # A selection over several lines has each of its lines, and one that's very long has only where it is
    j = findfirst(==("Red and blue."), b.lines)
    b.anchor, b.caret = (i, 4), (j, 3)
    @test K.text_between(b, (i, 4), (j, 3)) == "paint.\n\n### Colours\n\nRed"
    # The lines of the selection are as they are in the file, with nothing before them
    @test endswith(K.page_context(e)[2], "to line $j, column 4. Its exact text:\n<selection>\npaint.\n\n### Colours\n\nRed\n</selection>\n</ladder>")
    b.anchor, b.caret = (1, 0), K.line_end(b, length(b.lines))
    @test length(join(b.lines, "\n")) < K.MOST_PICKED && occursin("Its exact text:", K.page_context(e)[2])
    # The agent is told when nothing is selected, so it knows that Ladder left nothing out
    b.anchor = b.caret = (i, 0)
    @test !occursin("<selection>", K.page_context(e)[2]) && occursin("line $i, column 1,", K.page_context(e)[2])
    @test endswith(K.page_context(e)[2], "\nNothing is selected.\n</ladder>")
    # Selected text that holds the closing tag would end the block early, so only its place goes
    was = b.lines[i]
    b.lines[i] = "Buy </selection> paint."
    b.anchor, b.caret = (i, 0), (i, 20)
    told = K.page_context(e)[2]
    @test !occursin("<selection>", told) && occursin("to line $i, column 21. Read its text in the file.\n</ladder>", told)
    # A page with changes that aren't in its file says so. Ladder saves before a message, so that's a page it couldn't save.
    @test !K.dirty(b) && !occursin("aren't in the file", told)
    b.version += 1
    @test K.dirty(b) && occursin("The window shows the file $page. The window has changes that aren't in the file yet.\n", K.page_context(e)[2])
    b.version -= 1
    b.lines[i] = was
    b.anchor = b.caret = (i, 0)
    # What the agent is told at the start says how to read the block
    @test occursin("<ladder>", K.session_brief()) && occursin("column 1 is before the first character", K.session_brief())
  end

  @testset "A reply in plain words needs no pieces" begin
    pane.field.buf.lines = ["Say hello"]
    K.send_words!(pane)
    ok = until(() -> !pane.session.busy)
    @test ok && last(items()) isa K.AgentReply && last(items()).text == "Plain **words**."
  end

  @testset "Down a level, the run with the caret in a reply shows its markup, as it does in the page" begin
    sub = pane.parts[(:reply, objectid(last(items())))]
    drawn() = join(seg.text for it in sub.layout if it.content isa K.Flow for vl in it.content.lines for seg in vl.segs)
    K.focus(sub)
    sub.buf.caret = sub.buf.anchor = (1, 9)   # in the bold words
    K.touch!(sub)
    frames()
    @test !e.plain && drawn() == "Plain words."
    # ⌘E in the reply takes the window down a level, and the reply and your words go down with it
    key(Keys.e, Keys.cmd)
    @test e.plain && K.low(e) && w.focus === sub
    @test sub.plain && pane.field.plain && drawn() == "Plain **words**."
    # With the caret in plain words, no run shows its markup
    sub.buf.caret = sub.buf.anchor = (1, 2)
    K.touch!(sub)
    frames()
    @test drawn() == "Plain words."
    # ⌘E again goes back up, in the page and in the reply
    sub.buf.caret = sub.buf.anchor = (1, 9)
    K.touch!(sub)
    key(Keys.e, Keys.cmd)
    @test !e.plain && !sub.plain && !pane.field.plain && drawn() == "Plain words."
    K.focus(pane.field)
    frames()
  end

  @testset "The agent asks before a command, and Allow lets it run" begin
    pane.field.buf.lines = ["Please run it"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentWants)
    @test ok
    wants = last(items())
    step = items()[end-1]
    @test step isa K.AgentStep && step.words == "Make the paint" && step.state == :going
    @test wants.tool == "Bash" && wants.detail == "make paint" && wants.answer == :none
    frames(w, 3)   # the pane scrolls to what's new
    @test named("Agent asks") !== nothing && named("Allow") !== nothing && named("Refuse") !== nothing
    allow = named("Allow")
    click((allow.left + allow.width / 2, allow.top + allow.height / 2))
    @test wants.answer == :allowed
    ok = until(() -> !pane.session.busy)
    @test ok && step.state == :done && last(items()).text == "It ran."
    answer = last(heard_lines())
    @test occursin("\"control_response\"", answer) && occursin("\"request_id\":\"r1\"", answer) && occursin("\"behavior\":\"allow\"", answer)
    # The agent gets back what it asked to run
    @test occursin("\"updatedInput\":{\"command\":\"make paint\",\"description\":\"Make the paint\"}", answer)
    # Refuse says no
    pane.field.buf.lines = ["Now run it again"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentWants)
    frames(w, 3)
    refuse = named("Refuse")
    click((refuse.left + refuse.width / 2, refuse.top + refuse.height / 2))
    ok = until(() -> !pane.session.busy)
    @test ok && occursin("\"behavior\":\"deny\"", last(heard_lines())) && last(items()).text == "I left it."
  end

  @testset "More than three steps in a row fold into one line, and the Stop button stops the agent" begin
    pane.field.buf.lines = ["Take many steps"]
    K.send_words!(pane)
    ok = until(() -> !pane.session.busy)
    @test ok && count(it -> it isa K.AgentStep && startswith(it.words, "Looking for paint"), items()) == 5
    frames(w, 2)
    fold = named("Steps")
    @test fold !== nothing && count(r -> hasproperty(r.from, :name) && r.from.name == "Step", flat(K.rect(e))) == 1   # the one step of the command before
    click((fold.left + 30px, fold.top + fold.height / 2))
    @test count(r -> hasproperty(r.from, :name) && r.from.name == "Step", flat(K.rect(e))) == 6
    # A step that's under way keeps the agent busy, and the button at the foot stops it
    pane.field.buf.lines = ["Now go slow"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentStep)
    @test ok && pane.session.busy && last(items()).words == "Reading notes.md" && last(items()).state == :going
    frames(w, 3)
    stop = named("Stop")
    @test stop !== nothing && named("Send") === nothing
    click((stop.left + stop.width / 2, stop.top + stop.height / 2))
    ok = until(() -> !pane.session.busy)
    @test ok && occursin("\"interrupt\"", last(heard_lines()))
    @test last(items()) isa K.SessionNote && !last(items()).bad && items()[end-1].state == :done
  end

  @testset "Esc in your words stops the agent, as the Stop button does, and leaves your words" begin
    pane.field.buf.lines = ["Now go slow"]
    K.send_words!(pane)
    # The agent's step has the same id as before, so no new step shows: the agent is at work all the same
    ok = until(() -> occursin("go slow", last(heard_lines())))
    @test ok && pane.session.busy
    K.focus(pane.field)
    typed("next thought")
    key(Keys.escape)
    ok = until(() -> !pane.session.busy)
    @test ok && occursin("\"interrupt\"", last(heard_lines()))
    @test last(items()) isa K.SessionNote && !last(items()).bad
    @test pane.field.buf.lines == ["next thought"] && w.focus === pane.field
    # With the agent at rest, Esc does nothing
    n = length(heard_lines())
    key(Keys.escape); frames(w, 2)
    @test length(heard_lines()) == n && pane.field.buf.lines == ["next thought"]
    pane.field.buf.lines = [""]
    pane.field.buf.caret = pane.field.buf.anchor = (1, 0)
    K.focus(e)
  end

  @testset "Words that you give while the agent works wait over the field, where you change them, and the agent takes them when it has done" begin
    says(r, words) = any(x -> occursin(words, sprint(show, x.from)), flat(r))
    done = """{"type":"result","subtype":"success","is_error":false,"result":""}"""
    K.focus(pane.field)
    pane.field.buf.lines = ["Now go slow"]
    K.send_words!(pane)
    s = pane.session
    ok = until(() -> occursin("go slow", last(heard_lines())))
    @test ok && s.busy
    n, yours = length(heard_lines()), count(it -> it isa K.YouSaid, items())
    typed("Second thought")
    key(Keys.enter)
    typed("Third thought")
    key(Keys.enter)
    # Nothing went to the agent: the words wait in a list over the field, the next first
    @test [x.words for x in s.waiting] == ["Second thought", "Third thought"] && length(heard_lines()) == n
    @test count(it -> it isa K.YouSaid, items()) == yours && pane.field.buf.lines == [""] && w.focus === pane.field
    frames(w, 3)
    list, foot = named("Waiting"), named("Agent foot")
    rows = [r for r in flat(K.rect(e)) if hasproperty(r.from, :name) && r.from.name == "Words that wait"]
    @test list !== nothing && length(rows) == 2 && rows[1].top < rows[2].top && list.top + list.height <= foot.top + 1px
    @test says(list, "Waiting for Claude") && named("Give now") !== nothing && named("Take back") !== nothing
    # Over the words of each, a line says what goes to the agent with them: what the window showed when you gave them
    has(r, name) = any(x -> hasproperty(x.from, :name) && x.from.name == name, flat(r))
    @test !isempty(s.waiting[1].about) && all(r -> has(r, "Waiting about") && says(r, s.waiting[1].about), rows)
    about, box = named("Waiting about"), named("Waiting words")
    @test about !== nothing && rows[1].top < about.top && about.top + about.height <= box.top + 1px && abs(about.left - box.left) < 1px
    # The buttons are beside the words, under that line
    @test named("Give now").top >= about.top + about.height - 1px
    # What you changed in a reply goes with the words that the agent takes next, so the first of them say so
    @test named("Waiting changes") === nothing && K.waiting_changed(s, s.waiting[1]) == 0
    reply = last(filter(it -> it isa K.AgentReply, items()))
    reply.saw = reply.text * "\nA line that you took out"
    frames(w, 3)
    rows = [r for r in flat(K.rect(e)) if hasproperty(r.from, :name) && r.from.name == "Words that wait"]
    @test K.waiting_changed(s, s.waiting[1]) == 1 && K.waiting_changed(s, s.waiting[2]) == 0
    @test has(rows[1], "Waiting changes") && says(rows[1], "Your changes to a reply") && !has(rows[2], "Waiting changes") && says(rows[1], s.waiting[1].about)
    shot("agent-words-wait")
    reply.saw = nothing
    frames(w, 3)
    # Words that nothing goes with have no such line, and are as tall as before
    tall = rows[2].height
    kept = s.waiting[2].about
    s.waiting[2].about = ""
    frames(w, 3)
    rows = [r for r in flat(K.rect(e)) if hasproperty(r.from, :name) && r.from.name == "Words that wait"]
    @test !has(rows[2], "Goes with the words") && has(rows[1], "Goes with the words") && rows[2].height == tall - K.WAITING_ABOUT
    s.waiting[2].about = kept
    frames(w, 3)
    # The words are laid out as wide as the box that shows them, less part of a pixel
    next = s.waiting[1]
    sub, box = K.waiting_editor(pane, next), named("Waiting words")
    @test 0px <= box.width - sub.width < 1px
    # A click in words that wait puts the caret there, and typing changes them. Return gives the keyboard back to the field.
    click((box.left + 2px, box.top + box.height / 2))
    @test w.focus === sub
    typed("My ")
    key(Keys.enter)
    @test sub.buf.lines == ["My Second thought"] && w.focus === pane.field && length(s.waiting) == 2 && length(heard_lines()) == n
    # The × takes words away
    gone = s.waiting[2]
    click(K.pane_button(pane, :unwait, gone))
    @test length(s.waiting) == 1 && !haskey(pane.parts, (:waiting, objectid(gone)))
    # When you stop the agent, the words stay, and the line over them says how to send them
    K.stop!(s)
    ok = until(() -> !s.busy)
    frames(w, 3)
    @test ok && length(s.waiting) == 1 && !any(l -> occursin("Second thought", l), heard_lines())
    @test says(named("Waiting"), "Not sent yet. Return sends it.")
    # Return in the empty field sends them as they are now, with what the window showed when you gave them
    key(Keys.enter)
    ok = until(() -> !s.busy && isempty(s.waiting))
    @test ok && occursin("</ladder>\\n\\nMy Second thought", last(heard_lines())) && !any(l -> occursin("Third thought", l), heard_lines())
    @test any(it -> it isa K.YouSaid && it.words == "My Second thought" && !isempty(it.about), items()) && last(items()) isa K.AgentReply
    frames(w, 3)
    @test named("Waiting") === nothing && !haskey(pane.parts, (:waiting, objectid(next)))
    # The agent takes the next words by itself when its turn ends
    pane.field.buf.lines = ["Now go slow"]
    K.send_words!(pane)
    ok = until(() -> occursin("go slow", last(heard_lines())))
    pane.field.buf.lines = ["After that"]
    K.send_words!(pane)
    frames(w, 3)
    n = length(heard_lines())
    @test ok && length(s.waiting) == 1 && s.busy
    K.take_line!(s, done)
    ok = until(() -> isempty(s.waiting) && !s.busy)
    @test ok && length(heard_lines()) == n + 1 && occursin("After that", last(heard_lines()))
    # The arrow gives words to Claude Code at once, while it works. They no longer wait, so they can't change.
    pane.field.buf.lines = ["Now go slow"]
    K.send_words!(pane)
    ok = until(() -> occursin("go slow", last(heard_lines())))
    pane.field.buf.lines = ["Then wait your turn"]
    K.send_words!(pane)
    frames(w, 3)
    n = length(heard_lines())
    @test ok && length(s.waiting) == 1 && K.gives_now(s)
    click(K.pane_button(pane, :now, only(s.waiting)))
    ok = until(() -> length(heard_lines()) > n)
    @test ok && s.busy && isempty(s.waiting) && occursin("wait your turn", last(heard_lines())) && last(items()) isa K.YouSaid
    # After a turn that went wrong, the words stay. Your next words send them first, and then go themselves.
    pane.field.buf.lines = ["And one more"]
    K.send_words!(pane)
    K.take_line!(s, done)
    K.note!(s, "Claude stopped: no credit", true)
    frames(w, 4)
    n = length(heard_lines())
    @test !s.busy && [x.words for x in s.waiting] == ["And one more"] && K.ended_badly(s)
    pane.field.buf.lines = ["Go on"]
    K.send_words!(pane)
    ok = until(() -> isempty(s.waiting) && !s.busy)
    said = heard_lines()
    @test ok && length(said) == n + 2 && occursin("And one more", said[end-1]) && occursin("Go on", said[end])
    pane.field.buf.lines = [""]
    pane.field.buf.caret = pane.field.buf.anchor = (1, 0)
    K.focus(e)
  end

  @testset "The line of the steps that the agent is at work on hides them" begin
    shown() = count(r -> hasproperty(r.from, :name) && r.from.name == "Step", flat(K.rect(e)))
    lines() = filter(r -> hasproperty(r.from, :name) && r.from.name == "Steps", flat(K.rect(e)))
    pane.field.buf.lines = ["Now keep at it"]
    K.send_words!(pane)
    ok = until(() -> count(it -> it isa K.AgentStep && startswith(it.words, "Looking for brush"), items()) == 5)
    @test ok && pane.session.busy && last(items()).state == :going
    frames(w, 2)
    was = shown()
    # It shows each step while the agent is at work on them, with a line above them that hides them
    line = last(lines())
    @test line.from.from.what[2] == 0
    click((line.left + 30px, line.top + line.height / 2)); frames(w, 2)
    @test shown() == was - 5 && last(lines()).from.from.what[2] == 5
    # The agent goes on, so the pane says that it's at work, under the line. A Spinner draws a box called Spinner.
    line = last(lines())
    @test any(r -> hasproperty(r.from, :name) && r.from.name == "Spinner" && r.top > line.top, flat(named("Agent")))
    click((line.left + 30px, line.top + line.height / 2)); frames(w, 2)
    @test shown() == was && last(lines()).from.from.what[2] == 0
    # Shut again, it stays shut after the agent stops
    line = last(lines())
    click((line.left + 30px, line.top + line.height / 2)); frames(w, 2)
    stop = named("Stop")
    click((stop.left + stop.width / 2, stop.top + stop.height / 2))
    ok = until(() -> !pane.session.busy)
    frames(w, 2)
    @test ok && shown() == was - 5 && last(lines()).from.from.what[2] == 5
  end

  @testset "A key for the window works from the agent's pane, and Esc leaves your words" begin
    K.focus(pane.field)
    typed("half a thought")
    key(Keys.escape)
    @test pane.field.buf.lines == ["half a thought"] && w.focus === pane.field && K.agent_mode(e)
    # The agent is what agent mode is for, so nothing hides its pane. The sidebar's button and ⌘\ show the sidebar, with
    # its tabs and the folder's files, at the pane's left. The pane and the card give it the room, and both stay.
    buttons = [r.from.from.action for r in flat(K.rect(e)) if hasproperty(r.from, :from) && r.from.from isa K.ToolButton]
    @test :panel in buttons && :right_panel in buttons && :back in buttons
    @test !e.panel && named("Files") === nothing && named("Agent").left == 0px
    was = (named("Agent").width, named("Page card").left, named("Agent head").left)
    card_end = named("Page card").left + named("Page card").width
    window_was = (w.size[1], w.position[1])
    outline_was = named("Outline").width
    key(Keys.backslash, Keys.cmd)
    e.slid = 0.0
    frames(w, 3)
    files, agent, card = named("Files"), named("Agent"), named("Page card")
    @test e.panel && K.agent_shows(e) && files !== nothing && agent !== nothing
    @test files.left == 0px && files.width == K.panel_w(e) && agent.left == files.width
    @test agent.width >= K.AGENT_MIN && agent.left + agent.width + K.PAGE_CARD_GAP == card.left
    # The window grows by the sidebar's width where the screen has room, so the pane and the card keep their widths.
    # The outline is a part of the window's width until it's `OUTLINE_W`, so a wider window can give it a little of the pane's room.
    grew = w.size[1] - window_was[1]
    more = named("Outline").width - outline_was
    @test 0px <= grew <= files.width && card.left + card.width == card_end + grew - more && card.width >= K.PAGE_CARD_NARROWEST
    @test grew < files.width || ((agent.width, card.left) == (was[1] - more, was[2] + grew - more) && w.position[1] <= window_was[2])
    # It lists the folder's files, on the window's glass, once the chevron of the tab of the file that shows opens them
    K.state_of(e, K.TabsState).files = true; frames(w, 2)
    @test any(r -> hasproperty(r.from, :name) && r.from.name == "Folder", flat(named("Files"))) && files.from.background.color.alpha == 0
    K.state_of(e, K.TabsState).files = false; frames(w, 2)
    # The agent's heading is over the agent's pane, and the two arrows are at the pane's right end
    @test named("Agent head").left >= files.width
    arrows = [r for r in flat(K.rect(e)) if hasproperty(r.from, :from) && r.from.from isa K.ToolButton && r.from.from.action in (:back, :forward)]
    @test length(arrows) == 2 && all(r -> files.width < r.left && r.left + r.width <= card.left, arrows)
    # The button's click hides the sidebar again, and the pane and the card are as they were
    key(Keys.backslash, Keys.cmd)
    e.slid = 0.0
    frames(w, 3)
    @test !e.panel && named("Files") === nothing && (w.size[1], w.position[1]) == window_was
    @test (named("Agent").width, named("Page card").left, named("Agent head").left) == was
    # A window that can't grow, like one that fills a screen, keeps its size: the pane and the card give the sidebar its room
    e.full_screen = true
    key(Keys.backslash, Keys.cmd)
    e.slid = 0.0
    frames(w, 3)
    files, agent, card = named("Files"), named("Agent"), named("Page card")
    @test e.panel && w.size[1] == window_was[1] && agent.left == files.width && card.left + card.width == card_end
    @test K.AGENT_MIN <= agent.width < was[1] && agent.left + agent.width + K.PAGE_CARD_GAP == card.left
    key(Keys.backslash, Keys.cmd)
    e.slid = 0.0
    e.full_screen = false
    frames(w, 3)
    @test !e.panel && w.size[1] == window_was[1] && (named("Agent").width, named("Page card").left) == was[1:2]
    # The agent's name in the top bar has the pane's ink
    name_ink() = only(x.from.color for x in flat(named("Agent name")) if x.from isa K.Text)
    @test name_ink() == K.PANE_COLOURS.ink
    # The button at the right end of the top bar hides the outline. The card stays beside the window's edge, and the agent has the room.
    K.toggle_right!(e)
    K.state_of(e, K.RightSlide).slid = (0.0, 0.0)
    frames(w, 2)
    @test named("Outline") === nothing && named("Page card").left + named("Page card").width + K.PAGE_CARD_GAP == w.size[1]
    @test named("Agent").width > was[1]
    # The agent's name keeps the pane's ink. The bar's right end has the page's colours now, and the name took them, dark on the dark pane.
    @test name_ink() == K.PANE_COLOURS.ink
    # The file's name in the top bar stays in the middle of the card, which is too narrow for the right end's usual room
    @test off_card_middle() <= 1
    # The card's right corners are in the window's corners, and have the window's curve, the gap less round
    r = named("Page card").from.radius
    @test r.tl == r.bl == K.PAGE_CARD_ROUND && r.tr == r.br == K.WINDOW_ROUND - K.PAGE_CARD_GAP
    K.toggle_right!(e)
    K.state_of(e, K.RightSlide).slid = (1.0, 0.0)
    frames(w, 2)
    @test named("Outline") !== nothing && (named("Agent").width, named("Page card").left) == was[1:2]
  end

  @testset "↑ and ↓ bring back the words that you gave the agent before in the same folder, as a terminal does" begin
    # The words that you sent are kept beside the settings file, so a test's words are its own
    folder = K.pane_dir(pane)
    @test folder == pane.session.dir && K.said_file() == joinpath(dir, "prompts")
    @test "Make a table" in K.said_before(K.said_file(), folder)
    kept = K.SETTINGS_FILE[]
    typing = pane.field   # the next tests want the words that the test before typed
    K.SETTINGS_FILE[] = joinpath(mktempdir(), "settings")
    try
      file = K.said_file()
      K.keep_said!(file, folder, "Older words")
      K.keep_said!(file, joinpath(dir, "elsewhere"), "Words of another folder")
      K.keep_said!(file, folder, "Make the title bigger\nand bold")
      K.keep_said!(file, folder, "Fix the typo")
      K.keep_said!(file, folder, "Fix the typo")
      # The words of another folder don't come back, and the same words twice in a row come back once
      @test K.said_before(file, folder) == ["Fix the typo", "Make the title bigger\nand bold", "Older words"]
      K.pane_field!(pane); K.focus(pane.field); frames()
      lines() = pane.field.buf.lines
      typed("half")
      key(Keys.up)
      @test lines() == ["Fix the typo"] && pane.field.buf.caret == (1, 12)
      # While the field shows words that came back, ↑ goes on, though the caret is on the last of their lines
      key(Keys.up)
      @test lines() == ["Make the title bigger", "and bold"] && pane.field.buf.caret == (2, 8)
      key(Keys.up)
      @test lines() == ["Older words"]
      # Nothing is older, so the caret moves as usual
      key(Keys.up)
      @test lines() == ["Older words"] && pane.field.buf.caret == (1, 0)
      key(Keys.down); key(Keys.down)
      @test lines() == ["Fix the typo"]
      # ↓ after the newest words puts back what you were typing, and then it moves the caret
      key(Keys.down)
      @test lines() == ["half"]
      key(Keys.down)
      @test lines() == ["half"] && pane.field.buf.caret == (1, 4)
      # Words that came back and that you change are yours: ↑ moves the caret up their lines, and on the top line it goes on
      key(Keys.up); key(Keys.up)
      typed(" now")
      @test lines() == ["Make the title bigger", "and bold now"]
      key(Keys.up)
      @test lines() == ["Make the title bigger", "and bold now"] && pane.field.buf.caret[1] == 1
      key(Keys.up)
      @test lines() == ["Older words"]
      # ⌘Z puts back what the field showed before
      key(Keys.z, Keys.cmd)
      @test lines() == ["Make the title bigger", "and bold now"]
      # Words that start with a slash come back too, and the next ↑ goes on from them, not into the list of commands
      K.keep_said!(file, folder, "/new")
      K.pane_field!(pane); K.focus(pane.field); frames()
      key(Keys.up)
      @test lines() == ["/new"] && !isempty(K.slash_rows(pane, "/new"))
      key(Keys.up)
      @test lines() == ["Fix the typo"]
    finally
      K.SETTINGS_FILE[] = kept
      pane.field = typing; K.focus(pane.field); frames()
    end
  end

  @testset "A drag of the strip beside the card gives the agent or the page more of the window" begin
    move(x, y) = (w.mouse = typeof(w.mouse)(x, y); onmouse(w, MouseMove(w.mouse, w)); frames(w, 2))
    hold() = (w.keys |= Keys.mouse_left; onkey(w, KeyPress{Keys.mouse_left}(0, w)); frames(w, 1))
    drop() = (w.keys ⊻= Keys.mouse_left; onkey(w, KeyRelease{Keys.mouse_left}(0, w)); frames(w, 2))
    edge, card, left = named("Card edge"), named("Page card"), named("Agent")
    # The strip fills the gap between the agent's pane and the card
    @test edge !== nothing && edge.left == left.left + left.width && edge.left + edge.width == card.left
    @test K.PAGE_CARD_CHOSEN[] === nothing
    was = (agent=left.width, card=card.width, right=card.left + card.width, text=e.width)
    x, y = edge.left + 4px, edge.top + 300px
    # A drag to the right gives the agent 100px of the card. The card's right edge stays, and the page's text wraps in the new width.
    move(x, y); hold(); move(x + 60px, y); move(x + 100px, y); drop()
    card, left = named("Page card"), named("Agent")
    @test left.width == was.agent + 100px && card.width == was.card - 100px
    @test card.left + card.width == was.right && left.width + K.PAGE_CARD_GAP == card.left
    @test e.width == was.text - 100px
    @test K.PAGE_CARD_CHOSEN[] == card.width
    # A mouse that moves with no button down changes nothing
    move(x + 300px, y)
    @test named("Page card").width == was.card - 100px
    # A wider window gives the agent the new room, as before
    w.size = typeof(w.size)(w.size[1] + 200px, w.size[2]); frames(w, 3)
    @test named("Page card").width == was.card - 100px
    @test named("Agent").width == w.size[1] - named("Outline").width - named("Page card").width - 2K.PAGE_CARD_GAP > was.agent + 100px
    w.size = typeof(w.size)(w.size[1] - 200px, w.size[2]); frames(w, 3)
    # A drag to the left gives the page more, and stops while the agent still has its least width
    edge = named("Card edge")
    x = edge.left + 4px
    move(x, y); hold(); move(x - 150px, y); drop()
    @test named("Page card").width == was.card + 50px && named("Agent").width == was.agent - 50px
    edge = named("Card edge"); x = edge.left + 4px
    move(x, y); hold(); move(x - 2000px, y); drop()
    @test named("Agent").width == K.AGENT_MIN && named("Page card").left == K.AGENT_MIN + K.PAGE_CARD_GAP
    # A drag far to the right leaves the card its least width
    edge = named("Card edge"); x = edge.left + 4px
    move(x, y); hold(); move(x + 3000px, y); drop()
    @test named("Page card").width == K.PAGE_CARD_NARROWEST && named("Page card").left + K.PAGE_CARD_NARROWEST == was.right
    # Two clicks on the strip give the card a page's shape again
    edge = named("Card edge"); x = edge.left + 4px
    move(x, y); hold(); drop(); hold(); drop()
    @test K.PAGE_CARD_CHOSEN[] === nothing
    @test named("Page card").width == was.card && named("Agent").width == was.agent && e.width == was.text
  end

  @testset "The card's width is kept in the settings file" begin
    e.remember = true
    K.page_card!(e, 500px)
    @test occursin("\npagecard=500.0\n", read(K.settings_file(), String))
    K.PAGE_CARD_CHOSEN[] = nothing
    K.load_settings!(e)
    @test K.PAGE_CARD_CHOSEN[] == 500px
    frames(w, 2)
    @test named("Page card").width == 500px
    K.page_card!(e, nothing)
    @test occursin("\npagecard=\n", read(K.settings_file(), String))
    K.PAGE_CARD_CHOSEN[] = 500px
    K.load_settings!(e)
    @test K.PAGE_CARD_CHOSEN[] === nothing
    e.remember = false
    frames(w, 2)
  end

  @testset "A card's width from an earlier drag leaves the agent's pane its own width when agent mode starts" begin
    # A width that a drag in a wider window gave the card, with too little room in this one for it and the pane
    size_was = w.size
    w.size = typeof(w.size)(1600px, size_was[2])
    frames(w, 2)
    @test K.agent_shows(e)
    room = w.size[1] - K.menu_room(e) - K.outline_room(e) - 2K.PAGE_CARD_GAP
    K.PAGE_CARD_CHOSEN[] = room - K.AGENT_MIN
    K.state_of(e, K.CardDragged).dragged = false   # as when agent mode starts
    frames(w, 2)
    @test K.page_card_wide(e) == room - K.AGENT_W && K.agent_wide(e) == K.AGENT_W
    # A drag in this window gives the card the room it asks for, down to the pane's least width
    K.page_card!(e, room - K.AGENT_MIN)
    frames(w, 2)
    @test K.state_of(e, K.CardDragged).dragged && K.page_card_wide(e) == room - K.AGENT_MIN && K.agent_wide(e) == K.AGENT_MIN
    K.page_card!(e, nothing)
    w.size = size_was
    frames(w, 2)
  end

  @testset "Agent Mode again puts the window back, and the session stays" begin
    s = pane.session
    K.agent_mode!(e)
    frames(w, 3)
    @test !K.agent_mode(e) && w.size[1] == 900px
    @test named("Agent") === nothing && named("Page card") === nothing
    # The outline stays at the right, as the sidebar is at the left
    @test named("Outline") !== nothing && only(K.right_part(e)).icon == "layout-sidebar-reverse"
    @test !e.panel
    @test pane.session === s && K.running(s)
    K.agent_mode!(e)
    frames(w, 3)
    @test named("Reply") !== nothing && pane.field.buf.lines == ["half a thought"]
    # End Agent Session ends the program, and the next words start another
    K.end_agent_session!(e)
    ok = until(() -> !K.running(s))
    @test ok && pane.session === nothing && named("Reply") === nothing
  end

  @testset "A click on the agent's name lists the agents, and Codex works by turns" begin
    name = named("Agent name")
    @test name !== nothing && name.top + name.height <= K.TOPBAR_H
    click((name.left + 10px, name.top + 10px))
    frames()
    menus = [p for p in K.popups(w) if p.key == K.AGENT_MENU]
    @test length(menus) == 1
    # Each agent has a row with its logo, and the pane's agent has a tick
    rows() = [r for r in flat(only(p for p in K.popups(w) if p.key == K.AGENT_MENU).scene) if hasproperty(r.from, :name) && r.from.name == "Agent row"]
    icons(r) = [x.from.from.name for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.Icon]
    @test [r.from.from.name for r in rows()] == ["Claude", "Antigravity", "Codex", "Grok"]
    @test icons(rows()[1]) == ["agent-claude", "check"] && icons(rows()[4]) == ["agent-grok"]
    @test all(r -> r.top >= K.TOPBAR_H - 12px, rows())
    # A click on a row makes that agent the pane's, and shuts the menu
    grok = rows()[4]
    click((grok.left + 20px, grok.top + 10px))
    @test e.ai == "Grok" && K.pane_agent(pane, e) == "Grok" && !any(p -> p.key == K.AGENT_MENU, K.popups(w))
    K.pane_agent!(pane, "Claude")
    # Settings says which agents are listed. One that's taken out goes from the menu, and the one that's chosen stays whatever its box says.
    e.remember = true
    K.agent_listed!(e, "Codex", false)
    K.agent_listed!(e, "Claude", false)
    @test K.listed_agents(e) == ["Claude", "Antigravity", "Grok"]
    @test [c.name for c in K.choices_for(K.AgentChoice, e)] == ["Claude", "Antigravity", "Grok"]
    @test occursin("\nagentshidden=Claude,Codex\n", read(K.settings_file(), String))
    click((name.left + 10px, name.top + 10px))
    frames()
    @test [r.from.from.name for r in rows()] == ["Claude", "Antigravity", "Grok"]
    K.close_popup!(w, K.AGENT_MENU)
    empty!(K.AGENTS_HIDDEN[])
    K.load_settings!(e)
    @test K.AGENTS_HIDDEN[] == Set(["Claude", "Codex"])
    K.agent_listed!(e, "Codex", true)
    K.agent_listed!(e, "Claude", true)
    @test K.listed_agents(e) == ["Claude", "Antigravity", "Codex", "Grok"] && occursin("\nagentshidden=\n", read(K.settings_file(), String))
    e.remember = false
    frames()
    K.TURN_COMMAND[] = shell_program(turner)
    for (agent, step) in (("Codex", "Running cat plan.md"),)
      K.pane_agent!(pane, agent)
      frames()
      @test e.ai == agent && pane.session === nothing && K.pane_agent(pane, e) == agent
      pane.field.buf.lines = ["Read the plan"]
      K.send_words!(pane)
      s = pane.session
      @test s.turns && s.agent == agent && s.busy
      ok = until(() -> !s.busy && !K.running(s))
      its = items()
      @test ok && [typeof(i) for i in its] == [K.YouSaid, K.AgentReply, K.AgentStep, K.AgentReply]
      @test its[2].text == "I will read it." && its[2].whole && its[4].text == "It has paint." && its[4].whole
      @test its[3].words == step && its[3].state == :done
      @test s.id == "sess-$agent"
      # The second turn names the session, so the agent goes on with it. No program runs between turns, and the pane says so.
      frames()
      @test named("Reply") !== nothing
      pane.field.buf.lines = ["And then?"]
      K.send_words!(pane)
      ok = until(() -> !s.busy && !K.running(s))
      said = readlines(turns)
      @test ok && pane.session === s && length(items()) == 8
      # The agent reads what Ladder says of itself before the first words
      @test startswith(said[end-1], "$agent||<ladder-brief> You are in Ladder") && endswith(said[end-1], "Read the plan")
      @test occursin("</ladder-brief>  <ladder>", said[end-1])
      @test startswith(said[end], "$agent|sess-$agent|<ladder>") && endswith(said[end], "And then?")
    end
    s = pane.session
    # What you say while a turn is under way waits in the pane. Stop ends the turn, and what waited stays till you send again.
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    pane.field.buf.lines = ["Later words"]
    K.send_words!(pane)
    @test s.busy && K.running(s) && [x.words for x in s.waiting] == ["Later words"] && isempty(s.queue)
    until(() -> endswith(last(readlines(turns)), "go slow"))   # the program writes its words down a moment after it starts
    n = length(readlines(turns))
    K.stop!(s)
    ok = until(() -> !s.busy && !K.running(s))
    frames(w, 3)
    @test ok && length(s.waiting) == 1 && isempty(s.queue) && length(readlines(turns)) == n
    K.unwait!(pane, only(s.waiting))
    @test last(items()) isa K.SessionNote && last(items()).words == "You stopped Codex." && !last(items()).bad
    # A turn whose program fails says the line of what it wrote that names the error
    pane.field.buf.lines = ["fail please"]
    K.send_words!(pane)
    ok = until(() -> !s.busy && !K.running(s))
    @test ok && last(items()) isa K.SessionNote && last(items()).bad && last(items()).words == "Codex stopped: Error: no key for Codex"
    # Claude again ends the session with Codex
    K.pane_agent!(pane, "Claude")
    frames()
    @test e.ai == "Claude" && pane.session === nothing
    K.TURN_COMMAND[] = nothing
  end

  @testset "Antigravity's program stays for the session, and asks before a command, which Allow or Refuse answers" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    K.pane_agent!(pane, "Antigravity")
    frames()
    @test e.ai == "Antigravity" && pane.session === nothing
    pane.field.buf.lines = ["Read the plan"]
    K.send_words!(pane)
    s = pane.session
    @test !s.turns && K.running(s) && s.busy
    ok = until(() -> !s.busy)
    its = items()
    @test ok && [typeof(i) for i in its] == [K.YouSaid, K.AgentReply, K.AgentStep, K.AgentReply]
    @test its[2].text == "I will read it." && its[2].whole && its[4].text == "It has paint." && its[4].whole
    @test its[3].words == "Reading plan.md" && its[3].state == :done
    # The program stays, with its session, and the agent says which model it works with
    @test K.running(s) && s.id == "acp-1" && s.running == "gemini-4-neon-low"
    # Ladder said what it can do, asked for a session in the folder with what it says of itself, and for the accept-edits mode
    said = acp_lines()
    @test occursin("\"method\":\"initialize\"", said[1]) && occursin("\"terminal\":false", said[1])
    @test occursin("\"method\":\"session/new\"", said[2]) && occursin("\"cwd\":\"$(in_json(s.dir))\"", said[2]) && occursin("\"append\":\"You are in Ladder", said[2])
    @test occursin("\"method\":\"session/set_mode\"", said[3]) && occursin("\"modeId\":\"accept-edits\"", said[3])
    @test occursin("\"method\":\"session/prompt\"", said[4]) && occursin("\"sessionId\":\"acp-1\"", said[4]) && occursin("Read the plan", said[4])
    # A command that its settings make it ask for shows Allow and Refuse, and Allow lets it run
    pane.field.buf.lines = ["Please run it"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentWants)
    @test ok
    wants, step = last(items()), items()[end-1]
    @test step isa K.AgentStep && step.words == "Running make paint" && step.state == :going
    @test wants.tool == "Bash" && wants.detail == "make paint" && wants.words == "running make paint" && wants.answer == :none
    frames(w, 3)
    @test named("Agent asks") !== nothing
    allow = named("Allow")
    click((allow.left + allow.width / 2, allow.top + allow.height / 2))
    @test wants.answer == :allowed
    ok = until(() -> !s.busy)
    @test ok && step.state == :done && last(items()).text == "It ran."
    @test any(l -> occursin("\"id\":\"7\"", l) && occursin("\"optionId\":\"allow\"", l), acp_lines())
    # Refuse says no, and the step fails
    pane.field.buf.lines = ["Now run it again"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentWants)
    frames(w, 3)
    refuse = named("Refuse")
    click((refuse.left + refuse.width / 2, refuse.top + refuse.height / 2))
    ok = until(() -> !s.busy)
    @test ok && any(l -> occursin("\"optionId\":\"deny\"", l), acp_lines()) && last(items()).text == "I left it." && items()[findlast(it -> it isa K.AgentStep, items())].state == :failed
    # Antigravity reaches Ladder's tool through its own `call_mcp_tool`. The step shows the code, and Ladder allows it without asking you.
    asked = count(it -> it isa K.AgentWants, items())
    pane.field.buf.lines = ["Please do a sum"]
    K.send_words!(pane)
    ok = until(() -> !s.busy)
    step = items()[findlast(it -> it isa K.AgentStep, items())]
    @test ok && K.code_tool(step.tool) && step.words == "Running 6 * 7" && step.state == :done && last(items()).text == "It is 42."
    @test count(it -> it isa K.AgentWants, items()) == asked && any(l -> occursin("\"id\":\"9\"", l) && occursin("\"optionId\":\"allow\"", l), acp_lines())
    # A tool of another server shows the server's name and its own, and nothing allows it for you
    given = K.JSONObject(["Arguments", "ServerName", "ToolName"], Any[K.JSONObject(["query"], Any["paint"]), "github", "search_issues"])
    tool = K.acp_tool(K.JSONObject(["name", "rawInput"], Any["call_mcp_tool", given]))
    @test K.tool_words(tool, K.acp_input(given)) == "Using github: search issues" && !K.code_tool(tool)
    # What you say while the agent works waits in the pane. Stop cancels the turn, and what waited stays till you send again.
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    pane.field.buf.lines = ["Later words"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentStep)
    @test ok && s.busy && length(s.waiting) == 1 && isempty(s.talk.held) && last(items()).words == "Reading notes.md"
    # Antigravity takes words while it works once its session is ready, so the waiting words have the button that gives them now
    frames(w, 3)
    @test K.gives_now(s) && named("Take back") !== nothing && named("Give now") !== nothing
    @test !K.gives_now(K.AgentSession(agent="Antigravity", busy=true, talk=K.AcpTalk(ready=false)))
    K.stop!(s)
    ok = until(() -> !s.busy)
    frames(w, 3)
    @test ok && occursin("\"method\":\"session/cancel\"", last(acp_lines())) && length(s.waiting) == 1
    @test last(items()) isa K.SessionNote && last(items()).words == "You stopped Antigravity." && !last(items()).bad
    @test !any(l -> occursin("Later words", l), acp_lines()) && K.running(s)
    K.unwait!(pane, only(s.waiting))
    # Clicking Give now sends the waiting words to Antigravity mid-turn; the earlier prompt answers at once,
    # while the session stays busy until the urgent prompt ends, and later waiting words stay in the queue
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentStep && last(items()).words == "Reading notes.md")
    pane.field.buf.lines = ["steer slow"]
    K.send_words!(pane)
    pane.field.buf.lines = ["steer now"]
    K.send_words!(pane)
    frames(w, 3)
    @test ok && s.busy && [x.words for x in s.waiting] == ["steer slow", "steer now"]
    click(K.pane_button(pane, :now, first(s.waiting)))
    ok = until(() -> last(items()) isa K.AgentStep && last(items()).words == "Reading urgent.md")
    frames(w, 3)
    @test ok && s.busy && [x.words for x in s.waiting] == ["steer now"] && any(it -> it isa K.YouSaid && it.words == "steer slow", items())
    click(K.pane_button(pane, :now, only(s.waiting)))
    ok = until(() -> !s.busy && isempty(s.waiting))
    @test ok && last(items()) isa K.AgentReply && last(items()).text == "Got it."
    # While Antigravity waits for Allow or Refuse, Give now is hidden, and a racing mid-turn prompt error leaves the turn alive
    pane.field.buf.lines = ["Please run it"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentWants)
    wants = last(items())
    pane.field.buf.lines = ["Wait for permission"]
    K.send_words!(pane)
    frames(w, 3)
    @test ok && !K.gives_now(s) && named("Take back") !== nothing && named("Give now") === nothing
    K.acp_prompt!(s, K.acp_message("Race words"))
    ok = until(() -> last(items()) isa K.SessionNote && last(items()).bad)
    @test ok && s.busy && wants.answer == :none && occursin("permission", last(items()).words)
    # Stop while the agent asks cancels what it asked
    K.stop!(s)
    ok = ok && until(() -> !s.busy)
    @test ok && wants.answer == :gone && any(l -> occursin("\"id\":\"7\"", l) && occursin("\"outcome\":\"cancelled\"", l), acp_lines())
    K.unwait!(pane, only(s.waiting))
    # A program that starts again goes on with the session of its name
    K.close!(s)
    ok = until(() -> !K.running(s))
    pane.field.buf.lines = ["Read the plan again"]
    K.send_words!(pane)
    ok = ok && until(() -> !s.busy && last(items()) isa K.AgentReply)
    @test ok && pane.session === s && any(l -> occursin("\"method\":\"session/resume\"", l) && occursin("\"sessionId\":\"acp-1\"", l), acp_lines())
    # When the agent hasn't got that session any more, a new one starts, and gets your words
    K.close!(s)
    ok = until(() -> !K.running(s))
    s.id = "gone"
    pane.field.buf.lines = ["Read the plan once more"]
    K.send_words!(pane)
    ok = ok && until(() -> !s.busy && last(items()) isa K.AgentReply)
    notes = [it.words for it in items() if it isa K.SessionNote]
    @test ok && s.id == "acp-1" && last(notes) == "Antigravity doesn't have this session any more, so a new one starts here. It doesn't know what was said before."
    @test occursin("Read the plan once more", last(filter(l -> occursin("session/prompt", l), acp_lines())))
    K.pane_agent!(pane, "Claude")
    frames()
    ok = until(() -> !K.running(s))
    @test ok && e.ai == "Claude" && pane.session === nothing
  end

  @testset "Grok's program stays for the session too: it takes Ladder's words as rules, has the julia tool, and changes its model at once" begin
    K.pane_agent!(pane, "Grok")
    frames()
    @test e.ai == "Grok" && pane.session === nothing && !K.by_turns("Grok")
    before = length(acp_lines())
    pane.field.buf.lines = ["make it taller"]
    K.send_words!(pane)
    s = pane.session
    @test !s.turns && K.speaks_acp(s) && K.running(s) && s.busy
    @test K.session_command(K.AgentSession(agent="Grok")) == K.ACP_COMMAND[] && K.ACP_OPTIONS["Grok"] == ["agent", "stdio"]
    ok = until(() -> !s.busy)
    its = items()
    @test ok && [typeof(i) for i in its] == [K.YouSaid, K.AgentReply, K.AgentStep, K.AgentStep, K.AgentStep, K.AgentReply]
    @test its[2].text == "I will make it taller." && its[6].text == "It is 25 tall."
    # Grok reaches Ladder's tool through its own `use_tool`, and a later update gives each step another title. The step keeps its tool.
    @test K.code_tool(its[3].tool) && its[3].words == "Running tall = 25" && its[3].state == :done
    @test its[4].tool == "Read" && its[4].words == "Reading plan.md" && its[4].state == :done
    @test its[5].tool == "Bash" && its[5].words == "List the files" && its[5].state == :done
    @test K.tool_words("search_tool", nothing) == "Looking for a tool" && K.tool_icon("search_tool") == "search"
    @test K.running(s) && s.id == "grok-1" && s.running == "grok-4.7"
    # The session comes with what Ladder says of itself as rules, and with the tool server. Grok has no accept-edits mode to ask for.
    said = acp_lines()[before+1:end]
    @test occursin("\"method\":\"initialize\"", said[1])
    @test occursin("\"method\":\"session/new\"", said[2]) && occursin("\"rules\":\"You are in Ladder", said[2]) && occursin("\"name\":\"ladder\"", said[2])
    @test occursin("tool named julia", K.session_brief(s))
    @test occursin("\"method\":\"session/prompt\"", said[3]) && !any(l -> occursin("session/set_mode", l), said)
    # A request of Grok's own that Ladder doesn't do gets an error, so Grok doesn't wait for an answer
    @test any(l -> occursin("\"id\":\"g9\"", l) && occursin("-32601", l), said)
    # The model changes while the program runs
    K.model!(s, "grok-4.6")
    ok = until(() -> s.running == "grok-4.6")
    @test ok && occursin("\"method\":\"session/set_model\"", last(acp_lines())) && occursin("\"modelId\":\"grok-4.6\"", last(acp_lines()))
    # Grok doesn't take words mid-turn, so waiting words have no button that gives them now
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    pane.field.buf.lines = ["Later for Grok"]
    K.send_words!(pane)
    ok = until(() -> last(items()) isa K.AgentStep && last(items()).words == "Reading notes.md")
    frames(w, 3)
    @test ok && s.busy && !K.gives_now(s) && named("Take back") !== nothing && named("Give now") === nothing
    K.stop!(s)
    ok = until(() -> !s.busy)
    @test ok && length(s.waiting) == 1
    K.unwait!(pane, only(s.waiting))
    # A program that starts again goes on with the session of its name, which keeps its rules
    K.close!(s)
    ok = until(() -> !K.running(s))
    pane.field.buf.lines = ["Read the plan"]
    K.send_words!(pane)
    ok = ok && until(() -> !s.busy && last(items()) isa K.AgentReply)
    @test ok && any(l -> occursin("\"method\":\"session/resume\"", l) && occursin("\"sessionId\":\"grok-1\"", l), acp_lines())
    K.pane_agent!(pane, "Claude")
    frames()
    ok = until(() -> !K.running(s))
    @test ok && e.ai == "Claude" && pane.session === nothing
    empty!(K.MODELS_CHOSEN[])
    rm(acp_heard, force=true)   # the tests after this one look for a change of model in what the stand-in heard
  end

  @testset "The model's button shows the agent's model, and its menu changes it, also while the agent's program runs" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    K.new_session!(pane)
    empty!(K.MODELS_CHOSEN[])
    frames()
    # The lists that the agents gave
    @test [m.id for m in K.agent_models("Claude").listed] == ["opus", "sonnet", "haiku"] && K.agent_models("Claude").default == "claude-opus-5-5"
    @test K.model_name("Claude", "claude-opus-4-8") == "Opus 4.8" && K.model_name("Claude", "claude-fable-5-2") == "Fable 5.2"
    @test [m.id for m in K.agent_models("Grok").listed] == ["grok-4.7", "grok-4.6"] && K.agent_models("Grok").default == "grok-4.7"
    @test K.pretty_model("claude-haiku-4-5-20251001") == "Haiku 4.5" && K.pretty_model("gemini-2.5-pro") == "Gemini 2.5 Pro" && K.pretty_model("grok-4.7-build-fast") == "Grok 4.7 Build Fast"
    # The button shows only while the mouse is on the send button, or on the buttons at its left
    away() = mouse_to(named("Agent").left + 20px, named("Agent").top + 200px)
    away()
    @test named("Model") === nothing && named("Send") !== nothing
    "The lines on the screen of the last line of your words, and where the last of them ends"
    screen_lines() = pane.field.layout[end].content.lines
    words_end() = (s = last(last(screen_lines()).segs); s.x + s.w)
    pane.field.buf.lines = ["Calculate compute"]
    frames()
    words = (pane.field.width, length(screen_lines()), named("Agent foot").height)
    # The mouse over the box that you type in doesn't show it
    on_slot()
    @test named("Model") === nothing
    on_send()
    # Before a session, the button shows the model that Claude Code chooses by itself. It's beside the send button, in line with it.
    button, send = named("Model"), named("Send")
    @test button !== nothing && K.model_words(pane, e) == "Opus 5.5"
    @test button.left + button.width <= send.left && button.top == send.top && button.height == send.height
    # The words don't move for it
    @test (pane.field.width, length(screen_lines()), named("Agent foot").height) == words
    # The mouse can go from the send button to it, and it stays. A click on it goes to it.
    mouse_to(button.left + 10px, button.top + 10px)
    @test named("Model") !== nothing && named("Model").left == button.left
    @test K.hittest(w) isa K.PaneButton && K.hittest(w).action == :model
    # Beside them, the mouse is on the words again: they hide, and a click goes to the words
    mouse_to(named("Mode").left - 20px, button.top + 14px)
    @test named("Model") === nothing && K.editor(K.hittest(w)) === pane.field
    # Words whose last line goes under them don't move: the buttons cover the end of that line, and the box keeps its height.
    # Words that went onto a new line would take the send button down from under the mouse.
    away()
    text = "Calculate the current value of a gigawatt of compute, and the cost of it in a year"
    pane.field.buf.lines = [text]
    frames()
    while words_end() <= pane.field.width - K.buttons_wide(pane, e) - K.MODEL_GAP
      text *= " more"
      pane.field.buf.lines = [text]
      frames()
    end
    before = [[s.text for s in vl.segs] for vl in screen_lines()]
    tall, send = named("Agent foot").height, named("Send")
    on_send()
    button = named("Model")
    @test [[s.text for s in vl.segs] for vl in screen_lines()] == before && named("Agent foot").height == tall
    @test button !== nothing && button.top == send.top == named("Send").top
    @test named("Typed words").left + words_end() > named("Mode").left
    # When the mouse leaves, they hide, and still nothing moves
    away()
    @test named("Model") === nothing && [[s.text for s in vl.segs] for vl in screen_lines()] == before && named("Agent foot").height == tall
    pane.field.buf.lines = [""]
    # Its menu is over it, with the models that Claude Code lists and a tick on the one that it uses
    model_click()
    rows() = [r for r in flat(only(p for p in K.popups(w) if p.key == K.MODEL_MENU).scene) if hasproperty(r.from, :name) && r.from.name == "Model row"]
    icons(r) = [x.from.from.name for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.Icon]
    @test [r.from.from.model.name for r in rows()] == ["Opus 5.5", "Sonnet 5.5", "Haiku 5.5"]
    @test icons(rows()[1]) == ["check"] && isempty(icons(rows()[2]))
    @test all(r -> r.top + r.height <= button.top, rows()) && last(rows()).left + last(rows()).width <= button.left + button.width
    # Before a session, a click chooses the model that the session starts with, and the settings keep it
    sonnet = rows()[2]
    click((sonnet.left + 20px, sonnet.top + 10px))
    @test !any(p -> p.key == K.MODEL_MENU, K.popups(w))
    @test K.chosen_model("Claude") == "sonnet" && K.model_words(pane, e) == "Sonnet 5.5"
    pane.field.buf.lines = ["Hello"]
    K.send_words!(pane)
    s = pane.session
    ok = until(() -> !s.busy)
    options = K.session_options(s)
    @test ok && s.model == "sonnet" && options[findfirst(==("--model"), options) + 1] == "sonnet"
    @test s.running == "claude-sonnet-5-5" && K.model_words(pane, e) == "Sonnet 5.5"
    # While the program runs, a click on another model asks Claude Code to change, and the session says when it has
    n = length(items())
    model_click()
    haiku = rows()[3]
    click((haiku.left + 20px, haiku.top + 10px))
    ok = until(() -> s.running == "claude-haiku-5-5")
    @test ok && K.running(s) && s.model == "haiku" && K.chosen_model("Claude") == "haiku" && K.model_words(pane, e) == "Haiku 5.5"
    @test occursin(r"\"subtype\":\"set_model\"", last(heard_lines())) && occursin("\"model\":\"haiku\"", last(heard_lines()))
    @test length(items()) == n + 1 && last(items()) isa K.SessionNote && last(items()).words == "The model is now Haiku 5.5." && !last(items()).bad
    # A model that Claude Code doesn't have leaves the model as it was, and the session says why
    K.pane_model!(pane, "bad-model")
    ok = until(() -> length(items()) == n + 2)
    @test ok && last(items()).bad && last(items()).words == "Claude didn't change its model: Model 'bad-model' not found"
    @test s.model == "haiku" && s.running == "claude-haiku-5-5" && K.chosen_model("Claude") == "haiku"
    # The same model again changes nothing
    K.pane_model!(pane, "haiku")
    frames()
    @test length(items()) == n + 2
    # While the agent works, the note waits for it to finish, so it doesn't split what the agent says
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    ok = until(() -> any(it -> it isa K.AgentStep, items()[n+3:end]))
    K.pane_model!(pane, "opus")
    ok = ok && until(() -> s.running == "claude-opus-5-5")
    @test ok && s.busy && !(last(items()) isa K.SessionNote)
    K.stop!(s)
    ok = until(() -> !s.busy)
    @test ok && [it.words for it in items()[end-1:end]] == ["The model is now Opus 5.5.", "You stopped Claude."]
    # Antigravity says which model its session has
    K.pane_agent!(pane, "Antigravity")
    frames()
    @test K.model_words(pane, e) == "Default"
    pane.field.buf.lines = ["Read the plan"]
    K.send_words!(pane)
    g = pane.session
    ok = until(() -> !g.busy)
    @test ok && K.running(g) && g.running == "gemini-4-neon-low" && K.model_words(pane, e) == "Gemini 4 Neon (Low)"
    @test !any(l -> occursin("session/set_model", l), acp_lines())
    # Antigravity's menu has a row for each model, with a button for each of its efforts, from the least to the most
    model_click()
    button = named("Model")
    menu = only(p for p in K.popups(w) if p.key == K.MODEL_MENU)
    efforts(r) = [x.from.from.effort for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.EffortButton]
    filled(r) = [x.from.from.effort for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.EffortButton && K.pane_model(pane, e) == x.from.from.model.id]
    @test [r.from.from.name for r in rows()] == ["Gemini 4 Neon", "Gemini 4 Carbon", "Orchestrator (Neon)", "Gemini 3.8 Flash", "GPT-OSS 120B"]
    @test [efforts(r) for r in rows()] == [["Low", "Medium", "High", "XHigh"], ["Low", "Medium", "High"], String[], ["Low", "High"], ["Medium"]]
    @test icons(rows()[1]) == ["check"] && filled(rows()[1]) == ["Low"] && isempty(icons(rows()[2]))
    # It's wider than a menu of models with no efforts, and it's all in the window, over the button
    whole = only(x for x in flat(menu.scene) if hasproperty(x.from, :name) && x.from.name == "Model menu")
    @test whole.width == K.model_menu_wide(pane) > K.MODEL_MENU_W && whole.left >= 0px && all(r -> r.top + r.height <= button.top, rows())
    # Each effort is in a column, under the same effort of the other rows, and no name pushes them
    lefts(effort) = unique(x.left for r in rows() for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.EffortButton && x.from.from.effort == effort)
    @test all(effort -> length(lefts(effort)) == 1, ["Low", "Medium", "High", "XHigh"])
    # Every button of an effort is in its row
    @test all(r -> all(x -> x.left + x.width <= r.left + r.width, [x for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.EffortButton]), rows())
    # A click on an effort chooses that model with that effort
    high = only(x for x in flat(rows()[1]) if hasproperty(x.from, :from) && x.from.from isa K.EffortButton && x.from.from.effort == "High")
    click((high.left + 5px, high.top + 5px))
    @test !any(p -> p.key == K.MODEL_MENU, K.popups(w))
    # Its program changes the model while it runs, and the session says when it has
    ok = until(() -> g.running == "gemini-4-neon-high")
    @test ok && g.model == "gemini-4-neon-high" && K.model_words(pane, e) == "Gemini 4 Neon (High)" && last(g.items).words == "The model is now Gemini 4 Neon (High)."
    @test occursin("\"modelId\":\"gemini-4-neon-high\"", last(acp_lines()))
    # A click on a model's name keeps the effort, and Medium is for a model that hasn't that effort
    model_click()
    carbon = rows()[2]
    click((carbon.left + 20px, carbon.top + 10px))
    @test g.model == "gemini-4-carbon-high"
    @test K.row_choice("Antigravity", K.model_rows(K.agent_models("Antigravity").listed)[4].second, "gemini-4-neon-xhigh").id == "gemini-3.8-flash-low"
    @test K.row_choice("Antigravity", K.model_rows(K.agent_models("Antigravity").listed)[1].second, "gemini-4-carbon-high").id == "gemini-4-neon-high"
    ok = until(() -> g.running == "gemini-4-carbon-high")
    @test ok && occursin("\"modelId\":\"gemini-4-carbon-high\"", last(acp_lines()))
    # A model that Antigravity hasn't got: the model before stays, and the session says why with the first line of what the agent said
    n = length(g.items)
    K.pane_model!(pane, "bad-model")
    ok = until(() -> length(g.items) == n + 1)
    @test ok && g.model == "gemini-4-carbon-high" && g.running == "gemini-4-carbon-high" && K.chosen_model("Antigravity") == "gemini-4-carbon-high"
    @test last(g.items) isa K.SessionNote && last(g.items).bad
    @test last(g.items).words == "Antigravity didn't change its model to Bad Model: invalid model selection: model bad-model is not recognized"
    # A new program starts with the model that you chose
    K.close!(g)
    ok = until(() -> !K.running(g))
    pane.field.buf.lines = ["Read the plan"]
    K.send_words!(pane)
    ok = ok && until(() -> !g.busy)
    started = acp_lines()[findlast(l -> occursin("session/resume", l), acp_lines()):end]
    @test ok && occursin("\"modelId\":\"gemini-4-carbon-high\"", started[3]) && occursin("session/prompt", started[4])
    options = K.turn_options(K.AgentSession(agent="Codex", model="gpt-5.4-mini", id="sess", turns=true))
    @test options[findfirst(==("-m"), options) + 1] == "gpt-5.4-mini"
    # The settings file keeps the model of each agent. One that Gemini had before Antigravity took its place is left out.
    e.remember = true
    K.model_chosen!(e, "Antigravity", "gemini-4-neon-high")
    @test occursin("\nmodels=Antigravity:gemini-4-neon-high,Claude:opus\n", read(K.settings_file(), String))
    empty!(K.MODELS_CHOSEN[])
    K.load_settings!(e)
    @test K.MODELS_CHOSEN[] == Dict("Claude" => "opus", "Antigravity" => "gemini-4-neon-high")
    write(K.settings_file(), replace(read(K.settings_file(), String), "models=" => "models=Gemini:pro,"))
    K.load_settings!(e)
    @test K.MODELS_CHOSEN[] == Dict("Claude" => "opus", "Antigravity" => "gemini-4-neon-high")
    e.remember = false
    K.pane_agent!(pane, "Claude")
    empty!(K.MODELS_CHOSEN[])
    frames()
  end

  @testset "The mode's button says how much the agent asks you, and its menu or ⇧Tab changes it, also while the agent's program runs" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    K.pane_agent!(pane, "Claude")
    K.new_session!(pane)
    empty!(K.MODES_CHOSEN[])
    pane.field.buf.lines = [""]
    frames()
    # Each agent has the modes that it can be in. Grok has no modes of its own, and Codex never asks.
    @test [m.name for m in K.agent_modes("Claude")] == ["Ask", "Edits", "Auto", "Plan", "Never ask"] == [m.name for m in K.agent_modes("Antigravity")]
    @test [m.name for m in K.agent_modes("Grok")] == ["Ask", "Never ask"] && isempty(K.agent_modes("Codex"))
    @test K.chosen_mode("Claude") == "ask" && K.chosen_mode("Antigravity") == "edits" && K.chosen_mode("Grok") == "ask" && K.chosen_mode("Codex") == ""
    # The button shows at the left of the model's, while the mouse is on the send button
    pane.field.buf.lines = [join(("Paint the shed" for _ in 1:6), " and ")]
    on_send()
    mode, model, send = named("Mode"), named("Model"), named("Send")
    @test mode !== nothing && K.mode_words(pane, e) == "Ask"
    @test mode.left + mode.width + K.MODE_GAP == model.left && mode.top == model.top == send.top
    pane.field.buf.lines = [""]
    # Its menu lists the modes, each with what the agent does in it, and a tick on the one that it's in
    click((mode.left + 10px, mode.top + 10px))
    frames()
    rows() = [r for r in flat(only(p for p in K.popups(w) if p.key == K.MODE_MENU).scene) if hasproperty(r.from, :name) && r.from.name == "Mode row"]
    icons(r) = [x.from.from.name for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.Icon]
    @test [r.from.from.mode.name for r in rows()] == ["Ask", "Edits", "Auto", "Plan", "Never ask"]
    @test icons(rows()[1]) == ["check"] && all(r -> isempty(icons(r)), rows()[2:end])
    @test all(r -> r.top + r.height <= mode.top, rows()) && named("Model") !== nothing
    # Before a session, a click chooses the mode that the session starts in
    edits = rows()[2]
    click((edits.left + 20px, edits.top + 10px))
    @test !any(p -> p.key == K.MODE_MENU, K.popups(w)) && K.chosen_mode("Claude") == "edits" && K.mode_words(pane, e) == "Edits"
    pane.field.buf.lines = ["Hello"]
    K.send_words!(pane)
    s = pane.session
    ok = until(() -> !s.busy)
    options = K.session_options(s)
    @test ok && s.mode == "edits" && options[findfirst(==("--permission-mode"), options) + 1] == "acceptEdits"
    # While the program runs, ⇧Tab puts Claude Code in its next mode, and the session says so. Tab alone doesn't.
    n = length(items())
    K.focus(pane.field)
    key(Keys.tab, Keys.shft)
    ok = until(() -> occursin("\"subtype\":\"set_permission_mode\"", last(heard_lines())) && occursin("\"mode\":\"auto\"", last(heard_lines())))
    @test ok && length(items()) == n + 1 && s.mode == "auto" && K.chosen_mode("Claude") == "auto" && K.mode_words(pane, e) == "Auto"
    @test last(items()) isa K.SessionNote && last(items()).words == "Claude is in Auto mode now. It asks only before a step that it can't undo." && !last(items()).bad
    key(Keys.tab)
    frames()
    @test s.mode == "auto" && !occursin("\"mode\":\"plan\"", last(heard_lines()))
    # The agent can change its mode itself, as when it leaves its plan mode, and the button follows
    K.take_line!(s, """{"type":"system","subtype":"status","permissionMode":"plan"}""")
    @test s.mode == "plan" && K.mode_words(pane, e) == "Plan" && K.chosen_mode("Claude") == "auto"
    # In Never ask, Claude Code is in its bypassPermissions mode, and Ladder allows what it still asks for, with no question
    K.pane_mode!(pane, "never")
    ok = until(() -> s.mode == "never" && occursin("\"mode\":\"bypassPermissions\"", last(heard_lines())))
    pane.field.buf.lines = ["Please run it"]
    K.send_words!(pane)
    ok = ok && until(() -> !s.busy)
    @test ok && !any(it -> it isa K.AgentWants, items()[n+1:end]) && last(items()).text == "It ran."
    @test any(l -> occursin("\"behavior\":\"allow\"", l) && occursin("\"request_id\":\"r1\"", l), heard_lines())
    # A question that waits when you choose Never ask is allowed then
    K.pane_mode!(pane, "ask")
    ok = until(() -> occursin("\"mode\":\"default\"", last(heard_lines())))
    pane.field.buf.lines = ["Please run it"]
    K.send_words!(pane)
    ok = ok && until(() -> last(items()) isa K.AgentWants)
    wants = last(items())
    K.pane_mode!(pane, "never")
    ok = ok && until(() -> !s.busy)
    # The note on the mode waits for the turn to end, so it doesn't split what the agent says
    @test ok && wants.answer == :allowed && items()[end-1].text == "It ran." && last(items()).words == "Claude is in Never ask mode now. It takes every step without asking you."
    # Antigravity starts in the mode that you chose for it, and changes its mode while it runs
    K.pane_mode!(pane, "ask")
    K.pane_agent!(pane, "Antigravity")
    frames()
    @test K.mode_words(pane, e) == "Edits"
    K.pane_mode!(pane, "auto")
    pane.field.buf.lines = ["Read the plan"]
    K.send_words!(pane)
    g = pane.session
    ok = until(() -> !g.busy)
    started = acp_lines()[findlast(l -> occursin("\"method\":\"initialize\"", l), acp_lines()):end]
    @test ok && g.mode == "auto" && occursin("\"method\":\"session/set_mode\"", started[3]) && occursin("\"modeId\":\"auto\"", started[3])
    K.pane_mode!(pane, "plan")
    ok = until(() -> occursin("\"modeId\":\"plan\"", last(acp_lines())))
    @test ok && g.mode == "plan" && last(g.items).words == "Antigravity is in Plan mode now. It reads and makes a plan, and changes nothing."
    # In Never ask, Antigravity is in its auto mode, and Ladder allows each step that it asks for
    K.pane_mode!(pane, "never")
    ok = until(() -> occursin("\"modeId\":\"auto\"", last(acp_lines())))
    @test ok && g.mode == "never" && K.mode_words(pane, e) == "Never ask"
    n = length(g.items)
    pane.field.buf.lines = ["Please run it"]
    K.send_words!(pane)
    ok = until(() -> !g.busy)
    @test ok && !any(it -> it isa K.AgentWants, g.items[n+1:end]) && last(g.items).text == "It ran."
    @test any(l -> occursin("\"id\":\"7\"", l) && occursin("\"optionId\":\"allow\"", l), acp_lines())
    # Two modes that you choose one right after the other: the late answer about the first doesn't undo the second
    K.pane_mode!(pane, "plan"); K.pane_mode!(pane, "never")
    ok = until(() -> isempty(g.modes_asked))
    @test ok && g.mode == "never"
    # A mode that the agent changes by itself still shows
    K.mode_said!(g, "plan")
    @test g.mode == "plan"
    K.pane_mode!(pane, "never")
    until(() -> isempty(g.modes_asked))
    @test g.mode == "never"
    # From Never ask back to Auto, its mode is the same, so Ladder only stops allowing by itself
    before = length(acp_lines())
    K.pane_mode!(pane, "auto")
    frames()
    @test g.mode == "auto" && length(acp_lines()) == before
    # Grok has no modes to set, but in Never ask Ladder allows each step that it asks for too
    K.pane_agent!(pane, "Grok")
    frames()
    @test K.mode_words(pane, e) == "Ask"
    K.pane_mode!(pane, "never")
    pane.field.buf.lines = ["Please run it"]
    K.send_words!(pane)
    r = pane.session
    ok = until(() -> !r.busy && last(r.items) isa K.AgentReply)
    @test ok && r.agent == "Grok" && !any(it -> it isa K.AgentWants, r.items) && !any(l -> occursin("session/set_mode", l) && occursin("grok-1", l), acp_lines())
    # Codex never asks, so it has no button
    K.pane_agent!(pane, "Codex")
    on_send()
    @test named("Mode") === nothing && named("Model") !== nothing
    # The settings file keeps the mode of each agent, and leaves out a mode that Ladder doesn't know
    e.remember = true
    K.mode_chosen!(e, "Claude", "plan")
    @test occursin("\nmodes=Antigravity:auto,Claude:plan,Grok:never\n", read(K.settings_file(), String))
    empty!(K.MODES_CHOSEN[])
    K.load_settings!(e)
    @test K.MODES_CHOSEN[] == Dict("Claude" => "plan", "Antigravity" => "auto", "Grok" => "never")
    write(K.settings_file(), replace(read(K.settings_file(), String), "modes=" => "modes=Codex:yolo,"))
    K.load_settings!(e)
    @test K.MODES_CHOSEN[] == Dict("Claude" => "plan", "Antigravity" => "auto", "Grok" => "never")
    e.remember = false
    K.pane_agent!(pane, "Claude")
    empty!(K.MODES_CHOSEN[])
    frames()
  end

  @testset "In a narrow pane the buttons go under the words that you type, and always show" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    K.pane_agent!(pane, "Claude")
    away() = mouse_to(named("Agent").left + 20px, named("Agent").top + 200px)
    pane.field.buf.lines = ["another game"]
    away()
    # In a wide pane the words have room beside the buttons, which show only while the mouse is on the send button
    @test named("Model") === nothing && named("Agent buttons") === nothing
    # A wide card leaves the agent's pane its least width. Beside the buttons the words would have too little room there.
    K.page_card!(e, 3000px)
    frames(w, 3)
    @test named("Agent").width == K.AGENT_MIN
    words, mode, model, send = named("Typed words"), named("Mode"), named("Model"), named("Send")
    drive(w).shot("narrow-pane-buttons-under")
    # The buttons show with the mouse away, in a row under the words, at its right end
    @test mode !== nothing && model !== nothing && named("Agent buttons") !== nothing
    @test mode.top >= words.top + words.height && mode.top == model.top == send.top
    @test mode.left + mode.width + K.MODE_GAP == model.left && model.left + model.width < send.left
    # The words have the box's whole width: they're on one line, as far from its right side as from its left
    slot = K.rect(K.pane_slot(pane))
    @test length(pane.field.layout[end].content.lines) == 1 && 0px <= words.width - pane.field.width < 1px
    @test abs(K.num(slot.left + slot.width - words.left - words.width) - K.num(words.left - slot.left)) <= 1
    # The send button's middle is the middle of the box's round corner at its foot
    @test abs(K.num(slot.top + slot.height - send.top - 14px) - K.num(slot.left + slot.width - send.left - 14px)) <= 0.5
    # The mouse moves nothing, and a click on the model's button opens its menu
    tall = named("Agent foot").height
    on_slot()
    @test named("Agent foot").height == tall && named("Model").top == model.top && named("Typed words").width == words.width
    model_click()
    @test any(q -> q.key == K.MODEL_MENU, K.popups(w))
    model_click()
    @test !any(q -> q.key == K.MODEL_MENU, K.popups(w))
    # On the send button, its pill opens over the row and the others hide. The row keeps its height.
    mouse_to(send.left + 14px, send.top + 14px)
    frames(w, 20)
    @test named("Model") === nothing && named("About") !== nothing && named("Agent foot").height == tall
    # A wider pane puts the buttons back beside the words, where they show only while the mouse is on the send button
    K.page_card!(e, nothing)
    K.PAGE_CARD_CHOSEN[] = nothing
    away()
    frames(w, 3)
    @test named("Agent buttons") === nothing && named("Model") === nothing
    pane.field.buf.lines = [""]
    frames()
  end

  @testset "⌘⇧A leaves agent mode, and again starts it" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    key(Keys.a, Keys.cmd, Keys.shft)
    frames(w, 3)
    @test !K.agent_mode(e) && named("Agent") === nothing
    key(Keys.a, Keys.cmd, Keys.shft)
    frames(w, 3)
    @test K.agent_mode(e) && named("Agent") !== nothing && w.focus === pane.field
  end

  Sys.isapple() && @testset "A pasted picture goes with your words, and its button takes it away" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    # ⌘V reads a clipboard that only this test uses
    pb = K.Pasteboard.private_board()
    K.Pasteboard.other[] = pb
    put(kind, value::String) = (msg(pb, "clearContents"); ccall((:objc_msgSend, libobjc), Bool, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}), pb, sel("setString:forType:"), nsstring(value), nsstring(kind)))
    put(kind, bytes::Vector{UInt8}) = begin
      msg(pb, "clearContents")
      data = ccall((:objc_msgSend, libobjc), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt8}, UInt), cls("NSData"), sel("dataWithBytes:length:"), bytes, length(bytes))
      ccall((:objc_msgSend, libobjc), Bool, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}), pb, sel("setData:forType:"), data, nsstring(kind))
    end
    kept = joinpath(dir, "kept pictures")
    K.AGENT_PICTURES[] = kept
    try
      # A screenshot app's picture is a file in a folder of temporary files, which is where this test's folder is
      shot = joinpath(dir, "Screenshot 1.png")
      save_scene(shot, K.Row(K.width(160px), K.height(80px), K.background(K.colorant"rgb(60,120,200)")), (160px, 80px))
      @test K.in_passing(shot)
      K.focus(pane.field); frames()
      put("public.file-url", "file://" * replace(shot, " " => "%20"))
      key(Keys.v, Keys.cmd)
      @test K.attached(pane) == [joinpath(kept, "Screenshot 1.png")] && read(K.attached(pane)[1]) == read(shot) && pane.field.buf.lines == [""]
      # It shows over the words, in the slot, at its own shape, with its button in its corner. The slot's ends stay as round.
      foot, picture, x, send = named("Agent foot"), named("Picture"), named("Take away"), named("Send")
      slot = foot.children[1]
      @test picture !== nothing && picture.height == K.PICTURE_TALL && picture.width == 2K.PICTURE_TALL && picture.top > slot.top && picture.top + picture.height < send.top
      # It starts where the words do
      @test abs(K.num(picture.left - slot.children[1].left)) < 1
      @test x !== nothing && abs(K.num(x.left + x.width - (picture.left + picture.width - 4px))) < 0.01 && abs(K.num(x.top - picture.top - 4px)) < 0.01
      r = K.num(slot.from.radius.tl)
      @test abs(K.num(slot.top + slot.height - (send.top + send.height / 2)) - r) < 0.5 && abs(K.num(slot.left + slot.width - (send.left + send.width / 2)) - r) < 0.5
      # A picture that's copied as itself, like a screenshot that went to the clipboard, is written to a file
      put("public.png", read(shot))
      key(Keys.v, Keys.cmd)
      @test length(K.attached(pane)) == 2 && startswith(basename(K.attached(pane)[2]), "pasted-") && dirname(K.attached(pane)[2]) == kept
      # Its button takes it away, and the file that Ladder wrote for it
      second = K.attached(pane)[2]
      xs = [r for r in flat(K.rect(e)) if hasproperty(r.from, :name) && r.from.name == "Take away"]
      @test length(xs) == 2
      click((xs[2].left + 10px, xs[2].top + 10px))
      @test K.attached(pane) == [joinpath(kept, "Screenshot 1.png")] && !isfile(second)
      # A file that isn't a picture goes in as its path, and text as text
      notes = joinpath(dir, "notes.txt"); write(notes, "x")
      put("public.file-url", "file://" * notes)
      key(Keys.v, Keys.cmd)
      put("public.utf8-plain-text", " in it?")
      key(Keys.v, Keys.cmd)
      @test pane.field.buf.lines == [notes * " in it?"] && length(K.attached(pane)) == 1
      # An app that takes dictation puts its words on the clipboard, presses ⌘V, and soon puts back what the clipboard
      # held before, like a screenshot. The words go in, though the paste reads the clipboard after the picture is back.
      paste = K.COMMANDS[:paste]
      K.COMMANDS[:paste] = K.Command(:paste, "Paste", :edit, "cmd+v", (e, w, s) -> (put("public.png", read(shot)); paste.run(e, w, s)))
      put("public.utf8-plain-text", " Yes.")
      try key(Keys.v, Keys.cmd) finally K.COMMANDS[:paste] = paste end
      @test pane.field.buf.lines == [notes * " in it? Yes."] && length(K.attached(pane)) == 1
      # A picture that's dropped anywhere on the agent's pane goes with the words too, and the words take the keyboard
      dropped = joinpath(dir, "dropped.png"); cp(shot, dropped)
      K.focus(e); frames()
      agent = named("Agent")
      w.mouse = typeof(w.mouse)(agent.left + 40px, agent.top + 200px)
      onfiledrop(w, [dropped]); frames()
      @test K.attached(pane)[end] == joinpath(kept, "dropped.png") && w.focus === pane.field && length(K.attached(pane)) == 2
      K.unattach!(pane, K.attached(pane)[end])
      @test length(K.attached(pane)) == 1 && !isfile(joinpath(kept, "dropped.png")) && isfile(dropped)
      # Claude gets the picture before your words, and the words say which file it's in
      pane.field.buf.lines = ["What's in this?"]
      n = length(heard_lines())
      key(Keys.enter)
      ok = until(() -> pane.session !== nothing && !pane.session.busy)
      said = heard_lines()[n+1:end]
      kept_shot = joinpath(kept, "Screenshot 1.png")
      @test ok && length(said) == 1 && occursin("\"type\":\"image\"", said[1]) && occursin("\"media_type\":\"image/png\"", said[1]) &&
            occursin(K.base64encode(read(shot)), said[1]) && occursin("What's in this?\\n\\nThe pictures with these words are also in these files:\\n$kept_shot", said[1])
      @test isempty(K.attached(pane)) && isfile(kept_shot)
      you = items()[findlast(it -> it isa K.YouSaid, items())]
      @test you.pictures == [kept_shot] && you.words == "What's in this?"
      frames(w, 3)
      @test named("Your pictures") !== nothing && named("Picture") === nothing
      # Only pictures, with no words, can go too
      put("public.png", read(shot))
      key(Keys.v, Keys.cmd)
      key(Keys.enter)
      ok = until(() -> !pane.session.busy)
      @test ok && items()[findlast(it -> it isa K.YouSaid, items())].words == "" && occursin("\"type\":\"image\"", last(heard_lines()))
      # A picture of a kind that Claude doesn't take goes as a PNG file, and one with too many bytes goes smaller
      tiff = joinpath(dir, "shot.tiff")
      run(pipeline(`sips -s format tiff $shot --out $tiff`, stdout=devnull))
      @test endswith(K.sendable_picture(tiff), ".png") && K.sendable_picture(shot) == shot
      @test K.picture_block(joinpath(dir, "none.png")) === nothing
      # The file of a session keeps the pictures
      s = pane.session
      back = K.read_talk(K.talk_text(s))
      kept_back = [it.pictures for it in back.items if it isa K.YouSaid]
      @test kept_back[end-1:end] == [[kept_shot], items()[findlast(it -> it isa K.YouSaid, items())].pictures] && length(kept_back[end]) == 1
    finally
      K.Pasteboard.other[] = C_NULL
      K.AGENT_PICTURES[] = ""
    end
  end

  @testset "A click on a link in a reply shows the file and the line that it names, from a file:// address too" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    # URI.jl reads a link as one in the page's file
    @test K.linked_file(e, "file:///Users/sam/my%20plan.md#L3-L9") == ("/Users/sam/my plan.md", "L3-L9")
    @test K.linked_file(e, "my%20notes.md#L41") == (notes, "L41") && K.linked_file(e, "#L5") == (page, "L5")
    @test K.linked_file(e, "~/Mail") == (joinpath(homedir(), "Mail"), "") && K.linked_file(e, "https://example.com/#L3") === nothing
    # Lines of a file that isn't there are no lines to go to
    @test !K.go_lines!(e, joinpath(dir, "none.md") * "#L3")
    pane.field.buf.lines = ["Give me a link"]
    K.send_words!(pane)
    ok = until(() -> !pane.session.busy)
    @test ok && occursin("file://$(in_address(page))#L5-L7", last(items()).text)
    frames(w, 3)
    sub = pane.parts[(:reply, objectid(last(items())))]
    "The middle of the words of the link to `url` in the reply, in the window, or nothing"
    link_place(url) = begin
      for it in sub.layout
        f = it.content
        f isa K.Flow || continue
        for vl in f.lines, seg in vl.segs
          seg.link == url && return (sub.origin[1] + seg.x + seg.w / 2, sub.origin[2] + it.top + f.above + vl.top + vl.high / 2)
        end
      end
      nothing
    end
    paint = link_place("file://$(in_address(page))#L5-L7")
    talk = named("Agent")
    @test paint !== nothing && talk.top < paint[2] < talk.top + talk.height
    # The page is scrolled down, away from its line 5
    e.scroll.offset = 400px
    sleep(0.6)   # so that it isn't the second press of a double click
    frames(w, 3)
    click(paint)
    frames(w, 3)
    @test e.buf.path == page && e.buf.caret[1] == 5 && e.buf.lines[5] == "## Paint"
    @test w.focus === e && e.scroll.offset < 400px
    # A link to lines of another file shows that file, with the line near the top of the window
    click(link_place("file://$(replace(in_address(notes), ' ' => "%20"))#L41"))
    frames(w, 3)
    @test e.buf.path == notes && e.buf.caret[1] == 41 && e.buf.lines[41] == "Note 20." && e.scroll.offset > 0px
    # The file takes the place of the page in its tab, as a link does in a web browser, so the agent's pane stays beside it
    @test K.agent_shows(e) && K.agent_pane(e) === pane && K.tab_at(e, page) === nothing && K.tab_at(e, notes) !== nothing
    # ⌘⌥← shows the page again, in the same tab, with the same agent
    K.go_back!(e); frames(w, 3)
    @test e.buf.path == page && K.agent_shows(e) && K.agent_pane(e) === pane && K.tab_at(e, notes) === nothing
  end

  @testset "Words that start with a slash list the commands, Ladder's own and then the agent's, and the arrows, Tab and Return choose from them" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    K.new_session!(pane); frames()
    empty!(K.AGENT_COMMANDS)
    menu = K.slash_menu(pane)
    shows() = any(q -> q.key == K.SLASH_MENU, K.popups(w))
    names() = [x.name for (_, x) in menu.rows]
    K.focus(pane.field)
    @test !shows() && pane.session === nothing
    typed("/")
    # The first slash starts Claude Code's program, which lists its commands. Ladder's own come first, and its /clear is the one that shows.
    ok = until(() -> pane.session !== nothing && haskey(K.AGENT_COMMANDS, ("Claude", pane.session.dir)) && length(menu.rows) == 7)
    @test ok && shows() && K.running(pane.session) && !pane.session.busy
    @test names() == ["resume", "new", "clear", "model", "compact", "context", "ladder:page"]
    @test all(((kind, x),) -> kind == :command && x.own == (x.name in ("resume", "new", "clear", "model")), menu.rows)
    # A command's words are one line
    @test menu.rows[7][2].about == "(ladder) Show the user a page in Ladder."
    # The list stands on the slot's top line, over its middle, and narrower, so its feet can flare out onto the slot as the command palette's do
    list, slot = only(q for q in K.popups(w) if q.key == K.SLASH_MENU).scene, K.rect(K.pane_slot(pane))
    @test abs(K.num(list.top + list.height - slot.top)) < 1 && abs(K.num(list.left + list.width / 2 - slot.left - slot.width / 2)) < 1
    @test list.left - K.OMNI_FOOT * px >= slot.left + slot.from.radius.tl && list.width >= min(320px, slot.width - 2(slot.from.radius.tl + K.OMNI_FOOT * px))
    @test any(r -> occursin("/compact", sprint(show, r.from)), flat(list))
    # What you type after the slash leaves the commands that have it, those that start with it first
    typed("co")
    @test names() == ["compact", "context"] && menu.over == 1
    key(Keys.down)
    @test menu.over == 2 && pane.field.buf.lines == ["/co"]
    key(Keys.down)
    @test menu.over == 1
    key(Keys.up)
    @test menu.over == 2
    # Tab writes the command in the field, with a space to add to. The list then shows that command alone.
    key(Keys.tab)
    @test pane.field.buf.lines == ["/context "] && w.focus === pane.field && pane.field.buf.caret == (1, 9)
    @test menu.rows == Any[(:hint, menu.rows[1][2])] && menu.rows[1][2].name == "context"
    # Return gives the agent the command as you typed it, with nothing of Ladder's before it
    key(Keys.enter)
    ok = until(() -> !pane.session.busy && !isempty(heard_lines()) && occursin("/context", last(heard_lines())))
    @test ok && occursin("\"content\":\"/context\"", last(heard_lines())) && !occursin("<ladder>", last(heard_lines()))
    @test items()[1] isa K.YouSaid && items()[1].words == "/context" && isempty(items()[1].about)
    @test pane.field.buf.lines == [""] && !shows()
    # Return on a row of the list runs that command
    typed("/comp")
    @test names() == ["compact"] && shows()
    key(Keys.enter)
    ok = until(() -> !pane.session.busy && occursin("/compact", last(heard_lines())))
    @test ok && occursin("\"content\":\"/compact\"", last(heard_lines())) && pane.field.buf.lines == [""]
    # Words that start with a slash and are no command go as other words do, with what the window shows
    pane.field.buf.lines = ["/tmp/plan.md is which file?"]
    frames()
    @test !shows()
    K.send_words!(pane)
    ok = until(() -> !pane.session.busy && occursin("which file", last(heard_lines())))
    @test ok && occursin("<ladder>", last(heard_lines()))
    # A click on a row takes it, as Return does, and the field keeps the keyboard
    typed("/cont")
    row = only(r for r in flat(only(q for q in K.popups(w) if q.key == K.SLASH_MENU).scene) if hasproperty(r.from, :name) && r.from.name == "Command row")
    n = length(heard_lines())
    click((row.left + 30px, row.top + 10px))
    ok = until(() -> !pane.session.busy && length(heard_lines()) > n)
    @test ok && occursin("\"content\":\"/context\"", last(heard_lines())) && w.focus === pane.field
    # /model and a space lists the models, and Return chooses one
    typed("/model so")
    @test [(kind, x.id) for (kind, x) in menu.rows] == [(:model, "sonnet")]
    key(Keys.enter)
    ok = until(() -> pane.session.running == "claude-sonnet-5-5")
    @test ok && pane.session.model == "sonnet" && pane.field.buf.lines == [""]
    K.pane_model!(pane, "opus")
    until(() -> pane.session.running == "claude-opus-5-5")
    # /new ends the session, as the + button does
    s = pane.session
    typed("/new")
    key(Keys.enter)
    ok = until(() -> !K.running(s))
    @test ok && pane.session === nothing && pane.field.buf.lines == [""]
    # Codex, which works by turns, lists no commands. It has Ladder's, and the /usage that Ladder adds.
    K.pane_agent!(pane, "Codex")
    typed("/")
    @test names() == ["resume", "new", "clear", "model", "usage"]
    K.field!(pane, "")
    K.pane_agent!(pane, "Claude")
    frames()
  end

  @testset "/usage runs at once in a program of its own, its answer shows over the field till you close it, and the talk keeps nothing of it" begin
    K.agent_mode(e) || (K.agent_mode!(e); frames(w, 3))
    K.new_session!(pane); frames()
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    s = pane.session
    # The agent reads a file and goes on with its turn. Earlier tests said "go slow" too, so the step shows that this turn started.
    ok = until(() -> any(x -> x isa K.AgentStep && x.state == :going, items()) && haskey(K.AGENT_COMMANDS, ("Claude", s.dir)))
    @test ok && s.busy
    # Claude Code lists /usage for a plan's account. With an API key it has none, and the words go to the agent.
    pane.field.buf.lines = ["/usage"]
    @test !K.goes_beside(s, "/usage")
    listed = K.AGENT_COMMANDS[("Claude", s.dir)]
    push!(listed, K.SlashCommand("usage", "Show session cost, plan usage, and what's contributing to your limits", "", false))
    # The agent is writing a reply when you give the command
    K.take_line!(s, """{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}}""")
    K.take_line!(s, """{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Half "}}}""")
    n = length(heard_lines())
    K.send_words!(pane)
    it = s.ran
    answer() = (k = findfirst(q -> q.key == K.SLASH_MENU, K.popups(w)); k === nothing ? nothing : K.popups(w)[k].scene)
    in_answer(name) = only(r for r in flat(answer()) if hasproperty(r.from, :name) && r.from.name == name)
    said = length(items())
    @test it isa K.RanBeside && it.words == "/usage" && !it.reply.whole && s.busy && pane.field.buf.lines == [""]
    K.focus(pane.field)
    frames()
    # It shows where the list of commands does, on the slot's top line, also before the command has done
    list, slot = answer(), K.rect(K.pane_slot(pane))
    @test list !== nothing && abs(K.num(list.top + list.height - slot.top)) < 1 && in_answer("Command answer") !== nothing
    ok = until(() -> it.reply.whole)
    frames()
    @test in_answer("Reply").height > 20px && !any(x -> x isa K.RanBeside || x isa K.YouSaid && x.words == "/usage", items()) && length(items()) == said
    # A long answer scrolls, and stays inside the window
    short, was = it.reply.text, answer().height
    more = "What's contributing to your usage?
Last 24h · 3190 requests · 36 sessions
  88%  Start fresh when you switch tasks · run /clear
  24%  Check which model \"general-purpose\" subagents use

"
    it.reply.text, it.reply.n = short * "

" * more^2, it.reply.n + 1
    frames(w, 2); shot("usage-answer")
    @test answer().height > was + 100px && answer().top >= K.above_page(e)
    it.reply.text, it.reply.n = short * "

" * more^12, it.reply.n + 1
    frames(w, 2); shot("usage-answer-long")
    list = answer()
    @test list.top >= K.above_page(e) && abs(K.num(list.top + list.height - slot.top)) < 1 && pane.parts[:answer_scroll].content_height > pane.parts[:answer_scroll].viewport
    it.reply.text, it.reply.n = short, it.reply.n + 1
    # Esc closes it and doesn't stop the agent
    key(Keys.escape); frames()
    @test s.ran === nothing && answer() === nothing && s.busy && !s.stopped && w.focus === pane.field
    # So does its button
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    until(() -> s.ran.reply.whole); frames()
    b = in_answer("Close answer")
    click((b.left + 12px, b.top + 12px)); frames()
    @test s.ran === nothing && answer() === nothing && w.focus === pane.field
    # A click in the answer leaves it, and Esc closes it from there and gives the field the keyboard. A click elsewhere closes it.
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    until(() -> s.ran.reply.whole); frames()
    r = in_answer("Reply")
    click((r.left + 20px, r.top + 8px)); frames()
    @test s.ran !== nothing && answer() !== nothing && w.focus !== pane.field
    key(Keys.escape); frames()
    @test s.ran === nothing && answer() === nothing && w.focus === pane.field
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    until(() -> s.ran.reply.whole); frames()
    talk = named("Talk")
    click((talk.left + 40px, K.rect(pane).top + 70px)); frames()
    @test s.ran === nothing && answer() === nothing
    @test ok && !it.bad && it.reply.text == "Current week (all models): 50% used\nCurrent week (Fable): 11% used"
    # The agent's program never got it, and goes on with its turn
    @test s.busy && length(heard_lines()) == n
    # Words that you give now wait in the pane. Given to Claude Code while it works, they wait there for the turn to end.
    pane.field.buf.lines = ["Then wait your turn"]
    K.send_words!(pane)
    @test length(heard_lines()) == n && !(items()[end] isa K.YouSaid)
    K.give!(pane, only(s.waiting))
    ok = until(() -> length(heard_lines()) > n)
    @test ok && occursin("wait your turn", last(heard_lines())) && items()[end] isa K.YouSaid && items()[end].words == "Then wait your turn"
    # The agent's words go on in the reply that it was writing, over your words, and show once
    K.take_line!(s, """{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"and the rest."}}}""")
    @test items()[end-1].text == "Half and the rest." && !items()[end-1].whole && count(x -> x isa K.AgentReply, items()) == 1
    K.take_line!(s, """{"type":"assistant","message":{"content":[{"type":"text","text":"Half and the rest."}]}}""")
    @test items()[end-1] isa K.AgentReply && items()[end-1].text == "Half and the rest." && items()[end-1].whole
    @test count(x -> x isa K.AgentReply, items()) == 1
    # A reply of a new turn comes after your words
    K.take_line!(s, """{"type":"result","subtype":"success","is_error":false,"result":""}""")
    K.take_line!(s, """{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}}""")
    K.take_line!(s, """{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Now yours."}}}""")
    @test items()[end] isa K.AgentReply && items()[end].text == "Now yours." && items()[end-1] isa K.YouSaid
    K.take_line!(s, """{"type":"assistant","message":{"content":[{"type":"text","text":"Now yours."}]}}""")
    frames()
    # A session's file keeps nothing of the command
    text = K.talk_text(s)
    @test !occursin("/usage", text) && !occursin("Current week", text)
    # With no turn under way, it runs in a program of its own too
    n = length(heard_lines())
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    @test !s.busy && s.ran isa K.RanBeside && until(() -> s.ran.reply.whole) && !s.ran.bad && length(heard_lines()) == n
    # Typing a slash puts the list in its place
    K.focus(pane.field)
    typed("/")
    @test s.ran === nothing && length(K.slash_menu(pane).rows) > 1
    K.field!(pane, ""); frames()
    # Given before Claude Code has listed its commands, it waits for the list. A list without it, as with an API key, runs nothing.
    kept = pop!(K.AGENT_COMMANDS, ("Claude", s.dir))
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    frames(w, 5)
    @test s.ran isa K.RanBeside && !s.ran.reply.whole
    K.AGENT_COMMANDS[("Claude", s.dir)] = filter(c -> c.name != "usage", kept)
    @test until(() -> s.ran.reply.whole) && s.ran.bad && occursin("doesn't list", s.ran.reply.text)
    K.drop_answer!(pane)
    K.AGENT_COMMANDS[("Claude", s.dir)] = listed
    filter!(c -> c.name != "usage", listed)
  end

  @testset "Antigravity's /usage, /quota and /credits run in a program of their own, whether idle or busy" begin
    # Formatting Antigravity's JSON output for /usage and /credits, and reporting errors
    now = K.iso_time("2026-12-01T00:00:00Z")
    text, bad = K.beside_said("""{"conversation_id":"","status":"SUCCESS","response":"raw","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"name":"Weekly Limit Remaining","remaining_fraction":0.416,"reset_time":"2026-12-06T18:00:00Z"},{"name":"Five Hour Limit Remaining","remaining_fraction":0.824,"reset_time":"2026-12-01T00:58:00Z"}]},{"name":"Claude and GPT models","buckets":[{"name":"Weekly Limit Remaining","remaining_fraction":1,"reset_time":"2026-12-06T08:00:00Z"},{"name":"Five Hour Limit Remaining","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}""", "", true; now=now)
    @test !bad && text == "**Gemini Models**\n- Weekly Limit: 42% remaining (resets in 5d 18h)\n- Five Hour Limit: 82% remaining (resets in 58m)\n\n**Claude and GPT models**\n- Weekly Limit: 100% remaining\n- Five Hour Limit: 100% remaining"
    text, bad = K.beside_said("""{"status":"SUCCESS","response":"raw","command":{"name":"credits","data":{"remaining_credits":25,"upgrade_uri":"https://antigravity.google/g1-upgrade"}}}""", "", true)
    @test !bad && text == "Remaining credits: 25\n\n[Upgrade](https://antigravity.google/g1-upgrade)"
    text, bad = K.beside_said("""{"status":"ERROR","error":"No account quota with GEMINI_API_KEY"}""", "", false)
    @test bad && text == "No account quota with GEMINI_API_KEY"
    text, bad = K.beside_said("Quota is unavailable for API key sessions.\n", "", false)
    @test bad && text == "Quota is unavailable for API key sessions."

    K.pane_agent!(pane, "Antigravity")
    frames()
    # When idle, /usage runs in a program of its own instead of going to the model
    pane.field.buf.lines = ["/usage"]
    n = length(acp_lines())
    K.send_words!(pane)
    s = pane.session
    it = s.ran
    @test it isa K.RanBeside && it.words == "/usage" && !s.busy && pane.field.buf.lines == [""]
    ok = until(() -> it.reply.whole)
    @test ok && !it.bad && occursin("**Gemini Models**", it.reply.text) && occursin("Weekly Limit: 42% remaining", it.reply.text) && occursin("Five Hour Limit: 100% remaining", it.reply.text)
    @test !any(l -> occursin("session/prompt", l) && occursin("/usage", l), acp_lines()[n+1:end])

    # /credits works too
    pane.field.buf.lines = ["/credits"]
    K.send_words!(pane)
    it = s.ran
    @test it isa K.RanBeside && it.words == "/credits"
    ok = until(() -> it.reply.whole)
    @test ok && !it.bad && occursin("Remaining credits: 0", it.reply.text)

    # While Antigravity works on a turn, /quota runs beside it without disturbing the turn
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    ok = until(() -> s.busy && any(x -> x isa K.AgentStep && x.state == :going, items()))
    @test ok
    n = length(acp_lines())
    pane.field.buf.lines = ["/quota"]
    K.send_words!(pane)
    it = s.ran
    @test it isa K.RanBeside && it.words == "/quota" && s.busy
    ok = until(() -> it.reply.whole)
    @test ok && !it.bad && occursin("Weekly Limit: 42% remaining", it.reply.text) && s.busy && length(acp_lines()) == n
    delete!(K.AGENT_COMMANDS, ("Antigravity", s.dir))
    K.pane_agent!(pane, "Claude")
    frames()
    until(() -> !K.running(s))
  end

  @testset "Grok's /usage runs grok usage in a program of its own, whether idle or busy" begin
    sess_json = """
    {
      "sessionId": "grok-1",
      "session": {
        "inputTokens": 5562962,
        "outputTokens": 39308,
        "cachedReadTokens": 5045760,
        "reasoningTokens": 26565,
        "totalTokens": 5602270,
        "modelCalls": 76,
        "costUsdTicks": 37931320000,
        "turnCount": 12,
        "primaryModelId": "grok-4.7-build"
      }
    }
    """
    tui_err = "Error: `grok usage` can't show your plan's usage here yet. Run /usage inside grok instead.\n"
    text, bad = K.grok_beside("", tui_err, false, sess_json, "", true, true)
    @test !bad && occursin("**Session usage** (`grok-4.7-build`)", text) &&
          occursin("- Turns: 12 (76 model calls)", text) &&
          occursin("- Tokens: 5,602,270 total (5,562,962 input, 5,045,760 cached, 39,308 output, 26,565 reasoning)", text) &&
          occursin("- Cost: \$3.79", text) &&
          occursin("Plan limits aren't available from `grok usage` yet", text)
    text, bad = K.grok_beside("Plan usage: 30% used\n", "", true, sess_json, "", true, true)
    @test !bad && startswith(text, "Plan usage: 30% used\n\n**Session usage**")
    text, bad = K.grok_beside("", tui_err, false, "", "Error: No usage recorded for session 'grok-1'.\n", false, true)
    @test !bad && occursin("No usage recorded for this session yet.", text)
    text, bad = K.grok_beside("", "Error: not logged in\n", false, "", "Error: not logged in\n", false, true)
    @test bad && text == "Error: not logged in"

    K.pane_agent!(pane, "Grok")
    frames()
    menu = K.slash_menu(pane)
    K.focus(pane.field)
    typed("/")
    ok = until(() -> pane.session !== nothing && pane.session.id == "grok-1" && any(r -> r[2].name == "usage", menu.rows))
    s = pane.session
    @test ok && any(r -> r[2].name == "usage", menu.rows)
    # Idle /usage runs grok usage without sending /usage to the model
    n = length(acp_lines())
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    it = s.ran
    @test it isa K.RanBeside && it.words == "/usage" && !s.busy && pane.field.buf.lines == [""]
    ok = until(() -> it.reply.whole)
    @test ok && !it.bad && occursin("**Session usage** (`grok-4.7-build`)", it.reply.text) && occursin("- Cost: \$3.79", it.reply.text)
    @test !any(l -> occursin("session/prompt", l) && occursin("/usage", l), acp_lines()[n+1:end])
    # While Grok works on a turn, /usage runs beside it without disturbing the turn
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    ok = until(() -> s.busy && any(x -> x isa K.AgentStep && x.state == :going, items()))
    @test ok
    n = length(acp_lines())
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    it = s.ran
    @test it isa K.RanBeside && it.words == "/usage" && s.busy
    ok = until(() -> it.reply.whole)
    @test ok && !it.bad && occursin("- Turns: 12 (76 model calls)", it.reply.text) && s.busy && length(acp_lines()) == n
    delete!(K.AGENT_COMMANDS, ("Grok", s.dir))
    K.pane_agent!(pane, "Claude")
    frames()
    until(() -> !K.running(s))
  end

  @testset "Codex's /usage asks its app server in a program of its own, whether idle or busy" begin
    now = K.iso_time("2026-12-31T00:00:00Z")
    window(used, minutes, seconds) = """{"usedPercent":$used,"windowDurationMins":$minutes,"resetsAt":$(round(Int, now) + seconds)}"""
    said(result) = K.codex_beside(K.agent_json("""{"id":"ladder-2","result":$result}"""); now=now)
    plan = """{"limitId":"codex","limitName":null,"primary":$(window(88, 300, 2580)),"secondary":$(window(29, 10080, 554400)),"credits":{"hasCredits":false,"unlimited":false,"balance":"0"},"individualLimit":null}"""
    lines = "**Plan usage**\n- Five Hour Limit: 12% remaining (resets in 43m)\n- Weekly Limit: 71% remaining (resets in 6d 10h)"
    @test said("""{"rateLimits":$plan,"rateLimitsByLimitId":null}""") == (lines, false)
    # A model with limits of its own comes after the plan, and a limit that's whole has no time
    spark = """{"limitId":"a_spark","limitName":"Codex Spark","primary":$(window(0, 1440, 600)),"secondary":null,"credits":null,"individualLimit":null}"""
    @test said("""{"rateLimits":$plan,"rateLimitsByLimitId":{"a_spark":$spark,"codex":$plan}}""") == (lines * "\n\n**Codex Spark**\n- Daily Limit: 100% remaining", false)
    # Credits that you bought, and what a company lets one person spend
    paid = """{"limitId":"codex","primary":null,"secondary":null,"credits":{"hasCredits":true,"unlimited":false,"balance":"1250.4"},"individualLimit":{"unit":"usd","limit":"50","used":"20","remainingPercent":60,"resetsAt":$(round(Int, now) + 86400)}}"""
    @test said("""{"rateLimits":$paid}""") == ("**Plan usage**\n- Spending Limit: 60% remaining (resets in 1d)\n- Credits: 1,250 remaining", false)
    @test [K.codex_limit_name(m) for m in (300, 180, 1440, 4320, 10080, 43200, nothing)] == ["Five Hour Limit", "3 Hour Limit", "Daily Limit", "3 Day Limit", "Weekly Limit", "Monthly Limit", "Limit"]
    # With an API key, or signed out, Codex has no limits to show
    text, bad = K.codex_beside(K.agent_json("""{"error":{"code":-32600,"message":"chatgpt authentication required to read rate limits"},"id":"ladder-2"}"""))
    @test bad && occursin("ChatGPT plan", text) && occursin("codex login", text)
    @test K.codex_beside(K.agent_json("""{"error":{"code":-32603,"message":"failed to fetch codex rate limits"},"id":"ladder-2"}""")) == ("failed to fetch codex rate limits", true)
    @test K.codex_beside(nothing, "Error: no such command") == ("Error: no such command", true)

    K.TURN_COMMAND[] = shell_program(turner)
    K.pane_agent!(pane, "Codex")
    frames()
    menu = K.slash_menu(pane)
    K.focus(pane.field)
    typed("/")   # the first slash makes the session, and the list then has the agent's commands
    typed("usa")
    @test [c.name for (_, c) in menu.rows] == ["usage"]
    # Return runs it, and Codex starts no turn
    n = length(readlines(turns))
    key(Keys.enter)
    s = pane.session
    it = s.ran
    @test it isa K.RanBeside && it.words == "/usage" && !s.busy && pane.field.buf.lines == [""] && isempty(s.items)
    ok = until(() -> it.reply.whole)
    @test ok && !it.bad && startswith(it.reply.text, "**Plan usage**\n- Five Hour Limit: 12% remaining (resets in ") && occursin("- Weekly Limit: 71% remaining", it.reply.text)
    @test [K.json_field(K.agent_json(l), "method") for l in readlines(served)] == ["initialize", "initialized", "account/rateLimits/read"]
    frames(w, 2); shot("codex-usage")
    # While Codex works on a turn, it runs beside the turn, and Codex goes on
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    @test s.busy && K.running(s) && s.ran === nothing
    until(() -> length(readlines(turns)) == n + 1)
    pane.field.buf.lines = ["/usage"]
    K.send_words!(pane)
    it = s.ran
    @test it isa K.RanBeside && s.busy && isempty(s.waiting)
    ok = until(() -> it.reply.whole)
    @test ok && !it.bad && occursin("Weekly Limit: 71% remaining", it.reply.text) && s.busy && K.running(s) && length(readlines(turns)) == n + 1
    K.stop!(s)
    until(() -> !s.busy && !K.running(s))
    # A program that can't start, or ends with no answer, says why
    K.TURN_COMMAND[] = Cmd([joinpath(dir, "no-such-agent")])
    answer, why = K.codex_ask(s, dir)
    @test answer === nothing && occursin("no-such-agent", why)
    K.TURN_COMMAND[] = `sh -c 'echo "error: unrecognized subcommand app-server" >&2; exit 2'`
    @test K.codex_ask(s, dir) == (nothing, "error: unrecognized subcommand app-server")
    K.TURN_COMMAND[] = nothing
    K.pane_agent!(pane, "Claude")
    frames()
  end

  @testset "/resume lists the earlier sessions of the folder, also those of a terminal, and goes on with the one that you choose" begin
    # The files that Claude Code keeps for the folder: a session with a title, one with only its first words, and a program that ran once
    kept = K.CLAUDE_SESSIONS[] = joinpath(dir, "claude-sessions")
    mkpath(kept)
    write(joinpath(kept, "aaaa-1111.jsonl"), join([
      """{"type":"user","message":{"role":"user","content":"<ladder>\\nThe window shows the file /tmp/x.md.\\n</ladder>\\n\\nPaint the fence"},"uuid":"1"}""",
      """{"type":"assistant","message":{"role":"assistant","content":[{"type":"thinking","thinking":"A fence."}]}}""",
      """{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"u1","name":"Read","input":{"file_path":"/tmp/fence.md"}}]}}""",
      """{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"u1","content":"x"}]}}""",
      """{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"u2","name":"Bash","input":{"command":"paint","description":"Paint it"}}]}}""",
      """{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"u2","content":"no","is_error":true}]}}""",
      """{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"The fence is **painted**."}]}}""",
      """{"type":"ai-title","aiTitle":"Fence \\"painting\\"","sessionId":"aaaa-1111"}""",
      """{"type":"user","isSidechain":true,"message":{"role":"user","content":"Words to an agent that Claude started"}}""",
      """{"type":"user","isMeta":true,"message":{"role":"user","content":"Words that Claude Code wrote"}}""",
      """{"type":"user","message":{"role":"user","content":"<command-name>/compact</command-name>\\n<command-message>compact</command-message>\\n<command-args>keep the fence</command-args>"}}""",
      """{"type":"user","message":{"role":"user","content":"<local-command-stdout>Compacted</local-command-stdout>"}}"""], "\n") * "\n")
    write(joinpath(kept, "bbbb-2222.jsonl"), """{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Count the brushes\\nand the tins"}]}}\n""")
    write(joinpath(kept, "cccc-3333.jsonl"), """{"type":"last-prompt","sessionId":"cccc-3333"}\n""")
    changed_at(joinpath(kept, "bbbb-2222.jsonl"), "202611200900")
    @test K.claude_title(joinpath(kept, "aaaa-1111.jsonl")) == "Fence \"painting\"" && K.claude_title(joinpath(kept, "cccc-3333.jsonl")) == ""
    # What Ladder put round your words isn't your words
    @test K.your_words("<ladder>\nThe file.\n</ladder>\n\n<changes>\nx\n</changes>\n\nHello\n\nThe pictures with these words are also in these files:\n/tmp/a.png") == "Hello"
    @test K.your_words("<task-notification>done</task-notification>") == "" && K.your_words("A <b>bold</b> word") == "A <b>bold</b> word"
    @test K.ago_words(1000.0, 1000.0 + 300) == "5 min ago" && K.ago_words(1000.0, 1000.0 + 7200) == "2 hr ago" && K.ago_words(1000.0, 1000.0 + 30 * 3600) == "yesterday"
    @test K.iso_time("2026-11-27T01:00:00.944933+00:00") - K.iso_time("2026-11-26T12:28:58Z") == 12 * 3600 + 31 * 60 + 2
    menu = K.slash_menu(pane)
    K.new_session!(pane); frames()
    K.focus(pane.field)
    # Return on /resume writes it out with a space, which lists the sessions, the newest first
    typed("/res")
    key(Keys.enter)
    frames()
    @test pane.field.buf.lines == ["/resume "]
    @test [(kind, x.id, x.title) for (kind, x) in menu.rows] == [(:session, "aaaa-1111", "Fence \"painting\""), (:session, "bbbb-2222", "Count the brushes")]
    # The words after it leave the sessions whose titles have them
    typed("BRUSH")
    @test [x.id for (_, x) in menu.rows] == ["bbbb-2222"]
    typed("x")
    @test menu.rows == Any[(:note, "No earlier session has those words in its title.")]
    key(Keys.enter)   # nothing to go on with, so the words stay
    @test pane.field.buf.lines == ["/resume BRUSHx"] && isempty(pane.session.items)
    K.field!(pane, "/resume fence")
    frames()
    was = pane.session.process
    key(Keys.enter)
    s = pane.session
    # What was said in that session shows, without what an agent of Claude's was told, and without Ladder's own lines
    @test s.id == "aaaa-1111" && pane.field.buf.lines == [""]
    @test [typeof(i) for i in s.items] == [K.YouSaid, K.AgentStep, K.AgentStep, K.AgentReply, K.YouSaid]
    @test s.items[1].words == "Paint the fence" && s.items[2].words == "Reading fence.md" && s.items[2].state == :done && s.items[3].state == :failed
    @test s.items[4].text == "The fence is **painted**." && s.items[4].whole && s.items[5].words == "/compact keep the fence"
    # Claude Code's program started again, with that session's name
    @test K.running(s) && s.process !== was && "aaaa-1111" in K.session_options(s) && "--resume" in K.session_options(s)
    frames(w, 3)
    @test named("Reply") !== nothing
    pane.field.buf.lines = ["And the gate"]
    K.send_words!(pane)
    ok = until(() -> !s.busy && last(s.items) isa K.AgentReply)
    @test ok && s.id == "aaaa-1111" && occursin("And the gate", last(heard_lines())) && length(s.items) == 7
    # The list no longer has the session that the pane goes on with
    typed("/resume ")
    @test [x.id for (_, x) in menu.rows] == ["bbbb-2222"]
    K.field!(pane, "")
    # A long session shows its newest part
    long = Any[]
    for k in 1:40
      push!(long, K.YouSaid(words="Question $k"), K.AgentReply(text="Answer $k", whole=true))
    end
    part = K.recent_part(long)
    @test part[1] isa K.SessionNote && part[2].words == "Question 11" && length(part) == 61 && K.recent_part(long[1:20]) === long[1:20] || length(K.recent_part(long[1:20])) == 20
    K.new_session!(pane)
    K.CLAUDE_SESSIONS[] = ""
    frames()
  end

  @testset "/resume lists Codex's earlier sessions of the folder, and Codex's next turn goes on with the one that you choose" begin
    # The files that Codex keeps, as its version 0.177.3 writes them: a session that Ladder started, one that VS Code started and
    # you named, and three that aren't listed: one of another folder, one of an agent that Codex started, and one with no words
    kept = K.CODEX_FOLDER[] = joinpath(dir, "codex")
    day = mkpath(joinpath(kept, "sessions", "2026", "12", "14"))
    here = K.agent_dir(e)
    meta(id, cwd=here, source="\"exec\"") =
      """{"timestamp":"2026-12-14T07:17:44.003Z","ordinal":0,"type":"session_meta","payload":{"session_id":"$id","id":"$id","cwd":"$(in_json(cwd))","source":$source,"base_instructions":{"text":"You are Codex. Write \\"cwd\\": \\"/elsewhere\\" never."}}}"""
    item(o) = """{"type":"event_msg","payload":{"type":"item_completed","thread_id":"x","turn_id":"t","item":$o}}"""
    file(id) = joinpath(day, "rollout-2026-12-14T18-17-43-$id.jsonl")
    write(file("codex-1111"), join([meta("codex-1111"),
      """{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>\\n  <cwd>$(in_json(here))</cwd>\\n</environment_context>"}]}}""",
      item("""{"type":"UserMessage","id":"u1","content":[{"type":"text","text":"<ladder-brief>\\nYou are in Ladder.\\n</ladder-brief>\\n\\n<ladder>\\nThe window shows the file /tmp/x.md.\\n</ladder>\\n\\nPaint the fence"}]}"""),
      item("""{"type":"Reasoning","id":"r1","summary_text":[],"raw_content":[]}"""),
      item("""{"type":"AgentMessage","id":"m1","content":[{"type":"Text","text":"I will paint it."}],"phase":"commentary"}"""),
      item("""{"type":"CommandExecution","id":"c1","command":["/bin/zsh","-lc","paint fence"],"status":"completed","aggregated_output":"ok"}"""),
      item("""{"type":"CommandExecution","id":"c2","command":["/bin/zsh","-lc","paint gate"],"status":"failed","aggregated_output":"no"}"""),
      item("""{"type":"Extension","kind":"web.search","id":"w1","query":"fence paint","action":{"type":"search"}}"""),
      item("""{"type":"McpToolCall","id":"j1","server":"ladder","tool":"julia","arguments":{"code":"paint(:fence)"},"status":"completed"}"""),
      item("""{"type":"AgentMessage","id":"m2","content":[{"type":"Text","text":"The fence is **painted**."}],"phase":"final"}""")], "\n") * "\n")
    write(file("codex-2222"), join([meta("codex-2222", here, "\"vscode\""),
      item("""{"type":"UserMessage","id":"u1","content":[{"type":"text","text":"Count the brushes\\nand the tins"}]}"""),
      item("""{"type":"AgentMessage","id":"m1","content":[{"type":"Text","text":"There are 3."}]}""")], "\n") * "\n")
    write(file("codex-3333"), meta("codex-3333", "/tmp/elsewhere") * "\n" * item("""{"type":"UserMessage","id":"u1","content":[{"type":"text","text":"Elsewhere"}]}""") * "\n")
    write(file("codex-4444"), meta("codex-4444", here, """{"subagent":"review"}""") * "\n" * item("""{"type":"UserMessage","id":"u1","content":[{"type":"text","text":"Review it"}]}""") * "\n")
    write(file("codex-5555"), meta("codex-5555") * "\n")
    write(joinpath(kept, "session_index.jsonl"), """{"id":"codex-2222","thread_name":"Brush count","updated_at":"2026-12-13T03:21:10.030138Z"}\n""")
    changed_at(file("codex-2222"), "202612130900")
    K.TURN_COMMAND[] = shell_program(turner)
    K.pane_agent!(pane, "Codex")
    frames()
    menu = K.slash_menu(pane)
    K.focus(pane.field)
    # /resume is one of Codex's commands, and its list has the sessions of this folder, the newest first, by the name that you gave or the first words
    typed("/res")
    @test any(((kind, c),) -> kind == :command && c.name == "resume", menu.rows)
    key(Keys.enter)
    frames()
    @test pane.field.buf.lines == ["/resume "]
    @test [(kind, x.id, x.title) for (kind, x) in menu.rows] == [(:session, "codex-1111", "Paint the fence"), (:session, "codex-2222", "Brush count")]
    K.field!(pane, "/resume fence")
    frames()
    key(Keys.enter)
    s = pane.session
    # What was said in that session shows: your words without what Ladder put round them, Codex's words and its steps, and not what it thought
    @test s.turns && s.id == "codex-1111" && !s.unbriefed && pane.field.buf.lines == [""]
    @test [typeof(i) for i in s.items] == [K.YouSaid, K.AgentReply, K.AgentStep, K.AgentStep, K.AgentStep, K.AgentStep, K.AgentReply]
    @test s.items[1].words == "Paint the fence" && s.items[2].text == "I will paint it." && s.items[7].text == "The fence is **painted**."
    @test s.items[3].words == "Running paint fence" && s.items[3].state == :done && s.items[4].state == :failed
    @test s.items[5].words == "Searching the web for fence paint" && s.items[6].words == "Running paint(:fence)"
    # The next turn names that session, so Codex goes on with it. Ladder told it of itself in the session's first words, so it isn't told again.
    pane.field.buf.lines = ["And the gate"]
    K.send_words!(pane)
    ok = until(() -> !s.busy && !K.running(s))
    said = last(readlines(turns))
    @test ok && startswith(said, "Codex|codex-1111|") && endswith(said, "And the gate") && !occursin("<ladder-brief>", said)
    # A session that VS Code started doesn't know of Ladder, so your next words tell it
    K.new_session!(pane)
    frames()
    typed("/resume brush")
    frames()
    key(Keys.enter)
    s = pane.session
    @test s.id == "codex-2222" && s.unbriefed && [typeof(i) for i in s.items] == [K.YouSaid, K.AgentReply] && s.items[1].words == "Count the brushes\nand the tins"
    pane.field.buf.lines = ["And the rollers"]
    K.send_words!(pane)
    ok = until(() -> !s.busy && !K.running(s))
    said = last(readlines(turns))
    @test ok && startswith(said, "Codex|codex-2222|<ladder-brief> You are in Ladder") && endswith(said, "And the rollers") && !s.unbriefed
    K.new_session!(pane)
    K.pane_agent!(pane, "Claude")
    K.TURN_COMMAND[] = nothing
    K.CODEX_FOLDER[] = ""
    frames()
  end

  @testset "Antigravity and Grok list their own commands and their earlier sessions, and say again what was said in the one that you choose" begin
    K.pane_agent!(pane, "Antigravity")
    frames()
    menu = K.slash_menu(pane)
    K.focus(pane.field)
    typed("/")
    ok = until(() -> pane.session !== nothing && !isempty(pane.session.id) && length(menu.rows) == 9)
    s = pane.session
    # A name that the agent lists twice shows once; Antigravity's own CLI commands are listed too
    @test ok && [x.name for (_, x) in menu.rows] == ["resume", "new", "clear", "model", "goal", "compact", "usage", "quota", "credits"] && menu.rows[5][2].hint == "<objective>"
    @test s.id == "acp-1" && !s.busy
    typed("resume ")
    ok = until(() -> s.earlier !== nothing && !s.looking && first(first(menu.rows)) == :session)
    # Only the sessions of this folder, the newest first
    @test ok && [(x.id, x.title) for (_, x) in menu.rows] == [("old-2", "Brush sizes"), ("old-1", "Paint prices"), ("bad", "A lost one")]
    @test any(l -> occursin("\"method\":\"session/list\"", l) && occursin("\"cwd\":\"$(in_json(s.dir))\"", l), acp_lines())
    key(Keys.down)
    key(Keys.enter)
    @test s.loading && pane.field.buf.lines == [""]
    ok = until(() -> !s.loading && s.talk.ready)
    # The same program loaded the session, and what was said in it shows: your words without Ladder's block, the step, the reply
    @test ok && s.id == "old-1" && K.running(s) && !s.busy
    @test [typeof(i) for i in s.items] == [K.YouSaid, K.AgentStep, K.AgentReply]
    @test s.items[1].words == "What does paint cost?" && s.items[2].words == "Reading prices.md" && s.items[2].state == :done
    @test s.items[3].text == "Paint costs **40**." && s.items[3].whole
    said = acp_lines()
    k = findlast(l -> occursin("\"method\":\"session/load\"", l), said)
    @test k !== nothing && occursin("\"sessionId\":\"old-1\"", said[k]) && occursin("\"method\":\"session/set_mode\"", said[k+1]) && count(l -> occursin("\"method\":\"initialize\"", l), said[k:end]) == 0
    # A command of the agent's goes as you typed it, to the session that was loaded
    pane.field.buf.lines = ["/goal paint it all"]
    K.send_words!(pane)
    ok = until(() -> !s.busy)
    asked = last(filter(l -> occursin("session/prompt", l), acp_lines()))
    @test ok && occursin("\"text\":\"/goal paint it all\"", asked) && occursin("\"sessionId\":\"old-1\"", asked)
    # A session that the agent can't open leaves the pane as it was, and says so
    n = length(s.items)
    typed("/resume lost")
    ok = until(() -> !s.looking && first(first(menu.rows)) == :session)   # Ladder asks for the list again, as a session may have come since
    @test ok && [x.id for (_, x) in menu.rows] == ["bad"]
    key(Keys.enter)
    ok = until(() -> !s.loading && s.talk.ready)
    @test ok && s.id == "old-1" && length(s.items) == n + 1 && last(s.items) isa K.SessionNote && last(s.items).bad
    @test last(s.items).words == "Antigravity couldn't open that session: Resource not found: bad"
    # Grok's session keeps the rules that it was made with, so one of a terminal is told of Ladder with your next words
    K.pane_agent!(pane, "Grok")
    frames()
    typed("/resume ")
    ok = until(() -> pane.session !== nothing && pane.session.earlier !== nothing && !pane.session.looking && first(first(menu.rows)) == :session)
    s = pane.session
    @test ok && s.agent == "Grok"
    key(Keys.enter)
    ok = until(() -> !s.loading && s.talk.ready)
    @test ok && s.id == "old-2" && s.unbriefed
    pane.field.buf.lines = ["/context"]
    K.send_words!(pane)
    ok = until(() -> !s.busy)
    @test ok && s.unbriefed && occursin("\"text\":\"/context\"", last(filter(l -> occursin("session/prompt", l), acp_lines())))
    pane.field.buf.lines = ["Hello again"]
    K.send_words!(pane)
    ok = until(() -> !s.busy)
    asked = last(filter(l -> occursin("session/prompt", l), acp_lines()))
    @test ok && !s.unbriefed && occursin("<ladder-brief>\\nYou are in Ladder", asked) && occursin("Hello again", asked)
    K.pane_agent!(pane, "Claude")
    frames()
    until(() -> !K.running(s))
  end

  @testset "Once you have talked with the agent, it writes the message of a commit in the conversation, after the turn that's under way" begin
    # The page's folder is made a repository, and the page has a change since its first commit
    merge!(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null", "GIT_AUTHOR_NAME" => "Test", "GIT_AUTHOR_EMAIL" => "test@example.com",
                     "GIT_COMMITTER_NAME" => "Test", "GIT_COMMITTER_EMAIL" => "test@example.com"))
    git(args...) = read(`git -C $dir -c commit.gpgsign=false $args`, String)
    K.agent_shows(e) || (K.agent_mode!(e); frames(w, 3))
    now = read(page, String)
    write(page, replace(now, "Buy paint." => "Buy a little paint."))
    git("init", "-q", "-b", "main"); git("add", "plan.md"); git("commit", "-q", "-m", "Make the plan")
    write(page, now)
    empty!(K.GIT_TOPS); K.Git.forget!()
    frames()
    tip() = K.BUTTONS[:commit].tip(e)
    # With nothing said yet, the agent of Settings writes it in a run of its own
    @test pane.session === nothing && K.commit_talk(e) === nothing && tip() == "Commit plan.md, with a message that Claude writes"
    pane.field.buf.lines = ["Hello"]
    K.send_words!(pane)
    ok = until(() -> !pane.session.busy)
    s = pane.session
    @test ok && K.commit_talk(e) === pane && tip() == "Commit plan.md, with a message that Claude writes in the conversation"
    # While the agent works on what you said, the commit waits
    pane.field.buf.lines = ["go slow"]
    K.send_words!(pane)
    ok = until(() -> occursin("go slow", last(heard_lines())))   # an earlier part said these words too
    n = length(heard_lines())
    K.BUTTONS[:commit].run(e)
    foreach(_ -> (frames(w, 1); sleep(0.02)), 1:10)
    @test ok && s.busy && length(heard_lines()) == n
    @test K.state_of(e, K.CommitState).writing !== nothing
    @test tip() == "Claude is writing the commit message…"
    # When that turn ends, the agent is asked, and its reply is the message
    K.stop!(s)
    ok = until(() -> !(K.state_of(e, K.CommitState).writing !== nothing))
    @test ok && strip(git("log", "-1", "--format=%B")) == "Buy less paint\n\nThe plan says why."
    @test isempty(strip(git("status", "--porcelain", "plan.md"))) && any(t -> t.key == :commit && t.kind == :news && t.title == "Committed plan.md" && startswith(t.words, "Buy less paint"), K.TOASTS)
    # The pane shows the question and the message. The diff and the last messages went to the agent, though the pane doesn't show them.
    asked = s.items[findlast(it -> it isa K.YouSaid, s.items)]
    @test asked.words == "Write the commit message for plan.md." && last(s.items) isa K.AgentReply && !s.busy
    line = last(filter(l -> occursin("the Commit button", l), heard_lines()))
    @test occursin("-Buy a little paint.\\n+Buy paint.", line) && occursin("Make the plan", line) && occursin("Write the commit message for plan.md.", line)
  end

  @testset "Closing the window ends the agent's program" begin
    pane.field.buf.lines = ["One more"]
    K.send_words!(pane)
    ok = until(() -> !pane.session.busy)
    s = pane.session
    @test ok && K.running(s)
    K.close_agent!(e)
    ok = until(() -> !K.running(s))
    @test ok
  end
finally
  K.SESSION_COMMAND[] = nothing
  K.TURN_COMMAND[] = nothing
  K.ACP_COMMAND[] = nothing
  pane.session === nothing || K.close!(pane.session)
end
