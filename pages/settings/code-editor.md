# Code editor

These settings say how code shows, in a file of code and in a code block on a page. Each one changes every window as you choose it.

The other settings are on the [Settings](settings.md) page.

## Files of code

These three are for a file of code or of text, like a `.jl` file.

```ui
Column(Alignment.Start, child_gap=12px,
  Checkbox(label="Wrap long lines", checked=code_wrap(), onchange=box -> code_wrap!(box.checked)),
  Checkbox(label="Show line numbers", checked=code_numbers(), onchange=box -> code_numbers!(box.checked)),
  Checkbox(label="Shade the line the caret is on", checked=code_shade(), onchange=box -> code_shade!(box.checked)))
```

With Wrap long lines on, a line that's too long for the window goes on under itself, one indent further in than the line starts. With it off, the line goes on past the right edge of the window. Move two fingers sideways on the trackpad to see the rest of it, or hold ⇧ and turn the mouse's wheel. The page also moves sideways to keep the caret in sight.

## Line-length guide

```ui
guides = [0, 80, 92, 100, 120]
RadioGroup(labels=["None", "80", "92", "100", "120"], selected=something(findfirst(==(code_guide()), guides), 1),
           onchange=group -> code_guide!(guides[group.selected]))
```

A file of code gets a faint line down it after this many characters, so you can see when a line gets too long. Julia's own code keeps its lines to 92 characters.

## Indent

```ui
widths = [2, 4]
RadioGroup(labels=["2 spaces", "4 spaces"], selected=something(findfirst(==(code_indent()), widths), 1),
           onchange=group -> code_indent!(widths[group.selected]))
```

This is for all code, in a file or in a code block on a page. Tab moves a line in by this many spaces, and ⇧Tab moves it back out. A new line after one that opens a block starts this much further in. Backspace in the spaces at the start of a line takes away this many.

## Code font

```ui
fonts = code_fonts()
Box(width(300px), Dropdown(options=fonts, families=code_family.(fonts), selected=something(findfirst(==(code_font()), fonts), 1),
                           onchange=dropdown -> code_font!(dropdown.options[dropdown.selected])))
```

This is for all code, in a file or in a code block on a page. The list has each font on this Mac whose letters are all one width.

## Code weight

```ui
weights = code_weights()
length(weights) < 2 ? Text("$(code_font()) has one weight for code: $(code_weight()).", size=page_text_size() * 1px) :
  Box(width(300px), Dropdown(options=weights, selected=something(findfirst(==(code_weight()), weights), 1),
                             onchange=dropdown -> code_weight!(dropdown.options[dropdown.selected])))
```

This is for all code too. The list has the weights that the code font has, up to Semibold, by the names that the font gives them. Code starts in Light, so that it reads lighter than the page's text.

If the font doesn't have your weight, code shows the font's nearest weight. Menlo, for example, shows Regular in place of Light. Ladder keeps your choice for the next font that has it.

## Code size

```ui
Slider(value=code_text_size(), min=10, max=30, step=1, format=size -> round(Int, size),
       onchange=slider -> code_text_size!(slider.value))
```

This is for all code too. The number is the height of code in pixels. Code grows and shrinks with the page's text, when you change Text size on the General page or press ⌘+ and ⌘-.
