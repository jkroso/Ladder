# Up and down the ladder of abstraction

This page goes through the essay [Up and Down the Ladder of Abstraction](http://worrydream.com/LadderOfAbstraction/), which Bret Victor wrote in 2011. The words here are a short retelling. The essay itself says much more, and says it better.

The essay asks how you can design a system when you can't tell beforehand what it will do. Its answer is that you explore the system, and that you learn the most when you move between levels of abstraction. On the ground you see one case, in full. Higher up you see many cases at once, and patterns show. You need both views, and a way to go from one to the other.

## The ladder on this page

The top bar of Ladder has a ladder. For a page, its levels are the file's bytes, its text and its graphics. The essay starts where those end: its lowest level is one car at one moment, and here that is the graphics of a block. So the figures on this page have levels above Graphics.

| Level | What the figure shows |
|---|---|
| Everything | Every turning rate and every bend at once |
| Algorithm, or Data | The paths for every turning rate, or for every bend |
| Time | The car's path through all time |
| Graphics | The car at one time |
| Text | The lines of the block |

Every figure is the same kind of block, and each one draws the same model: a car, a road and one rule. The level only changes how much of the model you see at once.

To take a figure up and down its levels:

1. Move the mouse over the figure. A ladder shows at its right, with a rung for each level.
2. Move the mouse onto that ladder. A tag with the name of each level shows beside its rung.
3. Click a tag.

Each figure starts at the level that its section is about. You can take any of them to any level, and the rest of the page stays as it is.

⌘E goes a level down, and up again, in the figure that you clicked last. A line goes round that figure. The ladder in the top bar is always for the page as a whole.

## On the ground

The system is a car on a road with a bend. The car can only tell whether it's on the road, off it on the left, or off it on the right. At each step it follows one rule:

1. Move forward by 1.
2. If the car is off the road on its left, turn right by the turning rate.
3. If the car is off the road on its right, turn left by the turning rate.

Click the road to set the car off. Click it again to stop the car.

```car
level: graphics
time: 0
turn: 2°
bend: 40°
```

A car that moves in real time gives you a feel for the system, but you can only wait and watch. So **control time**: drag the Time slider. You can go fast over the dull parts, stop where something happens, and go back to it.

The turning rate of 2° was a guess. So **control the algorithm** too: drag the Turning rate slider, then go through time again. Try 0°.

In this figure every number of the model has one value. This is the essay's lowest level.

## One step up: all of time

With sliders alone, it's hard to see what the turning rate does to the drive as a whole. So leave time out. This figure draws the car's path through all time. It has no Time slider, because time is in the picture.

```car
level: time
time: 316
turn: 2°
bend: 40°
```

Drag the Turning rate slider. Between 1° and 2° the car swings wide from side to side, and the swings get tighter as the rate nears 2°. That's hard to see from the ground.

The essay calls this step abstracting over time: the picture is of every time, and not of one.

### And back down

The higher view has a cost: you can't see the car move. So each level must let you step down again. Here the car is still on its path. Move the mouse along the path to put the car there, and click to keep it there.

Set the turning rate to about 8°, and look at the car at its first two turns. It almost turns on the spot. The path doesn't show that, but the car does.

Each place in a picture of many cases stands for one case. Pointing at the place shows you the case.

## Two steps up: every turning rate

Next, leave out the turning rate as well. This figure draws the path for every rate from 0° to 10°, all on the one road. The red path is the car's own.

```car
level: algorithm
time: 150
turn: 2.4°
bend: 27°
```

Look at the first turn, where the car first leaves the road. Many paths leave the edge at about the same angle, whatever their rate. They stay together round the bend, and then spread out on the straight.

The bars under the road are a second picture at the same level. Each bar is the number of steps that the car takes to the finish line at one turning rate.

### And back down

These pictures show patterns, but they can't explain them. Move the mouse over the bars: the red path is the car that the bar stands for. Compare 6.5° with 6.6°. The two paths are close together as they come down from the bend. At 6.5° the car meets the edge at a shallow angle and slides along it. At 6.6° it meets the edge more sharply and bounces off. A small difference before the edge is a big one after it.

The essay says that the best insight comes from this pair of moves: up to find a pattern, and down to find out why.

## Control the data

An algorithm runs on data. Here the data is the shape of the road. So far there's been one road, but the car should cope with any road. A road can have any shape, so choose one thing about it that ought to matter: how far it bends.

```car
level: time
time: 0
turn: 3.3°
bend: 23°
```

Drag the Bend slider. Can you make the car turn round and go back the way it came? At about 75° no turning rate works. A rate that gets the car round the bend makes it swing wide on the straight.

## Two steps up again: every bend

Now leave out the bend. Each bend is a different road, so the paths can't lie on one picture as they are. The middle picture draws each road out straight, and puts them all in one place. A path there shows how far the car is from the middle of its road, against how far along the road it is.

```car
level: data
time: 150
turn: 10°
bend: 42°
```

The middle picture is hard to read by itself, and the steps down help. The top picture is the car's own road and path. Move the mouse along either path, and watch the car and the dot move together. Move it over the bars to choose a bend.

Algorithm and Data are side by side on the ladder. Each leaves out time and one more number, so neither is above the other.

## Three steps up: everything

The last figure leaves out all three numbers. Each small square is one turning rate on one bend. Its colour is the number of steps to the finish line: red is quick, black is in between, and white is slow or never.

```car
level: everything
time: 150
turn: 2°
bend: 40°
```

This picture looks nothing like a car. But the car is two steps down: move the mouse over the squares, and the road under them shows that car's path. Look for a square whose colour isn't like the colours round it, and find out why.

Each picture before this one is a slice of this one. The bars for every turning rate are one column of it, and the bars for every bend are one row.

## What the ladder is for

The car's rule is a bad one, and the figures show how it's bad. That's what the exploring is for. You now know the system, you have ideas that come from what it really does, and you have the tools to try the next idea. The essay's next step is to change the rule a little and explore again.

Its three moves work for any system that has a time, some rules and some data:

- **Control** each number, so that you can try values and see what they do.
- **Step up**: draw the system for every value of a number, so that patterns show.
- **Step down**: point at one place in that picture, to see the one case that's there.

## How this page is made

The figures are `car` blocks, and the file [car.jl](car.jl) beside this page defines them. It has one model: a time, a turning rate and a bend, with the rule. It has a component for each level, and each component draws that one model. A slider sets each number that a level still has. The mouse points at the numbers that the level has left out.

A block that a file defines gets levels of its own from three functions of the file: `levels`, `level` and `level!`. Levels that are side by side need `ways`, `way` and `way!` too. Ladder puts the block's lines under them, as the Text level, and shows a ladder beside the block while the mouse is over it. The page [welcome.md](welcome.md#blocks-of-your-own) says more about blocks that a file defines.
