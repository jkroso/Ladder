# Drawing with an Agent

Open **Agent Mode** (`⌘L`), click the expand icon on the infinite canvas below so it fills the page card beside the Agent Pane, and toggle **Live** on the canvas toolbar to draw back and forth hands-free — or chat directly in the Agent Pane.

## Try These Prompts

1. **Handwriting back and forth:** Switch to the pen tool, handwrite *"Hey! What should we draw?"* on the canvas, and let the agent reply right underneath using `handwrite!(shown, ..., colour="blue")`.
2. **Tic-tac-toe:** Sketch a 3×3 grid and place your first `X`. The agent inspects `snapshot(shown; grid=true)` and draws its `O` straight inside an open square.
3. **Pictionary:** Ask *"Let's play pictionary — you draw something first and don't tell me what it is!"* The agent pans to a fresh spot (`pan_to!`) and draws stroke by stroke while you guess.
4. **Doodle a house together:** Draw the walls and roof, then ask the agent to add a smoking chimney, windows, a front door, and a tree beside it.

## Infinite Canvas

```canvas
text size 24 0,0 Draw here together
```

## Sketch Pad

```sketch
text size 20 24,36 Sketch pad
```
