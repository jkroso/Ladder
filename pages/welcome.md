---
title: Welcome
about: Everything that Ladder does, with an example of each
---

# Ladder

Ladder is a Markdown editor made with UI.jl. This page is a Markdown file. Each line is drawn the way it will read, and the markup characters stay out of sight. A line keeps that look while you type in it. To change its markup, **click the line and press ⌘E**. The part of the page with the caret goes down a level and shows its markup, and the rest of the page keeps its look. In a line of text, only the run that the caret is in shows it, like bold words, a link or inline code. Each part that the caret goes into shows its markup, until you press ⌘E again. Under the page are two more levels: the file's text, as code with the number of each line, then its bytes, in hexadecimal or as bits. Click the ladder at the top right to take the whole page down to the file's text, and click it again to come back up. Hold the mouse over the ladder and it runs on down as a menu, with a tag for each level on its rung and the highest at the top. The filled tag is the level of the whole window, and the tag with a line round it is the level of the part with the caret. Click a tag to take both to its level. Right-click the tag of the text to take only the part with the caret there. The ladder shows how far down the window is: the lower the level, the lower the coloured rung, and at the top level no rung is coloured. While only the part with the caret is down, two rungs are coloured: the level of the window and the level of that part. Press ⌘S to write your changes to the file.

This page shows everything that Ladder does, with an example of each. The block at the top of the page is front matter: lines at the very top of a file that say things about it.

These pages have more examples. Click a link to go there, or hold ⌘ as you click to open the page in a new tab. To come back, press ⌘⌥←.

- [components.md](components.md) has each component that a live block can show: buttons, menus, sliders, players for sound and video, and 3D models.
- [julia.md](julia.md) runs Julia code where it is.
- [schedule.md](schedule.md) plans a job, with the days of each task.
- [counter.md](counter.md) defines a new kind of block, and says in words what each part of its code does.
- [ladder-of-abstraction.md](ladder-of-abstraction.md) goes through an essay about levels of abstraction, with a car that finds its way along a road. Its figures have levels of their own above Graphics, and the ladder beside each figure goes up and down them.
- [space-data-centres.md](space-data-centres.md) works out whether a data centre in orbit costs less than one on the ground. Its numbers are sums in a line of text, so a drag on one changes every sum after it.
- [usage examples.md](usage examples/usage examples.md) has seven real projects, each in a folder of its own. Each does in one place what people do in four or five apps. One is a solar quote that's measured off a plan, priced, scheduled and signed.
- [settings.md](settings/settings.md) has the colours, the font and the size of the text. ⌘, opens it too.

## Text

You can write in **bold**, in *italic* or in ***both***. Use backticks for `code`, and square brackets for [a link](https://github.com/jkroso/UI.jl). Click a link to open it. A click with ⌘ held opens a page in a new tab. To change a link, put the caret in its line and press ⌘E: a click on the link then puts the caret there. An address between < and >, like <https://julialang.org>, is a link too, with the address as its words. A name like snake_case_name keeps its underscores.

Two square brackets around a page's name make a wiki link, as in Obsidian: [[schedule]] links to the page schedule.md. Ladder finds the page wherever it is in the project, so the link still works when the page moves to another folder. The project is the nearest folder above the page that has a `.git` or `.obsidian` folder in it. To show other words, write them after a |, like [[schedule|the plan of a driveway]]. [[schedule#Tasks]] goes to a heading of the page, and [[#Tables]] to a heading of this page. A link to a page that isn't there yet opens a new empty page, and Ladder makes its file when you write in it. While you type a name after [[, a list under it shows the pages whose names fit. Press ↑ and ↓ to choose one, and Return or Tab to finish the link. Esc hides the list.

Hold ⌘, move the mouse to a link to a page, like [[schedule#Tasks]], and rest it there. A card under the link shows the start of that page, so you can read it without leaving this one. A link to a heading shows the part under that heading. To turn the card off, press ⌘, and untick "Show a page when I hold ⌘ over its link".

> A line that starts with > is a quote.
> It can run over several lines.

> [!NOTE]
> A quote whose first line is `> [!NOTE]` is a callout. GitHub shows these lines the same way.

> [!WARNING] Wet paint
> The other kinds are `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` and `[!CAUTION]`. Words after the kind are the callout's title.

Two equals signs on each side of some words, like ==these words==, put a highlighter's colour behind them. Two per cent signs on each side make a comment, which the page hides. This sentence has one at its end.%%You found the comment.%% To see it, put the caret in this paragraph and press ⌘E. The comment shows in a lighter colour than the words round it. Both marks come from Obsidian.

A comment can also have lines of its own. Start a line with `%%`, and end a line under it with `%%`. The page gives those lines no room, and the caret steps over them. There's one under this paragraph. To read it, press ⌘E and move the caret down onto it.

%%
This comment has lines of its own. Nothing in it is part of the page.
%%

A comment stays out of the page's HTML, its word count and the spelling check.

A comment can show beside the text too, as one does in Word or Google Docs. Write it as CriticMarkup does: the words that it's about between `{==` and `==}`, and the comment after them between `{>>` and `<<}`, like `{==these words==}{>>Is this right?<<}`. The words get a highlighter's colour, and the comment shows as a card at the right of the text, level with them. When the window is narrow, the text gets narrower to make room for the cards. Move the mouse over a card to mark its words. Click a card to change its comment, and press ⌘E when you're done. To add a comment, select some words and press ⌘⌥M. The page [space-data-centres.md](space-data-centres.md) has eight comments, each an idea for Ladder.

A word that the Mac's dictionary doesn't have, like teh, gets a line of red dots under it. Right-click the word to choose the word you meant. Press ⌘F to search the page.

A line can point to a footnote[^note]. The footnote is a line of its own, anywhere in the file, and the page gives each footnote a number. Click the number to go to the footnote. To read it without going there, rest the mouse on the number: a card under it shows the footnote.

[^note]: This is the footnote. Its line starts with the same name in square brackets, and a colon.

A line that holds only a picture, like `![plan](plan.png)`, shows the picture. Drop a picture on the page from the Finder to add one. Any other file that you drop goes in as a path that you can click. ⌘V does the same with files that you copied in the Finder: a picture, a video, a sound, a PDF or any other file. It also pastes a picture that you copied as itself, like a screenshot. Ladder keeps the picture as a file in a hidden folder called `.media`, beside the page.

A picture can also be in a line of text, like `The footings ![Footings](photos/1 footings.png) went in first.`, or in a list item or a table's cell. It shows in the line at its own size, or as wide as the page's text when it's bigger, and the words go on beside it. A picture that's the text of a link, like a README's `[![build](badge.svg)](https://github.com/jkroso/UI.jl)`, goes where the link goes when you click it. Double-click a picture to open its file. To change its Markdown, put the caret in the line and press ⌘E.

A line that holds only a video file shows a player for it, like `![The kitchen](walk.mov)`. To play only part of the video, add the seconds where the part starts and stops to the end of the file's name. `![The kitchen](walk.mov#t=61,86)` starts at 1:01 and stops at 1:26. Leave out the second number to play on to the end. To read what was said in the video, move the mouse over it, and click the button under the one that makes it fill the window. The first time, macOS writes down what's said in the file. A line that plays part of a file shows what was said in that part. A button in the drop-down copies the words.

To play a video or a sound faster or slower, move the mouse over its player, and click the small 1× circle on the player's bottom edge. The circle also shows while the file plays. Each click goes to the next speed: 1½×, 2×, ½×, then 1× again. Once you've clicked a player, < and > change the speed by a quarter at a time, the space bar plays and stops, and ← and → go back and on by 5 seconds.

Markdown can have HTML on lines of its own, and the page shows it as a browser does, in the page's own font and colours. The heading under this paragraph is written as `<h3 style="text-align: center">`. To see its HTML, press ⌘E and move the caret onto it. A picture in HTML, like `<img src="plan.png" width="300">`, is named from the page's folder. HTML in a line of text, like `<b>`, shows as it's written, and no script in the HTML runs.

<h3 style="text-align: center">A heading in the middle of the page</h3>

## Parts of other pages

A wiki link with a ! before it, on a line of its own, shows a part of another page. This part is the list of tasks from the page schedule.md:

![[schedule#Tasks]]

That part isn't a copy. It's the lines of schedule.md. Click in it and type, and schedule.md changes too. A change in schedule.md shows here at once. ⌘S saves both pages. While the mouse is over the part, a line goes round it, and two buttons show beside its top right corner. The first opens that page at the part. The second collapses the part to one line with the page's name, and writes `|collapsed` in the link, like `![[schedule#Tasks|collapsed]]`. Click it again to show all of the part. Esc takes the caret back to this page, and so do ↑ on the part's first line and ↓ on its last line. Ted Nelson called this a transclusion. Notion calls it a synced block.

What comes after the # says which part shows:

- `![[schedule]]` shows the whole page.
- `![[schedule#Tasks]]` shows the heading Tasks and the lines under it, up to the next heading that's as big.
- `![[schedule#list 2]]` shows the second list of the page. The kinds are paragraph, heading, list, quote, table, code and picture, and the language of a block, like board or canvas. Without a number, it's the first one.
- `![[schedule#^tasks]]` shows the block with the name tasks. The name is at the end of the block's last line, like `^tasks`, as Obsidian writes it. The page doesn't show the name. To get a link like this, put the caret in a block, press ⌘⇧P and run Copy Link To Block. Ladder gives the block a name if it has none, and copies the link.

A board, a chart or another live block in a part shows what it shows in its own page. You can't change it in the part. To change it, click the button with the page's name.

Copy a whole block of a page and paste it into another page, and Ladder pastes a part of the first page, not a copy of its lines. A block is whole when the caret is on it as a whole, or when the selection runs from its start to its end. A heading with the lines under it is one block, and so is an item of a list with the lines under it. If the block has no name, Ladder gives it one, like `^sand-the-walls`. To paste a copy of the lines, press ⌘⇧V. A paste in the page that the block came from is a copy, and so is a paste of a block that you cut.

## Lists

1. Press Return at the end of this line. The next number is typed for you.
2. Press Return on an empty item to end the list.
3. Press Tab to move an item in, and shift-Tab to move it back out. With several items selected, they all move.

- A long item wraps onto the next line, and the text of that line starts under the text of the first line, not under the bullet.
  - Items can sit inside other items.
- Select some words and press ⌘B or ⌘I.

- [x] An item that starts with `- [x]` has a box with a tick in it.
- [ ] Click the box of an item like this one to tick it.

A to-do item that ends with words like `every week` or `every 3 months` repeats. Tick it, and a new item goes under it, on the next day that it's due:

- [ ] Test the smoke alarms 2026-12-01 every 3 months

The words can be `every day`, `every 2 weeks`, `every month`, `every year`, `daily`, `weekly`, `monthly`, `yearly`, `every Monday` or `every weekday`. They count only at the end of the item, or just before its day, so "Write the daily report" doesn't repeat. An item with no day repeats from the day that you tick it. An item that you tick late skips the days that it missed. The ticked item stays, so the page keeps the days that the work was done. Take the tick away again, and the new item goes too.

After those words, a limit says when it stops: `for 3 days`, `for a week`, `for 6 months`, `4 times` or `once`. Each new item has what's left of the limit, so `Water the slab every day for 3 days` adds an item with `for 2 days`, then one with `for 1 day`. A tick of that one adds nothing.

On a page with a `schedule` block, an item that repeats has a bar for each time that it's due. Another task can wait for one of those times, and one time can wait for another task.

## Tables

| Keys | What they do |
|------|--------------|
| ⌘N | Opens a new window on this folder. The page shows the folder, so you can choose a file there. |
| ⌘O | Finds a file, folder or project by name. With nothing typed, the places that you opened last come first, the newest at the top, then the pages of this folder. As you type, it searches recent places, anything within the current directory, and your project directories, biasing results towards project directories and the current directory. A place outside the current folder says at its right which folder it is in. The command Open Project lists only projects: the folders that you made favourites, then the git repositories in your home folder, newest first. |
| ⌘P | Prints the page, or saves it as a PDF. When a SolidCraft drawing shows, it prints every sheet. A DXF drawing prints at its real size when that fits on the paper, and smaller when it doesn't. |
| ⌘⇧P | Opens the command palette. It lists the commands that have a use where you are. Type a command's name and press Return to run it. While you choose a Theme or a Text Size with ↑ or ↓, the page shows each choice at once, and Esc puts it back. |
| ⌘⌥← and ⌘⌥→ | Go back to the line or the file that showed before, and forward again |
| ⌘F | Searches the page from the top bar, with the words you selected. In a file of code, it opens a bar that finds text, and Return goes to the next place that has it. |
| ⌘E | Shows the markup of the part of the page that the caret is in, or hides it again |
| ⌘⌥E | Shows the same level another way, when it has more than one: a file's bytes in hexadecimal or as bits, and a CSV, JSON or TOML file as a tree, a table or a chart |
| ⌘] and ⌘[ | Move the line that the caret is on in a step, and back out again, wherever the caret is in the line. They move each line of a selection. They work in a list and in a code block. |
| ⌘⌥P | In agent mode, points at parts of the page for your next message to the agent |
| ⌘⇧E | Saves the page as a page of HTML, for a website |
| ⌘Return | Sends the page to an agent that waits for it |
| ⌘, | Opens the settings in a tab. Press it again to close that tab and go back to your page. |
| ⌘T | Opens a new tab on the folder of the page that shows, even when that folder has a tab already. When the page has no folder, like a web page, the new tab is empty. |
| ⌘⇧T | Makes a new terminal in the folder of the file that shows, and shows it |
| ⌘⇧A | Shows an agent's session at the left of the page and the page's outline at its right. Press it again to put the window back. |
| ⌘⌥A | Starts a session with your agent in the folder of the file that shows, and shows it |
| ⌘1 to ⌘9 | Show the first tab to the ninth tab in the sidebar |
| ⌥Tab | Drops a list of all the tabs down from the top left, each with a picture of its page. Tab or ↓ goes down the list, ⇧Tab or ↑ goes up, and Return shows the tab. |
| ⌘W | Closes the file's tab and shows the tab that you were on before it. On the last tab, it shows the file's folder. On a folder with no tabs, it closes the folder. In a window with no file, it closes the window. |
| ⌘\ | Shows and hides the list of files |
| ⌘\ with the right ⌘ | Shows and hides the panel at the right of the page: the page's outline, or git's panel in a repository |
| ⌘\ with both ⌘ keys | Hides the list of files and the panel at the right when either shows. When neither shows, it shows the two. |
| ⌘⇧\ | Gives the list of files the keyboard. Press esc to go back to the text. |
| ⌘⇧. | Shows the hidden and ignored files in the list of files, or leaves them out again |
| ⌘A | Selects a little more each time you press it: the words of the line, then the line with all that's indented under it, then its list, then its section, then the whole page. Esc steps back, one press at a time. Select All, in the menu of a right-click and in the command palette, selects the whole page at once. |
| ⌘Z and ⌘⇧Z | Undo and redo |
| ⌥← and ⌥→ | Move the caret a word at a time |
| ⌃⇧↑ and ⌃⇧↓ | Add a caret on the line above or below each caret. What you type then goes in at every caret, and ←, →, ↑, ↓, ⌘←, ⌘→ and ⌫ work at each of them. With some text of a line selected, the next line gets the same selection. A click with ⌥ held adds a caret where you click, and a click with ⌥ on one of several carets takes that caret away. Esc leaves the one caret that you started with. |
| ⌘+ and ⌘- | Make the text bigger and smaller. ⌘0 puts it back to the size it started at. |

Click a cell and type. Tab goes to the next cell and Return goes down a row. Both add a row when they reach the end of the table.

A cell can hold a picture, written as a picture is anywhere else, like `![Footings](photos/1 footings.png)`. The picture shows in the cell at its own size, or as wide as its column when it's bigger. Two pictures side by side make a good before and after.

| Footings | Frame |
|----------|-------|
| ![Footings](photos/1 footings.png) | ![Frame](photos/2 frame.png) |

A table is as wide as the page. When a table has too many words for that width, hold the mouse over it, and a button shows beside its top right corner. Click the button, and the table gets wider than the page, into the room at each side of it, as far as the window has room. Make the window wider, and the table gets as much of the new room as its columns need. Ladder writes a line `%%wide%%` just above the table, which doesn't show in the page. Click the button again to make the table as wide as the page.

A `filter`, `load` or `query` block, a `board`, a `chart` and a `schedule` have the same button beside their top right corner. A filter's table then gets as wide as its columns need. A board's columns each get up to 320 pixels wide. A chart and a schedule take all the room that the window has.

A block of code has the button too, when one of its lines is too long for the page. It's beside the block's top right corner while the mouse is over the code. The block then gets as wide as its longest line needs, so no line goes on under itself. A block that shows something other than its code, like a `check` block, has the button while it shows its code: under the button that makes the code fill the window.

A page saved as HTML keeps these parts wide. A browser shows each as wide as its window has room for.

## Tables from a file

A line that holds only a CSV file, written as a picture is, shows the file as a table. The line under this one is `![What the job costs](costs.csv)`.

![What the job costs](costs.csv)

A `chart` block under the line draws the file's numbers. This one draws the Price column:

```chart
show: Price
title: The price of each item
```

The numbers are the file's, so you can't type in this table. Open [costs.csv](costs.csv) to change it, or change it in another app, and the table shows the new numbers. A long file shows its first 30 rows, and a click on the line under them shows the rest. Click the table to see its line as it's written. A `chart` block under the line draws the file's numbers. So does a chart with the line `from: costs.csv`. Drop a CSV file on the page to add a line like this one.

Open costs.csv on its own, and it fills the window as a grid, as a spreadsheet does. Each row's number is at the left. The search field in the toolbar shows only the rows that have your words. Click a cell to select it, and type to change it. Return opens the cell's text to add to it. The arrow keys move the selection, and ⇧ with them selects more. The toolbar says how many selected cells hold something, and the sum, average, smallest and largest of their numbers. ⌘C copies cells for a spreadsheet, ⌘V pastes cells from one, Delete empties them, and ⌘D copies the top row down. Delete on rows that are already empty takes the rows away. Under the rows, a row of totals gives the sum of each column of numbers. Click a total to choose another. Drag the edge of a heading to make its column wider. A heading's menu hides its column, and Columns in the toolbar shows it again.

## Code

```julia
# Only the lines on screen are built
describe(d::Document) = begin
  e = editor(d)
  title = "Lines $(first(e.shown)) to $(last(e.shown))"
  Column(fixed(e.width), spacer(28px), map(describe, e.layout[e.shown])...)
end
```

The line that opens a code block names its language, and the code is coloured to match. Try changing `julia` to `python`.

Lines that start with four spaces, or with a tab, are code too when the line above them is empty. The page hides those spaces. This code has no colours, since no line names its language:

    git clone https://github.com/jkroso/Ladder
    cd Ladder

Julia code runs where it is. Put the caret in a line of the block under this and press ⌘Return. The page runs the line, and shows what it comes to in a box after the line. ⇧Return runs the line and goes to the next one. A box with an arrow has more to show: click it. A box goes when you change its code, and Escape takes every box away.

```julia
width = 2.4
area = width * 3.6
grid = [row * column for row in 1:3, column in 1:4]
```

Code that comes to a colour shows a colour picker. Put the caret in the line under this and press ⌘Return, then drag in the picker. The colour in the code changes as you drag, and ⌘Z takes it back. The picker works for a `result` block whose code comes to a colour too. A colour that the code works out from others shows as a square of the colour, with no picker.

```julia
paint = rgb"#c0563b"
```

A block in the language `check` holds a line of Julia for each thing that must be true. It shows a dot for each line: green for a line that passes, and red for one that fails. Put the mouse on a dot to see its line. Click the dots to see each line with a tick or a cross, and what a line that fails found. The last line under this fails on purpose.

Dots, results and code are the three levels of the block. Move the mouse over the block, then onto the ladder at its right, and click a tag to go to a level.

```check
2 + 2 == 4
sqrt(16) ≈ 4
length("ladder") < 6
```

The lines can use the names that the page's code made. Run the three lines of the block above, then click the dots. Click "Add a check" at the end of the list, type `area ≈ 8.64`, and press Return. Click a check to change it where it is: Return runs it again, and Esc leaves it as it was. A check that you leave empty goes. The checks run again each time the page's code runs, and when you open them. Click the top of the open block to see only the dots again. Hold ⌥ and click the checks to see all their lines as Julia code.

A function that the page's code makes is a command too, once the code has run, when its arguments have types: like `invoice(client::String, hours::Number)`. Press ⌘⇧P and type its name. The palette asks for each argument, and what the function gives back shows in a toast at the bottom right.

The page [julia.md](julia.md) has more code to run: an expression of several lines, what code prints, the names that a block offers as you type, and the box of a function.

## Live blocks

A code block in the language `ui` holds Julia code. The page runs the code and shows what it makes: a node from any Julia module, or any other value as text.

```ui
@use "./widgets.jl" Counter
Counter()
```

```ui
@use "./widgets.jl" Meter
Meter(done=0.7)
```

A block can use UI.jl's components and layout with no line that loads them: `Slider`, `STLViewer`, `Column`, `px` and the rest. A file path is `fs"notes.md"` and a colour is `rgb"tomato"` or `rgb"#474b50"`. The two blocks above load `widgets.jl` because it's a file of this folder.

A file path shows as a breadcrumb. Click its last name to list what's in the folder, and click a file in the list to make it the path. Under a file is what's in it: a picture, its text, which you can scroll through, a 3D model that you can drag to turn, a player for a sound or a video, the pages of a PDF, a CSV file as a table, or the picture that the Finder shows for a file like a Word file. Click `knot.stl` to see a model.

To show the file or the folder in the window, put the mouse over the path and click the square button at its right end. A click on a name or a file in the list with ⌘ held opens that one.

```ui
fs"."
```

The caret doesn't go into a block like this one. Move it down the page with ↓, and it goes onto the block as a whole: a mark shows at each of its four corners. A big block with a line round it, like a chart, rises from the page with a little shadow instead. From there:

- Return gives the block the keyboard. In a form, the first field takes it, and Tab goes to the next field. Esc gives the keyboard back to the page.
- ↑ and ↓ go on to the line before the block and the line after it.
- ⌫ takes the block away.
- ⌘E shows the block's code, so you can change it. ⌘E again shows what the code makes.
- Esc unselects the block, as it takes the caret out of text. A block that you clicked, like a model that you turned, is selected in place of a caret, and Esc unselects it too. In a field of the block, the first Esc leaves the field and the block stays selected.

A click on the block with ⌥ held shows its code too.

Every block of a page has levels, like the page itself. While the mouse is over a block, a small faint ladder shows beside its top right corner, under its buttons. Move the mouse onto it, and it drops down with a tag for each level. Every block has at least two: Text, which is its lines as they're written, and Graphics, which is what they make. Click a tag to show the block at that level.

While a block shows its lines, a button over its ladder makes the lines fill the window. They then look like a file of code, with the number of each line. The lines that open and close the block are hidden. Esc, or the button at the window's top right, puts them back in the page.

Code can run in a line of text too. Write a `!` and then the code between backticks, like \!`fs"."`. This page is in the folder !`fs"."` and its colours are !`page_theme()`. A number works too: 12 × 2.4 is !`12 * 2.4`. Press ⌘E and click a line to see its code. [Sums in a line of text](#sums-in-a-line-of-text) has more.

The page [components.md](components.md) has a live block for each of UI.jl's components: checkboxes, switches, a slider, a menu, a colour picker, a viewer for 3D models, players for sound and video, diagrams, a text field, a tree and an inspector. It shows shadows too. Click the link to open it.

## Blocks of your own

A file can define a kind of block. The block below is in the language `progress`, which Ladder doesn't know. The file `progress.jl` in this page's folder has a function called `progress`. Ladder gives that function the lines of the block, and shows what it makes.

```progress
done: 0.7
label: Framing
```

Click in the bar, or drag in it, to say how much is done. The bar asks Ladder for a write, the file's function `written` gives the new lines, and Ladder writes them into the block: press ⌘E to see them. ⌘Z takes the change back. A block that doesn't ask is still written when you save the page.

The line that opens a block can name the file after the language, so one file can define many kinds of block: `progress ./widgets.jl`. It can name a repository on GitHub too, like `progress github.com/sam/blocks`. Ladder asks you before it runs the code of a repository for the first time. A Markdown page can define a kind of block too: Ladder runs the code of the page's `julia` blocks. The page [counter.md](counter.md) defines one, and says in words what each part of its code does.

Open [progress.jl](progress.jl) to see how a kind of block is written in a Julia file. When you save a change to that file, Ladder loads it again, and the block above changes with it.

A kind of block can have levels of abstraction of its own, above its lines and its graphics. Its file says what they are with three functions: `levels`, `level` and `level!`. Ladder shows such a block as it shows any block with levels, like a `check` block or a block of Julia code. While the mouse is over the block, a ladder shows at its right. Move the mouse onto that ladder, and click the tag of a level. While the block is selected, ⌘E goes down a level and up again. The ladder in the top bar is always for the page as a whole. The page [ladder-of-abstraction.md](ladder-of-abstraction.md) has a block with five, and [car.jl](car.jl) is its file.

## The menu of a right-click

Right-click anything on a page, and a menu shows what you can do with that thing. Each item has an icon, and the keys that do the same are at its right. The menu starts with what's under the mouse, then has the block that it's in, and then the page:

- **Words** can be cut, copied, made bold or italic, commented on, or turned into a heading, a list, a to-do item or a quote with Turn Into.
- **A link**, or the card of a web page, opens, or goes on the clipboard. **A sum** gives what it came to.
- **A table** takes a new row or column beside the cell, and takes one away.
- **Code** runs, and its names go to their definitions and their uses.
- **A chart** changes its kind, a card of a board moves to another column, a day of a calendar takes an event, and a contact takes a phone number.
- **A 3D model, a map or a video** has what its own buttons do.

Every block can move up or down, be copied with Duplicate, or be deleted. The sidebar, a folder's page and the canvas show their menus in the same look. A right-click in a SolidCraft design picks the face, the edge or the body under the mouse, and its menu has the commands for it, like Extrude or Fillet. A drag with the right button still turns the design.

The arrow keys go from item to item, → opens the menu of an item, and Return chooses. Type the first letters of a name to go to that item. Esc closes the menu.

A type of your own adds its items with a method of `menu_items`. The counter in [Live blocks](#live-blocks) has one in `widgets.jl`. Right-click that counter to see Start Again and Set To in its menu:

```text
menu_items(c::Counter) = [(name="Start Again", act=() -> c.count = 0, icon="arrow-counterclockwise"), "-",
                          "Set To" => ["Ten" => () -> c.count = 10, "A Hundred" => () -> c.count = 100]]
```

Each item is its name and the function that it runs, as `"Ten" => f`. A list in place of the function makes a menu beside the item, and `"-"` is a line between two groups. An item in brackets can say more: `icon` is the name of a [Bootstrap icon](https://icons.getbootstrap.com), `keys` shows at its right, `off=true` makes it grey, `ticked=true` gives it a tick, and `danger=true` makes it red. In the page's own code, `MenuItem("Ten", f; icon="dice-5")` makes one too.

The method can be in a `julia` block of the page, in a file that the page loads, or in an extension. It works for a node that draws itself, and for any other value that code in the page comes to.

## The code of a thing

A function draws each thing in this window: a block, a button, a row of the list of files. To find that function, press ⌘⇧P and run Show Code. A blue A goes round what the caret is on, and Return opens a window beside this one with its function in it. To see the code of something else, click it.

To select one or more blocks of the page, press the mouse button in the margin beside the page's text, and drag. The drag draws a box. Each block that the box touches is selected whole, with the colour of selected text behind it. ⌘C copies the blocks, and ⌫ takes them away. A handle of six dots is in the margin beside the first of them. Drag it, and the blocks move together to the gap that the blue line shows. ⌘Z puts them back, and Esc or a click anywhere ends the selection.

A click on a picture, a board or another part that shows as one thing selects it as a whole. Marks show at its corners, as they do when ↓ goes onto it. That part has the same handle in the margin. Drag the handle to move the part.

To put two blocks side by side, drag one block's handle over the left or the right quarter of the other block. A blue line down its side shows where the block will go. Let go, and the two blocks are [columns](#columns): Ladder writes a `columns` block over them. Drag a block to the side of a column to add a column there. Drag a column out of its group to take it away, and the group's number goes down. A heading takes the blocks under it into its column. Where a column can't go, no blue line shows. An example is the right of a heading's column, because that column would take the block in.

Try Show Code on the bar of the block above. The window shows `progress.jl`, with the caret on the function `describe`. Change a colour or a size there, and press ⌘Return in the function. The bar is drawn the new way at once. ⌘S writes the change to the file.

It works on Ladder's own parts too, like the file's name in the middle of the top bar. The window shows the file of Ladder's code that has the function, with the function at the top. ⌘Return and ⌘S work there as they do in any file. The app that you installed writes its own files again each time it starts, so a change to one of its own parts lasts until you quit. To keep the change, put the caret in the function and run the command Keep This Change. It adds the function to your startup page, whose code runs each time Ladder starts.

In a line of text, clicking a link, **bold words** or `inline code` chooses that run on its own. Its function is the one that gives it its look, like the colour of a link. Over plain words, it chooses the whole paragraph.

## Ask an agent about one thing

You can ask Claude Code to change one thing of the window, or ask it a question about the thing. The thing can be some words, a line, a block like the `progress` block above, or lines of Julia code. Ladder starts Claude Code, and gives it your words and where the thing is. This needs Claude Code on your Mac. To use Antigravity, Codex or Grok instead, choose it under Agent in Settings. Grok and Antigravity get your request in a session that stays while the window is open. The next request goes to the same session, so the agent knows what you asked before. It can also change what the window shows with Julia code that runs inside Ladder, as in [Work with an agent](#work-with-an-agent). It can't ask you before a step from here: Ladder allows a step that reads, searches the web or changes a file, and refuses a shell command.

To ask for a change, or ask a question:

1. Select the words that you mean. To ask about a whole line, or a block like a diagram, select nothing.
2. Right-click the words, the line or the block, and choose Ask Claude…. A box goes round the thing, with a field under it.
3. Type what you want, like `make this bar thinner` or `why is this bar red?`, and press Return.

For a change, Claude Code changes the lines of the page, or the code that draws the thing, and the window shows the change. While it works, a label on the thing says what it's doing, like `Reading progress.jl`. The label then says what changed. For a question, Claude Code changes nothing, and its answer shows in a card beside the thing.

The menu names the agent that Settings chose, or the one that shares the page. The box stays round the words while the agent works, and its label says how the request goes. Click the label to open the field again, with your questions, the answers and what the agent is doing. The Close button under the field closes only the field. The × at the end of the label takes the box away, with its answers. If Ladder started an agent for the request, the × stops it. Esc, a click on the page and another field leave the field as it is, with what you typed.

An answer to a question shows under the words, with a field under it to ask more. When you ask more, the field hides while the agent works, and shows again with the new answer under the first. When an agent works on the page with you, it answers there too.

While the agent works on a request, a ring turns in its label and the box pulses. A request that you make while the agent still works waits in a queue. Its label says its place, like "Number 1 in the queue". Click that label to change the request. A field opens under the words with the request in it. Change it and press Return, and it keeps its place. Take Back takes the request out, and Close leaves it as it was. Each request starts when the one before it ends. The field of a request and its answers always cover the labels and boxes of other requests.

To ask about a part that has no lines of its own, like the bar of the `progress` block, use agent mode. There you can point at any part of the window: see [Work with an agent](#work-with-an-agent).

After you press Return:

- To stop Claude Code while it works, click the × at the end of the label. You can also run Stop Agent. A click on the rest of the label opens a field under the thing, with what you asked and what Claude Code is doing. Esc doesn't stop it, because Esc is easy to press by mistake. What it changed before it stopped stays in the file, but Ladder doesn't run it, because it can be half done.
- Click the label after the change to see what Claude Code changed. The page lists each change since Ladder started, the newest first. Each part has a Reject button that takes it out again, and Reject all takes out the whole change.
- The command Undo Change puts back all of the newest change. Run it again to put back the one before.

The card of an answer has a button, Ask More. Click it to ask another question about the same thing, or to ask for a change to it. Claude Code gets your earlier questions and its answers with your new words. Click the card to close it. Esc and a click anywhere else leave it open, so that you don't lose an answer before you read it.

In a file of code, Fix It and Ask For Checks give Claude Code one check or one function. The next section says how.

## A file of code

Ladder opens a Julia file as code that you change, however long the file is. These help you find your way in one. Try them in [progress.jl](progress.jl).

- Press ⌘⇧P and run Go To. It lists the file's functions, and each section that a comment like `# --- name ---` starts. As ↓ goes down the list, the window shows each place. Type a few letters and press Return.
- Hold ⌘ and move the mouse over a name. A name that has a place to go to is marked, as a link is. Click it, and the caret goes to where the name is defined. A function with several methods goes to the first. A name from another file, or one of Julia's own like `length`, shows in a window beside this one. The command Go To Definition does the same for the name at the caret.
- Hold ⌘ and click a name where the code makes it, or run Find Uses. The palette lists each place that uses the name, with the other Julia files of a git folder too. As ↓ goes down the list, the window shows each place, and Esc puts the window back. Return goes to the place.
- After Go To, Go To Definition or Find Uses takes you to another line, ⌘⌥← takes you back to the line where you were. ⌘⌥→ goes to the other line again.
- Hold ⌘, move the mouse to a marked name, and rest it there for a moment. A card shows its documentation and its first lines. The card shows only after the mouse moves, so a ⌘ for a key like ⌘S shows no card.
- Press ⌘⇧P and run Rename In Code to give the name at the caret another name. It changes the name wherever it means the same thing, and not in strings or comments. In a git folder, a name of the whole file changes in the folder's other Julia files too. ⌘Z takes all of it back.
- Click the number of a line, in a file that git keeps. Ladder shows the commit that last changed the line: its day, who made it, its first line, and what the file had there before.
- Press ⌘⇧P and run Run All. Ladder runs all the file's code from the top, and shows what each piece comes to in a box after it. A piece that fails doesn't stop the pieces under it. Then the window goes to the first piece that failed.
- Write a check above a function, as a comment like `# check: share("70%") == 0.7`. Ladder runs it, and a dot at the end of the line is green when it's true. A red dot has the two values that it compared, or why it stopped. The checks run again each time code runs, as with ⌘Return. In a file that Ladder didn't load, press ⌘Return in the function first. The top bar says how many checks pass. Click it to go to the next one that fails. To write a check quickly, put the caret on a call like `share("70%")` and run Add Check. It writes the check over the function, with the value that the call has now.
- A function with checks over it runs again by itself a second after you stop typing, and its dots change. This happens once ⌘Return has run code of the file, or in a file that Ladder loaded. Other code runs only when you run it.
- Put the caret on a check, or move the mouse over it, and buttons show beside it. Show Steps runs the check again, and writes what each line of the function came to at the end of the line. It shows the values that the function was given, how many times a line in a loop ran, and why the function stopped. Esc takes the values away. A check that fails has Fix It too. Fix It asks Claude Code to make the check pass. Claude Code changes the function, or changes the check when the check is wrong, and says which.
- Run Ask For Checks in a function to have Claude Code write checks of it. It works out the value that each call should give from what the function is for, not from what it does now. So a check can find a fault that's already there.

To change some of the file's code in words, like one function, select its lines, right-click them and choose Ask Claude…. Type what you want and press Return. Claude Code changes the code, and the window shows the new lines.

## Sheets

A code block in the language `sheet` works things out. Each row has a name and a Julia expression. An expression can use the names of the rows above it, and numbers can have units.

```sheet
Wall length = 12m
Wall height = 2.4m
Area = wall length * wall height
Coats = 2
Coverage = 16m^2 / litre
Litres = area * coats / coverage
Tins = ceil(litres / 4litre)
```

Click a cell and type. Tab goes to the next cell and Return starts a row. In an expression, the two brackets that the caret is between glow, as they do in a code block. To see the sheet as lines of code, hold ⌥ and click it.

To copy rows of a sheet, drag over them and press ⌘C. ⌘V in the page's text puts them in a new sheet under the caret's line. With the caret in a sheet, ⌘V adds them to that sheet: under the caret's row, or over it when the caret is at the row's very start. In a block of code and in other apps, they paste as text. ⌫ in an empty row takes the row away.

To see what part of an expression comes to, select it, like `litres / 4litre` in the row Tins, and press ⌘Return. A box to the right of what you selected shows its value, as it does for a `julia` block. Click the box of a named tuple to see each of its fields on a line of its own. The part runs as its row does, so each name has the value of the row that gives it. With nothing selected, ⌘Return runs the whole expression. The box stays until you change the row or press Escape.

Select a name, like `area` in the row Litres, and a line goes round each other place in the sheet that uses it, as it does in a code block. That includes the row that gives it, "Area", since a sheet reads a name whatever its capitals are. Two clicks on a name select all of it, so two clicks on `height` in the row Area select `wall height`. ⌘D selects all of the name too, and each ⌘D after that adds the next place that uses the name, whatever its capitals. Type, and the name changes in each of them.

A row that is one number, like the wall's length, changes with a drag. Put the mouse on the `12m` at the right end of its row, and drag to the right or to the left. The rows under it follow while the mouse moves. Near where the drag starts, each step of the number is small. The further the mouse goes, the faster the steps come, so a long drag makes a big change. Hold ⇧ to make each step ten times as big.

The keyboard can do the same to any number in the page. Put the caret in the number, or at either end of it, and press ⌃↑ to make it a step bigger or ⌃↓ to make it a step smaller. A step is one of its last digit, so 12 goes to 13 and 2.40 to 2.41. The unit stays as it is, so the caret can be after the m of 12m. The same keys change true to false, and false to true. Any other word gets capitals: ⌃↑ makes word into Word, then WORD, and ⌃↓ takes it back down. One ⌘Z takes back all the presses that came one after another.

A sheet can work a row out backwards. Start the row's expression with a `?`, and write the answer that you want after a second `=` in a row under it. This sheet finds the wall that 6 litres of paint cover. The value after the `?` is where the sheet starts to look, and it gives the row its unit. A line in the accent colour goes round the value that the sheet found.

```sheet
Wall length = ? 12m
Wall height = 2.4m
Area = wall length * wall height
Litres = area * 2 / (16m^2 / litre) = 6litre
```

A row can be every value from one to another: write `to` between the two. Each row under it shows what it comes to at the two ends. A chart of the sheet draws the rows that change, with a point for each value on the way. Move the mouse over a point of the chart, and the sheet shows that value and what the other rows come to there.

```sheet
Side of a tile = 0.2m to 0.6m
Floor area = 36m^2
Tiles = floor area / (side of a tile * side of a tile)
```

```chart
kind: lines
```

A row can use the names of other blocks of the page, the way that it uses the name of a row above it:

- a row of a sheet that's over this one in the page
- a measure of a takeoff, like `kitchen floor tiles`, which is its amount in metres or square metres
- a task of a time log, like `framing`, which is the hours that the log has for it

So `Tiles = kitchen floor tiles / 0.36m^2` follows the outline that's drawn on the plan.

A sheet with long names or long expressions can be wider than the page, as a table can. Hold the mouse over the sheet, and click the button beside its top right corner. The names of the rows go out into the margin at the left. The line after them is at the left edge of the page's text. What each row comes to goes out into the margin at the right. So the expressions get the whole width of the text. Ladder writes the word `wide` after `sheet`, on the line that opens the block. Click the button again to make the sheet as wide as the page. A wide sheet stays wide when you drag it, or cut or copy it and paste it.

A page can keep its most important numbers, its KPIs, in view. Write the word `kpi` after `sheet` on the line that opens a sheet, and give the sheet a row for each number, like `Speed` or `Days at sea`. A row can be a name that the page gives above it, any expression, or a name of its own with an expression. Put the sheet at the end of the page, since it uses the names of the parts above it. While the sheet isn't on the screen, its rows show in a bar at the foot of the window.

After you change the page, each number that went up or down shows an arrow and how much, like ▲0.3, until your next change. The steps of one drag, or the letters of one word, are one change. A row that comes to true or false shows a tick, or a red cross. Click a number to go to where the page gives it its value. Click the arrow at the right end of the bar to see all of the rows, each with a small line of the values it has had since the page opened. To add a number, right-click a row of another sheet, or a sum that gives a name, and choose Add to KPIs. The first one makes the sheet at the end of the page.

## Sums in a line of text

A sum can go in a line of text too. Write a `!` and then the sum between backticks, and the line shows what the sum comes to. Press ⌘E and click a line to see its sums.

A wall that is !`l = 16m` long and !`h = 2.4m` high has an area of !`wall_area = l * h`. Two coats of paint that covers !`per_litre = 16m²` a litre take !`wall_area * 2 / (per_litre / litre)`. A car that goes 150km in 2 hours travels at !`150km / 2hr`, which is !`convert(m/s, 150km / 2hr)`. A person who is 5 feet 10 inches tall is !`convert(cm, 5ft + 10inch)` tall.

The numbers have units from Units.jl: lengths like `m`, `km`, `ft` and `inch`, times like `s`, `minute` and `hr`, masses like `kg`, volumes like `litre` and `ML`, forces like `kN`, pressures like `kPa` and `GPa`, power like `kW` and `GW`, energy like `kWh` and `TWh`, and electrical units like `V`, `mA`, `kΩ` and `μF`. Units that measure the same thing mix: !`12kPa + 5kN/m^2`. Money has units too, like `USD`, `AUD` and `EUR`. A solar farm of !`farm_size = 2GW` at !`watt_price = 1.2USD/W` costs !`farm_cost = farm_size * watt_price`. An amount of a million or more shows in words. A sum changes one currency into another at the European Central Bank's rate of the day, like `convert(AUD, 3.43USD)` or `3.43USD in AUD`. Ladder keeps the rates, so a sum still converts when the Mac is offline. A sheet has the same units.

A sum can give words too, and they wrap with the words round them, like this: !`farm_cost > 2e9USD ? "the farm costs more than two billion dollars, so it needs more than one company to pay for it" : "the farm costs two billion dollars or less, so one company can pay for it"`. Drag the size of the farm to see the words change.

A sum can make a component too, like UI.jl's ProgressBar: !`ProgressBar(value = farm_size / 5GW)`. A component that uses the page's numbers is made again when they change, so the bar follows a drag on the size of the farm. One that uses none of them, like a switch, keeps its state.

A sum that is one number has a line of dashes under what it shows, like the 16m and the 2.4m above. Drag it to the right or to the left to change the number. The sums that use its name follow while the mouse moves, so the area and the paint above change with the wall. The further the mouse goes, the faster the number changes. Hold ⇧ to make each step ten times as big. ⌘Z takes a drag back.

To type the number, click it. The number and its unit are selected where they are, so what you type goes in their place. Press Return, or click anywhere else, and the sums follow. Escape leaves the number as it was. A number that you type with no unit keeps its unit: type 20 over the 16m above, and the wall is 20m long. You can type another unit, like `1650cm`, or a sum, like `h * 6`.

While a sum shows its code, put the caret in the code and press ⌘Return. A box under the code shows what the sum comes to, as it does for a `julia` block. Select part of the code first, like the `l` of \!`wall_area = l * h`, to see what only that part comes to. The box goes when the caret leaves the sum.

A sum can use the rows of every sheet above it on the page, with a `_` for each space in a row's name: \!`wall_length` shows !`wall_length`, from the sheets above.

A sum that is only a name, like \!`wall_length`, shows the value of that name. The mouse is a hand over that value. Click it to go to the part of the page that gives the name its value: a sum, a row of a sheet or the code of a `julia` block. Ladder selects that part. The farm above costs !`farm_cost`: click that, and the sum of the farm's cost is selected. ⌘⌥← comes back to where you clicked.

When you delete the last part of the page that gives a name its value, the page's code forgets the name at once. Each sum and live block that still uses the name then shows an error. You see the problem as you make it, and not the next time that you open the page.

A sum in a line of text that goes wrong shows a small red mark in its place, so the paragraph keeps its shape. Rest the mouse on the mark to see why. Click it for a card with the sum's code and all of Julia's message. Hold ⌥ and click the mark to change the sum's code.

It works the other way too. A sheet under a sum can use the name that the sum gives, with a space for each `_`. Drag the size of the farm above, and the sheet follows.

```sheet
Farms = 3
Cost of them all = farms * farm cost
```

A chart of a table draws what the sums in its cells show:

| Farm | Cost |
|---|---|
| This farm | !`farm_cost` |
| A farm twice as big | !`farm_cost * 2` |

```chart
title: What the farms cost
```

A sum in a cell of a table changes with a drag too, when it's one number, like \!`radius = 3.5m`.

The page [space-data-centres.md](space-data-centres.md) is an explanation that you explore this way. Its sums work out what a data centre in orbit costs, and its words change with the numbers.

## Spreadsheets

A code block in the language `spreadsheet` is a grid of cells. Each column has a letter and each row has a number, so `B2` is the second cell of the second row. A cell that starts with `=` is a formula: a Julia expression that can use the other cells by name. `D2:D4` is every cell from D2 to D4.

```spreadsheet
| Wall  | Length | Height | Area         |
| North | 12m    | 2.4m   | = B2 * C2    |
| East  | 8m     | 2.4m   | = B3 * C3    |
| South | 12m    | 2.4m   | = B4 * C4    |
| Total |        |        | = sum(D2:D4) |
```

Click a cell and type. A cell shows what its formula comes to, and it shows the formula while the caret is in it. Tab goes to the next cell and Return goes down a row. The bar over the grid adds and removes a row or a column, and each formula still names the same cells after that. To see the spreadsheet as lines of code, hold ⌥ and click it.

## Diagrams

A code block in the language `mermaid` shows a diagram. Its first line says what kind of diagram it is. The lines after that say what's in it: this one has four boxes, and each `-->` is an arrow from one box to the next.

```mermaid
flowchart LR
  Write[Write a page] --> Clear{Is it clear?}
  Clear -- Yes --> Share([Share it])
  Clear -- No --> Edit[Change it]
  Edit --> Clear
```

Ladder draws nine kinds of diagram: `flowchart`, `sequenceDiagram`, `stateDiagram-v2`, `classDiagram`, `pie`, `mindmap`, `erDiagram`, `gantt` and `timeline`. They're written in the language of [Mermaid](https://mermaid.js.org), so a diagram from another app shows here too. A kind that Ladder can't draw yet shows as its code. To see the code of a diagram, hold ⌥ and click it.

A diagram that's too small to read can fill the window. Move the mouse over it, and click the button that shows beside its top right corner, or pinch outwards on it. Then pinch, or scroll with ⌘ held, to make it bigger, and drag it to see the rest. Esc puts the page back. A picture and a page of a PDF file do the same, and a model and a video fill the window too.

What can fill the window can also be wider than the page, as a table can. Move the mouse over a big picture, a diagram, a model, a video, a sketch or a board, and click the button under the one that makes it fill the window. It gets wider than the page, into the room at each side of it, as far as the window has room. A picture gets no wider than its own size, and a diagram no wider than it's drawn. For a block, Ladder writes the word `wide` on the line that opens it, as in `sketch wide`. For a picture, Ladder writes a line `%%wide%%` just above it, which doesn't show in the page. Click the button again to make it as wide as the page.

You can change a diagram while it fills the window. Click a box, a line or another part to select it. Click it again, or press Return, to type its words where they are. The first buttons under the diagram are the tools for the part that's selected. For a box of a flowchart they add a box after it, draw a line from it to the box that you click next, change its shape and take it away. With nothing selected, they are the tools for the whole diagram, like the one that adds a box. While the mouse is over a box, a point shows on its edge. Drag the point onto another box to draw a line to it. ⌫ takes the selected part away, and ⌘Z takes back the last change. Ladder writes each change in the code of the block and draws the diagram again. It chooses where each box goes, so you can't drag a box to another place. With a part selected, Esc selects nothing, and Esc again puts the page back.

The first five kinds can be changed that way. The four kinds below fill the window too, and you change them in their code.

A mind map has one idea in the middle. Each line under it is an idea that belongs to the nearest line above it that starts further left. Words in `[ ]`, `( )` or `(( ))` are in a box, a round box or a circle.

```mermaid
mindmap
  root((A page))
    Words
      Headings
      Lists
    Blocks
      [A diagram]
      (A table)
    Sharing
      A page of HTML
```

An entity relationship diagram shows what a database keeps. Each box is a table, with a row for each thing that it knows. The signs at the two ends of a line say how many there are: `||` is exactly one, `o{` is none or more and `|{` is one or more.

```mermaid
erDiagram
  CUSTOMER ||--o{ ORDER : places
  ORDER ||--|{ LINE-ITEM : contains
  CUSTOMER {
    int id PK
    string name
    string email UK "Where the bill goes"
  }
  ORDER {
    int id PK
    date placed
  }
```

A Gantt chart shows tasks as bars on a line of days. A task starts on a date, or `after` the task with that id, and it's as long as its length says. With `excludes weekends`, a task that goes over a weekend ends two days later. A `schedule` block does the same for the to-do items of the page, and you can drag its bars.

```mermaid
gantt
  title A new page
  dateFormat YYYY-MM-DD
  excludes weekends
  section Write
    A first draft    :done, draft, 2024-03-04, 3d
    Read it aloud    :active, read, after draft, 2d
  section Share
    Fix what's wrong :crit, fix, after read, 4d
    Send it          :milestone, after fix, 0d
```

A timeline shows periods from left to right, each with what happened in it. A line is a period, then a colon before each event.

```mermaid
timeline
  title How a page grows
  section The first day
    Morning : Notes : A list of tasks
    Afternoon : A first draft
  section Later
    Next week : Diagrams and tables
              : A page of HTML to share
```

A code block in the language `d2` shows a diagram written in [D2](https://d2lang.com), a language for how the parts of a system connect. Each line names a shape, or joins two shapes with `->`. Words after a colon are a label. A shape with others in braces holds them, and `shape:` says how a shape looks. The server here takes !`api_reads = 40` reads a second, and `${api_reads}` in the code shows that number.

```d2
direction: right
customer: Customer {shape: person}
cloud: Our servers {
  api: API {shape: hexagon}
  db: Database {shape: cylinder}
  api -> db: ${api_reads} reads/s
}
customer -> cloud.api: HTTPS
```

You change a D2 diagram as you change a flowchart. Click a shape to select it, and click it again to type its words. Ladder writes each change into the code, and it changes only the code that says what you changed, so your comments stay. The button at the top right of the block exports the diagram as an SVG or a PNG picture.

A `d2` block also gives the page two tables, its shapes and its connections. A `filter` or a `chart` block reads them with `from:` and the block's heading. A sheet under the block can use `diagram.shapes`, `diagram.connections` and `diagram.containers`.

A `.d2` file, like [checkout.d2](checkout.d2), opens as its diagram. ⌘E shows its code, and ⌘E again shows the diagram. Ladder draws D2 itself, with the layout of its other diagrams, so a diagram can look different from what the `d2` program draws.

## Maths

A formula is written in TeX between dollar signs. In a line of text, $e^{i\pi} + 1 = 0$ is a formula, and so is the area of a circle, $A = \pi r^2$. A dollar sign with a number after it, like $5, is a dollar sign.

A formula on lines of its own goes between a line of `$$` and another. It's in the middle of the page, and its fractions and its sum signs are bigger:

$$
x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}
$$

$$
\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}
\qquad
\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}
$$

Lines that end in `\\` go under each other, and an `&` in each line says where the lines line up:

$$
(a + b)^2 &= (a + b)(a + b) \\
&= a^2 + 2ab + b^2
$$

Ladder reads the TeX that LaTeX reads: fractions and roots, Greek letters, the signs of maths, brackets that grow with `\left` and `\right`, a matrix, the cases of a function and so on.

$$
A = \begin{pmatrix} a & b \\ c & d \end{pmatrix}
\qquad
|x| = \begin{cases} x & \text{if } x \ge 0 \\ -x & \text{otherwise} \end{cases}
$$

To change a formula in a line of text, put the caret in the line and press ⌘E: the line shows its TeX. To change a formula on lines of its own, hold ⌥ and click it, or move the caret onto it and press Return. A command that Ladder doesn't know shows as its name, in colour. In a page of HTML, each formula is MathML, which a browser shows as maths.

## Typst

[Typst](https://typst.app) is a language that sets pages, as LaTeX does. A code block in the language `typst` holds Typst code, and shows what the code sets. Ladder sets it again each time that the code changes, so it follows what you type. It's part of the page: as wide as the page's text, with no paper behind it, and with the page's colours for its text, its lines and its links.

```typst
#set text(font: "New Computer Modern", size: 11pt)

= A square wave

A square wave is a sum of odd sine waves:

$ f(x) = 4/pi sum_(k "odd") (sin k x) / k $

The first #sines of them, added up:

#let f(x) = range(1, 2 * sines, step: 2).map(k => calc.sin(k * x) / k).sum()
#let at(i) = (i * 1.5pt, 22pt * (1 - f(i / 20)))
#curve(stroke: blue, curve.move(at(0)), ..range(1, 170).map(i => curve.line(at(i))))
```

The code can use the names of the page's sums and sheets. Here it adds up !`sines = 4` sine waves: drag that number, and the pages follow it. A name like `Unit price` is `unit-price` or `unit_price` in the code. An amount with a unit comes as the words that the page shows for it, like "6 m". A number with no unit comes as a number, which the code can count with.

While the caret is in the block, the page shows its code. The button beside the block's top right corner makes the pages fill the window. The button under it writes them to a PDF file, or to PNG or SVG pictures, as typst sets the code on its own: black on white paper. A `#set page(...)` line in the code chooses the paper, like `#set page(paper: "a5")`, and the page then shows the sheets of that paper.

A `.typ` file, like [letter.typ](letter.typ), opens as its pages. ⌘E shows its code, and ⌘E again shows the pages.

A `typeset` block shows the page that it's in as a publication: an article, a report, a paper or a letter. You write no Typst code for it. [Painting the hall](painting-the-hall.md) is a page with one. The command Typeset Page adds one to the page that you're on. Each line of the block asks for one thing, and you can leave out any line:

- `template:` is `article`, `report`, `paper` (two columns, as a journal sets it) or `letter`.
- `title:`, `subtitle:`, `abstract:`, `author:` and `date:` say what goes at the top. `date: today` is the day that the pages are set. The page's front matter can give these too.
- `paper:` is `a4`, `a5`, `a3`, `us-letter` or `us-legal`. `columns:` is 1 to 4, and `font:` and `size:` set the text.
- `contents: yes` adds a table of contents, and `numbered: yes` puts a number before each heading.
- `bibliography: works.bib` names a file of works beside the page. `[@key]` in the text cites one of them.
- `from:`, `to:` and `closing:` are for a letter. A `;` ends each line of an address.

A line right under a table, a picture or a block is its caption when it starts with `Figure:` or `Table:`, and the part gets a number. `^name` at the end of the caption names the part, and `[[#^name]]` in the text reads as its number, like "Table 1". Charts, diagrams and sheets go in as drawings of what the page shows, so they're sharp at any size.

Ladder uses the program `typst` to set the pages. Install it with `brew install typst`.

## A cover picture

A page can have a picture across its top, as a page in Notion does. Put a line like `cover: photos/1 footings.png` in the front matter: the lines between two lines of `---` at the very top of the file. The picture is as wide as the page's text, and its middle shows. The other lines of the front matter show under it. The picture can be a file, named from the page's folder, or an address on the web. To change it, hold ⌥ and click the picture, and the front matter shows its lines. A page that you save as HTML has the picture at its top too.

## Link cards

Write the address of a web page as you would a picture's, on a line of its own, and the line shows the page as a card, with the page's title, its description and its picture:

![Julia](https://julialang.org)

Hold ⌘ and click the card to open the page in your browser. A click with no key held selects the card. To change the address, hold ⌥ and click the card: the line shows as it's written. Ladder gets each page once and keeps what the card shows, so the card is there the next time with no network.

An address that ends as a picture's does, like `![Julia](https://julialang.org/logo.png)`, shows the picture. So does an address that turns out to be a picture when Ladder gets it. A web address by itself, like https://julialang.org, is text.

## Pages from a web server

Ladder shows a page of Markdown that a web server sends, as a browser shows a page of HTML. Press ⌘L, type or paste the page's address, like `example.com/notes.md`, and press Return. A site's name by itself, like `x.com`, is enough for its first page. Ladder looks for a file of that name in the page's folder first, and goes to the site only when there's none. ⌘L is the key of the command Navigate. You can also type the address straight after ⌘⇧P, where Navigate is first in the list while you type an address, or after ⌘O. Ladder tells the server that it wants Markdown. So a server that keeps each page as both Markdown and HTML sends Ladder the Markdown, from the same address that gives a browser the HTML.

Navigate goes to a file or a folder of your Mac too. Type its path, like `~/Desktop` or `/Users`, and the window shows it, as a link to it does. A path that doesn't start with `/` or `~` is from the folder of the page that shows.

A server that has no Markdown sends HTML, and Ladder shows the page that the HTML makes, with its own engine, as it shows an HTML file. Its scripts run, and you scroll it, click it and type in it. Press ⌘E to see its HTML, and ⌘E again for the page. The top bar takes the page's colour, as a browser's bar does, so the two are one piece: the colour that the page names for its bar, or else the colour along the top of what shows. On a dark page the bar's buttons are light.

Ladder keeps each page that it gets in your browser folder, `~/web`, at its place on its site. So `example.com/notes/plans.md` is the file `~/web/example.com/notes/plans.md`, and the page of the folder `example.com/notes/` is `notes/index.md` there. Each picture of the page goes there too, and each file that a `view` block of the page shows. Being in the browser folder is what makes a file act as a page of the web, so a file of it that you open from the sidebar or the Finder acts the same.

The top bar shows the path from the site's name, like `example.com › notes › plans.md`. The page's links and pictures are from its address. Click a link, and Ladder asks the server for it. Markdown and HTML show in the window, and anything else, like a PDF file, opens in your browser. When the server has no such page, a toast says so, and the window keeps its page. ⌘⌥← goes back to the page before.

Somebody else wrote the page, so its code runs in a sandbox. Its sums, sheets, charts and live blocks work as they do on a page of your Mac, but the sandbox checks each thing that the code does first. Some things could harm your Mac: changing a file, reading a file outside the site's own folder of `~/web`, starting a program, or loading a package that isn't on your Mac. The sandbox stops them, and the block says why. Then Ladder asks you whether the site may do that. Ladder keeps a yes for the site, and the page's code runs again. A no lasts until Ladder quits. A block that Ladder itself would read a file of your Mac for, or ask a server for, like `load` or `view`, shows as its code.

The shield at the right of the top bar says whether you trust the page's site. While the shield has a lock, the site's code runs in the sandbox. Click the shield to trust the site. Its code then runs with no sandbox, as your own does, and a `view` block shows the file that it names beside the page on the site. Click the shield again to put the site back in the sandbox. The commands Trust Site and Stop Trusting Site do the same. An email never runs its code. A link or a picture of a page from a server never shows a file of your Mac. The scripts of a page of HTML run, as a browser runs them, and they get no file of your Mac either.

A folder on the server can change how the pages in it show, with a page called `.ladder`, as a folder on your Mac can. Ladder asks for the `.ladder` page of each folder that a page is in. Its code adds to Ladder's own, which the sandbox can't check, so it runs only for a site that you trust. When the code runs, a blog's pages look on the web as they look on your Mac. The page of a folder of the blog lists what the folder holds, as it does on your Mac, in place of the table that the server sends. The server doesn't say how big each file is, so that list has no column of sizes.

You can change the page. Click where you want the caret, and type. A click on a link still opens it. ⌘S writes your changes to the page's file in the browser folder, and never to the server.

When you go to a page that the browser folder has already, the file shows at once, and Ladder asks the server for the page. If you haven't changed the file, what the server sends takes its place. If you have, your changes stay, and Ladder asks you whether to show what the site has now, when it has something new. The command Reload Page asks the server again, and asks you first if you changed the page.

The browser folder has a globe for its icon. Open it, and its page is a desktop of your favourite sites, on your Mac's wallpaper, in place of its folders and files. To add a site, click the star in the top bar of one of its pages. The star fills in, and a click on it again takes the site off. Add Site To Favourites and Remove Site From Favourites do the same from ⌘⇧P. Each site has the icon that it gives a phone's home screen, or its small icon on a white tile, with its name under it. Click an icon twice to go to its site. Drag the icons where you want them, as on any desktop. Right-click a site to copy its address or take it off. Ladder keeps the sites as links in `Favourites.md`, at the top of the browser folder. Right-click the wallpaper and choose Edit Favourites to change their names there.

In a page of your own, a click on a link to an address that ends in `.md` shows that page in Ladder. Any other web address opens in your browser.

A folder of your Mac can hold a link to a site, beside its files. It's a symbolic link whose target is the site's address. To make one, right-click where no row is on the folder's page and choose New Symlink. A row with a field shows under the rows. Type the site's address, like julialang.org, and press Return. The link takes the site's name, like julialang.org, and its name is selected, so type the name it should have and press Return again. New Symlink also makes a link to a file or a folder: type its path, like ~/Documents. A path that doesn't start with / or ~ is from the folder. Esc makes no link. The Finder can't open a link to a site, but Ladder can. The sidebar lists it with a globe for its icon, and a folder's table calls its kind Web link. On a desktop it has the site's own icon. ⌘O finds it by its name, with the folder's pages. Click it, and the site shows in the window, as a favourite site does. A link to it in a page does the same. What isn't a page of Markdown or HTML, like a PDF, opens in your browser.

### A site with a viewer of its own

A site can show in Ladder its own way, as a folder of films shows as posters. Its folder in the browser folder, like `~/web/x.com`, gets a kind, as any folder can: from code on the startup page, or from a `.ladder` page that you put in the folder. The kind then shows each address of the site, wherever the address comes from: a link, a link card, Navigate, or a favourite site. A site with no such kind shows as before. A kind can leave links to your browser. Then a link or a link card opens the site there, and Navigate and a favourite site still show it in Ladder.

X.lad is such a viewer, for x.com. It shows your timeline, a post with its replies, and a person's page, and it likes, reposts and replies. A link to x.com in one of your pages opens in your browser. To add it, run Install Extension and choose X.lad: see [Extensions](#extensions).

Some sites give their pages only to a browser that's signed in. A viewer for one opens the site's real page in WebKit, in a window that's never on the screen, and reads what the site sends that page. You sign in once, in a window of the site's own sign-in page, and WebKit keeps the sign-in in a store that only that viewer uses. Ladder's `hiddenpage.jl` has the functions, and "a site with a viewer of its own" in `remote_page.jl` says how to write a kind.

## Views of other files

A code block in the language `view` shows another file in your page, as the file is. Write the file's name in it, like `plan.pdf` for a file beside your page, or its path, like `~/Desktop/notes.md`. The name of a folder works too, and so does the address of a page of the web.

```view
plan.pdf
```

What shows depends on the kind of file:

- An HTML file and a page of the web show their page, and you use it where it is: see the next part.
- A Markdown page shows as it reads.
- A picture, a model, a sound, a video, a PDF file, a CSV file, a zip and a file of text show as they do under a path.
- A SolidCraft design shows alone, without its editor: see [SolidCraft designs](#solidcraft-designs).
- A terminal's file shows its last lines: see [Terminals](#terminals).
- A folder shows its files and folders. Click one to go to it.
- A Julia file shows its code. A `result` block shows what the code comes to: see [What code comes to](#what-code-comes-to).
- A file that an extension shows at a level above its text, like a circuit board of TSCircuit.lad, shows as a block with the same lines would show in your page. You can change a block into a view of a file, or back, and nothing is lost. A change that you make in the view goes into the file.

While the mouse is over the block, two buttons show beside its top right corner. The first makes what the block shows fill the window: a page, a model, a video, a picture or a PDF file. Your page is still the file that's open, and Esc puts it back. A view that would show no more that way, like a table or a folder, doesn't have this button. The second button goes to the file. The window shows the file, as it does when you click a link to it, and ⌘⌥← comes back to your page.

A file that an extension shows in its own way can have levels of its own. A toolpath of GCode.lad, for example, has its G-code a level down. The ladder beside the block then goes up and down those levels. A click on it writes a line like `level: g-code` under the file's name. So the page opens at that level again, and two blocks can show one file at two levels. Such a file can have buttons of its own too, like the Post button of a CamCraft job. They show under the block's two buttons.

A line like `aspect: 16:9` under the file's name sets the shape of a page, a model, a SolidCraft design or a video: its width to its height. The view is as wide as your page's text, so it keeps that shape at any width of the window. `aspect: 2` is the same as `aspect: 2:1`. Without the line, a page of the web is as tall as what it shows, up to a limit, and a model or a design is 260 pixels tall.

```view
costs.csv
```

## Pages of the web

A `view` block shows a page of the web too. Write the page's address in it, like `https://julialang.org`, or the name of an HTML file beside your page. Ladder draws the page itself and runs its scripts. You use the page where it is: click its links and buttons, drag in it, and type in its fields. Esc gives the keyboard back to your page. The wheel scrolls your page past it. Scroll with ⌘ held to scroll the web page. A pinch goes to the web page too, so a map or a model in it can zoom.

When a link takes the block to another page, the block's line changes to that page's address. ⌘Z takes it back, and the page with it. The button beside the block's top right corner goes to the page that shows. A page of Markdown or of HTML on a web server shows in the window, and anything else opens in your browser. An HTML file shows its page in the window.

A site that has a dark look shows it when your Mac is in dark mode, as it does in a browser. With the Mac's appearance on Auto, that's at night. A page in a `view` block is dark on the Night theme, so that it matches the page that it's in.

A block that starts with a tag holds the page itself, like this one:

```view
<body style="margin:16px; font:15px/22px system-ui">
<h3 style="margin:0 0 8px">A page that's written here</h3>
<p style="margin:0 0 10px">Click the field, type your name, and press the button.</p>
<input id="name" placeholder="Your name" style="font-size:14px; width:180px">
<button id="hello" style="font-size:14px">Say hello</button>
<p id="out" style="margin:10px 0 0; color:#2a78d6"></p>
<p style="margin:10px 0 0"><a href="https://julialang.org">Go to julialang.org</a></p>
<script>
  document.getElementById('hello').addEventListener('click', () => {
    document.getElementById('out').textContent = 'Hello, ' + (document.getElementById('name').value || 'you') + '.'
  })
</script>
</body>
```

The scripts of the page can read the document's sums. `ladder.sums` has the value of each sum in a line of text that gives a name, as a number in SI units: metres, kilograms, seconds and watts. A percentage is a share, so 98% is 0.98, and money is a number of its currency. `ladder.shown` has the text that the document shows for each sum. The page hears the event `sums` each time they change, so it draws again while you drag a number. This block follows the wall in "Sums in a line of text":

```view
<body style="margin:16px; font:15px/22px system-ui">
<p id="wall" style="margin:0">The wall's sums haven't come yet.</p>
<script>
  addEventListener('sums', () => {
    const area = ladder.sums.wall_area
    document.getElementById('wall').textContent = 'The wall is ' + ladder.shown.wall_area + '. That is ' + Math.round(area / 0.09) + ' tiles of 30 cm by 30 cm.'
  })
</script>
</body>
```

A block in the language `web` is a `view` block too: `web` is the name that it had before.

## What code comes to

A `result` block shows what Julia code comes to. Write the code in the block, or the name of a Julia file beside your page:

```result
wall.jl
aspect: 5:2
```

The code gets the names that your page's sums give, with their units. This block runs [wall.jl](wall.jl), about 60 lines of code. It ends by calling `wall(l, h)`, where `l` is 16m and `h` is 2.4m, from the wall in "Sums in a line of text". The block shows what the last line comes to. Here that's the bytes of a .glb file, so the block shows a 3D model. A node draws itself, and any other value shows as text. The blue post beside the wall is as tall as a person.

Ladder runs the code again each time the sums change. So the model follows a number while you drag it, and it stays turned as you left it. It runs again when you save the file, and when you run your page's code with ⌘Return. While you drag, Ladder doesn't make the file's functions again, so Julia doesn't compile them again. A slow file doesn't hold the window up: the block shows what the code came to last until the new value comes.

The code waits for the parts of the page over it that give the names that it uses. A board that a `view` block shows gives its name when its compiler is done, and a SolidCraft design gives its mass when it's measured. Until then the block says what it waits for, like "Waiting for led_bar…". So a page that opens never shows an error only because a board isn't ready yet. When the code gives a name, like `bom = bom_cost(led_bar.bom)`, each sum under the block that uses that name waits for the block too.

A block can hold the code itself. That code runs with your page's code, so it can use the names that your `julia` blocks make too:

```result
l * h
```

The lines of such a block are Julia code, as the lines of a `julia` block are. Put the caret in them, or click Code on the ladder beside the block. ⌘Return then runs the piece of code that the caret is in, and a box after it shows what it comes to.

The first button beside a model makes it fill the window, where any scroll brings it nearer. A block that names a file has a second button, which goes to the file. A line like `aspect: 5:2` sets the shape of the model, as it does in a `view` block.

The page [space-data-centres.md](space-data-centres.md) shows its satellite this way too, from the file `satellite.jl` beside it, with the Sun and the Earth round it.

Code that comes to a `World` shows a whole 3D scene, with a sun that casts shadows and a sky. `World("town.glb")` reads a model, or the code can make the scene's parts itself. Drag to turn round the point under the mouse, and hold ⇧ or use the middle button to move across. Pinch, or scroll with ⌘ held, to go nearer. Click the scene, and W, A, S, D and the arrow keys fly through it. Two clicks take you back to where you started. When parts of the scene move, a second button beside it stops them and starts them again.

Code in a `result` block can give the page names too, like `site = town()`. A sum that uses such a name runs again each time the code runs.

Code that comes to a table shows it as a CSV file shows when you open it. A table is any value that Tables.jl knows, like a DataFrame, a list of named tuples or a named tuple of columns:

```result
[(item = "Paint", litres = 4, each = 12.5, stocked = true),
 (item = "Primer", litres = 2, each = 9.75, stocked = false),
 (item = "Brushes", litres = missing, each = 6.0, stocked = true)]
```

It has the same search field, headings, row numbers, row of totals and cells to select as a CSV file's table. Click a heading to sort the rows or to show only some of them. Click a cell, and the arrow keys move it, ⌘C copies the cells, and Esc gives the keys back to the page. The table only shows what the code gives, so you can't type in it. Each column has the kind of its values' type, so a column of strings is text even when they're digits. A cell shows its value as Julia has it: `true` and `false` are tick boxes, a colour is a swatch, and `missing` is a faint word. The page shows the first 30 rows, and a click on the line under the table shows the rest. The totals count every row that the search and the headings keep, and not only the first 30.

## A video that code makes

Code can make a video. A `result` block that comes to a Video shows a player, and Ladder draws each frame as the video plays, so you never wait for a render. Give `Video` a width, a height and a length, and a function that gives what shows at a time:

```sheet
Waves = 2
```

```result
v = Video((960px, 540px), axes=1s, wave=4s, rest=1s) do at
  x = at.wave * 2π * waves
  Column(child_gap=16px,
    Maths(raw"y = \sin x", size=40px, show=at.axes),
    Plane(x=(-0.5, 2π * waves + 0.5), y=(-1.4, 1.4), width=840px, height=380px,
      Axes(draw=at.axes),
      Graph(sin, to=x, colour=:blue),
      Dot((x, sin(x)), show=at.axes)))
end
[v[0px:end/2,:] v[end/2:end,:]] # chops the video in half and stiches it back together
```

Change `Waves` in the sheet, and the video changes at once. The code gets each row of your sheets by the name that Julia knows it by, so `Waves` is `waves`.

- **Steps.** `axes=1s, wave=4s, rest=1s` names the steps of the video and says how long each is. Each step starts when the one before it ends. In the function, `at.wave` goes from 0 to 1 during its step, and `at.time` is the time. `wave=early(4s, 0.5s)` starts a step half a second early. A video with no steps takes a length, as in `Video((960px, 540px, 6s)) do t`, and its function gets the time.
- **Parts.** The function gives any part that a `ui` block can show, like a Row, a Column or a Text. `Plane` is a part with numbers across and up. It draws `Axes`, `Grid`, `Graph`, `Curve`, `Area`, `Bars`, `Line`, `Arrow`, `Dot`, `Circle`, `Polygon` and `Label` by those numbers. `Maths` sets a formula from TeX. Most parts take `draw` or `show` from 0 to 1, which a step gives. A colour is a name like `:blue`, `:yellow` or `:red`, or any colour.
- **Indexes.** A video is a block of width, height and time. `size(v)` is `(960px, 540px, 6s)`. `v[1.2s]` is the frame 1.2 seconds in, and a block that comes to a frame shows a picture. `v[1s:5s]` is a video 4 seconds long, `v[end-1s:end]` is its last second and `v[0px:480px, :]` is its left half. `v[1.2s][10px, 20px]` is the colour at a point, and `v[1.2s][:, 20px]` is the colours across the frame, 20px down from its top.
- **Joins.** `[a b]` puts two videos side by side, `[a; b]` puts one over the other and `[a;;; b]` plays one after the other. `reverse(v)` plays a video backwards and `repeat(v, 3)` plays it three times.
- **Files.** `write("wave.mp4", v)` writes the video to a file, and `write("still.png", v[1.2s])` writes a frame. A video is written at 30 frames a second unless you say `fps=60`. It needs ffmpeg: `brew install ffmpeg`.

## SolidCraft designs

A SolidCraft design is a file whose name ends in `.sc`. Ladder shows it in two ways. A `view` block shows the design alone, and the file's own page is an editor that's laid out as SolidCraft's window is. Ladder doesn't make a design's steps itself. It uses the program that's inside SolidCraft.app, so both ways need SolidCraft on your Mac.

```view
bracket.sc
aspect: 16:9
```

This block shows the design in the file `bracket.sc`, which is beside this page. Here the design is only shown, and nothing that you do changes the file:

- Drag to turn the design. Drag with ⇧ held, or with the middle button, to move it. Drag with ⇧ and the middle button to turn it.
- Pinch, or scroll with ⌘ held, to bring it nearer.
- On a trackpad, hold ⌥ and move two fingers to move it.
- Click twice to see all of it again.

A design takes numbers from your page too. The two holes in the bracket's base are !`hole = 6mm` across. Drag that number, and the holes in the view follow it. The design has a parameter called `hole`, and each parameter of a design takes the value of the sum, or of the row of a sheet, that has its name on the page. A number with no unit is in SI units, so it's metres for a length and radians for an angle. The file keeps its own numbers. When SolidCraft can't make a step with the page's numbers, the view says which step.

To change the design, move the mouse over the block and click the second button beside its top right corner. The window goes to the file, where the design has its editor, and ⌘⌥← comes back to this page. When you save a change there, this block shows the changed design.

In the editor, the design fills the window. A toolbar is at the top, a browser is at the left, and the history of the design's steps is along the bottom. The toolbar goes up to the window's top, in the place of the top bar, and has the file's name in its middle, which opens into its path as the top bar's name does. Drag the room round the name to move the window.

- **The view.** The mouse works as it does in Fusion 360. Drag with the middle button to move the design, and hold ⇧ too to turn it. Roll the wheel, or pinch, to bring it nearer, towards the mouse. Hold ⇧ and roll the wheel to turn it. Hold ⇧ and click the middle button on the design, and a turn goes round that point until you click the middle button twice. Two clicks of the middle button show all of the design. On a trackpad, two fingers bring the design nearer, as the wheel does, and turn it with ⇧ held. Hold ⌥ and move two fingers to move the design. A drag with the left button still turns the design, and with ⇧ held moves it. The three balls at the top right show the design's axes. Click one to look along that axis.
- **Selecting.** The mouse lights the face or the edge that it's over. Click to select it, and hold ⇧ to select one more.
- **Commands.** The toolbar has SolidCraft's commands, like Extrude, Fillet and Hole. A command opens a form at the right. You type its lengths there, and click the faces, the edges or the regions of a sketch that it takes. When the form has what the command needs, the design shows what the command would make. What it adds is in the accent colour. What it takes away is red, inside a body that shows faintly. Ladder works this out itself, so it changes as you type. It's the piece alone, not yet joined to the body or cut out of it. For a command that Ladder can't work out, SolidCraft's program tries the command, and the design shows the result in a tint a moment later. OK runs the command. The letters E, F and H start Extrude, Fillet and Hole.
- **Lengths are Julia code.** A length, an angle or a count is Julia code, like `4.5cm + 2mm*1.5`, in the colours of a code block. Units like mm, cm, inch, deg and ° are there, and so is each parameter of the design by its name, like `d1`. Press ⌘Return in a field to see what its code comes to, under the field. Select part of the code first to run only that part. When SolidCraft reads the code as Julia does, the file keeps the code, and the step follows the parameters that it names. When SolidCraft reads it in another way, the file gets the number, and the parameter's comment keeps the code. The field then shows the code again.
- **Parameters.** The Parameters button shows the design's parameters in a sheet, the same as a `sheet` block. Each row has a parameter's name, its code, and what that comes to. Your own parameters come first, then the lengths of the steps, like `d1`. A row can use any parameter, even one under it. When the caret leaves a row, the design takes what you typed in it. Type a new name to rename a parameter: the code that used the old name follows. To add a parameter, press Return at the end of a row, and type its name and code. To delete one, take its row away. As in a page's sheet, ⌘Return in a row's code shows what the code comes to in a box beside it. Select part of the code first to run only that part. Escape takes the box away.
- **Sketches.** Two clicks on a sketch, in the browser or in the history, open it. The toolbar then has the sketch's tools. The letters L, R, C and D start a line, a rectangle, a circle and a dimension. A tool takes clicks in the sketch, and goes to a point that's near. With no tool, drag a point or a curve to move it as far as its constraints allow. Two clicks on a dimension change its length. Finish Sketch, in the panel at the right, closes the sketch.
- **The browser.** It lists the origin, the bodies, the sketches and the construction planes. The eye at the end of a line shows or hides what the line names.
- **The history.** Each step of the design is there, in order. Two clicks on a step open its form, so that you can change its lengths.
- **Colours.** A body shows the colour that it has in SolidCraft: its own, or the colour of its material.
- **Saving.** ⌘Z takes back the last change, and ⇧⌘Z does it again. ⌘S writes the file. Until then, a change isn't in the file. So a window asks before it closes with changes that aren't saved.
- **The drawing.** The file holds the design's drawing too. The ladder at the right end of the toolbar has two tags for the file: 3D, which shows the design, and 2D, which shows its drawing in the same editor. ⌘⌥E goes from one to the other. A change to the design shows in the drawing at once. See *Changing a drawing* below.

### Shop drawings

A `shopdrawing` block shows a design's 2D drawing: the sheet that a workshop gets, with the views of the part, their dimensions, the border and the title block. The block's first line names the design, as a `view` block's does:

```shopdrawing
bracket.sc
```

SolidCraft draws the sheet from the design as it is now, and Ladder draws the sheet's lines in the colour of the page's text. So the drawing follows the design. Drag the number of the holes above, and the dimensions on the sheet say what the holes then measure. When you save a change to the design, the sheet is drawn again.

Lines under the name choose what shows. `view:` shows only the views that it names, with their dimensions and without the border, so they're bigger in the page:

```shopdrawing
bracket.sc
view: Front, Above Front
```

- `sheet: 2`, or `sheet: Sheet 2`, shows another sheet than the first.
- `view: Front` shows one view. A view's name is what SolidCraft calls it in the drawing.
- `drawing: Welds` chooses one of a design's drawings by its name, when the design has more than one.

Move the mouse over the block for the buttons beside its top right corner. The first makes the sheet fill the window. There, pinch or scroll with ⌘ held to make it bigger, and drag to move it. The lines stay sharp at any size. The second button goes to the design's file, at the same sheet of its drawing, where you can change it. There, the tag 3D in the ladder at the top right shows the design, and 2D shows the drawing again.

A design with no drawing shows SolidCraft's standard views of it on an A3 sheet in the block: front, top, right and one from a corner. Nothing is written in the file for that.

### Changing a drawing

The tag 2D of a design's file shows its drawing in an editor that does what SolidCraft's Drawing workspace does. Its toolbar has four tabs:

- **Layout.** Base, projected, section, detail, broken, auxiliary and flat pattern views. Move or copy views to another sheet, and put a picture on a sheet.
- **Annotate.** Dimensions, the design's own dimensions, hole callouts, GD&T frames and datums, notes, notes with a leader line, centre marks, centre lines and symbols.
- **Parts & Tables.** A parts list and a revision table.
- **Review.** Update and check the drawing, add and issue revisions, and put revision tags on a sheet. Export a PDF, SVG, PNG or DXF file, or print. Add sheets, apply a template, and change the drawing's settings.

A tool's form opens at the right and says what to click next. In the drawing:

- A click selects a thing, and a drag moves it. ⇧ keeps a drag straight. The arrow keys move what's selected 1 mm, or 10 mm with ⇧.
- Two clicks on a thing open its settings, and the right button gives its menu. Delete takes away what's selected.
- The browser at the left lists the sheets and what's on them. The bar at the bottom chooses the sheet and its size.
- B, P, D and N start the Base View, Projected, Dimension and Note tools. Esc ends a tool.

⌘Z takes back a change. ⌘S writes the drawing in the design's file, with the design.

### Pictures of a design

A `render` block shows a design as a photograph of the real part would. Ladder renders it on the Mac's graphics card, with soft studio lights, reflections in metal and paint, edges that catch the light, and a shadow on the page under it. The block's first line names the design:

```render
bracket.sc
```

A line `bodies:` shows only the bodies that it names, together in one picture. These are the laser and its mount, from the satellite in `satellite.sc`:

```render
satellite.sc
bodies: Laser*, Deck
view: -50°, 30°
aspect: 16:9
```

- `bodies: Housing, Clip (2)` names the bodies, between commas. A body's name is what SolidCraft calls it in the design's list of bodies, in any capitals. Without the line, the picture has every body that the design shows.
- `Laser*` is every body whose name starts with Laser. A `*` stands for any letters.
- A name with a comma in it goes in double quotes, like `"Strap, top 1"`, or on a line `body:` of its own, which holds one whole name.
- `view: -50°, 30°` says where the camera is. The first angle goes round the part from its front, and the second goes up from level.
- `aspect: 16:9` gives the picture another shape. Without the line, it's 3:2.

Drag the picture to turn the part. While you drag, the picture follows the camera at the window's full speed, and it's a little grainy. When you let go, the block gets a line `view:` that says where the camera is, and Ladder renders the whole picture from there. Click twice to put the camera back where it starts.

Hold ⌘ and scroll, or pinch, to zoom in on the place under the mouse. When you stop, the block gets a line like `zoom: 250% at 12%, -30%`, and Ladder renders the whole picture from there. The two numbers after "at" say where the middle of the picture is, across and up. Clicking twice takes the zoom out too.

The button with a video camera, beside the block's top right corner, turns motion mode on. The picture then goes on following the camera when you let go, so you can turn the part again and again with no wait. While the camera stands still, the picture gets clean. Click the button again to turn motion mode off: the block gets its line `view:`, and Ladder renders the whole picture.

You can't change the design in the picture. The second button beside the block's top right corner goes to the design's file, where you can. When you save a change there, Ladder renders the picture again. The picture takes the page's numbers too, as a `view` block does: drag the size of the holes above, and the bracket's holes follow. The first button shows the picture in the whole window.

Ladder keeps each picture, so a page shows it at once the next time. A new picture takes a second or two, and a design with glass in it takes a few seconds. A body that SolidCraft shows see-through is glass in the picture: the less solid it is, the clearer. This needs SolidCraft.

### A design that a program makes

A `solidcraft` block is a design, and the program that makes it is the level of the block under the design. The program is TypeScript, and each of SolidCraft's commands is a function in it. The page shows the design, which you turn as you turn a design in a `view` block. To see and change the program, put the caret in the block, or click Program on the ladder beside it. Click Design on the ladder to see the design again.

```solidcraft
const T = 6, d = 5;
solid.box({length: plate_long, width: 50, height: T, name: "Plate"});
for (let i = 0; i < plate_holes; i++) {
  const x = plate_long * (i + 1) / (plate_holes + 1);
  solid.hole({position: [x, 25, T], diameter: d, name: `Hole${i + 1}`});
}
```

The plate is !`plate_long = 120mm` long, with !`plate_holes = 4` holes along it. Drag either number, and the design follows it. The program can use the names of the page's sums and sheets. A length comes to it in millimetres, an angle in degrees, and any other number as it is.

- Each command takes one object, like `solid.box({length: 80, width: 50, height: 6})`. A second object checks the design after that step, like `{expect: {bodies: 1, volume_mm3: 24000}}`. `check(ok, "what")` checks a number of your own.
- When the program goes wrong, the last design stays. A red toast says which line of the program went wrong, and why. It goes when the program works again.
- Hold the mouse over the design, and two buttons show beside its top right corner. The first shows the design in the whole window. The second writes it to a file. Give a name that ends in `.sc` for a design that you can open in the editor, or in `.step`, `.stl` or `.glb`.
- A comment like `// aspect: 16:9` gives the design another shape in the page.

An agent uses programs like this too. In a design's editor, or with a design in a `view` block, the agent makes many steps with one program. In the editor, ⌘Z takes back all of the program at once. This needs SolidCraft 0.67 or later.

### STEP and IGES files

CAD programs send each other solid shapes in STEP and IGES files. Their names end in `.step`, `.stp`, `.igs` or `.iges`. Ladder shows one as a 3D model that you can turn, as it does an STL file. Open [bracket.step](bracket.step) to see one. SolidCraft reads the file, so this needs SolidCraft on your Mac too.

The first time, the page says how long SolidCraft has taken. A small part takes a few seconds, and a big assembly can take two minutes. Ladder keeps the model, so the file shows at once after that, until it changes. The sizes under the model are in metres. Press ⌘E to see the file's text.

## Video projects

A video project is a folder of clips and music, with a file called `project.cut` that says how they make the video. The folder's `.ladder` file gives it the kind Video. A `view` block shows the video in your page, and the folder itself opens in a video editor.

```view
marketing-demo
aspect: 16:9
```

This block shows the video project in the folder `marketing-demo`, beside this page. Click it, or press Space, to play it here. The first button beside its top right corner makes it fill the window. The second opens the folder in the video editor, and ⌘⌥← comes back to this page.

In the editor:

- **Media.** The sidebar lists the project's clips and music, each with its length and how many times the video uses it. Drag one onto the timeline. Click one to select each place where the video uses it.
- **The timeline.** Drag a clip to move it. It snaps to the clips round it, unless you hold ⌘. Drag an end of a clip to trim it. With ⌥ held, the clips after it move to close the gap. With ⌥ and ⇧ held, a drag shows another part of the clip's file in the same place. S splits the clips at the playhead. ⌫ deletes what's selected, and ⇧⌫ deletes it and closes the gap. M adds a marker.
- **Playing.** Space plays and stops. J, K and L play backwards, stop and play forwards. ← and → go a frame, or a second with ⇧ held. I and O set where a loop starts and stops.
- **The Inspector.** The Inspector button in the top bar shows a card at the right of the video. With nothing selected, it has the video's size and background. With a clip selected, it has its times, its fades, its sound, its colours, its words and its captions.
- **What's said.** Right-click a clip and choose Transcribe, and macOS writes down what's said in it. Show Transcript, in the same menu, lists the phrases with their times. Click a phrase to go to it. Its × cuts the phrase out of the video, and the clips after it move up.
- **Export.** The first button in the top bar exports the video. It makes an MP4, ProRes or WebM file, the sound alone, a picture of the frame, or the captions as an SRT file.
- **Text.** Open `project.cut` and press ⌘E to see it as text. ⌘E again shows the timeline.
- **Agent mode.** An agent can look at the clips, find the silences, make a rough cut, add titles or captions, and export. Each change that it makes is in your ⌘Z too.

To make a video project, press ⌘⇧P and run New Video. To make one of a folder of clips, open a file of the folder, run Show Folder As and choose Video.

## Image projects

A picture file, like a `.png`, `.jpg`, `.heic` or `.webp` file, opens in an image editor. An image project is a folder for a picture of many layers: photos, pasted pictures, shapes, words and masks. Its file `project.art` lists them, and its `.ladder` file gives the folder the kind Image. A `view` block shows the picture in your page, and the folder itself opens in the image editor.

```view
poster
aspect: 16:10
```

This block shows the image project in the folder `poster`, beside this page. The first button beside its top right corner makes it fill the window. The second opens it in the image editor, and ⌘⌥← comes back to this page.

In the editor:

- **Tools.** The tools are down the left side: Select (V), Crop (C), Pen (B), Shapes (S), Text (T), numbered Badges (N), Redact (R) and the Eyedropper (I). Shapes draws an arrow, a box, an oval or a line. The dot under them changes the colour, and [ and ] make a line thinner and thicker. Crop turns and flips the picture too. Redact blurs a part, pixelates it or covers it, and its Detect Text button finds the words in the picture for you.
- **Looking round.** Pinch, or scroll with ⌘ held, to go nearer. Scroll, or drag with Space or the middle button held, to move round. ⌘0 fits the picture to the window, and ⌘1 shows it at its own size.
- **The Inspector.** Press Tab, or click the button with sliders, for the Inspector. It has the picture's histogram, looks like Warm and Noir, and sliders for its light, its colours and its sharpness. Remove BG takes the background away. Beautify puts a screenshot on a backdrop, with round corners and a shadow. OCR finds the words in the picture.
- **Layers.** The pill at the top left lists the layers.
- **Before and after.** Click Compare, and a line that you drag splits the picture into how it was and how it is now. Hold `\` to see how it was.
- **Saving.** ⌘S saves the project. On a picture file, ⌘S writes your changes into the file. When you've added layers, Ladder asks how to save them. It saves a flat picture, or makes an image project in a folder beside the picture. ⌘⇧E saves a copy as a PNG, JPEG, WebP, HEIC or TIFF picture.
- **Text.** Open `project.art` and press ⌘E to see the layers as text. ⌘E again shows the picture.
- **Agent mode.** An agent can look at the layers and the colours, crop the picture, and change its light and its colours. It can add callouts, take a background away, and cover the words that OCR finds. Each change shows at once, and ⌘Z takes it back.

To make an image project, press ⌘⇧P and run New Image. To make one of a folder, open a file of the folder, run Show Folder As and choose Image.

## PDF files

A PDF file opens in an editor of its own, where you fill in its form, mark it up, sign it and change its pages. Open [proposal.pdf](proposal.pdf) to try it. Four tabs at the top of the window choose the tools:

- **Fill.** Click a field of the form and type. Tab and ⇧Tab go from field to field in the order that they're read, and Space ticks a box. On a form with no fields, Type (F) writes where you click. The tick, the cross, the dot and the Date (D) tools put a mark there. Detect Fields finds the blank lines and the boxes of the page that shows. Fill Profile writes your details into the fields that match them: see below.
- **Annotate.** Highlight (H), Underline (U), Strikethrough (K), Text Box (T), Sticky Note (N), Line, Arrow, Rectangle, Oval, Pen (P) and Eraser (E). S takes the rectangle from any tab, and each S after that takes the next shape.
- **Sign.** Signature (G), Stamp, Image and Date. Signatures… draws a signature, types one or takes a picture of one. The profile can keep it for the next form.
- **Edit.** Edit Text changes the PDF's own words where they are. Redact marks the parts to black out. A red button then takes the words and the pictures under the marks out of the file, for good.

Select (V) chooses a mark, to move it or delete it. The Inspector, the button with sliders in the top bar, changes the colour, the line and the comment of the mark that's chosen.

The pill at the top left says which page shows, like Pages 2/5. Click it for a panel of the pages, with tabs for the contents and the notes. Drag a page to another place. Click a page, and hold ⌘ or ⇧ to choose more. The buttons at the foot of the panel turn them, take them out into a new file, or delete them. + Page adds a blank page or another PDF file. A PDF file that you drop on the editor goes in after the page that shows.

The pill at the foot of the window has arrows for the pages, and the zoom. Its switch shows the pages as one long scroll, one at a time, or two side by side. ← and → turn the pages. ⌘+ and ⌘- zoom, ⌘0 fits the page's width to the window, and ⌘1 shows its real size. ⌘F finds words, and ⌘G goes to the next place that has them.

Export, in the top bar, saves a copy with the form's fields made part of the page, and saves each page as a PNG picture. It also finds the words of a scan with OCR, so you can search and copy them. It makes the file smaller, and sets or takes away a password. ⌘S saves the file, and ⌘Z takes back a change. ⌘E shows the form's fields and the words of each page as text. A change to a field there goes into the PDF when ⌘E goes back up, or when you save.

The editor takes your details from the page [PDF profile](settings/pdf-profile.md): your name, email, address and the like. Type them there once. Then click Fill Profile, or run Fill PDF Form from Profile. Ladder writes your details into the empty fields that match them.

Under a path, in a `view` block and in a gallery, a PDF file shows its pages as they are. There, ← and → turn them.

## Takeoffs

A code block in the language `takeoff` shows a plan that you measure from: a page of a PDF file, or a picture. Drop the file on the block, or click the block to choose it. This one has the plan of a small house, with its power points and lights counted, a run of cable measured and the kitchen floor measured.

```takeoff
plan: plan.pdf
page: 1
scale: 1:100

count | Double power point
  164.2,483.5 164.2,268.1 308.7,449.5 235.0,242.6 331.4,494.9 436.3,494.9 382.4,364.5 331.4,245.4 436.3,245.4 459.0,494.9
  586.5,426.9 586.5,353.1 461.8,324.8 529.8,245.4 586.5,245.4
count | Ceiling light
  235.0,415.5 382.4,475.0 382.4,324.8 521.3,469.4 481.7,307.8 558.2,307.8
length | Cable to the kitchen
  161.3,500.6 314.4,500.6 314.4,398.5 382.4,398.5
area | Kitchen floor tiles
  322.9,503.4 444.8,503.4 444.8,356.0 322.9,356.0
```

The buttons at the top left are the tools. With the arrow, click a mark or a line to select it, drag a corner to move it, and press Delete to take it away. The next three tools count, measure a length and measure an area for the measure that's chosen in the list. A count takes a mark for each click. A length and an area take a corner for each click. A Done button shows beside the last corner: click it, or press Return, to end the line or the outline. The ruler sets the scale from a length that you know: click its two ends and type how long it is.

On a PDF plan, a corner snaps to the plan's lines: to the end of a line, to the place where two lines cross, or to the nearest point of a line. A small mark shows where the corner will go. It snaps to the corners of what's already measured too. The magnet turns snapping off, and so does ⌘ while you hold it. A plan that's a picture or a scan has no lines to snap to.

The tool after the area tool cuts a shape out of an area, like a window out of a wall. Draw the outline of the shape over the area. The area's amount is then without the part of the cut-out that's inside it. A cut-out shows as dashes. Select it, move its corners or take it away like any outline. In the block's lines, it's a line that starts with `cut` under the outline that it's cut from.

Turn the mouse wheel, or pinch on the trackpad, to make the plan bigger or smaller round the mouse. Two fingers on the trackpad move the plan, and with ⌘ held they make it bigger or smaller. In the page, the wheel and two fingers scroll the page until you click the plan. A plan that's bigger than its view moves when you drag it. While the mouse is over the block, buttons show beside its top right corner. The one with four arrows makes the block fill the window, and Esc puts it back in the page. The one under it lets the block be wider than the text. Under them is the block's ladder: Text shows the block's lines, and Takeoff shows the plan again. While it fills the window, ⌘E shows the lines of the block as text, and ⌘E again shows the plan again.

Under the plan is the table of measures. **Add a measure** starts a new one and asks what it measures: type a few words that describe it, like "Double power point". Its item is defined later, in the program that keeps your catalogue. Click a measure to choose it and the tool that draws for it. Click the words of the measure that's chosen to change them. A new measure is what the tool you choose makes it: a count, a length or an area. Click the unit after an amount to choose another, like millimetres or feet. The price and the quote's line are in that unit too.

The headings of the table sort and search it. Click **Amount** or **Cost** to sort from low to high, again for high to low, and once more for the order that the block is written in. Click **Item** for a menu with two orders and a field that searches the column. Return keeps the search, and Esc puts back the one before.

A takeoff gets a catalogue from an extension. The Centient.lad extension gives it [Centient](https://centient.com.au)'s, on a Mac that has Centient: tick Centient under Extensions on your startup page. With no catalogue, a takeoff only measures: it has no prices, no customer and no quote.

With a catalogue, a second button shows under the table. **Add from catalogue** starts a measure for a specific item of the catalogue. Search for the item and choose it. The table then shows the item's name, the catalogue that it's from, its price and what the measure costs. The search looks in your own items first. Press ⌥ in the empty field, or click the foot of the list, for the suppliers whose catalogues Centient holds. Choose one, and the search goes on in its catalogue. The item's unit chooses the tool: a length for an item sold by the metre, an area for one sold by the square metre, and a count for the rest. Click the item of the measure that's chosen to choose another. The columns for the price and the cost show only while a measure has an item.

With a catalogue, choose the customer at the bottom left, and **Make quote in Centient** makes a quote there with a line for each measure. A measure with an item is priced from the catalogue. A measure with only words is a line of those words, which you match to an item and price in Centient. Centient doesn't have to be open.

Every change goes into the block's lines, so the file holds the whole takeoff. To see the lines, hold ⌥ and click the block.

## Schedules

A code block in the language `schedule` plans the page's to-do items. Each item is a task, and the block shows each task as a bar on a line of days. Drag the end of a bar to say how long the task takes, and drag from the circle after a bar to the task that waits for it. On a page with a schedule, the mouse over a to-do item shows the task's days at the end of its line. The page [schedule.md](schedule.md) has one to try.

## Charts

A code block in the language `chart` draws the numbers of a table. It draws the table, the spreadsheet or the sheet that's nearest above it.

| Month | Sales | Costs |
|---|---|---|
| July | $4,200 | $2,900 |
| August | $5,100 | $3,100 |
| September | $4,800 | $3,600 |
| October | $6,300 | $3,900 |

```chart
title: Sales and costs
```

The first button at its top makes it bars, lines, a pie, a doughnut, a heatmap, a ridgeline, a violin chart, a box plot, a waffle, a slope chart, a treemap, a sunburst or sparklines. The button after the table's name ticks the columns that it draws. Change a number in the table, and the chart changes with it. Move the mouse over a bar to see its number. The buttons show while the mouse is on the chart, and at other times the title has the whole bar.

A line in the block can say more. `show: Sales` draws only that column. `by: Month` names the column whose words go under the bars. `from: Spreadsheets` draws the first table under that heading. A chart can hold its own rows too, with a `|` between the cells. To see the block's lines, hold ⌥ and click the chart.

Bars and lines have a name under them: the heading of the column whose words go under the bars, like Month above. A chart that draws one column has that column's name at the top of its numbers. `x: The month` and `y: Dollars` name the axes in other words, and `x: none` takes a name away. When every column of a table is numbers, the first column goes under the chart, like the years or the sizes along a line.

Each column has a colour of its own, and so has each slice of a pie. To choose another, click the coloured square beside a name over the chart, like the one beside Costs above. A click on the name itself does nothing. A card shows the chart's eight colours, and a picker for any other colour. The list of columns has the colour of each column too, and a click on it opens the same card. Ladder writes the colours in a line of the block, like `colours: Sales = green, Costs = #d9534f`. The chart's own colours have names: blue, orange, teal, yellow, pink, green, purple and red. Reset, at the top of the card, gives the column its first colour again.

The other kinds of chart have colours to choose too:

- A heatmap, a ridgeline, a violin chart and a box plot have one colour. Click the key of its shades to choose it.
- A slope chart draws its rows in grey, and the row that went up the most in colour. Click the name of a row to give it a colour.
- A treemap colours each region and all that's in it. Click the name of a region, or a box that opens nothing.
- A sunburst and a doughnut colour the parts that they show. Click the coloured square of a name beside the rings.

A heatmap shades a square for each number, darker for a bigger one. When the rows of the table are named by days, like 2026-10-05 or 5 Oct 2026, the heatmap is a calendar. It has a square for each day and a column for each week, from Monday at the top to Sunday at the bottom. The rows of one day add up, and the line over the calendar says what all the numbers come to. Days more than a year apart get a calendar for each year. Move the mouse over a square to see its day and its number. This one holds its own rows:

```chart
kind: heatmap
title: Runs

Day | Km
2026-09-07 | 5
2026-09-09 | 8
2026-09-12 | 12
2026-09-14 | 5
2026-09-16 | 6
2026-09-19 | 15
2026-09-21 | 4
2026-09-23 | 8
2026-09-26 | 18
2026-09-28 | 5
2026-10-01 | 7
2026-10-03 | 10
2026-10-05 | 5
2026-10-06 | 3
2026-10-08 | 9
2026-10-10 | 21
2026-10-13 | 6
2026-10-15 | 8
2026-10-17 | 12
2026-10-20 | 5
2026-10-22 | 10
2026-10-24 | 16
2026-10-27 | 6
2026-10-29 | 7
2026-10-31 | 14
```

A heatmap of any other table has a square for each cell of numbers, in its row and its column, with the number in it.

A ridgeline shows how the numbers of each column spread out. Each column has a ridge over a line of its own, and the ridge is taller where more of its numbers are. A line goes up through each ridge at its median, the number in the middle. A ridge's colour is stronger as its median is bigger. Move the mouse over a ridge to see its median and the middle half of its numbers:

```chart
kind: ridgeline
title: Minutes to get to work
x: Minutes

Mon | Tue | Wed | Thu | Fri
32 | 38 | 35 | 33 | 24
35 | 41 | 33 | 36 | 27
30 | 36 | 37 | 31 | 22
34 | 44 | 34 | 38 | 26
33 | 39 | 39 | 34 | 25
36 | 37 | 36 | 30 | 29
31 | 42 | 32 | 35 | 23
29 | 40 | 35 | 37 | 25
34 | 35 | 38 | 33 | 28
33 | 39 | 34 | 32 | 24
```

A table can have a row for each number instead, with a column that names each number's group, like the month beside each day's highest temperature. Those words repeat, and the ridgeline has a line for each of them: a ridge for each month. It takes the first column whose words repeat, or the column that `by` names.

A violin chart shows the same as a ridgeline, with its columns side by side: a violin for each, wider where more of its numbers are. The box in a violin holds the middle half of its numbers, and the dot in the box is the median. A violin chart suits a few columns, and a ridgeline suits many. A table with a row for each number has a violin for each group, as a ridgeline has a ridge.

```chart
kind: violin
title: Seconds to open the app
y: Seconds

Old phone | New phone | Laptop
3.4 | 1.4 | 0.9
2.9 | 1.2 | 0.8
4.1 | 1.6 | 1.0
3.1 | 1.3 | 0.7
3.8 | 1.9 | 0.9
2.7 | 1.1 | 1.3
3.3 | 1.5 | 0.8
4.6 | 1.4 | 0.9
3.0 | 2.4 | 1.1
3.5 | 1.3 | 0.8
```

A box plot shows the same with a box for each column. The box holds the middle half of its numbers, and the line across it is the median. A whisker goes out from each end of the box to the least number and the most that aren't far from the rest. A number further out is a dot of its own, like the old phone that took 9.8 seconds once. Move the mouse over a box or a dot to see its numbers.

```chart
kind: box plot
title: Seconds to open the app
y: Seconds

Old phone | New phone | Laptop
3.4 | 1.4 | 0.9
2.9 | 1.2 | 0.8
4.1 | 1.6 | 1.0
3.1 | 1.3 | 0.7
3.8 | 1.9 | 0.9
2.7 | 1.1 | 1.1
3.3 | 1.5 | 0.8
9.8 | 1.4 | 0.9
3.0 | 1.8 | 1.1
3.5 | 1.3 | 0.8
```

A waffle is a square of a hundred cells, and each cell is one hundredth of the whole. Each row of the table fills its share of the cells, column by column from the bottom left, in the order of the table. The list beside it gives each row's share. A table with several columns of numbers has a tab for each column, at the right of the waffle's top. Click a tab, and the cells fly to their new rows. Move the mouse over a cell, or over a row of the list, to see its number:

```chart
kind: waffle
title: Where the money went

Spending | July | August | September
Rent | $2,400 | $2,400 | $2,400
Food | $950 | $1,020 | $880
Getting about | $310 | $560 | $290
Fun | $420 | $780 | $260
Savings | $1,100 | $420 | $1,350
```

A slope chart has a line for each row, from its number in the first column to its number in the last. It shows which rows went up, which went down, and how their order changed. After each row's last number is how many places it went up or down. The row that went up the most places is in colour, and the mouse on a line says what its row did. A chart of several tables that each have two columns of numbers has a tab for each table.

```chart
kind: slope
title: Visits that ended in a sale

Channel | Spring | Summer
Direct | 3.1% | 3.3%
Paid search | 2.6% | 2.1%
Organic search | 2.5% | 2.4%
Paid social | 2.3% | 2.6%
Email | 2.2% | 3.4%
Referral | 1.8% | 1.7%
```

Sparklines are small lines, one for each column of numbers, side by side. Each says its column's last number, and how much it went up or down since its first. Move the mouse along one, and every sparkline says its number on that row, with a dot where the row is. The row is marked in the table too:

```chart
kind: sparkline
title: This week

Day | Daily active users | Signups
Mon | 2,120 | 12
Tue | 2,310 | 18
Wed | 2,250 | 15
Thu | 2,400 | 22
Fri | 2,380 | 30
Sat | 2,190 | 27
Sun | 2,486 | 34
```

A sparkline can stand in a line of text too, as big as a word. Inline code that calls `sparkline` draws one, like the sales of the first table of this section, which went !`sparkline("Sales", from="Charts")` from July to October. It draws the column of that name, of the first table of the page that has one, or of the table under the heading that `from` names. It changes when the table does. `sparkline(12, 18, 15, 22)` draws numbers of its own. Move the mouse along it to see each number.

A treemap shows what a whole is made of. Each row has a box as big as its number. The columns of words at the left of the table are groups, the biggest first, like a folder and its subfolders. Each group has a pale box with its name and its total, and the boxes of its rows are inside it. An empty cell in a group's column is in the group of the row above it.

| Folder | Subfolder | Size | Growth |
|---|---|---|---|
| Media | Photos | 138 GB | 24% |
| | Videos | 94 GB | 42% |
| | Music | 28 GB | 6% |
| Applications | Games | 74 GB | 35% |
| | Xcode | 46 GB | 18% |
| | Creative | 26 GB | 10% |
| Documents | Projects | 58 GB | 50% |
| | Downloads | 42 GB | 62% |
| | Mail | 24 GB | 4% |
| System | Backups | 48 GB | 14% |
| | macOS | 34 GB | 8% |
| | Caches | 22 GB | 56% |

```chart
kind: treemap
title: Hard drive space
```

The second column of numbers shades the boxes: the stronger the colour, the more that folder grew. The key under the chart says how. Click a group to open it, and its boxes grow to fill the chart. Click All folders, over the chart, to go back out. Move the mouse over a box to see its number and its share.

A sunburst shows the same groups as rings. The inner ring has an arc for each folder, as long as its number. The ring outside it has its subfolders, in the folder's colour. The middle says what they all come to. Click an arc of a folder to open it, and click the middle to go back out:

```chart
kind: sunburst
title: Hard drive space
show: Size
```

When the groups aren't the columns at the left, `by: Folder, Subfolder` names them, the biggest first.

A doughnut is a sunburst with one ring. A table with no groups makes a ring of its rows, as a pie does, with their total in the middle. A table with groups makes a ring of its groups, and a click on one opens it. This one holds its own rows:

```chart
kind: doughnut
title: Visits by source

Source | Visits
Search | 16,840
Direct | 8,120
Newsletter | 5,260
Referrals | 6,430
Social | 2,910
```

A chart can draw several tables in one. Name them in its `from` line, with commas between them. Or click the chart's table button, hold ⌘, and click each table that you want. The numbers of rows with the same name go in the same place, so the two tables below draw two lines over the same months:

### Last year

| Month | Sales last year |
|---|---|
| July | $3,900 |
| August | $4,400 |
| September | $4,100 |
| October | $5,000 |

```chart
kind: lines
title: Sales, this year and last
from: Charts, Last year
show: Sales, Sales last year
```

## Boards

A code block in the language `board` shows this page's to-do items as cards in columns. Drag a card to another column. A card that you drop on the last column ticks its item, and a card that you drag out of that column takes the tick away. Click a card twice to go to its item.

```board
Click the box of an item like this one to tick it. | Doing
```

The block's lines hold the column of each card. A line like `columns: Later, This week, Done` at their top names other columns.

A board can show a whole folder. With a line like `in: jobs` at its top, the block shows the to-do items of every page in the folder `jobs` beside this page, and in the folders inside it. `in: .` is this page's own folder. Each card has the name of its page under its words. Drop a card on the last column, and Ladder ticks the item in its own page. Click a card twice to open that page at the item.

## One thing in many blocks

One thing can show in many blocks of a page. A to-do item is a line of the text, a card of a board, a bar of a schedule, a thing of a calendar's day and the rows of a time log. Move the mouse over it in one of them, and each of the others marks it. Try it with the card of the board above: the item's line of the text gets a soft box behind it.

A row of a table is marked with its bar of a chart in the same way. So is a contact with its pin on a map. Blocks know a thing by its name, so a task of a time log that's called what a to-do item is called is that item.

## Galleries

A code block in the language `gallery` shows the files of a folder as a grid of small squares. This one shows the folder `photos` beside this page. Click a picture, and it fills the window. Press ← and → there to see the others, or click the arrows in the bar under it. The bar says which picture shows, like “2 of 6”. Press Esc to come back. The button at the top right of the gallery changes the size of the squares.

```gallery
in: photos
```

A gallery shows every kind of file, and folders too. This one lists a PDF file, a video, a 3D model, a table and a folder. A PDF file, a video and a 3D model fill the window when you click them, as a picture does, and ← and → go from one to the next. In a PDF file, ↑ and ↓ turn the pages. A click on any other file or on a folder opens it.

```gallery
plan.pdf
knot.mp4
knot.stl
costs.csv
photos
```

An empty block shows what's in the page's own folder. `sort: newest` puts the newest file first, and `size: small` or `size: large` sets the size. Any other line is the path of one file or folder, so a block can list what it shows by hand. Drop a file on the gallery from the Finder, and Ladder copies it into the folder.

## Calendars

A code block in the language `calendar` shows a month, with the things of this page that have a day. Each line of the block like `2026-11-25 | Concrete pour` is an event. A to-do item with a day in its text, like `- [ ] Order the tiles 2026-11-25`, shows on that day with its box. On a page with a schedule, each task shows on the days that it runs.

```calendar
month: 2026-11

2026-11-18 | Drag this to another day
2026-11-25 | Concrete pour
2026-11-27 | Council inspection
```

The arrows go to the month before and the month after, and **Today** goes back to the month of today. Drag an event or a to-do item to another day, and Ladder writes the new day into its line. Click an empty part of a day twice to add an event: type its words and press Return. Click a thing twice to go to its line.

A calendar shows the hours of the page's time logs too. Each day of a log has the tasks of that day, with the hours of each, after a small clock.

A calendar can show a whole folder, as a board can. With a line like `in: jobs` in the block, the to-do items are those of every page in the folder `jobs` beside this page. `in: .` is this page's own folder. Tick an item or drag it to another day, and Ladder writes the tick or the new day into the item's own page. Click an item twice to open that page.

## The day of a page

A page shows itself as it stands on one day. That day is today, until the page has a code block in the language `day`. The block is a line of days with a slider on it. Drag the slider, click a day, or click the line and press ← and →.

```day
```

Each block that would ask for today asks for the page's day:

- A calendar shows the month of that day, with a circle round the day.
- A time log adds up the hours to that day, when the day is past. A chart of the log draws those hours.
- A schedule draws its line of today on that day, and shows the tasks that the plan has finished by then as done. The box of each of those tasks in the list of to-do items has a tick too. A click on a box does nothing until the page shows today again.
- A board of a page with a schedule puts each card where the plan has its task on that day: to do, doing or done. Its cards stay where they are until the page shows today again.

In a folder that git keeps, the text shows its past too. On a day before today, Ladder asks git for the page as its last commit of that day had it:

- The box of a to-do item has a tick only if the item was ticked on that day. A click on a box does nothing until the page shows today again.
- A line that wasn't on the page on that day is fainter, with a grey bar beside it. So is a line that read another way.
- A board on a page with no schedule puts each card where its item was on that day.

The slider goes back to the day of the page's first commit. On a page that git doesn't keep, a day before today shows the plan's ticks in the boxes, as a day to come does. **Today** takes the day out of the block, so the page follows the real day again. The page [schedule.md](schedule.md) has a slider to try with a schedule and a board.

## Columns

A code block in the language `columns` holds a number. That many of the blocks after it show side by side. They are still lines of this page: click in a column and type.

```columns
3
```

Each block after the `columns` block is a column. This paragraph is the first of three.

- A list is a block too.
- So is a table.

| Part | Cost |
|---|---|
| Pipe | $420 |
| Fittings | $95 |

The `columns` block takes no room in the page, and the caret steps over it. To change its number, press ⌘E and then ↑ from the first column. The block shows its lines while the caret is on them. Press ⌘E again when the number is right. In a narrow window, the blocks show one under another.

A heading takes the blocks under it into its column, up to the next heading of its level. Two numbers, like `3 2`, are the share of the width of each column. The language `column` means the same as `columns`.

```column
3 2
```

### Copper pipe

Lasts **longer**.

- Three days of work

### Plastic pipe

Cheaper.

- Two days of work

## Sketches

A code block in the language `sketch` is a drawing. You draw in it where it is, with its tools at the top. Choose a tool, and drag in the sketch to draw with it: by hand, a line, an arrow, a box or an oval. For words, click where they go, type them there and press Return. Click words twice with the first tool to change them. The dots choose a colour. With the first tool, click a shape to select it, drag it to move it, and press Delete to take it away. The shape that's selected glows. Drag one of its circles to move a corner, and use the numbers at the top to make its line thicker, its corners rounder or its words bigger: click a number to type another, or use the buttons beside it. Esc chooses the first tool, and Esc with that tool gives the keyboard back to your page. For more room, click the button beside the sketch's top right corner, and it fills the window. There, Esc with the first tool puts the sketch back in the page, and so does the last button at the top. To see the lines that make the drawing, press ⌘E or click the ladder while the sketch fills the window. Those lines then fill the window as text. ⌘E again makes the drawing fill the window again, and Esc puts the lines back in the page.

```sketch
box 60,50 330,190
text 70,38 Bathroom
oval blue 90,80 180,150
text blue 100,174 Basin
box 230,70 310,170
text 240,125 Shower
arrow red 450,80 336,110
text red 458,84 The door opens in
```

Each shape is a line of the block, so ⌘Z takes back the last thing you drew.

## Canvases

A code block in the language `canvas` is a board of cards that you put anywhere, as in the app Muse. In the page it shows the whole board, small, with its tools at the top, and you change it there. Click twice on an empty place to write a note. Return starts a new line in it, and Esc ends the typing. Press Tab for a new note to the right of the one you're in, joined to it by a line, as in a mind map. ⇧Return makes a note under it. Drag a card to move it, and drag the circle on its corner to make it wider. The circle beside its right side draws a line from it to another card. A pinch makes the board bigger or smaller. In the page, two fingers scroll your page, and with ⌘ held they make the board bigger or smaller. The button beside the board's top right corner makes it fill the window. There, two fingers on the trackpad move round the board.

```canvas
text size 28 0,0 The bathroom
note 0,60 Tiles to the ceiling
note 425.8,-27.9 Grey tiles on the walls
note -165.6,252.9 White grout
join 2 3
join 2 4
```

Paste a picture, a web address or a wiki link like `[[Ideas]]` onto the board, and it becomes a card. You can drop pictures and pages from the Finder onto it too. A card of a page shows the page's own board, when it has one. Click the card twice to go into that board, and Back comes out again. The text tool writes words straight on the board, with no card round them, and the pen draws by hand. Each card is a line of the block, so ⌘Z takes back the last change.

## Signatures

A code block in the language `signature` is a place to sign the page. Press in the box and drag, with the mouse or the trackpad, to draw your signature. Each stroke is a line of the block, so ⌘Z takes back the last one. The first stroke writes the day and the time, and the block then says who signed and when. While the mouse is over a signed block, a Clear button under the box takes the signature away.

```signature
name: Sam Lee
```

Without the `name:` line, a field under the box takes the name.

Somebody else can sign the page in a browser, on a phone or a computer, with no app and no account. Put the mouse over the block with their name, and click Send for Signing. Type their email address, or let Ladder take it from a `contact` block with the same name. Then click Send. You must be signed in to ladder.software. Ladder puts a copy of the page there, and the site emails them a link to sign it.

Until they sign, the page is locked. It takes no change, so that they sign the page that you sent. When they sign, their signature comes into the block, and the page stays locked. To change the page, click Cancel Request under the box, or clear the signature.

## Contacts

A code block in the language `contact` is the card of a person or a company. The first line is the name, and each other line is a label, a colon and a value. Click a row to use it: an email address starts a new email, and a web address opens in the browser. While the mouse is over a row, a button at its right end copies its value. Click words twice to change them where they are.

```contact
Mei Tanaka
role: Site manager
company: Harbour Builders
email: mei@example.com
mobile: 0400 555 010
address: 4 Wharf Road, Newcastle NSW 2300
web: example.com/harbour
note: Calls back after 3 pm.

Harbour Builders
kind: company
email: office@example.com
phone: (02) 5550 0100
ABN: 12 345 678 901
```

A block can hold several contacts, with an empty line between one and the next. `kind: company` says that a contact is a company. While the mouse is over a card, three buttons show at its top right. The + adds a detail, the next button adds the contact to the Contacts app, and the bin deletes the card. ⌘Z brings it back. While the mouse is over the block, two buttons show beside its top right corner. The + opens a form in the place of the next card, with a field for each detail of a new contact. The other button lists the people in the Contacts app: type to find one, and a click adds them to the block. Drag a contact from the Contacts app onto the page, or drop a vCard file, to make a block of contacts. The ladder beside the block shows it as its lines or as its contacts. The contacts show as cards or as a table, side by side on the ladder: the table has a row for each contact and a column for each kind of detail. The table writes `show: table` as the block's first line, so the page shows the table when it opens again. A click on a row of the table opens it, as an accordion does: the contact's details show under it, as its card shows them, with the card's buttons. A click on another row opens that one instead.

Under its details, a card lists the to-do items that name the contact and aren't ticked yet. It looks in this page, and in every page of this page's folder and of the folders in it. A person is named by the whole name, or by the first name alone. Click an item to go to it in its own page.

- [ ] Ask Mei when the tiles come

## Maps

A code block in the language `map` shows the map of a place, with a pin on the place. Write an address in it, or a latitude and a longitude like `-33.8593, 151.2132`.

```map
1 Macquarie Street, Sydney NSW 2000
```

The − and the + on the map show more and less of what's round the place. Drag the map to move it. Click the map to put the pin where you clicked: it moves at once. ⌘Z takes back a drag or a click. **Open in Maps** opens the Maps app at the place. The address under the map is the one that Apple has for the place. Check that the pin is where you mean.

The block keeps what you do as lines. A drag writes the middle of the map, like `centre: -33.86120, 151.21010`. A click writes the latitude and the longitude of the pin as the place. After a drag, a third button beside the − puts the place back in the middle.

A map shows the other places of its page too. The address of each contact of the page has a pin in blue, and so has an `address` line of the page's front matter. Move the mouse over a blue pin to see whose place it is, and click it to go to its line. A map with no place of its own shows all of those places, as close as shows them all.

Apple's maps make the picture, so the first one needs the network. Ladder keeps it on your Mac, and the map shows at once the next time. To see the block's lines, hold ⌥ and click the map.

## Find

A code block in the language `find` looks through every page in this page's folder, and in the folders inside it. It lists the lines that you ask for, under the name of each page.

A new block lists each to-do item that isn't ticked. The one below lists the items of two pages: this one and [schedule.md](schedule.md).

```find
```

Click an item's words to go to it in its own page. Click its box to tick it there. The ticked item stays in the list, in grey, until you leave this page. Click its box again to take the tick away.

The top of the list changes what it lists:

- Type words in the field, and the list keeps only the lines that have every one of them.
- Click the button beside the field to choose the kind of thing to list. A list of the kinds opens under the button. Type in its field to make that list shorter, then click a kind, or pick one with the arrow keys and press Return.
- If the page has folders beside it, a second button chooses the folder to look in, in the same way.

The kinds are the kinds of line, like to-do items, headings, bullet points, links and pictures, and the kinds of block, like takeoffs, schedules, sketches and code blocks. A block shows in the list as the heading that it's under.

Each change goes into the block's lines, so the page's file keeps it. The next block lists each heading that has the word email. Its lines are `what: headings` and `with: email`. To see them, hold ⌥ and click the list.

```find
what: headings
with: email
```

## Filters

A code block in the language `filter` shows only the rows of a table that meet some conditions. The table can be a CSV file, a JSON file, or a table of the page above the block. The block below shows the orders in [orders.json](orders.json) that are over $100, largest first:

```filter
from: orders.json
where: total > 100
sort: total, largest first
```

In a JSON file, each thing in the list is a row, and each of its keys is a column. A key of an object inside a thing is a column too, with a dot: `customer.city`. When the list isn't the file's whole value, Ladder uses the first list of objects in it. A line like `at: data.orders` names the list.

Each `where` line is a condition. A row shows only when it meets every condition:

- `status is shipped, packed`: the cell is one of the values. `is not` is the opposite.
- `customer.name has an`: the cell has those letters in it. `has no` is the opposite.
- `total > 100`: `>`, `<`, `>=` and `<=` compare numbers, like $1,200 or 45%, and dates written as 2026-11-21.
- `total between 100 and 500`: from the first value to the second, both kept. `not between` is the opposite.
- `date before 2026-11-10`, and `after`: the same as `<` and `>`, in words for dates.
- `items is empty` and `items is not empty`
- `customer.city starts with Ham`, and `ends with`

Capitals don't count. A `show` line names the columns to show, and a `sort` line names the column that puts the rows in order.

The top of the block changes what it shows, so you needn't see its lines:

- Click a heading of the table to open its menu. The menu sorts the rows by that column, and ticks the values to show. Its drop-down chooses the kind of condition, like equals, more than, between or is empty, and its field takes what to look for. Type `=`, `>` or `<` at the start of the field, and the drop-down changes to match. The menu can also hide the column.
- Each condition shows as a chip in the top of the block, after the count of rows. Click the × of a chip to take its condition away.
- Click Save to write the rows that show into a new file.

Each change goes into the block's lines, so ⌘Z takes it back. To see the lines, hold ⌥ and click the block. A chart under a filter draws the rows that the filter shows. This filter shows the items of [costs.csv](costs.csv) that come from The yard:

```filter
from: costs.csv
where: Supplier is The yard
```

The name at the top of a filter is a button. A click on it lists the tables of the page above the filter. Each is called by the heading over it, like Costs, or Costs 2 for the second table under that heading. Click one to filter its rows, or click Choose a file… to pick a file from a list of folders. A load block, a save block and a chart have the same button.

## Saving rows

A code block in the language `save` writes the rows of the table above it into a file. Nothing is written until you click its button. This block saves the rows that the filter above it shows:

```save
to: yard costs.csv
```

The end of the file's name says how the rows are written: `.csv`, `.tsv` or `.json`. A line like `as: json` says it instead. Each click writes the file again, with the rows as they are then. Without a `to` line, the block lists the folders beside the page, with a field for the file's name: click a folder to go into it, type the name, and click Save. The Choose button of a save block with a file opens that list again.

When `to` is a web address, like `to: https://example.com/api/costs`, the button sends the rows to that server as JSON. Two more lines say how:

- `key: costs-api` names a password in your Keychain. Ladder sends it with the rows. The page holds only the name, so you can share the page and keep the key private. When the Keychain has no key with that name, the block's Add Key button asks for it.
- `method: PUT` says how the server is asked: POST, PUT or PATCH. Without the line, it's POST.

The line under the top of the block says what a click will do. After a click, it says when the rows went and what the server said.

## Forms

A code block in the language `form` shows a field for each column of the table above it. Type in the fields and press Return, or click Add, and the form adds a row to the table.

| Client | Due | Status | Price | Paid |
|---|---|---|---|---|
| Smith | 2026-11-25 | Quote | $4,200 | No |
| Jones | 2026-12-02 | Booked | $950 | Yes |
| Brown | 2026-12-09 | Quote | $1,300 | No |
| Lee | 2026-12-16 | Booked | $2,150 | No |
| Jake | 2026-11-25 | Booked | $200 | Yes |

```form
title: New job
```

Each field is what its column holds:

- Due holds days, so its field has a month under it while you type there. Click a day, or press ↓ and ↑ for the day after and the day before. With ⌥ they go a week. Words like `fri`, `25 nov` and `tomorrow` name a day too, and the words beside the field say which day that is.
- Price holds dollars, so `700` goes in the row as `$700`. A column of times, like 14:30, takes `2pm` the same way.
- Paid holds Yes and No, so its field is a box to tick. Space ticks it too.
- Status holds two words that come again and again, so its field is a chooser with those words. Click a word, or press ← and →. A chooser has no more than six words, and its column has two cells or more for each of them.

A field takes only what its column holds. When Due has words that name no day, the form says so and adds no row.

A line of the block with a column's name says what the field takes, when the cells don't: `Due: day`, `Start: time`, `Price: number`, `Paid: yes/no`, or `Status: Quote, Booked, Done` for the words of a chooser. `Client: words` makes a field to type in, when a column of names has got a chooser. A line like `title: New job` is the words at the top of the form. A line like `to: Jobs` adds the rows to the first table under the heading Jobs. Tab goes to the next field, and ⇧Tab to the one before. One ⌘Z takes a row away again.

## Loading rows

A code block in the language `load` shows the rows of a file or of a server as a table. A filter, a chart or a save block under it uses those rows. This block shows the costs in [costs.csv](costs.csv), and loads them again when the file changes:

```load
from: costs.csv
```

When `from` is a web address, like `from: https://example.com/api/orders`, Ladder asks that server for the rows when the page opens. The Refresh button asks again. The server can send JSON, CSV or TSV. Two more lines can help:

- `key: orders-api` names a password in your Keychain, as a save block's `key` does.
- `at: data.orders` names the list in a JSON answer, as a filter's `at` does.

Ladder keeps a copy of the last rows that each server sent. The block shows that copy while it waits, and when the server can't be reached. The line under the top of the block says when the rows came.

Click a heading of the table to sort the rows, hide a column, or show only some values, as in a filter.

To choose a file, use Insert > Load. The block that it adds lists the folders and the CSV, TSV and JSON files beside the page. Click a folder to go into it, or a name at the top to go back up. Click a file, and the block loads it. Later, the Choose button at the top of the block opens the list again.

## Databases

A SQLite database is a file that holds tables. Many apps keep their data in one. Its name ends in `.db`, `.sqlite`, `.sqlite3` or `.db3`. Open [shop.db](shop.db) to see one. The names of its tables are at the top of its page. Click a name to see the rows of that table. A view is a query that the database keeps with a name, and it has an eye beside its name. Click a heading to sort the rows or to show only some of them, as in a CSV file.

You change a database's table as you change a CSV file. Click a cell and type. The change goes in the database when the cell's field closes. Return in the last row opens a new row, which goes in when you leave it. Right-click a row to add a row or to delete it. A heading's menu renames, adds and deletes a column. ⌘Z takes back a change, and ⌘⇧Z makes it again.

When SQLite refuses a change, a message says why, and nothing changes. An example is a row with no name, where the table needs one. Ladder doesn't change a view, a cell of bytes, or a database that your Mac won't let it change. A database like that has a lock in the top bar. When an app changes a database, the table shows the new rows.

The customer of an order in [shop.db](shop.db) points at a row of customers. Put the mouse on it to see that row. Click the arrow beside it to go to the row. Diagram, after the names of the tables, shows how the tables link. The button at the right of the top bar shows what a table is made of: its columns and their types, its keys, its links, its indexes and its triggers.

A table can have millions of rows. Ladder reads only the rows that show, and SQLite sorts and finds the rows of the whole table.

A filter or a load block reads a table of a database. Its `at` line names the table. With no `at` line, it reads the first table.

```filter
from: shop.db
at: orders
where: total > 500
```

A `query` block asks a database with SQL. Its `from` line names the database. Each line that has no name and colon in front of it is SQL. The `where`, `show` and `sort` lines then work on the rows that the SQL gives, as in a filter. This block adds up what the customers in each city spent:

```query
from: shop.db
select city, count(*) as orders, sum(total) as spent
from orders join customers on customers.id = orders.customer
group by city
sort: spent, largest first
```

A chart, a filter or a save block under a query uses its rows. Ladder asks the database again when it changes. SQL that would change the database, like `delete from orders`, doesn't run, and the block says so.

To add a query, use Insert > Query. The block lists the databases beside the page. Click one, and the block starts with every row of its first table. To change the SQL, click the block and press ⌘E to see its lines.

## Profiles and logs

A profile says where a program spends its time. A file of one opens as a flamegraph. Ladder reads `.cpuprofile` files, traces from Chrome's tools that end in `.json`, folded stacks in `.folded` or `.stacks` files, and Julia's `.jlprof` files. Each bar is a function, as wide as the time that it took, and the functions that it called are on top of it. The buttons at the top show the same time as a Timeline, or as Hotspots: a table of the functions that took the most time. Click a bar to fill the width with it and what it called. Drag to move along, and scroll with ⌘ held to zoom. Two clicks, Esc or 0 show all of it again. Hold ⌘ and click a bar to go to the line of code of its function. A trace from Chrome has Tree, Table and Chart beside Trace on the top rung of its ladder.

To see where Julia code spends its time, write `@profview` before it in a `julia` block, like `@profview sum(rand(10^7))`, and press ⌘Return. The box after the code shows a flamegraph of it. To do the same without changing the code, put the caret in it, press ⌘⇧P and run Profile Expression. Profile Ladder watches Ladder itself for five seconds, and shows what it found in a tab.

A log whose lines are JSON, in a file that ends in `.jsonl` or `.ndjson`, opens as a list of its entries. Over the list is a chart of how many entries came at each time. Drag across the chart to see only the entries of that time. The chips at the top show only the entries of a level, like errors, or of one service. Type in the search to find words, a field's value, like `status=500`, or a pattern between slashes, like `/time.?out/`. Click Follow, and new entries show as the program writes them. Click an entry to see all its fields. The top rung of its ladder has Table, Chart and Tree too. A `filter`, `chart` or `view` block reads such a file as it reads a CSV file.

## Time logs

A code block in the language `timelog` is a timesheet. It keeps the hours that each person works on each task. Type a task in the field at its top and click Start. The block adds a line for now, and the row counts up. Click Stop when you stop. With an empty field, Start goes on with the task of the last line, for the same person.

```timelog
2026-11-17 07:30-12:00 Ada Lovelace | Framing
2026-11-17 12:30-15:45 Ada Lovelace | Framing
2026-11-18 08:10-11:40 | Roofing
```

Each row has its day, who did the work, its two times, its task and its hours. Under the rows is the total of the hours. Click a name or a task in a row to change it there, and press Return. The field of a name offers the people that the log has, and the contacts of the page's `contact` blocks. Press ↓ and Return to take one, or type another name. Click a time in a row, and two reels float under it: one for the hours and one for the minutes. Turn a reel with the mouse wheel, a drag, or ↑ and ↓, and the row's hours follow. A reel that you let go while the mouse moves keeps its speed, slows, and stops on an entry. You can also type the digits: `1430` makes 14:30. ← and → go between the hours and the minutes, and from the start time to the stop time. Return writes the time, and Esc leaves the row as it was.

A line like `round: 15` rounds each stretch to the nearest 15 minutes when the hours are added up. To see the block's lines, hold ⌥ and click the log.

A log keeps hours, and no money. It gives the page a name for each task and for each person, with their hours, as a sheet gives the names of its rows. So a sum in a sheet or in a line of text works out what the hours cost. With \!`framing * 85USD/hr`, the framing above costs !`framing * 85USD/hr`. A `chart` block under a log draws the hours of each task.

A log can be for one task: a to-do item of the page. On a page with to-do items, the button beside the field lists them. Choose one, and the log is for that item. The block then has a line `task:` with the item's name before its stretches. The top of the log has the task's name, and Start starts the clock on that task. A line of such a log needs no task of its own. When you tick the item's box, the work is done, and the log becomes a summary of the hours that the task took: the days of the work, the total, and the hours of each person. The arrow at its top left shows the rows again. A click on the task's name lists the to-do items again, to choose another, or "No task". Take the tick out of this item's box, and the log records hours again:

- [x] Paint the shed

```timelog
task: Paint the shed

2026-11-19 07:30-12:00 Grace Hopper
2026-11-19 12:30-15:00 Alan Turing
2026-11-20 08:00-10:30 Grace Hopper
```

On a page with a time log, each to-do item has a clock. Move the mouse over a to-do item, and a small button shows at the end of its line, with the hours that the log has for the item. Click it to start the log's clock on the item, and click it again to stop the clock. An item that a log is for, like the one above, has the clock of that log. A tick in the item's box stops the clock too. A schedule of the page shows the hours of each task beside the task's name.

## Recordings

To record from your Mac's microphone, right-click the page and choose Insert › Recording. Ladder starts to record at once, into a new file in the hidden folder `.media` beside this page. Bars show how loud the sound is, and you can type while it records. Click the red button to stop. The first time, macOS asks whether Ladder may use the microphone.

A line that holds only a sound file shows a player for it. The line is written as a picture is, like `![A recording](hello.m4a)`. Move the mouse over the player and click the button beside its top right corner, and macOS writes down what's said in the file. While macOS works, a note under the player says how far it has got. The words go into a paragraph under the player, and you can change them as you would any text. macOS does this on your Mac, so the sound stays there. It needs macOS 26 or later.

![A recording](hello.m4a)

## Work with an agent

An agent like Claude Code can write a page and show it to you here: a plan with a diagram, a table of options, a list of boxes to tick. While the agent waits for you, its logo shows at the top right: Claude's for Claude Code, and Grok's for Grok. An agent that Ladder has no logo of shows as a bell. It's a button called "Nudge Claude". Change the page any way you like: tick a box, change a number, type a question on a new line. Then click the button, or press ⌘Return. Ladder saves the page and gives the agent the lines that you changed.

To talk with an agent beside the page, with no terminal, press ⌘⇧A, or press ⌘⇧P and run Agent Mode. Only the tab that shows goes into agent mode. Each tab has its own agent, so one tab can show its agent while the next shows its page as usual. The window grows wider when the first of its tabs goes into agent mode, and keeps its size as you change tabs. The agent's pane is at the left, the page is in the middle on a card in the shape of a sheet of paper, and the page's outline is at the right. Type at the foot of the agent's pane and press Return. ⇧Return starts a new line.

- What the agent says shows as a page, not as a terminal's text: headings, lists, tables, maths, diagrams and charts. Its sums in a line of text, sheets, `ui` blocks and blocks of your own work as they do in a page. Drag a number in what the agent said, and the sums that use it follow. A `julia` block shows as code and doesn't run.
- A click on a link in what the agent said opens it in the window. A link to lines of a file, like `plan.md#L12-L20`, shows that file with the caret on line 12, near the top of the window. Antigravity writes such a link as a `file://` address, and that works too.
- Once the agent has said all of a reply, you can change it as you change a page. Click its words and type, drag a number, or answer its question: choose an answer, move a slider or pick a colour. Your next words to the agent start with what you changed, so the agent reads your answer. To send only your changes, press Return with nothing typed. A small line over your words says that your changes went with them.
- Each step that the agent takes is a line, like "Reading plan.md". More than three steps in a row fold into one line, which a click opens.
- When Claude, Antigravity or Grok wants to do something that its mode makes it ask for, like running a command, the pane asks you. Click Allow or Refuse. Claude changes the window's file without asking. Codex can't ask from here: it changes files without asking, and its own settings say what else it may do.
- The agent's mode says how much it asks you. While the mouse is over the box that you type in, the mode shows on a button at the left of the model's button. Click it to choose another mode, or press ⇧Tab where you type to go to the next one. The session says when the mode changes, and new sessions with that agent start in the mode that you chose last.
  - Ask: the agent asks before it changes a file or runs a command. Claude starts in this mode.
  - Edits: the agent changes files in its folder without asking, and asks before a command. Antigravity starts in this mode.
  - Auto: the agent asks only before a step that it can't undo.
  - Plan: the agent reads and makes a plan, and changes nothing.
  - Never ask: Ladder allows each step that the agent asks for, so nothing asks you. Its Julia code runs without asking too.
  - Claude and Antigravity have all five modes, and change their mode at once, also while they work. Grok has only Ask and Never ask: in Ask it asks as its own settings say. Codex never asks, so it has no button.
- While you type to the agent, the page still shows what goes with your words. A block that's selected keeps its marks. The caret and the selected text stay where they were, as faint ghosts of themselves, and the caret doesn't blink. Click the page, and they're as they were before.
- The round button at the foot sends your words. Rest the mouse on it, and it opens to show what goes to the agent with them: the heading that the caret is under, and whether text is selected. While the agent works, the button stops the agent, and what the agent changed so far stays. Esc where you type stops it too, and leaves the words that you typed.
- You edit your words as you edit a page. Words that are spelt wrong get a line of dots under them. A right-click shows Cut, Copy, Paste and Select All. When your words are taller than about nine lines, they scroll in the box, and the line with the caret stays in sight.
- Words that you send while the agent works wait in a list over where you type, the next first. Click words in the list to change them, and press Return when you have done. A small line over the words says what goes to the agent with them: what the page showed when you sent them, and "Your changes to a reply" on the words that take your changes. The × at their right takes them away. The agent gets the next words when it has done. The arrow at their right gives them to Claude at once, while it works, and then you can't change them. When you stop the agent, or its turn goes wrong, the words stay in the list: press Return with nothing typed to send the first.
- ↑ where you type brings back the words that you sent before, as in a terminal: the newest first, from any session of the same folder. Press ↑ again for older words, and ↓ for newer ones. ↓ after the newest words puts back what you were typing. In words of more than one line that you typed, ↑ moves the caret up, and brings back words only from the top line.
- Paste a picture, like a screenshot, with ⌘V where you type, or drop one on the agent's pane, and it goes with your words. It shows over them, and the × in its corner takes it away. Claude, Antigravity and Grok see the picture. Codex gets the path of its file. A file that isn't a picture goes in as its path.
- The agent's name is in the top bar, over its pane, with how the session goes. Click the name to choose another agent: Claude, Antigravity, Codex or Grok. [Settings](settings/settings.md) says which of them the menu lists. The + beside the arrows ends the session. Your next words start a new one.
- While the mouse is over the box that you type in, a button shows beside the send button. It shows the model that the agent works with, like Opus 5.5. The last line of your words ends before it. When the pane is too narrow for your words beside the buttons, the buttons go under your words and always show. Click it to choose another model from the agent's list. Claude, Antigravity and Grok change their model at once, and the session says so. Codex uses the new model from your next words. New sessions with that agent start with the model that you chose last.
- Antigravity's menu has a row for each model, like Gemini 4 Neon, with a button for each effort that it can work with, like Low and High. Click an effort to choose that model with that effort. A click on the model's name chooses it with the effort that the agent works with now, or with Medium.
- Type `/` where you type, and a list of commands shows over the field, as in the agent's own terminal. Type more to shorten the list. ↑ and ↓ move in it, Return runs the command, and Tab writes it in the field for you to add to. A click on a row runs it too.
- Ladder's own commands are first. `/resume` and a space lists the earlier sessions of the folder, the newest first, also those that you had in a terminal. Type words of a title to shorten the list, and press Return to go on with that session: what was said in it shows in the pane. `/new` or `/clear` ends the session. `/model` and a space lists the models.
- The rest of the list is the agent's own: its commands, like `/compact`, and its skills. Such a command goes to the agent as you typed it. When a command gives nothing to show, a line says that it ran. Some commands only show something in the agent's own terminal, like Grok's `/context`. Codex has only `/usage` here. Its `/resume` lists its earlier sessions too, also those from VS Code and its terminal.
- `/usage` shows how much you have used or left, with every agent and even while it works. The answer shows over the box that you type in, a few seconds later. Esc, the × or a click elsewhere closes it, and the session keeps nothing of it. `/cost` and `/stats` are other names for Claude's, and `/quota` and `/credits` work for Antigravity too.
- The outline reads along with you. A line at the left of its headings bends to each heading's level. It fills as far down the page as you've read, and a dot on it shows where you're reading: the top of the window as you scroll, or the place where you last clicked or typed. The headings that you've read are a little paler than the one you're reading, and the ones ahead are paler again. The outline's head says how many minutes the rest of the page takes to read. The agent gets the name of the section that you're reading with your words.
- A click on a line of the outline glides the page to that heading. The arrow at the right of a heading shows when the mouse is on it, and hides the headings under it.
- The outline is in place of the page's scroll bar, so the page has none while the outline shows. A long outline scrolls with the page, and keeps the dot in view. While the mouse is on the outline, the outline stays still, so you can scroll it yourself.
- An HTML file, or a page of the web, has an outline too: the headings of the page that its HTML makes. Select words of the page, and the agent gets them with the paragraph that holds them. With nothing selected, it gets the place where you last clicked. Both go with their line and column in the HTML file, when Ladder can tell where they are.
- To point at a part of such a page, like a button, a heading or a picture, press ⌘⌥P and click the part. While you point, the part under the mouse is lit as a browser's inspector lights it: its content in blue, its padding in green, its border in yellow and its margin in orange, with its size and its line in the file. A click gives it a number in a blue dot, and the agent gets each part by its number, with its tag and its line in the HTML file. So you can type "make 1 smaller". Click a part again to stop pointing at it. The parts go with your next message.
- On a page that isn't HTML, ⌘⌥P and a click point at a part in the same way, like a block, a chart or the bar of a `progress` block. The agent gets the part's name, its lines in the page, and the code that draws it. Press ⌘⌥P again, Esc or Return to stop pointing. A click in the agent's pane stops it too. Holding ⌘ and ⌥ without ⌘⌥P does nothing.
- The window can show something that isn't text, like a [SolidCraft design](#solidcraft-designs). The agent works with it too: say "make the block 25 mm tall", and the design changes while you watch. ⌘Z takes the change back, and nothing is written to the file until you save. The agent does this with Julia code that runs inside Ladder. In that code, `shown` is what the page of the agent's own tab shows, and the thing itself tells the agent what it is and which functions change it, like `bodies(shown)` and `set!(shown, "tall", "25 mm")` for a design. The code keeps its names for the session, so the agent can hold a long list by a name. `look()` gives the agent a picture of its page. The agent can also look at any part of a page of text, like a heading far down it, and your view of the page stays where you have it. You can go to another tab while the agent works: it still sees and changes the page of its own tab, not the one that you look at. The code runs in a sandbox: sums and the thing's own functions go on, and before a step that could harm, like changing a file, the pane asks you, with Allow and Refuse.
- A page of text can hold such a thing too, like a design or a circuit board in a `view` block. The agent gets each of them with the page, so you don't need to open the board's own file first. A board that shows its saved picture starts when the agent uses it. Say "make the plate 2 mm thicker" beside a page that shows the design: the agent changes the design, looks at a picture of it and saves it, and the block shows the new design. Ask for a new design, and the agent names a new file in a `view` block and builds it there. When the agent writes a number that a sum uses or gives, it writes a real number that the page's code holds, and not text, so the sums that use it follow it.
- An agent can draw with you on a `canvas` block too. [Drawing with an agent](drawing-demo.md) has a canvas to draw on and games to play, like tic-tac-toe and Pictionary.

The button at the right end of the top bar hides the outline. Nothing hides the agent's pane: to work without the agent, leave agent mode. The sidebar's button at the left end of the top bar, and ⌘\ show the sidebar at the left of the agent's pane, with its tabs and the folder's files, and hide it again. The page stays beside the outline, and the agent's pane has the rest of the window, so a wider window gives the agent more room. To give the agent more or less of the window, drag the gap between its pane and the page. Ladder keeps the width, and two clicks on the gap give the page its paper shape again. The two panes and the sidebar are dark on every theme, so that the page stands out between them. Press ⌘⇧A or run Agent Mode again to show the tab's page as usual. When no other tab is in agent mode, the window goes back to the size that it had. The session stays until you close the tab, so you can go on with it later.

To give an agent the whole page, as a terminal would, press ⌘⌥A. Or right-click a folder in the sidebar and choose New Agent Session. Ladder makes a file like `Claude.chat` in the folder, for the agent that [Settings](settings/settings.md) chose, and shows it. The file shows as the session: type at the foot and press Return. What the agent says shows as a page, as it does in agent mode, in the page's own colours. The agent works in the folder that the file is in. Before you say anything, the field that you type in is in the middle of the page. Your first words make it slide down to the foot, where it stays.

- The file keeps what you and the agent said, as Markdown. ⌘E shows that text.
- The session has a tab in the sidebar, as each open file has. The agent works on while the window shows another file, and its tab has a ring that turns until the agent has done. Then the tab has a tick. While the agent waits for you, to allow a step or to answer its question, the tab has a question mark.
- Open the file on another day, and your next words go on with the same session: the agent knows what was said. If the agent no longer has the session, a new one starts, and the session says so.
- The file keeps the session's model too. The button beside the send button shows it and changes it, as in agent mode.
- The commands after a `/` work here too. `/resume` puts an earlier session in the file, in place of what the file had. `/new` makes a new file beside this one.
- No page is beside the session, so only your words go to the agent, with any pictures that you paste or drop on the session. Ladder keeps such a picture in the `.media` folder beside the file, so the session shows it again later. Claude asks before a step that your settings make it ask for, with Allow and Refuse, as in agent mode.

To ask an agent about some words or a block, no agent has to wait. Right-click them and choose Ask Claude…, and Ladder starts Claude Code with them and your words. [Ask an agent about one thing](#ask-an-agent-about-one-thing) says how.

When an agent works on the page with you, the menu asks that agent, not a new one, because it knows what the page is for. The menu item has that agent's name, like Ask Grok…. It answers a question in its own window, not in a card. It gets your words, the part that you marked and the lines that you changed. If it's still working on what you sent before, it gets them when it waits for the page again. Until then, click the label to change your words or take them back.

An agent can ask a question in a block of its own. Click an answer, or type one in the field, and then send the page. A round mark means that you choose one answer, and a square box means that you choose as many as you like.

```ask
Which should the agent do first?
( ) Write the tests
( ) Fix the bug
[ ] Tell me when it's done
```

A question can ask for a value too. A line with a name, a number and how far it goes, like `Size: 48px (16px to 96px)`, is a slider. A line with a name and a colour, like `Colour: #e8632b`, is a colour picker. Move the slider or pick a colour, and Ladder writes the new value in the line.

```ask
How should the logo look?
Size: 48px (16px to 96px)
Colour: #e8632b
```

An agent can show you its changes to a file too. Accept makes a change in its file, and Reject leaves the file as it is. A click on Accepted, or on Reject, takes an accepted change out of the file again. When you send the page, the agent reads your choices. If a file has other lines now than the agent's diff expects, Ladder doesn't change it, and a red line under the change says why. The file of the changes below isn't on your Mac, so try it with a change from an agent.

The lines have the colours of their code. Where a new line is another version of an old line, a darker mark shows the words that are different. The two buttons at the top of the block choose how the lines show: the new lines under the old lines, or the old lines at the left and the new lines at the right. A window that's too narrow for two columns shows the new lines under the old.

Click a line of a change to say something about it. A field opens under the line. Type your comment, and press Return. The comment stays under its line, and the agent reads it with your choices. Click a comment to change it. To take it away, click it and then click the bin beside the field. The second change below has a comment.

```changes
--- a/greet.jl
+++ b/greet.jl
@@ -1,3 +1,4 @@
 greet(name) = begin
-  println("Hello ", name)
+  isempty(name) && return
+  println("Hello, ", name, "!")
 end
@@ -8,3 +9,3 @@
 farewell(name) = begin
-  println("Bye ", name)
+  println("Goodbye, ", name, ".")
 end
# Comment on change 2, line 3: +  println("Goodbye, ", name, ".")
# Say "See you soon" here. It's friendlier.
```

The agent can change the page while you read it. What you're typing stays, and the agent's changes show around it. A bar shows for a few seconds beside each line that the agent changed. If you missed them, click the button at the top right that shows what changed in the file since the last commit. A button with an eye shows beside it. Click the eye, and a bar shows beside every line that the agent changed since you last sent the page, until you click it again. In the list of files, a dot marks a page that an agent waits for. While the list is hidden, the dot shows beside the button that opens it, for a page that isn't showing. Put the mouse on that dot to see which agent waits, for which page, and in which project. Click the dot to show that page. [Ladder's page on GitHub](https://github.com/jkroso/Ladder#use-it-with-an-agent) says how to set up an agent.

## From the terminal

Ladder has a command for the terminal, called `ladder`. `ladder show plan.md` opens a file or a folder in Ladder. What another command prints can go to Ladder through a pipe:

```
git log | ladder
curl -s https://api.github.com/repos/jkroso/Ladder | ladder
```

Ladder shows what the command printed as a file of its own. JSON shows as a tree, CSV as a table that sorts and filters, Markdown as a page, and anything else as text. `--as csv` says what the output is when Ladder guesses wrong: `csv`, `json`, `md` or `txt`. `--name` names the file.

The command is the file `bin/ladder` in Ladder's own folder, `~/Library/Application Support/Ladder`. To run it by its name, add this line to the file `~/.zshrc`, and open a new terminal window:

```
export PATH="$HOME/Library/Application Support/Ladder/bin:$PATH"
```

## Terminals

A file whose name ends in `.vt` is a terminal. Open one, and a shell runs in the window, in the folder that the file is in. To make one, right-click a folder in the sidebar and choose New Terminal. Or press ⌘⇧T, which makes one in the folder of the file that shows.

The file keeps what the terminal shows: its text, with its colours. So when you open the file again, you see what the terminal last showed. No shell runs then until you press Return, unless a program starts again: see below. Kero keeps each of its sessions in a file of this kind, and Ladder shows those files too.

- **Keys.** While a shell runs, the keys are the shell's. Keys with ⌘ are still Ladder's, but four of them are the terminal's. ⌘C copies the text that's selected, and ⌘V pastes. ⌘A selects everything. ⌘K forgets the lines above the cursor's line.
- **Going back.** The wheel goes back through the lines that scrolled away. So do ⇧PageUp and ⇧PageDown.
- **Selecting.** Drag to select text. Two clicks select a word, and three select a line.
- **Programs that fill the terminal**, like vim, work as they do in a terminal app. A program that asks for the mouse gets the clicks and the wheel. Hold ⇧ to select text there.
- **The shell runs on** while the window shows other files. It ends when you type `exit`, and when the window closes.
- **Programs that start again.** Some programs tell the terminal which command starts them again. An agent gives the command that opens the same session. If Ladder closes while such a program runs, the terminal starts a shell the next time you open its file, and runs the command there. A program that you ended yourself doesn't start again.
- **Levels.** ⌘E shows the file's text, with the codes that colour it.
- **Settings.** The [Terminal](settings/terminal.md) page of the settings has the shape of the caret and whether it blinks. It can also make selecting copy the text, make ⌥ the Meta key, change what the bell does, set how many lines a terminal keeps, and turn off starting programs again.

A `view` block shows the last lines of a terminal's file. It starts no shell:

```view
session.vt
```

## Slides

Press ⌃⌘⇧P to show this page as slides, for when you show a plan to someone. The window shows one part of the page at a time, with bigger text and nothing else of the app. A slide starts at each heading of level 1 or 2. A line across the page, which you write as `---`, starts one too. A right-click on the page has Show as Slides in its menu too.

Press → or Space to go to the next slide, and ← to go back. A click on the right half of the window goes on, and a click on the left half goes back. A click still ticks a to-do item and opens a link. Press esc to see the page again.

## A page as an app

The command Show As App opens the page in a window that has only the page: no sidebar, no caret, and nothing in the top bar. Drag the top bar to move the window. The blocks work as they do here, and what a block changes is saved at once. So a page with a board, a chart or a few sliders is a small tool that you leave open. Run the command in that window to change the page again.

## Extensions

An extension adds to Ladder: a kind of file, a kind of block, a kind of folder, or a viewer for a site. Mail.lad shows your email, X.lad shows x.com, and FEA.lad works out the stress in a solid part. To add one, press ⌘⇧P and run Install Extension. The list has each extension that Ladder knows, with what it does. Choose one, and Ladder gets its code, starts it at once, and adds it to the list under Extensions on your [startup page](settings/startup.md).

Each extension in that list has a box with a tick. Take the tick out, and Ladder doesn't start the extension the next time that it opens. Its files stay on your Mac, so you can tick it again later. Click an extension's name to open its folder.

Some extensions are for sale in the store on ladder.software, one at a time or in packages. Install Extension lists the packages first, each with its price, or says that you own it. To buy one, you sign in to the store. If you aren't signed in yet, the palette asks for your email address when you choose the extension. The store emails you a code, and the palette asks for that next. Then your browser shows the page where you pay. Ladder installs the extension when the payment comes through.

## Files, menus and settings

The button at the top left shows the sidebar. At its top are the files that are open, as tabs. Each file that you open gets a tab at the bottom of them, and it stays there until you close it with ⌘W. The tab of the file that shows is in the colour of the page beside it, and it joins the page at the sidebar's edge, where the sidebar's line goes round it. A page with a colour of its own, like a 3D model's or a web page's, gives the tab that colour. While the tab shows its folder's files, the line goes round them too. In agent mode the tab joins the agent's pane in the same way, since that pane is the tab's agent. Click a tab to show its file again, or press ⌘1 for the first tab, ⌘2 for the second, and so on. Hold ⌘, and each tab shows its keys at once. Press ⌥Tab for a list of all the tabs that drops down from the top left, even while the sidebar is hidden. Each tab in it has a picture of its page, as the page looked when you last saw it, and its keys, like ⌘1. A tab that you haven't looked at since Ladder opened has its icon in the picture's place. Press Tab, or ⌥Tab again, to go down it, and Return to show the tab. Press ⌘T for a new tab on the folder of the page that shows. A folder can have more than one tab, and each has an agent of its own. When you close a tab, the tab that you were on before it shows, wherever it is in the list, so ⌘W on a new tab goes back to the tab that you pressed ⌘T on. When the page has no folder, like a web page, the new tab is empty. Hold the mouse over a tab, and click the × at its right to close it, or click it with the middle button of the mouse. The × covers the right end of the tab, so nothing in the tab moves to make room for it. A tab with changes that aren't saved has a dot, and so does a page that an agent waits for. A tab shows git's letter for its file too, as the list of files does, like M for a file with changes. After its name, the tab of a file with changes since the last commit says how many lines are new and how many went, like +12 −3. Changes that you haven't saved count too. A name that's too long for its tab loses letters from its middle, like site_su…ey.md, so the counts show whole. Under its name, each tab says the folder that its file is in. The tab of a repository's own folder has the repository's branch after that, so a long branch name loses its end there and doesn't crowd the tab's name. A terminal's tab has a ring that turns while a command runs in it. A tab with an agent shows what the agent does: a ring that turns while it works, a question mark while it waits for you to allow a step or to answer its question, and a tick when it has done. The question mark stays until you send your answer. When the agent of a tab that you don't see has finished, a notification of the Mac tells you what it said last. One tells you too when it asks you to allow a step. You don't see a tab while another tab shows, or while another app or another window of Ladder is in front. Click the notification to show the tab. To turn a kind of notification off, or choose the sound that it plays, press ⌘, and go to Notifications. Right-click a tab for its file's menu. When two tabs have the same name, each shows the name of its folder after it.

The tab of the file that shows holds the files and folders of its folder. They're hidden at first. Each tab names its file's folder under the file's name. Click anywhere on the tab of the file that shows, and the tab shows the folder's path and files under it. As they open, the folder's name under the file's name moves down and becomes the path, and the file's name moves to the middle of the tab. Click the tab again to hide them. They stay shown or hidden as you go from tab to tab. Click a file in the list to show it in the same tab, or a folder to list its files. Click a folder in the path to show its page in the same tab. Click the folder at the end of the path, whose files the list shows, to hide the list. The ← and → buttons go back and forward in the tab too. A file that has its own tab shows in that tab. A click on a link shows its page in the same tab, and a click with ⌘ held opens a new tab. Press ⌘⇧\ to show the list and use it with the keyboard: ↑ and ↓ move through it, and Return opens a file or a folder. While a page that has no tab shows, such as a folder that ⌘O opened, the list is under the tabs, with no path over it.

A toast at the bottom right of the window shows only in the tab of the page that it's about. Go to another tab, and the toast hides. Go back, and it shows again. So a check of a circuit board that failed while you looked at a different page waits in the board's tab. A short message, like "Exported the board", waits too, and its few seconds start when you go to its tab. A toast that's about no page, like news of a push to GitHub, shows in every tab. When several toasts are in a pile, click it, or its count, like +2, to spread it out.

A page has its outline at the right of the window, in a panel like the sidebar: its headings and its components, such as a slider, a sheet or a spreadsheet, from the top. A file of code has its sections and its functions there, and an HTML file the headings of the page that it makes. The outline reads along with you. A dot on the line at its left shows where you're reading, and its head says how many minutes the rest of the page takes to read. As you scroll, the dot follows the top of the window, and at the foot of the page it's at the last section. When you click or type in the page, the dot goes to that place, till you scroll again. Click a heading or a component to glide the page to it. The arrow at the right of a heading shows when the mouse is on it, and hides the headings under it. The page's text keeps clear of the outline, and the page has no scroll bar while the outline shows, as the outline shows where you are. The button at the right end of the top bar hides the outline and shows it again. Ladder keeps your choice for every page and every window, in agent mode too.

A file that isn't text shows as what it is, and it has the whole window under the top bar. A picture opens in the image editor, and a PDF file in the PDF editor: see [Image projects](#image-projects) and [PDF files](#pdf-files). A video has black round its picture, and its controls lie over the foot of the picture while the mouse moves. F makes it fill the screen. A 3D model turns as you drag it.

Over the list are the names of the folders on the way to it. Click a name to open that folder in the page: its own page, like a desktop's, or else a table of its folders and files. The table has the size of each folder and file, and when it changed. Its icon shows its kind. The one that changed last is at the top. A folder's size is of every file in it, however deep, and its time is when anything in it last changed. Click a column's heading for its menu, to choose an order or to show fewer rows. In the menu of the heading over the icons, tick the kinds to show, as the Finder names them. In the Name menu, type words that a name has. In the Size menu, type the two ends, like 10 MB and 2 GB. In the Modified menu, type them as the column writes times, like 3 days ago, or as days, like 1 Nov 2026. Tab goes from one end to the other. A funnel marks a column that shows fewer rows, and Show All over the rows shows every row again. Return closes the menu, and esc puts back what the column had. To find a row, type its name on the folder's page. A field over the headings shows what you type. Only the rows whose names have those letters, in that order, show. The letters don't have to be side by side: fpg finds folder_page.jl. The best match is at the top, with its matching letters in bold. Press Return to open it, or ↑ and ↓ to choose another row. Esc ends the search. It looks only at the folder's own rows, not in the folders inside it. Press ⌘⇧H to open your home folder from any page. To make a folder a favourite, right-click it in the list and choose Add to Favourites. Or press ⌘⇧P and choose Add To Favourites for the folder that you're in, or the folder of the page that shows. The row in the list names that folder. Then press ⌘⇧P and choose Go To Favourite to open it from any page. Click a folder in the table to open it, and a file to see it, in the same tab. Right-click a row for the menu of its folder or file. Its Rename puts the name in a field in the row: type the new name and press Return. Right-click where no row is, like under the rows or beside them, for the menu of the folder itself. Its New Page, New Folder and New File make one in the folder, with its name in a field in its row: type the name and press Return. A new file has no ending, so type all of its name, like data.csv. New Symlink makes a link to a site, a file or a folder: see the paragraph about links to sites. The menu also makes a terminal or an agent session in the folder, sorts the rows, and shows the hidden files. To choose more than one row, hold ⌘ as you click each one, or hold ⇧ to choose every row up to the one you click. Or drag a box over the rows, from a row past its name, or from beside or under the rows. Drag a row by its icon or its name onto a folder's row to move it into that folder, with the other rows that you chose. Drop it on a folder's name in the path at the top of the window to move it up. Hold it still over a folder for a second, and that folder opens, so you can drop it there. Hold it over the › at the end of the path, and the list of the folder's folders opens, to drop it on one of them. Links to it in your pages follow it. Press esc during the drag to leave it where it is. A right-click on one of the rows that you chose shows each item of their own menus that's for all of them, like Duplicate, Copy Path and Move to Trash, and does it to them all. ⌘A chooses every row, ⌘⌫ moves the rows that you chose to the Trash, and esc chooses none. While another page shows, click the last name to open its folder again.

Hold the mouse over the file's name at the top of the window, and the name grows into its path, like `~ › Desktop › Canon › Quotes.md`. Click a folder in the path to open it in the page. Click a › for a list of what's in the folder before it, and type to narrow the list. Rest the mouse on a folder in the list, and a list of what's in that folder opens beside it. Click a file to show it, or a folder to open it. Each opens in the same tab. Click the file's name in the path to pin the path open. It moves to the middle of the bar and loses its border and shadow, as part of the bar. It stays while the mouse is elsewhere and while you go from folder to folder. Click the name again to let the path close. Ladder remembers the pin: each window has it, and it's still pinned the next time you open the app. So you can go anywhere from the top of the window, with the sidebar hidden.

After the file's name, the top bar shows where the caret is: the headings over it, and the component that it's on, like `welcome.md › H2 › Sheet`. When the caret is in inline code, a link or bold words, the bar ends with that too, like `welcome.md › H2 › Code`. A heading shows as its mark, like H2, to keep the bar short. Click a heading in the path to go to it.

In the path, click the › after the file's name, or after a heading, to search what's in the file or under the heading. ⌘F opens the search of the whole file, with the words you selected in it. At first the search lists the headings and the components there. Click one to go to it. Type words, choose kinds of thing with the Kinds button, or do both. With kinds and no words, the search lists every thing of those kinds, like every to-do item that isn't ticked, or every sketch. Each kind that you choose shows as a chip in the search. Click a chip to take it away. Each word that you typed has a yellow mark under it in the rows, so you see why a row is there.

↑ and ↓ pick a row, and Return or a click shows it. Tab opens the list of kinds, and Esc closes the search.

For more room for the page, choose Always or In full screen only for Hide the top bar in [Settings](settings/settings.md#top-bar). While the bar hides, the page goes up to the top of the window. Rest the mouse at the window's top edge, and the bar slides down over the page. It slides back up when you move the mouse off it.

To tell Ladder's makers what's wrong, what's missing or what you like, press ⌘⇧P and choose Feedback. Ladder makes a page in its feedback folder and shows it in a tab. Write on it for as long as you want: it's a file like any other, and it's still there tomorrow. When it's ready, click Send at the end of the page. Ladder sends the page's words to its makers, with its own version, the version of your macOS, and the address on the page's `Answer me at:` line. That line starts with the address that you signed in to the store with, and you can change it or clear it. Nothing of your other pages goes. Then the page says when it went. If Ladder can't reach ladder.software, it starts an email with the same words in your mail app, and you send that. The Send button is code of the page itself: press ⌘E on it to read it. The pages are in the folder `feedback` of Ladder's folder in `~/Library/Application Support`.

The list leaves out hidden files and folders, the ones whose names start with a dot, like `.media`. To list them too, click the eye beside the button at the top left, or press ⌘⇧. as you do in the Finder. Click the eye again to leave them out.

To leave out a file or a folder that you never look at, like `~/Movies`, right-click it and choose Ignore. Ladder remembers it, and treats it as a hidden file from then on: the lists of a folder leave it out, and the searches don't look in it. The eye shows the files that you ignore too, fainter than the others. Right-click one and choose Stop Ignoring to show it again. The page [Ignored files](settings/ignored-files.md) lists all of them, a path on each line. Delete a line there and save the page, and Ladder shows that file again. A line there can also be a pattern: `- *.bak` ignores each file whose name ends with .bak, in every folder.

Click a file in the list that isn't Markdown to see it in the page. A file of text, like HTML, CSS, a script or a file of settings, shows its text, and you change it as you change a Julia file. Return starts the new line under the one before, and one step further in after a line that opens a block, like `p {` or `<div>`. A bracket comes with the one that closes it, and Return between the two puts the closing one on a line of its own. The same goes for a tag and its end, like `<div></div>`. Tab and ⇧Tab move a line in and out. In a file that's indented with tabs, like a Makefile, a step is a tab, and each tab shows as wide as a step. ⌘S saves the file, with its lines ended as they were. A file that your Mac marks as read-only, or that isn't text, is only shown, so the top bar has a lock. So is a file with a line of more than 2,000 characters, like a script that a tool squeezed onto one line, and the top bar says that its long lines are cut short. Hold the mouse over the lock and it says "Read only". A picture, a model, a sound, a video, a PDF and a CSV file each show as what they are.

A CSV file shows as a table that you can change. Click a cell and type. Return keeps what you typed and goes to the cell below, Tab goes to the next cell, and Esc puts back what the cell held. Return in the last row starts a new row. Right-click a row to add a row or delete it. Click a heading for its menu, which sorts the rows, shows fewer of them, and renames, adds or deletes a column. ⌘Z takes a change back, and ⌘S saves the file. Ladder works out what each column holds: numbers, days, yes or no, or text. A heading of numbers, days or yes or no has a small picture of its kind. Days sort by their date, however the file writes them. Numbers and days have two fields in the menu, which show only the rows between two values, like 10 and 50, or 1 Nov and today. Text sorts with its numbers in order, so "item 2" comes before "item 10". Try it with [costs.csv](costs.csv). A JSON file shows as a tree of its values, and so does a TOML file, like a Project.toml, with its keys in the order that the file has them. A file of text, a CSV file and a JSON file have a ladder in the top bar. Hold the mouse over the ladder and it runs on down, with a rung for each of the file's levels and a tag with the level's name beside it: its bytes, its text, and over those the table of a CSV file or the tree of a JSON or TOML file. Click a tag to go to its level. A level can show in more than one way, and then its rung has a tag for each way, side by side. A file's bytes show in hexadecimal or as bits, so the bottom rung has Hex and Bits. The rows of a CSV file and the values of a JSON or TOML file show as a tree, as a table or as a chart, so the top rung has Tree, Table and Chart. Click a tag to see the level that way, or press ⌘⌥E for its next way. Each level comes back in the way that it last showed in. The table of a JSON or TOML file has a row for each thing in its list, and it's only shown: you change the file in its text. The chart has the two buttons of a chart in a page, which choose its kind and its columns, and it keeps them while the window is open. An HTML file has its page over its text, and an SVG picture has the picture. You can change the text of each, and a step up to the page, the tree or the picture saves your change first, so it shows there. A file of Julia code, which you can change, has a ladder too. Its levels are of what the code comes to when you run it with ⌘Return. At the top, the box after the code shows its value. Go down a level and the box shows the code as Julia infers it, then its LLVM code, then its assembly. A `julia` code block of a page has the same levels, while the caret is in it. Any other file is a binary file, and a button shows its bytes in hexadecimal. The button at the top right opens the file in the app that your Mac uses for it.

At the level of its bytes, a file shows what each byte is. The digits of a byte have the colour of its kind: a letter, a digit, a mark, a space, the end of a line. At the right are the same bytes as characters, and in a file of text each has the colour that it has one level up. A character that takes more than one byte, like é, shows once, with a line under its bytes. Hold the mouse on a byte, and its character lights up. Select bytes at one side, and they're marked at the other. The top bar says which byte the mark is on and what number it is, and for 2 to 8 selected bytes it says the whole number that they make. To change a byte, click a digit and type another. At the right, type a character. The arrow keys move the mark, ⌘Z takes a change back, and ⌘S writes the changed bytes to the file. A file that your Mac marks as read-only doesn't change. The strip at the right is a picture of all the bytes, a dot for each, with a box around the part in the window. Click it or drag in it to go to another part. Hold the mouse on it, and a tooltip says what each colour is and which byte the mouse is on. In a folder that git keeps, click the button at the top right that shows what changed in the file. The bytes of each line that changed since the last commit turn green. The bits work the same way, a bit at a time: click Bits beside Hex on the bottom rung, or press ⌘⌥E.

A Markdown page or a file of code that your Mac marks as read-only shows as it always does. Ladder doesn't change it, and the top bar has a lock. Take the mark off in the Finder's Get Info window, and you can write in the page again.

Right-click a file or a folder in the list to rename it, duplicate it, copy its path, show it in the Finder or move it to the Trash. A folder goes to the Trash with everything in it. A folder's menu also makes a new page or a new folder in it, and opens it in a new window. A file's menu also opens it in a new window or in the Mac's app for it. Right-click under the list to make a new page or folder in the folder that the list shows. Right-click the file's name at the top of the window for the file's menu.

A folder can have colours of its own. Right-click it in the list, or where no row is on its page, choose Theme, and choose Sepia, Paper or Night. Every page in the folder, and in the folders inside it, then shows in those colours. So do the sidebar, the top bar and the agent's pane while such a page shows. Other pages keep the theme that you chose in [Settings](settings/settings.md). A folder inside can have colours of its own too, and the nearest folder with a theme wins. To take a folder's own colours away, choose the last item of Theme, like Same as Everywhere. The Theme command in the palette (⌘⇧P) asks where first: in the folder that the window is in, or Everywhere. In a folder that has its own colours, it starts with that folder. Choose Everywhere to change the theme of Settings instead. The folder then keeps its own colours, and a toast says so. Ladder writes the theme in the folder's `.ladder` file, as a line at its top, like `theme: night`. So the colours go with the folder to a copy of it, or to another Mac.

When you rename a file or a folder, or move it to another folder, Ladder changes the links to it in the other pages of the project, as Obsidian does. So `[[Ideas]]` becomes `[[Thoughts]]`, and `[see](Ideas.md)` becomes `[see](Thoughts.md)`. A link keeps its words after the | and its heading after the #. Ladder doesn't change a link in a code block. A toast at the bottom right says how many links changed.

A folder can show as a desktop: an icon for each folder and file in it, on your Mac's wallpaper. The icons have the size and the order that the Finder gives the icons of your Mac's desktop. To make a folder a desktop, put a file called `.ladder` in it that ends with this block, and click the folder in the list.

````markdown
```julia
Ladder.DesktopDirectory
```
````

Click an icon to choose it, and click it twice to open it in the page, as the Finder opens a folder in its window. ← goes back to the desktop. Hold ⌘ to choose more than one, or drag from the wallpaper to choose the icons in a box. Right-click the wallpaper to choose how the icons are laid out, as you do on the Mac. Sort By keeps them in an order. With None or Snap to Grid, you drag each icon to where you want it, and Ladder keeps its place. Clean Up puts the icons back in the grid. Drop an icon on a folder to move it into that folder. Right-click an icon for the menu of its file. Ladder's layout is its own: macOS doesn't let another app move the icons of the Mac's desktop, so those stay where they are.

Ladder knows some folders by itself, and shows each in its own way:

- **A folder that git keeps**, which is a folder with a `.git` in it. In the list, each file with changes since the last commit has a letter after its name: M for changed lines, A for a file that the next commit adds, U for a file that git doesn't keep yet, and R for a new name. A folder with such a file in it has a dot. Move the mouse over a letter or a dot, and a tooltip says what it means. To throw away the changes to a file with an M, right-click it and choose Undo Changes. The file goes back to what the last commit has. Ladder moves the changed file to the Trash first, so you can still get your changes back from there. A page with changes that aren't saved, which the top bar marks "— edited", has Undo Changes in its menu too, in the top bar and in the list. If git has no M for its file, Undo Changes throws away only the changes that aren't saved, and ⌘Z brings them back. Click the repository's name at the top of the list to see its page: the table of the folders and files in it, as any folder has, each with its letter. Click the git button at the right end of the top bar to see git's panel over the right of the page. It has the branch, the files with changes, and the last commits. It stays open while you go to the repository's files and folders, and it's shut again when you next go into a repository. The last commits come from every branch, with the tree that they make at their left: each branch has a lane and a colour, and a line goes down from each commit to the commit that it was made on. A branch's name or a tag is over the commit that it points to, and a ring marks the commit that's checked out. Click a commit to see its page. It has the commit's message, who made it and when, and the lines that it changed in each file. Click a file in either place to see it. Click the branch's name at the top of the panel for a list of the branches, with a field to find one. Click a branch to switch to it. Type a name that no branch has, and the list has a row that makes a new branch with that name. Tick the box at the left of a changed file in git's panel to put it in the next commit, and click Commit at the right of the Changes heading to commit the ticked files. With no file ticked, the button says Commit all, and commits every changed file. An agent writes the message, as for the Commit button in the top bar. Click Push at the right of the branch's name to send the branch's new commits to the branch that it follows, like origin/main, and Pull to bring that branch's new commits here. Each button has the number of commits that it would send or bring after its word. When each has commits that the other hasn't, an arrow at the right of Pull shows the ways to join them: merge, which adds a commit that joins the two, or rebase, which makes your commits again after the other branch's. When both change the same lines of a file, Ladder undoes the merge or the rebase, and says which files those are. The command palette (⌘⇧P) has Push and Pull too, wherever the file or the folder that shows is in a repository, and Merge and Rebase while the two branches have gone apart. The git button at the right end of git's panel hides the panel again. While a file that shows has changes since the last commit, the top bar has two more buttons. The first shows what changed in the file itself: the lines that are new or changed have a green background, and the lines that went show in red under the line before them. You can go on typing, and the marks follow. Click Put back at the right of a change to put the last commit's lines back, and press ⌘Z to take that back. Click the button again to hide the marks. The second commits the file, with a message that the agent that Settings chose writes in a few seconds. Claude Code writes it unless you chose another, like Grok. In agent mode, once you have talked with the agent beside the page, that agent writes the message instead, because it knows why the page changed. You see the request and the message in the conversation. If the agent is still working on something, the commit waits until it has finished. The arrow beside it opens a list of the ways to commit: this file, part of this file (tick the changes, then click the button), or every file that changed. Turn on Write the message myself in that list, and each way asks for your words. In a folder that holds repositories, each one has its branch after its name. A long branch name loses its end, so the folder's name and the count of its changed files show whole. Ladder changes a repository only when you commit, tick a file, undo a file's changes, pull or push.
- **A folder of notes**, which is a folder with an `.obsidian` in it. Under the text of each page, "Linked from" lists the pages that link to it. Click the line over the list to see the folder's own page: the pages that changed last, the names that pages link to and that no page has yet, and the pages that no page links to. Click a name with no page to start that page.
- **Downloads.** The newest file is first, in the groups of days that the Finder has. A file that a browser saved has the site that it came from after its name.
- **Pictures.** The pictures show as a grid, the newest first, with the month over each group. The folders in it come first. Type in the field over the grid to leave only the pictures that have what you typed, in their names or in the words that they show, like the text of a screenshot. Your Mac reads the words of each picture the first time that you type there, which takes a part of a second for each picture. When photos say where they were taken, as a phone's photos do, a map over the grid has a dot for each one. Click a dot to go to its photo. The folder that your Mac saves screenshots to, and a folder called Screenshots in Pictures, show their pictures by the day.
- **News**, the folder News in your home folder: a newspaper that agents write for you. See below.
- **The Trash.** Your home folder lists it. Each thing has the folder that it was in. Choose one and press ⌘⌫, or right-click it and choose Put Back, to move it back there. Ladder never empties the Trash. The Finder does that.

In Downloads, Pictures and the Trash, click a line or a picture to choose it, and click it twice to show it. Hold ⌘ or ⇧ to choose more. The arrow keys go from one to the next, Return shows what's chosen, and ⌘⌫ moves it to the Trash. Right-click for the menu of the file.

To show another folder in one of these ways, open a file of the folder, press ⌘⇧P and choose Show Folder As. Choose the kind from the list: Desktop, Notes, Blog, Downloads, Pictures, Screenshots or News. Ladder writes the file `.ladder` in the folder, and the window shows the folder in its new way. Plain takes that file away, and the folder is as the Finder has it again. A folder with a theme of its own keeps the file, with only the line of its theme.

Other people can write a kind of folder and keep it on GitHub. To use one, type its address in place of a kind from the list, like `github.com/jkroso/Media.lad`, which shows a folder of films as a page of posters. Ladder gets the code from GitHub the first time.

A folder that shows as a **Blog** puts itself on the web, and its pages look as its site does. Each page in the folder is a post. A folder inside the blog is a section of it. A post's front matter can have a `title`, a `date` like 2026-11-20, and `draft: true` for a post that stays out of the site. Front matter between lines of `+++`, like `complete = false`, works too. Without a date, a post has the day that its file was made.

Click the blog or one of its sections in the sidebar, and the page shows it as its site does. At the top is the folder's `Readme.md`, or the blog's `index.md`. Under it is a list of the folder's files and folders: what each is about, how big it is, and when it was made and last saved. The list leaves out hidden files, and the names that the folder's `.gitignore` or `.canonignore` lists. A section with its own `index.md` shows only that page, with no list, as its site does. A Readme isn't a post. The front page's front matter can say where the site is, like `site: https://me.example.com`. A folder's page doesn't show its front matter, as its site doesn't. Press ↑ on the page's first line, and the front matter shows. Press Return to change it.

Every page in a blog is set in Literata, on the site's cream paper, as wide as the site's text. A book review shows its title, its stars and its year at the top. A book review is a page in a folder of reviews: a folder whose `.ladder` page has `Ladder.BookReviewDirectory` in a julia block. A file that ends in `.review` is a review too.

The top bar of a page in a blog has three buttons:

- **Publish** makes each post a page of HTML in the folder `docs`, with a first page that lists the posts, and copies the pictures that the posts show. If git keeps the folder and it has a remote called `origin`, Ladder then commits the folder `docs` and pushes it. It commits nothing else, so a draft stays on your Mac.
- **Open Site** shows the page that's in the window on the site, in your browser.
- **New Post** starts a page in the folder that shows.

GitHub serves the site when the repository's settings say so: under Settings, then Pages, choose the branch `main` and the folder `/docs`. You do that once.

A blog can make its site and send it with a script of its own. Put the script in the blog's folder at `.bin/publish`. Then **Publish** runs that script, and Ladder writes no `docs`. After the script has done its work once, the list says which posts were made or changed since. The posts of such a blog are also its book reviews, the files that end in `.review`, and its pages of Julia code, the files that end in `.dom.jl`.

A folder that shows as **News** is a newspaper that agents write for you. Press ⌘⇧P and choose Open News to make the folder News in your home folder and show it. Then click Interests, at the right of the top bar. It shows the page `Interests.md`, which says the kinds of news that you want. Write a heading for each kind, like `## AI`, and under it say in your own words what to look for, and what to leave out. The heading is the name of its section in the paper. What comes before the first `##` heading is for your own notes.

Once a day, when the folder's front page shows, the agent that [Settings](settings/settings.md#news) chose reads each section of `Interests.md`, searches the web and writes the day's articles. To get the news again now, click the round arrow at the right of the top bar. It turns while the agents work, and a click on it then stops them. The front page says what each agent is doing, and what went wrong. Each day's articles go in a folder named by the day, like `2026-11-25`.

The front page looks like a newspaper's: the folder's name at the top, then the most important story with its first paragraphs, the next stories beside it, and the rest in columns. The earlier days follow, with their headlines. Click a story to read its article. Ladder deletes each article after a week. Settings can keep the news for longer, or for ever. To keep one article, move it out of its day's folder. In a wide window, the front page stays as wide as a newspaper's, in the middle.

### Your marks, and the reporters

At the top of each article are two buttons: Liked it and Didn't like it. A click writes your mark in the article's front matter, as `liked: yes` or `liked: no`, and a second click takes it off. To mark a story without opening it, right-click it on the front page and choose Liked It or Didn't Like It. The mark that the article has now has a tick. The story on the front page shows your mark with a small hand.

What you open is a kind of feedback too. When you click a story on the front page, Ladder writes `read:` and the time in its article. Ladder keeps what you did with each article in the file `feedback.csv` in the folder, also after the article has gone. It has a row for each article that you opened or marked, and for each article of an earlier day, so it also says what you didn't open. Ladder's agent reads it for its section, and so can an agent of your own.

Each article's `by` is its reporter: an agent, or the author of a feed's post. Each agent reads `feedback.csv`, so it learns which of its articles you liked and which you read. So agents compete for your attention, as reporters compete for a newspaper's front page.

### Talk with Grok about the news

When you open a folder of news, Ladder starts Grok behind the page, to talk with about what you read. On any article, select words, right-click and choose Ask Grok…. Its answer shows under the words, and you can ask more there. It's one session for all your reading, so it remembers what you asked before, on any article. Grok reads the article, and searches the web or X when the article doesn't say.

It's a session like the ones under [Work with an agent](#work-with-an-agent). Its file, `Talk with Grok.chat` in the folder of today's articles, keeps the whole talk. Open it to read it, or to talk with Grok there. A talk that the day already has goes on when you open the news again. It goes when that day's articles go. The front page has a tab in the sidebar, as a file has, and Grok ends when you close that tab. [Settings](settings/settings.md#news) can turn Grok off.

### Feeds

To list RSS and Atom feeds, press ⌘⇧P on the front page and choose Show Feeds. Ladder makes the page `Feeds.md` in the folder, which says what to do. Put each feed's address on a line, under a heading with the name of the section that its posts go in:

```markdown
## AI

- https://simonwillison.net/atom/everything/
```

A line that says `Apple Podcasts` puts in the paper each new episode of the shows that you follow in Apple Podcasts. Ladder reads them from the Podcasts app's library on this Mac, so it needs no feed's address. Each episode is an article by its show, made from its show notes, and its link opens it in Apple Podcasts.

Ladder gets each feed every hour while the front page shows, and when you click the round arrow in the top bar. Each new post becomes an article by its author, in the folder of the day that it was posted. A feed with no heading over it gets a section with the feed's name. Ladder remembers each post that it wrote, so a post that you delete doesn't come back.

### News from another agent

Another agent can write the articles, like one that runs on a server. In [Settings](settings/settings.md#news), set "Ladder's agent gets the news" to Never. Then Ladder won't start an agent automatically, and the front page shows what the other agent writes. Clicking the round arrow still gets the news when you ask.

Ladder keeps a file called `AGENTS.md` in the folder, which tells the other agent what to write and where. Many agents read a file of that name by themselves when they start in a folder. Tell any other agent to read it first. Ladder keeps the file up to date while its first line says so. To change the file yourself, delete that line first, and Ladder leaves it as it is.

The agent writes each article as a Markdown file in the folder of its day, like `2026-11-25/A rocket lands on its tower.md`:

```markdown
---
title: A rocket lands on its tower
section: Space
summary: The tower's arms caught the booster as it fell.
importance: 7
date: 2026-11-25T07:30
by: Grok
---

The article's paragraphs.

## Sources

- [example.com](https://example.com/rocket)
```

The title and the section are what make the file an article, and the section is the name of one of the headings of `Interests.md`, or of `Feeds.md`. The summary shows under the headline. The importance, from 1 to 10, puts the stories in order: the most important is the lead story. Without one, a story has 5. The date is when the agent wrote it, and Ladder deletes the article a week after that. Without a date, the article has noon of its folder's day.

You can write the file `.ladder` yourself too. It ends with a block like the one for a desktop, with `Ladder.NotesDirectory`, `Ladder.BlogDirectory`, `Ladder.DownloadsDirectory`, `Ladder.PicturesDirectory`, `Ladder.ScreenshotsDirectory` or `Ladder.NewsDirectory`. Show Folder As leaves a file that you wrote as it is.

The code of a `.ladder` page can make a kind of folder of its own too: a type under `Ladder.AbstractDirectory`, which the page ends with. Methods for that type say how the window shows the folder and what's in it. `Ladder.page_view` gives what the page shows. `Ladder.side_menu` gives a side menu of the folder's own, which takes the sidebar's place. `Ladder.compact_width` says how wide that menu stays while the sidebar is closed, for a menu with a compact form, like a rail of icons. The top bar then has no button of its own for the sidebar, and `Ladder.side_button` gives the menu's own. `Ladder.bread_crumb` gives what the middle of the top bar shows, in place of the file's name. `Ladder.window_view` makes all that the window shows.

If the code of a `.ladder` page, or of your [startup page](settings/startup.md), stops with an error, a red toast at the bottom right of the window says which line stopped and why. The toast stays until you click its ×, or until the page runs again with nothing wrong.

A zip file shows what it holds, without being unpacked: its folders and files, each file with its size and when it changed. Click a folder to open it, and click a file to see that one file. Ladder doesn't change a file that it shows from a zip file. Click Unpack to unpack the whole file beside itself, as two clicks in the Finder do.

A SolidCraft design, a file whose name ends in `.sc`, opens in an editor of its own: see [SolidCraft designs](#solidcraft-designs).

A file whose name ends in `.vt` opens as a terminal: see [Terminals](#terminals).

A file whose name ends in `.chat` opens as a session with an agent: see [Work with an agent](#work-with-an-agent).

[The menu of a right-click](#the-menu-of-a-right-click) has an item called Insert, which adds a new block where you clicked: a heading, a list, a to-do item, a table, a sheet, a spreadsheet, a diagram, a takeoff, a schedule, a chart, a board, a calendar, a sketch, a canvas, a live block and more.

A file can start with front matter: lines like `title: Notes` between two lines of `---`. Ladder shows it as a block of its own, as at the top of this page. To see how many words a page has, press ⌘⇧P and run Word Count. It leaves out the front matter and the comments, and it also says how many characters the page has and how long it takes to read. To print the page, press ⌘⇧P and run Print. The Mac's print panel shows the page as it's drawn for paper.

Press ⌘, to open [the settings](settings/settings.md) in a tab: the colours, the font and its weight, the size of the text and the width of the page. A button there makes Ladder the app that opens your Markdown files. Links at the top of that page go to the other pages of the settings. [Code editor](settings/code-editor.md) has the settings for code: its font, its weight, its size, its indent, its line numbers and whether a long line wraps. [Terminal](settings/terminal.md) has the settings for a terminal, like the shape of its caret. [Key bindings](settings/key-bindings.md) has the keys of each command. There you can choose the keys of VS Code, Sublime Text or Emacs, or click a command and press the keys you want for it.

The Ladder app updates itself. It gets a newer version while you work, and the new version takes the place of this one when you quit. A box at the end of the settings turns that off.

A window with changes that aren't saved asks about them before it closes: Save, Don't Save or Cancel. It asks when you click its red button, when ⌘W closes it, and when you press ⌘Q to quit Ladder. When the settings say to save a page as you leave its window, it saves the pages and doesn't ask. It still asks about a design, a video, a picture or a PDF.

When you open Ladder again, it opens where you were when you quit: the file or the folder that the front window showed, with the caret and the scroll where they were, and with the tabs that it had open. If you closed the file and its folder with ⌘W, it opens that folder. The first time, it opens your [startup page](settings/startup.md). It opens that page too if the file or the folder is gone, or if Ladder stopped before you quit it.
