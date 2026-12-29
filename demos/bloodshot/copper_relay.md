# Copper Relay

At 120 BPM the pin leaves on beat one and touches the receiver on beat three. The same contact time starts the lamp and the flash.

```result
beat = 0.5s
contact = 3beat
backdrop = RadialGradient((480, 55), 600,
  colorant"#1d222a", colorant"#1c2028", colorant"#181c23", colorant"#14171d", colorant"#0f1115",
  grain=0.08)
relay = Video((960px, 540px, 5beat)) do t
  travel = over(t, beat, contact - beat, ease=x -> x^2)
  pin = mix(210, 750, travel)
  since_hit(d) = over(t, contact, d, ease=identity)
  lamp = since_hit(0.064s)
  flash = since_hit(0.034s) * (1 - since_hit(0.45s))^3

  dull, copper, paper = colorant"#474b50", colorant"#ff974c", colorant"#f6f0da"
  rim(x, colour, opacity=1) = Circle(at=(x,0), r=34, width=4, colour=colour, opacity=opacity)
  tick(x, h) = Line((x, 28) => (x, 28+h), width=1, colour=dull)
  caption(x, text) = Label((x,-73), text=text, font="Helvetica Neue", size=19, colour=paper)

  Plane(x=(0,960), y=(-270,270), width=960px,
    backdrop,
    Line((192,0) => (768,0), width=2, colour=dull),
    [tick(mix(158, 802, i/10), i == 5 ? 15 : 7) for i in 1:9]...,
    RadialGradient((158,0), 68,
      colorant"#ffd59b00", colorant"#ffd59b05", colorant"#ffd59b10", colorant"#ffd59b04", colorant"#ffd59b00"),
    RadialGradient((802,0), 68,
      colorant"#ffad7200", colorant"#ffad7205", colorant"#ffad7215", colorant"#ffad7204", colorant"#ffad7200",
      opacity=lamp),
    rim(158, paper), rim(802, dull), rim(802, copper, lamp), rim(802, paper, flash),
    Dot((802,0), r=12, colour=dull, glow=false),
    Dot((802,0), r=12, colour=paper, opacity=lamp),
    RadialGradient((pin,0), 44, colorant"#ff783524", colorant"#ff783511", colorant"#ff783500"),
    Dot((pin,0), r=16, colour=copper, glow=false, blur=t < contact ? 1.2sqrt(travel) : 0),
    caption(158, "Send"), caption(802, "Receive"))
end
```
