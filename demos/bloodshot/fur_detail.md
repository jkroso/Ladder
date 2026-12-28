# Fur detail

Each of 1,536 guides bends eight hairs over the sphere. The pose stays still for one second. Each frame takes a fresh sample of the light between the hairs.

```result
skin = Material((0.075,0.027,0.018), roughness=0.85)
core = Lathe([(cospi(i/64), sinpi(i/64)) for i in -32:32], material=skin)
blonde = Material((0.22,0.078,0.032), roughness=0.29)
coat = Fur(1536, material=blonde, strands=8, radius=0.00265, spread=0.04, clump=0.75, frizz=0.18) do i
  y = (i-0.5)/768 - 1
  r = sqrt(1-y^2)
  angle = (i-1) * π * (3-sqrt(5))
  sn, cs = sincos(angle)
  normal = (r*cs, y, r*sn)
  wave = sin(35.3angle)
  twist = 0.093 + 0.046wave
  bend = (-twist*sn - 0.084y*cs, 0.084r, twist*cs - 0.084y*sn)
  root = 0.988 .* normal
  mid = 1.071 .* normal .+ 0.25 .* bend
  tip = (1.133 + 0.033wave) .* normal .+ bend
  root, mid, tip
end

camera = Camera(position=(0,0,4.6), fov=32)
key_light = AreaLight((-2.2,4.4,3.3), width=2.4, power=(224,188,150))
rim_light = AreaLight((2.25,1.15,-2.0), width=2.8, height=4.5, power=(235,324,394))
Video((320px,240px,1s)) do t
  Scene(camera, core, coat, key_light, rim_light, environment=(0.016,0.023,0.034),
    samples=32, bounces=2, seed=29 + round(Int, 60t/s))
end
```
