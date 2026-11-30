# Drawing with an Agent

Press `⌘⇧P` and run **Agent Mode**, click the expand icon on the infinite canvas below so it fills the page card beside the Agent Pane, and toggle **Live** on the canvas toolbar to draw back and forth hands-free — or chat directly in the Agent Pane.

## Try These Prompts

1. **Handwriting back and forth:** Switch to the pen tool, handwrite *"Hey! What should we draw?"* on the canvas, and let the agent reply right underneath using `handwrite!(shown, ..., colour="blue")`.
2. **Tic-tac-toe:** Sketch a 3×3 grid and place your first `X`. The agent inspects `snapshot(shown; grid=true)` and draws its `O` straight inside an open square.
3. **Pictionary:** Ask *"Let's play pictionary — you draw something first and don't tell me what it is!"* The agent pans to a fresh spot (`pan_to!`) and draws stroke by stroke while you guess.
4. **Doodle a house together:** Draw the walls and roof, then ask the agent to add a smoking chimney, windows, a front door, and a tree beside it.

## Infinite Canvas

```canvas
pen 107.5,-197.1 107.5,-161.4 112.9,-118.1 115.8,-75.2 176.7,-72.6 235.8,-72.6 234.5,-100.1 227.2,-147.2 225.9,-197.3 227.8,-216.2 161.4,-212.4 107.9,-212.4
pen 105.7,-195.8 127.3,-225.2 135.5,-248.3 145,-267.3 161.3,-284.1 178.8,-304.7 184.3,-314 188,-288.9 193.4,-268.1 198.2,-230.9 201.9,-221.6 214.1,-215.2 217.4,-210.9 218,-207.6
pen 149.2,-156.4 155.3,-123.7 155.6,-84.7 157.6,-74.4
pen 149.1,-159.6 182.5,-159.2 182.9,-143.6 181.3,-124.2 182.7,-104.6 186.6,-76.8
pen 161.5,-115.5 161.2,-108.8 164.2,-107.6 167,-110.1 167.3,-113.8 164.8,-115.9 163,-115.9
pen -8.4,112.4 -3.3,137 -2.3,161.6 -2.3,180.3 -5.4,222 1.4,243.9 5.1,261
pen 65,107.5 62.8,185.2 63.2,224.6 64.9,250.9 70.1,285.5
pen -50.5,159.1 -37.7,157.9 -9.5,157.9 96,165.3 111.9,165.3 141.1,160.8
pen -23.4,211.7 0.5,216.8 59.6,222.5 91.5,222 141,217.6
pen -23.4,227.3 -27.2,234.4 -36.4,244 -46.4,257.8
pen -52.1,230.4 -18.8,259.8
```

## Sketch Pad

```sketch
text size 20 24,36 Sketch pad
```
