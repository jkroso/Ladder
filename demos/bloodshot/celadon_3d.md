# Celadon in 3D

Turn a cross section around the vertical axis, then lift the camera over the lip. Each pair gives a radius and a height.

```result wide
profile = [
  (0,0.064), (0.48,0.064), (0.52,0.048), (0.54,0.003), (0.55,0), (0.61,0),
  (0.62,0.008), (0.627,0.077), (0.66,0.114), (0.733,0.16), (0.815,0.26),
  (0.90,0.40), (0.97,0.59), (1.011,0.82), (1.036,1.06), (1.051,1.275),
  (1.049,1.287), (1.042,1.297), (1.028,1.304), (1.013,1.302), (1.002,1.294),
  (0.996,1.28), (0.979,1.061), (0.95,0.83), (0.901,0.61), (0.839,0.45),
  (0.758,0.33), (0.672,0.255), (0.56,0.204), (0.41,0.179), (0.27,0.172), (0,0.172)]
ceramic = Material((0.219,0.415,0.36), coat=0.36)
brass = Material((0.76,0.39,0.122), metal=1, roughness=0.23)
slate = Material((0.029,0.038,0.057), roughness=0.69)
cup = Lathe(profile, material=ceramic)
foot = Lathe([(0.611,0.036), (0.638,0.036), (0.644,0.042), (0.644,0.068),
              (0.638,0.074), (0.611,0.074), (0.611,0.036)], material=brass)

film = Video((960px, 540px, 2s)) do t
  lift = over(t, 0.22s, 1.48s, ease=bezier(0.38, 0, 0.21, 1))
  eye = mix((-1.67,1.91,5.58), (1.29,3.07,4.30), lift)
  aim = (0, mix(0.595, 0.679, lift), 0)
  x, _, z = eye
  rim = (1.024x/hypot(x,z), 1.30, 1.024z/hypot(x,z))
  Scene(Camera(position=eye, target=aim, fov=27.52, lens=0.044, focus=rim),
    cup, foot, Floor(material=slate, width=32, depth=24, sweep=3.6),
    AreaLight((-2.85,4.12,2.45), width=2.9, height=3.85, target=(0,0.78,0), power=(159,146,116)),
    AreaLight((2.89,3.38,-1.09), width=0.83, height=3.43, target=(0,0.78,0), power=(91,105,128)),
    exposure=1.15, samples=32)
end
```
