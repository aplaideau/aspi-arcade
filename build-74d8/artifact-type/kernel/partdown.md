# Partdown

Partdown is a language for parts and machines.

A part is a text file. It states sizes, draws flat outlines, and builds a solid from them, step by step.

`bracket.part`:

```
partdown 2
part "Shelf bracket" {
  material "6061-T6"

  param width: length = 40 in 20..80 "Width"
  param depth: length = 60 in 40..120 "Depth of the foot"
  param height: length = 50 in 40..100 "Height of the wall"
  param thick: length = 5 in 3..8 "Thickness"
  param screw_d: length = 4.5 in 3..6 "Screw holes"

  sketch foot_plan on xy {
    outline = rect(width, depth, center: [0, -depth / 2])
  }
  foot = extrude(foot_plan, thick)

  sketch wall_plan on xz {
    outline = rect(width, height, center: [0, height / 2])
  }
  wall = extrude(wall_plan, thick)

  foot_screws = hole(foot.top, at: row(from: [-width / 4, -depth * 0.7], to: [width / 4, -depth * 0.7], count: 2), d: screw_d)
  wall_screw = hole(wall.front, at: [0, height * 0.7], d: screw_d)
  inner_corner = fillet(edges(foot.top, wall, concave), 4)
}
```

The foot lies flat on `xy`. The wall starts on `xz`, at the foot's back edge, and grows forward, toward -Y. The two overlap, so they become one solid. The holes and the fillet then change that solid.

## Files

- A part is a file `NAME.part`, and an assembly of parts is a file `NAME.asm`. Each starts with `partdown 2`. One block in braces follows.
- Write one statement on each line. Inside brackets, it may go on over several lines.
- Each feature has its own line and its own name: `rim = fillet(...)`. Lists and numbers get their names with `let`.
- `//` starts a comment. Two kinds are for whoever edits the design later, without this chat. Above a line that an edit might wrongly undo, write `// why:` and the reason, and say if the user chose it. Above a guessed size or a stand-in shape, write `// rough:` and what is unknown or left out. Keep both true when you change those lines.
- Names have lower-case letters, digits and underscores. Define each name once, above the lines that use it. Words that begin a line, such as `sketch`, `part` and `use`, can't be names, and neither can `on`, `in`, `mass`, `volume`, `area` and `min_wall`.
- In a call, the first one or two values stand alone. All others have a name: `rect(40, 20, corner: 3)`.
- `material` and `color "#8a8f98"` may be left out. Some materials: `6061-T6`, `7075-T6`, `1018 steel`, `304 stainless`, `360 brass`, `PLA`, `PETG`, `ABS`, `PA12`. For any other, give its density: `material "Cork" (density: 200 kg/m3)`. `color label.top "#d97757"` colors single faces, on the screen only.
- `mass 300 g` states a part's mass, in place of what its volume would weigh, and `com [0, 0, 12]` that mass's center. Its inertia can't be stated, and comes from its shape. `bought` or `made by print` says where it comes from, and `designation "ISO 4762 M3 x {length}"` what it is ordered by, where `{length:inch}` would give inches.
- `made by` lists the operations that shape a part, in order, as in `made by saw then bend then weld`. They are `print`, `machine` (machine-shop milling or turning, with any cutter), `mill`, `turn` (only a lathe), `laser`, `waterjet`, `plasma`, `cnc_router`, `router` (by hand), `saw`, `shear`, `cut` (with a knife or scissors, but not paper or card), `carve`, `bend`, `fold`, `spin`, `stamp`, `form`, `forge`, `thermoform`, `mold`, `injection_mold`, `cast`, `layup`, `weld`, `braze`, `solder`, `glue`, `sew`, `papercraft` (paper, card or cardboard, from printed templates) and `heat_treat`.
- Finishing can be left out, or else it's `drill` (or ream, punch holes), `thread`, `grind` (or sand, polish, trim), `engrave` or `coat` (paint, oil, anodize, plate). Put any other operation in quotes, as in `made by saw then "steam bending"`. Only where the trade has a name of its own, end with that as a label: `made by cast as "Sand casting"`. Other ways to make the part follow it, a line each: `or made by machine, material "6061-T6"`.
- A line that begins with `//off ` is a statement that someone has suppressed in the editor. It isn't built.

## Numbers and units

- Each kind of value has one unit: `length` mm, `angle` deg, `mass` g, `force` N, `torque` Nmm, `pressure` and `stress` MPa, `area` mm2, `volume` mm3, `density` g/mm3, `time` s, `speed` mm/s, `acceleration` mm/s2, `spin` deg/s, `flow` mm3/s, `power` Nmm/s, `frequency` Hz, `temperature` and `temperatureChange` °C, a spring's `stiffness` N/mm or `turnStiffness` Nmm/deg, `damping` Ns/mm or `turnDamping` Nmms/deg, `inertia` g*mm2, `viscosity` MPa*s and `massFlow` g/s. Lengths and params are plain numbers. Other numbers name their unit: `30 deg`, `300 g`.
- Formulas are plain arithmetic, and their results are read in those units. Only degrees and grams stay with a value, even a param's, so `lean / 1 deg` and `coat / 1 g` are plain numbers. A weight is `coat * newtons_per_gram`, and the force to accelerate it `coat * 30 m/s2 / 1000000 g`. Work anything else in SI, and name the result's unit: `volts * amps * 1 W`.
- Never convert by hand. Write any other unit after its number, such as `3/4 inch`, `24 inch in 12..48 inch`, `12 fl oz`, `5 W`, `40 lb` or, for a force, `40 lbf`. It's converted as the file is read. The command and hand edits save the result, so reread a file before you edit it again.
- Formulas use `+ - * / ( )`, `pi`, and `min max abs sqrt sin cos tan asin acos atan atan2 floor ceil round`.
- A point is `[x, y]` or `[x, y, z]`. The first item of a list is `points[0]`.

## Params and formulas

A `param` is one number that the user can change. It always declares its kind: one of those above, `count` for any whole number, such as an index or a sign, or `ratio` for anything else. The editor shows it in the user's own units, so a torque saved as 60000 reads as 60 N·m, or in pounds. A ratio isn't converted. Its range and its label may be left out. A `let` names a formula, a point or a list.

```
param length: length = 80 in 40..120 "Length"
param lean: angle = 15 in 0..30 "Slope"
param holes: count = 4 in 2..8 "Number of holes"
let pitch = length / holes
let rise = length * tan(lean)
let corners = [[0, 0], [length, 0], [length, 10 + rise], [0, 10]]

sketch side_view on xz { wedge = polygon(corners) }
body = extrude(side_view, 30)
vents = hole(body.bottom, at: row(from: [pitch / 2, 15], to: [length - pitch / 2, 15], count: holes), d: 5)
```

## Sketches

A sketch has flat shapes on a plane or on a flat face, and nothing else. Together they are one area.

| Plane | Sketch x | Sketch y | Extrudes toward |
|---|---|---|---|
| `xy` | +X | +Y | +Z |
| `xz` | +X | +Z | -Y |
| `yz` | +Y | +Z | +X |

`xy(10)` is 10 further in the direction of the last column. So `xz(10)` is at y = -10. `mid(block.left, block.right)` is the plane midway between two faces. It faces the second, and has the x and y of a face that looks that way. On a plane, `center:` and the points put each shape in its place.

| Shape | Names of its pieces |
|---|---|
| `rect(40, 20, center: [5, 0], corner: 3, turn: 10 deg)` | `left right bottom top corner[0]` |
| `circle(d: 12, center: [5, 0])`, or `r: 6` | `rim` |
| `slot(from: [0, 0], to: [30, 0], width: 8)`, with round ends; `end_width: 5` tapers it | `left right start_cap end_cap` |
| `polygon([[0, 0], [30, 0], [0, 20]], corner: 2)` | `edge[0]`, `corner[0]` |
| `ngon(6, across: 13)`, 13 across the flats | `edge[0]` |
| `path([0, 0], line([30, 0]), arc([30, 20], through: [40, 10]), line([0, 20]))`, which closes by itself | `seg[0]` |
| `ellipse(40, 20)`, or `spline([[20, 0], [0, 12], [-20, 0], [0, -8]])`, a closed curve | `rim` |
| `stroke([[0, 0], [30, 0], [30, 25]], width: 2)`, a line with a width. It also takes a path's pieces: `stroke([0, 0], spline([[15, 6], [30, 0]]), width: 2)` | `left[0] right[0] start_cap end_cap` |
| `gear(20, module: 2)`, with 20 teeth, one of them on +x | `edge[0]` |
| `text("LEFT", height: 6, font: sans, at: [0, 0], align: center)` | |
| `import("logo.svg", width: 40, at: [0, 0])`, the outlines of an SVG or DXF file, with their holes | `edge[0]` |
| `outline()`, the face that the sketch is on, with its holes, as it is when the sketch is first used. On a mesh, no other face may lie in that plane, and a face drawn flush with the mesh's side has a hair-wide ledge along it, which an outward `offset` widens | `rim` |

`corner:` is a radius, or a list with one radius for each corner. An `arc` has `through:` a point, or `center:` or `radius:` (the shorter arc) with `way: cw` or `way: ccw`. In a path, `spline` is an open curve that goes on from the last point: `path([0, 0], line([40, 0]), spline([[35, 12], [20, 18], [0, 10]]))`. With `smooth: start`, `end` or `both`, it has no corner there.

A `text` is one line. Its capitals are `height:` high and stand on `at:`. Use `font: sans`, or else `bold`, `serif` or `mono`. All have accented Latin letters, and the last two also Cyrillic. With a `font:`, `italic: true` leans the letters by 10°. There is no handwriting font. Without `font:`, letters are drawn with a line `stroke:` wide, and `height:` is measured to the middle of that line.

An `import` keeps the file's size, unless it has `width:`, `height:` or `scale:`. `at:` places its middle; without it, the file's origin, or an SVG page's lower left corner, is at [0, 0]. `layer: "Cut"` takes one DXF layer, or one SVG group or shape by its id or label. An SVG's filled shapes are joined, and white ones cut those behind them. `color: "#d97757"` takes what shows of one color, sized and placed as the whole would be. In a DXF, an SVG without fills, or with `lines: true`, closed lines are the outlines, and one inside another is a hole; `color:` then picks an SVG's lines, as a layer would. Text, images, clipping, hidden or faint shapes, a DXF's dashed lines and the widths of lines aren't read. A note lists what was left out, and the layers and colors.

To draw one outline in several sketches, name it above them: `let section = formula(w, is: rect(w, w / 5, corner: 1))`. Each sketch then has `outline = section(40)`, with its own size.

A gear also takes `pressure_angle:`, `backlash:` and `turn:`. Two gears of `a` and `b` teeth mesh when their axes are `module * (a + b) / 2` apart. If the first is not turned and the second lies at the angle `t` from it, turn the second by `180 deg - 180 deg / b + t * (1 + a / b)`, and join both with `same_way: true`.

A tooth's flank is four flats, about 0.015 modules off the involute, which suits a print. For a machined gear add `arcs: true`, which is about 0.001 modules off, and can't be combined with `cone:`. Roots are sharp, and `round` rounds them along with the tips.

`shift:` is the profile shift, in modules. A loft through three or four outlines, each turned further, makes helical teeth. `cone:` is a bevel gear's pitch angle. The outline is then a flat slice across the gear's axis, and `module:` is the module at that slice. A loft between two slices makes the gear, if each module is proportional to its distance from the pitch cone's apex.

`inside: true` gives the hole of a ring gear: `circle(d: 140) - gear(60, module: 2, inside: true)`. The ring then has a gap between teeth on +x.

`a + b` joins two shapes, `a - b` cuts the second from the first, and `a & b` is where they overlap. Shapes that touch only at a corner, as a QR code's cells do, usually get a square about 0.1 mm across there, with a note; splines and ellipses beside them then become arcs. Let shapes overlap where a curve would only touch. A shape that is used in another one is not drawn by itself.

```
sketch plan on xy {
  disc = circle(d: 60)
  ear = slot(from: [0, 0], to: [45, 0], width: 16)
  bore = circle(d: 20)
  outline = disc + spin(ear, count: 3) - bore
}
hub = extrude(plan, 8)
```

| To change a shape `s` | |
|---|---|
| `move(s, by: [10, 0])`, `turn(s, 30 deg)` | moves it, or turns it around the origin |
| `s + mirror(s, across: y)` | adds its mirror image on the other side of the y axis, or with `at: 10` of the line x = 10 |
| `offset(s, 2)`, `offset(s, -2)`, `round(s, 3)` | makes it larger or smaller all round, or rounds its corners |
| `repeat(s, at: points)`, `spin(s, count: 6)` | puts copies at points, or spaces them around the origin; `step: 15 deg` spaces any `spin` or `ring` by that angle |

Where the radius of `round` doesn't fit, a corner gets a smaller one, and a warning says so. A short piece that a rounding uses up has no face.

| Lists of points | |
|---|---|
| `row(from: [0, 0], to: [60, 0], count: 4)` | on a line, with both ends |
| `grid(center: [0, 0], count: [3, 2], step: [20, 15])` | in rows and columns |
| `ring(center: [0, 0], d: 40, count: 6, start: 30 deg)` | on a circle |
| `spread(circle(d: 80), step: 5, margin: 3)` | all points of a grid that lie in a shape, at least `margin:` from its edges |
| `mirrored([[10, 5]], across: both)` | the points and their mirror images |
| `plot(t, from: 0, to: 1, count: 9, at: [50 * t, 10 * t * t])` | by a formula |

For whole holes, as in a sieve or a grille, make a `spread`'s `margin:` the hole's radius plus the wall to leave. Its `step:` can also be `[5, 8]`. The grid passes through `center:`, or else the middle of the shape's box. `stagger: true` shifts every other row, and with one length makes all neighbors equally far apart. `jitter: 2` moves each point up to that far, irregularly but the same in every build. In a sketch's `repeat`, a `spread` can name a shape above it.

Where a point is hard to calculate, write a guess with `~`, and say with `keep` what must hold. Here two sides of a triangle get their lengths:

```
sketch plan on xy {
  triangle = polygon([[0, 0], [50, 0], [~20, ~30]])
  keep length(triangle.edge[1]) == 40
  keep length(triangle.edge[2]) == 35
}
wedge = extrude(plan, 5)
```

`keep` also knows `distance(a, b) == 8`, `angle(a, b) == 60 deg`, `radius(a) == 5`, and `horizontal vertical parallel perpendicular tangent equal on midpoint symmetric`.

## Features

Features add material or remove it, in the order of the lines. Each example below continues this part:

```
sketch plan on xy { outline = rect(80, 50, corner: 6) }
block = extrude(plan, 20)
```

**Extrude** adds material. From a face it goes outward, so from `block.bottom` it goes down. From a plane it goes as the table of planes says.

```
sketch boss_plan on block.top { boss = circle(d: 24) }
boss = extrude(boss_plan, 12)
```

`down: true` turns this around, so it goes into the part, also from `block.bottom`. `both: true` puts half on each side. `from: 5` starts 5 above the plane. In place of a height, `to: lid.bottom` goes up to that face; it then takes only `down:`. If it ends on several faces, join them with `+`, or name their feature, such as a shell. `draft: 2 deg` makes it narrower toward its end; on one outline with no hole, `upright: [left, right]` leaves those sides upright. These two also work on a cut.

**Cut** removes material. Draw it on the face that it goes into. With `depth:`, it goes the opposite way to an extrude: into a face, and down from `xy(10)`. `both: true` puts half on each side, and `from: 3` starts 3 further in. Without `depth:`, it goes right through: inward from a face, and on both sides of a plane.

```
sketch pocket_plan on block.top { pocket = rect(60, 30, corner: 4) }
pocket = cut(pocket_plan, depth: 15)
```

`cut(pocket_plan, outside: true)` removes all that is outside the outline. `cut(above: xy(15))` and `cut(below: xy(2))` remove all on one side of a plane.

With `wrap:`, an extrude or a cut bends around a cylinder, cone, sphere or torus, as for text on a cup or inside a ring. Its height or depth is measured from that face, and it takes no other options. Draw it on a plane through the axis. It is never mirrored: from `xz` it lands where it is read from the front, which is the front of a cup, or the back of a ring's inside. Distances from the axis become lengths around the face. Keep the shapes on that face, because past its edge they go on bending and sink into a flat side. It can't be copied, so repeat its shapes in the sketch. They may go past one turn if each is shorter than that and lands clear of the others, so staggered diamonds make an exact knurl, far faster than helical cuts. Once letters divide a cone, sphere or torus, pick its face with `near`. Shell the part before you letter it.

```
sketch knob_plan on xy { outline = circle(d: 40) }
knob = extrude(knob_plan, 20)
sketch label on xz { words = text("VOLUME", height: 6, at: [0, 7], align: center) }
lettering = cut(label, depth: 0.6, wrap: knob.sides)
```

**Split** makes two parts of one file, as for a print that is too large. `half: 0` is below the plane, and 1 above it. An assembly uses the file once for each half, with `fixed(a.base, b.base, same_way: true)`. Later lines change both. Give points on the seam three numbers, since two land mirrored:

```
param half: count = 0 in 0..1
seam = split(by: yz(10), half: half)
dowels = hole(seam.floor, at: [[10, -15, 10], [10, 15, 10]], d: 4, depth: 8)
frame base = place(origin: [0, 0, 0], z: [0, 0, 1])
```

**Lip** raises a strip of a flat face, beside the faces that `along:` names. A negative `height:` cuts a groove, and 0 does nothing. A lip or groove stops at a post or rib that is level with the face, or runs round it if `along:` names it too. On a part with splines or ellipses, write the lip last: only extrudes, cuts and holes build well after it. Here one half of a housing gets a lip, and the other a groove that is 0.2 larger:

```
param half: count = 0 in 0..1
hollow = shell(open: block.top, wall: 2.5)
seam = split(by: xz, half: half)
seam_lip = lip(seam.floor, along: hollow, width: 1, height: [1.5, 0][half])
seam_groove = lip(seam.floor, along: hollow, width: 1.2, height: [0, -1.7][half])
```

**Hole** drills into one flat face. Without `depth:`, it goes right through. For a hole in a round side, see Frames.

```
corner_screws = hole(block.top, at: grid(center: [0, 0], count: [2, 2], step: [64, 34]), d: 4.5, counterbore_d: 8, counterbore_depth: 4)
middle_screw = hole(block.top, at: [0, 0], d: 5, countersink_d: 10)
taps = hole(block.front, at: [[-20, 10], [20, 10]], thread: "M4", depth: 12)
pin_hole = hole(block.top, at: from(block.left, 20, block.front, 10), d: 3, depth: 8)
```

All depths are measured from the face. A blind hole has a flat floor, or a drill's tip with `point: 118 deg`. A countersink has 90 degrees unless `countersink_angle:` is given. With `draft: 2 deg`, it is `d:` wide at its floor and wider at its mouth. With `thread: "M4"` in place of `d:`, the hole has the size of the drill for that thread. It takes metric and unified sizes at the coarse pitch or any finer one, and G pipe threads: `"M8x1"`, `"8-32"`, `"1/4-80"`, `"G1/4"`, or left-handed `"M8 LH"`. For any other kind, such as NPT, give only its drill's `d:`. `thread_depth: 8` notes how far it is tapped, and changes no shape. A STEP export holds the thread's size as data, which many viewers won't show, and leaves out its depth. The last hole is 20 from the left face and 10 from the front face.

**Fillet** rounds edges, and **chamfer** bevels them. Both run on along edges that continue smoothly, unless they have `run_on: false`, which ends them square or lets them run straight out of the part. Write them after the features whose edges they change. A fillet's radius can vary between two or more points that lie exactly on its edge: `fillet(edges(block.top, block.sides), [1, 4], at: [[-40, 0, 20], [40, 0, 20]])`.

```
soft_rim = fillet(edges(block.top, block.sides), 2)
foot_rim = chamfer(edges(block.bottom, block.sides), 1)
```

An uneven chamfer has two sizes, the first measured on the faces of `along:`: `chamfer(edges(pin.top, pin.sides), [1, 3], along: pin.top)`. Or give one size and `angle: 60 deg`, the chamfer's tilt from those faces.

A fillet can also join two faces, and replace all that lies between them: `fillet(between: [block.top, block.right], r: 8)`. If it fits in several places, add `near: [x, y, z]`. `fillet(between: [fin.left, fin.right], full: fin.top)` rounds off a whole top, at the radius that fits. Each name must pick one face.

**Revolve** turns a sketch around its x or y axis. `at: 20` moves that axis sideways, and `angle: 90 deg` turns it only so far. The shape must be on one side of that axis. `cut(half_section, axis: y)` removes the same volume.

```
sketch half_section on xz { half = polygon([[0, 20], [15, 20], [12, 45], [0, 45]]) }
knob = revolve(half_section, axis: y)
```

**To intersect**, add `outside: true` to a cut with `axis:`, `loft:`, `along:`, `skin:`, `sew:` or `import:`. Only what lies inside the cut's shape stays. Such a cut can't be copied.

```
sketch dome on xz { half = path([0, 0], line([40, 0]), arc([0, 18], radius: 60, way: ccw)) }
trimmed = cut(dome, axis: y, outside: true)
```

**Shell** hollows everything built so far, so write it above the features that should stay solid. The named faces are left open. If there are any, a separate piece with no open face stays solid. Behind the solid's inside corners the hollow is sharp, or round where sharp doesn't build well. `inside: round` keeps the wall even there. `except:` gives some faces a thicker wall, as in `except: [[block.bottom, 4], [block.left + block.right, 3]]`. It offsets their inner faces, so faces that run smoothly into those move too. Name only faces with the hollow behind them, and put those of one thickness in one pair. With several pairs, a low foot can come out too thick, and a shallow tray can fail. A thicker wall can cover an open chamfer beside it or a recess in it, so cut such openings after the shell.

```
hollow = shell(open: block.top, wall: 2)
```

**Offset** moves faces of the solid outward, or inward with a number below 0. Faces that run smoothly into them move too. A chamfer or countersink beside them may change size. `move(faces, by: [0, 0, 5])` shifts all the faces that you name as one, so they keep their size.

```
thicker = offset(block.right, by: 2)
```

With `within:`, only a patch of the faces moves, as for a recess, a groove or raised letters on a curved wall. The patch is what an endless extrude of that sketch would cover, so it takes `down:` and `both:`. From a sketch on a face it goes both ways, so pick only the near wall. It keeps its face's name, and the new walls get the feature's: `edges(recess, block.sides, convex)`. On a flat face use `extrude` or `cut` instead, since `top` would find only the outer piece, also in frames and colors.

```
sketch label_plan on yz { label = rect(44, 10, center: [0, 10]) }
recess = offset(block.sides, by: -0.5, within: label_plan)
```

`draft(block.sides, angle: 2 deg, from: xy)` leans faces. The solid keeps its size at that plane or face, and narrows the way that an extrude from there goes. With `both: true` the faces split there, as at a mold's parting line, and it narrows both ways. Afterwards, name an import's leaning faces with `near`, not by direction.

**Thread** cuts a screw thread into a rod of the thread's outer size, or into a hole of its inner size. It is slow, so use it only where the thread's shape matters. A tapped hole needs only `hole(..., thread: "M4")`.

```
sketch stud_plan on block.top { rod = circle(d: 12) }
stud = extrude(stud_plan, 20)
turns = thread(stud.sides, pitch: 1.75, length: 14, from: stud.top)
```

`from:` is a face at the end where it starts. Write chamfers before it. Without `length:` and `from:`, it covers the whole face. The groove is metric unless `depth:`, `angle:` or `root:` change it. It is right-handed, also on a mirrored part, unless it has `hand: left`.

**Rib** fills between a line and the solid, half on each side of the line's plane. It grows square to the line, or `toward: [0, -1]` in the plane's x and y. Its faces have no names.

```
sketch post_plan on block.top { post = rect(10, 20) }
post = extrude(post_plan, 30)
brace = rib([[5, 45], [30, 20]], on: xz, thickness: 3)
```

**Fill** replaces faces with one smooth face that is tangent to all their neighbors: a dome, a nose or a wing tip. `match: curvature` matches their curvature too. `bulge:` is from 0.1 to 3, and 1 if left out. The new face goes by the line's name alone. Round the corners first, and make holes afterwards, with a `cut` from a plane above. A low dome may not take a `shell`.

To blend two solid bodies, join them with a rough shape that is nowhere flush with them, and fill all of it: `fill(bridge)`. If it is thin, add the faces that it stands on. Such a fill can grow a lump where a sharp edge runs into it.

```
sketch peg_plan on block.top { peg = circle(d: 16) }
peg = extrude(peg_plan, 10)
dome = fill(peg.end, bulge: 0.8)
```

**Thicken** replaces the solid with a layer on faces that join smoothly. The layer's faces have no names, so write it last. `side:` is `outside`, `inside` or `both`.

```
sleeve = thicken(block.sides, 2, side: outside)
```

**Repeat**, **spin** and **mirror** copy features. `count` includes the original, which stays where it is. `about:` is an axis through the origin. The copies join the part by themselves.

```
sketch groove_plan on block.top { groove = slot(from: [-32, -10], to: [-32, 10], width: 4) }
groove = cut(groove_plan, depth: 5)
more_grooves = repeat(groove, count: 4, by: [8, 0, 0])
right_grooves = mirror(groove + more_grooves, across: yz)
pin_hole = hole(block.top, at: [0, 20], d: 3)
more_pin_holes = spin(pin_hole, count: 6, about: z)
```

`repeat(groove, at: points)` takes points of three numbers, such as a `plot` along a curve. The first is the original's, and the copies don't turn.

A fillet, chamfer or thread is made again on the edges or face that the moved ones lie on, so copy those too: `spin(stud + turns, count: 4, about: z)`. It picks each such edge whole, and no other, so where the copies' edges differ, write one fillet after the row instead. `fillet(between:)` can't be copied. A mirrored `thread` line keeps its hand. Threads in a mirrored STEP or STL are reversed, and an imported `.part` with one can't be mirrored. A copied rib grows until it meets the solid. A copied `to:` ends on the matching face, or else on the original's.

**Loft** joins 2 to 200 outlines on different planes. They must have the same number of corners. A circle fits any of them. An outline in `turn(...)` twists the loft. A twist that is written into a spline's points is dropped if it passes 25° between two outlines. Holes usually join the nearest ones, or follow a `turn(...)` that holds them with their outline. To choose their partners, cut each tunnel as a loft of its own. Through three outlines or more the sides are smooth. Over 24 outlines, they may have 3,000 edges in all.

```
sketch low on block.top { outline = rect(40, 30, corner: 5) }
sketch high on xy(70) { outline = rect(20, 20, corner: 5) }
neck = loft([low, high])
```

`guides:` are smooth curves that a loft's sides run along. Each is a list of evenly spaced points from the loft's start to its end, with one on the same corner or side of every outline. One guide slides the outline, and two also stretch it. Around a bend, give one on its inside and one on its outside, and draw each outline on a plane that faces along the bend. A side stays straight if both its corners have guides. `leave:` and `arrive:` give the sides' direction at the start and the end, both pointing toward the end. Guides then start and end in those directions. A loft through an S-bend comes out thin, so draw that as a `sweep`. `from:` and `to:` start and end the loft at a point, which its guides must reach too. One outline is then enough. `leave:` or `arrive:` at such a point rounds it into a dome about that direction. A cone with such a tip gets a waist, so revolve that. With any of these, the outlines can't have holes, and the loft can't have a `wall:`, so hollow it by cutting a second loft. Two such lofts can take different paths between their outlines, so a wall that isn't the same at every outline can thin or break, often with no note.

```
sketch foot on xy { outline = circle(d: 60) }
sketch lip on xy(100) { outline = circle(d: 40) }
vase = loft([foot, lip], guides: [[[30, 0, 0], [42, 0, 50], [20, 0, 100]], [[-30, 0, 0], [-42, 0, 50], [-20, 0, 100]]])
nose = loft([lip], to: [0, 0, 150], leave: [0, 0, 1])
```

With `leave: tangent` or `arrive: tangent`, a loft continues the part's walls without a crease, as for a bottle's shoulder: `loft([body_rim, neck_rim], leave: tangent, arrive: tangent)`. Make those walls first, and draw that outline exactly on the rim of their flat end. `curvature` also continues how the walls curve, but swells around a bend, so use `tangent` there. A U's two ends must be level, with each outline drawn on its end's face. Such a loft can't have guides.

**Tube** follows straight lines with a bend at each corner. `wall: 1` makes it hollow. `cut` makes a channel in the same way. **Sweep** does it with any outline, drawn where the path starts and square to it. `bend: 0` miters the corners, and a flat path that then ends at its start makes a closed frame. With `to: outlet`, a sketch at the path's end, a sweep changes into that outline as a loft does, and takes `wall: 2, open: both`. Or give `guide:`, evenly spaced points of a smooth curve beside the whole path, from the sketch's plane on: the outline turns and grows to follow it.

```
handle = tube(along: [[-25, 0, 18], [-25, 0, 50], [25, 0, 50], [25, 0, 18]], d: 8, bend: 12)
channel = cut(along: [[-50, 0, 8], [0, 0, 8], [0, -30, 8]], d: 5, bend: 8)
sketch hook_section on block.top { outline = rect(10, 6, center: [0, 15]) }
hook = sweep(hook_section, along: [[0, 15, 20], [0, 15, 70], [30, 15, 70]], bend: 10)
```

`along:` may also be a `spline` through points, or a `helix`. Neither takes `bend:`, `to:` or `guide:`. A tube's spline that ends at its first point makes a smooth ring. A sweep's spline starts in its sketch's plane, and leaves it square. A helix winds up the z axis, unless it has `about: x`, `y`, or a `place(...)` whose z is the axis. It is right-handed unless it has `hand: left`, and a mirror reverses that. A tube's helix has a diameter `d:`, through the wire's middle, and starts level with that origin: on +x about z, on +y about x, on -x about y, or on a place's own x. A sweep's has none: it screws the sketch from where it is drawn, such as a plane through the axis.

```
grip = tube(along: spline([[-30, 0, 18], [-22, 4, 48], [22, 4, 48], [30, 0, 18]]), d: 8)
spring = tube(along: helix(d: 14, pitch: 6, turns: 3, about: place(origin: [30, 0, 10], z: [1, 0, 0], x: [0, 1, 0])), d: 2)
sketch flight on xz { blade = rect(16, 2, center: [12, 30]) }
auger = sweep(flight, along: helix(pitch: 30, turns: 3))
```

A tube's pitch can change. `turns:` then lists its stretches, and `pitch:` the pitch at their ends. For closed ends on a 2 mm wire, write `turns: [1, 0.5, 5, 0.5, 1], pitch: [2.1, 2.1, 6, 6, 2.1, 2.1]`. Turns must not touch.

**Skin** makes a curved panel through curves in space, each a list of as many points as the others. **Sew** makes a solid of such surfaces. They meet where they have the same points, and are `side(patch[0])` and so on. Flat faces close openings that lie in a plane: `start` at the first curve, and `end` elsewhere. A curve that ends at its first point is closed. Curves are smooth, also there: for a corner, write its point twice in every curve, and for a crease write a curve twice. Space the curves evenly, or the surface bulges. With hundreds of points, `sew` is much faster than `skin`. Put surfaces that share a curve into one `sew`, which takes about 25,000 points. Two sews must overlap, by 1 mm. `cut(skin: ...)` and `cut(sew: ...)` remove these shapes. `placed` puts flat points on a plane or a `place(...)`.

```
let arch = [[-30, 18], [-15, 32], [0, 35], [15, 32], [30, 18]]
cover = skin([placed(arch, on: xz(20)), placed(scaled(arch, by: [0.8, 1]), on: xz(-20))], thick: 2)
let foil = [[15, 0], [15, 0], [5, 2], [-10, 3], [-15, 0], [-10, -3], [5, -2], [15, 0]]
let sections = plot(v, from: 0, to: 1, count: 4, at: placed(scaled(foil, by: 1 - v * v / 2), on: xy(15 + 45 * v)))
fin = sew([sections])
```

A skin grows on a tube's outside. A panel grows toward you where its curves run to the right, each above the last. `side: inside` or `both` changes that. The face through its points is `side(inner)`, or `side(outer)` if it grows inside. Pick any other by a point on it: `cover.near([0, 0, 37])`. With `both`, neither side has a name, and a point of the curves picks both. Its rims are square to its faces. `back:`, in place of `thick:`, gives the curves of `side(inner)`, and the first face is then `side(outer)`. `shell` can hollow a simple `sew` with flat ends, but may fail on other shapes. `mirrored(half, across: xz)` completes curves that end on that plane.

An open surface can also shape the solid. `cut(surface:)` removes all on the side that `toward:` points to, and must reach past the solid on all sides. Its face goes by the line's name, and it can be mirrored. `split` takes `surface:` and `toward:` in place of `by:`, and that side is `half: 1`. `move(block.end, to: crown)` gives faces the surface's shape, and the faces beside them grow or shrink to meet it. `to:` also takes a plane, or a flat face: `move(pad.end, to: boss.end)`. They keep their names, but words such as `top` find only flat faces.

```
let crown = plot(v, from: -1, to: 1, count: 5, at: plot(u, from: -1, to: 1, count: 5, at: [45 * u, 30 * v, 19 - 6 * u * u - 4 * v * v]))
dome = cut(surface: crown, toward: [0, 0, 1])
soft = fillet(edges(dome), 2)
```

**Flange** bends a wall from one straight side of a plate, or of another flange, toward its `end` face. An `angle:` below 0 bends the other way. The length is measured on the outside; `flat:` gives the flat part's instead. `radius:` is the inside radius, and is the plate's thickness if left out. With `flush: true` the wall's outside lies where the side was.

```
sketch sheet_plan on xy { outline = rect(60, 40) }
sheet = extrude(sheet_plan, 2)
wall = flange(sheet.front, 20, flush: true)
lip = flange(wall.side(top), 10, angle: -90 deg, corner: 3)
tab = flange(sheet.back, 12, width: 16)
```

`inset:` shortens the bend, `wider:` widens the wall, and `miter:` leans its sides: one value, or `[left, right]` as seen from outside with the wall upright. `at:` is a point of the part that places a tab of a given `width:`. Slots are cut beside a short bend; `relief:` is their width, and may be 0. A wall's outside is `wall.start`, and its inside `wall.end`. Its bend is `wall_bend`, and its slots are `wall_relief`.

**Lattices and textures** are cut by a formula, and need no mesh script. `cut(where: ...)` removes the material wherever all its comparisons, by `<` or `>`, hold. They can use `x`, `y`, `z` and `inside`, which is how deep a place lies in the solid. `gyroid(12)` is about the distance to a gyroid of 12 mm cells, below 0 on one side. `zigzag(t, 5)` is the distance from `t` to the nearest multiple of 5. This leaves gyroid walls about 1.6 thick, between two plates:

```
lattice = cut(where: [abs(gyroid(12)) > 0.8, z > 2, z < 18], detail: 0.8)
mount = hole(block.top, at: [0, 0], d: 6)
```

`inside > 2` keeps a closed skin, and by itself it hollows a mesh. A diamond knurl is two sets of grooves:

```
sketch grip_plan on xy { disc = circle(r: 15) }
grip = extrude(grip_plan, 30)
let tooth = formula(way, is: 2 * zigzag(36 * atan2(y, x) / 360 deg + way * z / 4, 1))
knurl = cut(where: [sqrt(x * x + y * y) > 14.3 + 0.7 * min(tooth(1), tooth(-1)), z > 3, z < 27], detail: 0.3)
```

Walls and gaps thinner than `detail:` may be lost, so make it half the thinnest wall, or an eighth of a texture's pitch. Halving it takes four times as long. The new surface can have about 500,000 squares of that size, which takes half a minute. Of the usual functions, `min max abs sqrt sin cos atan2 floor` can vary by place, and `sqrt` is then 0 below 0. To grade a gyroid, vary its wall and not its cell. Let a bound pass a face rather than lie on it. `atan2` jumps on the -x side, and a wall can stay there unless the pattern repeats a whole number of times round, by `zigzag` or `sin`. Crumbs that come loose from a part of one piece are left out. From this line on the part is a mesh, like one with an imported STL, so write fillets, shells and threads above it. It exports only as STL, and the line can't be copied.

**Sculpt** makes figures, animals, bones, grips and terrain, from shapes that melt into one another. It works through its list in order, and starts from the solid above it, if there is one.

```
let toe = formula(a, is: limb([[0, 0, 3], [a, -7, 2]], d: [6, 3.6], blend: 0.8))
fox = sculpt([
  limb([[0, 8, 14], [0, 2, 28], [0, -3, 44]], d: [[30, 34, 28], [24, 25, 24], 14]),
  group([
    ball([0, 0, 0], d: [23, 20, 18]),
    limb([[0, -5, -2], [0, -17, -4]], d: [11, 4]),
    group([
      slab(polygon([[-5, 0], [5, 0], [0, 14]], corner: 1), 3.5, on: xz, round: 3),
      cut(ball([0, -2, 5], d: [4, 4, 9]))
    ], at: [6, 1, 5], turn: [0, 20 deg, 0], pair: true, blend: 1.5),
    raise(limb([[3, -9, 2], [6.5, -8, 3]], d: [[0.5, 10, 0.5]], pair: true), by: -0.6, blend: 0.8)
  ], at: [0, -6, 50], turn: [0, 0, 25 deg]),
  limb([[6, -5, 30], [7, -9, 16], [7, -10, 4]], d: [9, 6.5, 6], pair: true, blend: 3),
  group([toe(-2.6), toe(0), toe(2.6)], at: [7, -10, 0], pair: true, blend: 1.5),
  limb([[0, 22, 6], [16, 30, 8], [28, 14, 8], [26, -4, 5]], d: [7, 15, 14, 2], blend: 3),
  raise(ball([24, 18, 8], d: [18, 44, 30]), by: 0.3, rough: 2)
], blend: 5, detail: 0.4)
sketch floor_plan on xy(1) { all = rect(200, 200) }
sole = cut(floor_plan, depth: 10)
```

| In the list | |
| --- | --- |
| `ball(at, d)` | `d` is one size, or three: along x, y and z |
| `limb(points, d)` | A ball that glides along a smooth curve through the points, and so reaches past the first and the last. `d` is one number, or a list with a size for each point, of which any may be three. It closes if its last point is its first. Flat sizes, such as `[[30, 20, 3], [24, 18, 3]]` up z, give a body through those oval sections, but a `raise` deeper than half the smallest size cuts through. The curve bows at a sharp turn, so use two limbs there |
| `slab(shape, thickness, on: xz, round: 3)` | Any shape that a sketch takes, half on each side of `xy`, `xz` or `yz`. `round:` is the width of its rounded edge: a wide one gives a pillow or a blade, with a ridge where the shape is under twice as wide |
| `group([...])` | A list that is made by itself and then counts as one shape, so its cuts touch nothing else |
| `cut(shape)`, `keep(shape)` | Removes what lies in the shape, or outside it. Let a cut pass the surface by more than later blends and raises, or they grow a skin across it |
| `raise(shape, by: 1)` | Lifts the surface that lies in the shape, or sinks it if `by:` is below 0, and fades out in an S over `blend:` round it, judged where the surface ends up. Raises add up. With `rough: 2` it makes random bumps and dents of that width. Where two shapes meet, sinking tears far deeper than `by:`, so put such a groove in a second `sculpt` below |

- **Blends.** Each takes `blend:`, about the width over which it melts into what is before it. Without one it has its list's or its group's. Where two surfaces nearly coincide, they swell by up to a quarter of it, and more where many do. A blend reaches through a thinner wall, and that of a `cut` or `keep` opens the seam between shapes that only just overlap.
- **Placing.** A shape takes `turn:` (round its origin, about the list's x, then y, then z), then `at:` (where its origin goes; a ball's first value is its `at:`), then `pair: true` (with its mirror image in its list's x = 0) and `spin: 6` (so many round its list's z). `cut`, `keep` and `raise` take none of these.
- **On a surface.** For ridges, hair, folds and scales, type rough points near the surface, and put the shapes in `group([...], on_surface: 0)`, or for grooves in `cut([...], on_surface: 0)`. Each moves to the nearest surface of what is written above that list, and a limb follows it between its points too. Give it a point at least every quarter turn, and on each side of an opening or an overhang. One shape takes the key as well, but rides over earlier ridges, so keep shapes that overlap in one group. `on_surface: -1` puts a shape's middle that far under the surface, so a limb that tapers fades into it. With a direction, as in `toward: [0, 1, 0]`, points typed well in front of the figure go that way instead; a group's `turn:` turns it too. A shape that has either key takes neither from its group. A ball's z and a slab's thickness tilt square to the surface; a slab moves by its origin, so draw it round that. Drawn `on: xz`, it stays upright and reads from outside all round a standing body, unless `turn:` tips it; for its mirror image use `pair:`. On a top, draw it on `xy`, and on an underside add `turn: [0, 180 deg, 0]`.
- **Patterns.** For scales, feathers or warts, give `at:` a list of points, and each gets a copy. To cover one side, spread them within its outline as seen from there: `ball(placed(spread(ellipse(40, 24), step: 7, jitter: 2), on: xz(50)), d: [4, 4, 2], toward: [0, 1, 0])`. To go all round, use a `plot` of points near the surface, with `on_surface: 0`. Copies have one size, so write a line for each size.
- **Naming.** To name a shape or a list of them, write `let ear = formula(is: ball(...))`, then `ear()`. A formula's own values can't be shapes.
- **Time.** `detail:` is as for lattices. Start at 1/200 of the size, where a figure takes 10 to 20 seconds. Keep the whole build under 30, since the user's computer may be three times slower. One `sculpt` can hold hundreds of shapes, and takes three to ten times as long if it starts from a solid. A second `sculpt` can have a finer `detail:`.
- **The result** is a mesh, so make flat faces and holes below it, with `cut` and `hole`. Closed hollows under 1% of its volume are filled. The line can't be copied.

**Datums** and **tolerances** note what a drawing would say. They change no shape, and nothing checks them. Their faces are found on the finished part, so a `near` point must lie on its face there. A line whose face or datum is missing is left out with a warning. A STEP export (AP242) holds them as data on their faces, for inspection and machining software, and a note names any that it leaves out. They aren't drawn in it, so many viewers won't show them.

```
bore = hole(block.top, at: [0, 0], d: 20)
datum A = face(block.bottom)
datum B = face(block.left)
tolerance bore_fit = size(bore.wall, fit: "H7")
tolerance bore_place = position(bore.wall, within: 0.1, from: [A, B])
```

`size(bore.wall, plus: 0.02, minus: 0)` gives limits in place of a fit: so much over the size, and so much under it.

## Changing a STEP file

**Import** brings in a STEP file: all its solids, as one body. With `solid: 0` it's the first of them alone, and with `named: "Rotor"` the one of that name. That solid stands where the file has it. If the file uses it several times, only one is imported. Later lines change it like any other body; the part then needs a `material`, not a `mass`. The file itself stays as it is.

Its faces have names by direction, such as `bought.bottom`, and by a point on them: `bought.near([20, 15, 20])`. Points are in the file's own coordinates. Here the file has a plate of 80 by 50 by 20, with a boss on top and a 6 mm hole at each end:

```
bought = import("plate.step")
extra_hole = hole(bought.near([20, 15, 20]), at: [20, 15], d: 4)
wider_hole = hole(bought.near([20, 15, 20]), at: [-30, 0], d: 8)
sketch plug_plan on xy { plug = circle(d: 7, center: [30, 0]) }
filled_hole = extrude(plug_plan, 20)
boss_foot = fillet(edges(bought.near([20, -15, 20]), bought.near([10, 0, 25])), 2)
frame seat = axis(wider_hole, at: bought.bottom)
```

Drill, cut and extrude as above where that will do. `offset(faces, by: 2)`, `move(faces, by: [0, 10, 0])` and `delete(faces)` change the faces themselves. To delete a hole, pocket or boss, name all its faces, with its floor, fillets and chamfers, each by a point inside that face: `delete(bought.near([10, 0, 25]) + bought.near([0, 0, 30]))`. `move(between: [x: 20..60], by: [5, 0, 0])` moves all faces that lie wholly within those bounds, as to lengthen a part. To put a STEP part into an assembly, import it in a part's file and give it frames there. For a file of many parts, see STEP assemblies.

Two options move and resize an import. `origin:` is a point in the file's coordinates that becomes the part's origin. `origin: place(origin: [0, 0, 20], z: [1, 0, 0], x: [0, 1, 0])` also turns the solid, so that these directions of the file become the part's Z and X. `scale:` then resizes it about the part's origin. `scale: [1.2, 1, 1]` stretches it along X alone, which makes its holes and fillets oval and later steps on them slow. Later lines use the new coordinates.

Some files hold their shape as surfaces, and a note then says that a surface body can't be edited. `stitch: 0.01` joins the imported surfaces where their edges are at most 0.01 apart, and each piece that closes becomes a solid. A closed cavity becomes a solid too. Open pieces are left out, unless `thick: 2` thickens them outward. The file decides which way is outward, so check the result, and give `side: inside` or `side: both` if needed. In a file that also has a solid, surfaces are usually markings.

`cut(import: ...)` removes a file's solid from the part, as for a mold or a holder. It has the options and face names of `import`, so this cavity's floor is `cavity.top`:

```
sketch stock_plan on xy { outline = rect(120, 90) }
stock = extrude(stock_plan, 30, down: true)
cavity = cut(import: "plate.step", origin: [0, 0, 15], scale: 1.02)
```

`gap: 0.3` moves each face of the cavity that far from the solid. Corners stay sharp, so they reach further.

`import` and `cut` also take a drawn part: `cut(import: "phone.part", gap: 0.3)`, or `cut(import: phone)` after `use phone = part("phone.part", width: 70)`. The cavity then follows that file. Without `scale:`, `import` keeps the thread sizes of the part's holes. It leaves out its `datum` and `tolerance` lines.

A hollow solid leaves a core in the cavity. To use one of a result's separate pieces, export the result, and import that piece with `solid:`.

**An STL** is imported or cut in the same way: `cat = import("cat.stl")`, with `unit: "inch"` if it isn't in mm (ignored if the file states its unit), but without `gap:`, and its `scale:` is one number. Gaps in its surface are patched by a guess, with a note, and pieces that overlap are joined. `simplify: 0.01 mm` gives a large scan fewer triangles, which lie about that far from the old ones; keep it under a tenth of the thinnest wall and of the lowest bump that must stay. From that line on the part is a mesh. You can add to it, cut it and drill it, and its faces keep their names. It takes no fillet, chamfer, shell, thread, rib, `wrap:` or change of faces, so write those above it. It exports as STL, and not as STEP.

## What builds well

Extrudes, cuts, holes, revolves, flanges, tubes and lofts are quick, and rarely get a note. So are fillets and chamfers that have room beside their edges, also where a hole or a smaller pipe meets a round side.

| This | Does | Write instead |
|---|---|---|
| A fillet or chamfer where several curved or rounded faces run together, as on a casting | often fails | Round the outline in the sketch, with `corner:` or `round(a + b, 5)`. Or put fewer edges in each line |
| A fillet around a boss close to a wall, and the floor's fillet, in separate lines | often fails | Put both in one line. If their sizes differ, use two lines, with the smaller first |
| A rim's fillet across a groove that is shallower than its radius | may leave a thin lip under the groove, with no note | Cut the groove after the fillet |
| A fillet or chamfer with too little room, or on a free-form face | may fail or get a note | If it came out wrong, make it smaller or pick fewer edges |
| A chamfer on a `text` with a `font:` | is slow, usually gets a note, and may fail | Leave the letters sharp, or extrude them with `draft:` |
| `shell` on a curved loft, or a loft with `wall:` | usually works, but adds about 10 seconds, and a later flush join may be flagged | Keep each section's corner radius above the wall. If it fails, cut a second loft from it: `cut(loft: [inner_low, inner_high])` |
| `wall:`, `shell` or `offset` on a loft with tight flutes or ribs | usually fails | Cut a second loft of splines with their own points, at a smaller radius. Steep flanks come out thinner, so check `min_wall` |
| `thread(...)` | is slow | A plain rod, and `hole(..., thread: "M6")` |
| An `ellipse` or `spline` that is drafted or taken by `outline()`, or a loft or sweep of one that is offset, stroked or trimmed by a round edge | is built from many arcs, up to 0.05 mm off. An extrude or revolve of such a curve is as far off, but is usually one face if the part is simple and uses that curve once | Draw each curve by its own points, and trim it by straight edges |
| Shells and fillets on `ellipse` or `spline` outlines | usually work, but add about 10 seconds. A fillet around a blunt trailing edge often fails if the foil is one spline | Draw two splines that meet at the nose, the second with `smooth: start` |
| Rounded numbers where edges should be tangent or flush, or a path square to its sketch | makes fillets, joins and sweeps fail or get a note | Calculate the point in a `let`, or use `corner:`, `round`, or a `slot` with `end_width:` |
| A curve drawn as a `polygon` of many points | gives a face for each, which later lines handle slowly or badly | A `path` of a few arcs |
| Many copies by `repeat` or `spin` of a feature | can be slow | Copy the shape in the sketch, and extrude or cut once. Give `hole` a list of points. Copy joins and cuts in separate lines |

A note in a part's details says that the kernel had to choose or couldn't finish a check, or that an imported file is damaged, or gives advice on a line. The part is usually right, and `check` lines can pass on it. Look at that place, or measure it, to see that it is what you meant. Do so after every `delete` or `move` of faces too, as a wrong shape can be a valid solid.

The warning "Fault found" names a fault in the solid, which is still built. Change the line that causes it. If no other form works, keep the line, tell the person and go on.

A line that fails is left out, and the rest of the part is still built. Its message says what to try, and often a size that works. Common causes:

- A feature and the solid touch only at a point or along a line. Let them overlap.
- A cut or a hole meets no material, or an added feature is wholly inside the solid.
- A fillet is larger than the room beside its edge.
- A line moves a finished feature. Draw it where it belongs: on a plane such as `xz(10)`, with `center:` in its shapes.
- A face is named that an earlier line has removed or covered.
- A sketch or a hole is on a whole feature (`block`) or on a round face. It needs one flat face (`block.top`).

## Names of faces and edges

Write the feature, a dot, and one of these words: `block.top`.

| Feature | Its faces |
|---|---|
| `extrude`, `revolve`, `loft`, `tube` | `start end sides side(PIECE)` |
| `cut` | `floor walls wall(PIECE)` |
| `hole` | `wall floor counterbore_wall counterbore_floor countersink` |
| `shell` | `floor walls` |

- PIECE is a piece of the sketch, by the table of shapes: `block.side(left)`. If the sketch has several shapes, name the shape too: `block.side(outline.left)`.
- `top bottom left right front back` are the flat faces toward +Z -Z -X +X -Y +Y. On a stepped part, `top` is the highest step, and `top.near([0, 0, 5])` the step nearest to a point.
- `corner_screws[2].wall` is one of a set. The first is `[0]`.
- `more_grooves[0].groove.floor` is on the first copy of `groove` that a `repeat` or `spin` makes, and stays on it when sizes change. A mirror's copy has no number: `right_grooves.groove.floor`, or `right_grooves.more_grooves[0].groove.floor`.
- A hole or a sketch on `local(more_grooves[0].groove.floor)` moves with that copy. Give its points as on the original, except in `from`; on a mirror's copy, a point with two numbers has its y reversed. Where a param moves the original, as in a centered row, use it in those points too. `local` also takes a face of such a hole, extrude or cut.
- `block.top + boss.top` is both faces. `block` alone is all its faces. On a sum, `near` picks one face for each term.

| Edges | |
|---|---|
| `edges(block.top, block.sides)` | between the first faces and the second |
| `edges(block.top)` | all edges of a face |
| `edges(block, vertical)` | some of them: `vertical horizontal straight circular convex concave` |
| `edges(block.top, boss, concave)` | the inside corner around a boss on a block |
| `edges(slots.walls.near([12, 0, 5]), block.top)` | only the face nearest to a point |
| `edges(near: [12, 0, 5])` | the line or arc that a point lies on, or else the edge whose middle is nearest |
| `edges(block.top, slots.walls, near: [12, 0, 5])` | the same, but only between those faces, where `top` is any step. With the edge's middle as the point, it holds best when sizes change |

On a face, a sketch, a hole or a frame has these directions. Its [0, 0] is the part's origin, moved straight onto the face.

| | `top` | `bottom` | `front` | `back` | `right` | `left` |
|---|---|---|---|---|---|---|
| x | +X | +X | +X | -X | +Y | -Y |
| y | +Y | -Y | +Z | +Z | +Z | +Z |

A point with three numbers is a point of the part, moved straight onto the face. Use it on sloped faces. On a face, and only there, a sketch can have its [0, 0] moved with `at`:

```
sketch side_view on xz { wedge = polygon([[0, 0], [40, 0], [40, 20], [0, 8]]) }
ramp = extrude(side_view, 30, both: true)
pin_hole = hole(ramp.side(edge[2]), at: [20, 0, 14], d: 3)
sketch pocket_plan on ramp.side(edge[2]) at [32, 0, 17] { pocket = rect(8, 12) }
pocket = cut(pocket_plan, depth: 2)
```

## Frames

A frame is a point with directions. Joints connect frames. A sketch or a hole can also be on a frame, where the part has no flat face:

```
sketch knob_plan on xy { disc = circle(d: 40) }
knob = extrude(knob_plan, 20)
rim = chamfer(edges(knob.top, knob.sides), 2)
sketch flute_plan on knob.top { flutes = spin(circle(d: 6, center: [21, 0]), count: 12) }
flutes = cut(flute_plan)
shaft_hole = hole(knob.bottom, at: [0, 0], d: 6, depth: 15)

frame side = place(origin: [20, 0, 8], z: [1, 0, 0])
set_screw = hole(side, at: [0, 0], thread: "M3", depth: 18)

frame top_center = place(knob.top, at: [0, 0])
frame shaft_end = axis(shaft_hole, at: knob.bottom)
```

A hole on a frame is drilled against the frame's z, from outside the part: it goes through all material above the frame too, and `depth:` counts from the frame. To start at the frame, `cut` a circle with a `depth:`. On a face, z points out of the part. `axis` puts the frame on the axis of a hole, where it meets that face, and `axis(pipe, at: pipe.end)` on a tube's end. `x: [0, 1, 0]` sets the frame's x too.

`axis` of several holes is a set of frames that all point one way. For holes that were spun, name the first too: `axis(pin_hole + more_pin_holes, at: block.top)`. To put parts round an axis with each one turned, such as blades on a hub, spin a frame. That is far quicker than spinning a feature:

```
sketch hub_plan on yz { disc = circle(d: 100) }
hub = extrude(hub_plan, 30)
frame blade_seats = spin(place(origin: [15, 0, 50], z: [0, 0, 1], x: [1, 0, 0]), count: 24, about: x)
```

## Parts that use other parts

`post.part`:

```
partdown 2
part "Post" {
  param pin_d: length = 8 in 4..12 "Pin diameter"
  sketch base_plan on xy { outline = circle(d: 40) }
  base = extrude(base_plan, 10)
  sketch pin_plan on base.top { outline = circle(d: pin_d) }
  pin = extrude(pin_plan, 12)
  frame seat = place(base.top, at: [0, 0])
}
```

A part can read the sizes of another file. So the arm's hole always fits the post's pin:

`arm.part`:

```
partdown 2
part "Arm" {
  use post = part("post.part")
  param length: length = 60 in 40..120 "Length"
  sketch plan on xy { outline = slot(from: [0, 0], to: [length, 0], width: 24) }
  arm = extrude(plan, 8)
  bore = hole(arm.top, at: [0, 0], d: post.pin_d + 0.2)
  frame underside = axis(bore, at: arm.bottom)
}
```

## Assemblies

`swing.asm`:

```
partdown 2
assembly "Swing arm" {
  use post = part("post.part")
  use arm = part("arm.part", length: 90)
  joint swing = revolute(post.seat, arm.underside, limit: -90..90 deg, at: 30 deg)
  pose parked = [swing: -90 deg]
}
```

The first part is at the origin. Each other part hangs on one joint. To place the first part too, join it to the frame `world`. A joint brings two frames together face to face: their points meet, their z axes are opposite, and their x axes are the same. With `same_way: true`, the z axes are the same too.

| Joint | |
|---|---|
| `fixed(a.seat, b.foot)` | does not move |
| `revolute(a.pin, b.bore, limit: 0..90 deg, at: 20 deg)` | turns around the first frame's z |
| `prismatic(a.rail, b.slide, limit: 0..50, at: 10)` | slides along the first frame's z |
| `ball(a.cup, b.ball, limit: 25 deg)` | leans by up to `limit:` in any direction, and turns about its own z unless `twist: false`. Outside a loop, `no_collisions` moves it along with any joint that it sweeps |
| `cylindrical(a.bore, b.pin, limit_z: 0..20)` | turns, and slides along the first frame's z. With `pitch: 3` it is a right-handed screw |
| `pin_slot(a.slot, b.pin, limit_x: -20..20)` | turns, and slides along the first frame's x |
| `planar(a.top, b.foot, limit_x: 0..50, limit_y: 0..30, at_y: 10)` | turns, and slides along the first frame's x and y. `parallel` slides along its z too |
| `revolute(a.pin, c.bore, follows: swing, ratio: -0.5)` | turns as far as another joint times the ratio, as gears do |
| `prismatic(a.rail, c.slide, follows: swing, per_turn: 8)` | slides 8 for each full turn of another joint, as a rack or a lead screw's nut does. A `revolute` follows a `prismatic` in the same way. For checks, one of the two needs a `limit:` |

- A joint that turns and slides takes a `revolute`'s options for its turn. Its slides have names such as `cap.z` in a `pose`, `follows:`, `physics` or `sweep:`, and `sweep: [cap]` moves them too. In a loop a slide is free, unless it has a `pitch:`, and needs its `at_x:` only beside a `ball` or a cam. Outside one, give it its limit, such as `limit_z:`, or checks can't move it. Give a screw `limit:` or `limit_z:`, but not both. As a `close`, it takes only `same_way:` and its slides' `at_x:`, `limit_x:` and so on, and the slides can't be named. If the first frame is on a mirror image, the slides are mirrored with it. In a mirrored assembly, `pitch:` turns left-handed, though a `thread` keeps its hand.
- `use screws = part("screw.part", copies: 4)` gives four parts. `fixed(plate.holes, screws.head)` puts them on the four frames of a set, such as `frame holes = axis(corner_screws, at: block.top)`.
- A joint with `follows:` takes a set too: `revolute(carrier.pins, planets.bore, follows: drive, ratio: -0.75)`. It must follow a joint that follows no other. Its own `at:` is where it stands when the design opens, so if you change the driver's `at:`, change each follower's by the ratio.
- A driven joint names a part that the assembly uses: `revolute(arm.pin, hand.bore, motor: arm)`. It takes its limits from that part's file, which has `let torque_limit = 2 Nm` (or `force_limit`) and `let speed_limit = 120 deg/s`. The part can be a separate motor, or the link that holds it.
- Simulations and checks of motors also count `physics` lines, which name a joint: `physics calm = damper(elbow, damping: 0.01 Nms/rad)`, `friction(elbow, holds: 1.2 Nm)` and `spring(elbow, rate: 2 Nm/rad, free: 30 deg)`. A slide takes `Ns/mm`, `N` and `N/mm`. So does a spring or damper between two frames: `spring(arm.hook, post.hook, rate: 0.8 N/mm, free: 60)`.
- `offset_a: place(origin: [5, 0, 0], z: [0, 0, 1])` on a `joint` moves its first frame for that joint only, in the frame's own axes, and `offset_b:` its second. `offset_a: [[2, place(...)]]` moves only the third of a set. The editor writes these when a person moves a part.
- `pose` gives a name to values of the joints. It doesn't move anything by itself.
- `part("arm.part", mirror: yz)` is the part's mirror image. `mirror: [none, yz][side]` picks by a param.
- Some linkages are a closed loop, such as four bars. Give `free: true` to every revolute or prismatic joint but the one that drives them (a ball is always free), and write the last joint as `close last = revolute(link.tip, rocker.tip)`. Free joints and `close` take sets, and a set may close on one frame. Give each free joint an `at:` near where it will stand.
- `fit threads = threaded(bolts, housing)` says that bolts are screwed in, and `pressed(pin, plate)` that a pin is pressed in. Such an overlap is no collision, as far as a thread or a press fit accounts for it. `pitch: 1`, or the overlap's depth `by: 0.02`, says how far; without them it is the coarse pitch, or 0.05 mm. For a friction fit of two fixed parts, `pinched(tongue, housing, by: 0.1)` lets one go up to that far, at most 0.5 mm, into flat faces of the other.
- A roller follows a cam with `close ride = rides(tappet.axle, cam.rim, radius: 5)`, where the cam's file has `frame rim = track(profile)` for its sketch. The follower's joint is `free`, and its `at:` puts the roller outside the cam. The roller is held on the outer outline, whether or not a spring would do that, and wherever it stands along its axle.
- `arm reach = chain(from: shoulder, flange: fore.end, tool: hand.grip)` tells a simulator which joints are a robot arm. It moves nothing, and counts only in the outermost assembly.
- `use hand = assembly("hand.asm")` puts an assembly into another. Its frames are named through its parts: `hand.palm.wrist`.

## STEP assemblies

`assembly("pump.step")` uses a STEP file part by part, each with its name, color and place. "Cap screw" is then `pump.cap_screw`, and its third copy is `pump.cap_screw[2]`. A part's separate solids are numbered like copies: with two motors of two solids, the second motor is `motor[2]` and `motor[3]`. To pick a subassembly, list its parts. `use scan = assembly("scan.stl")` shows a mesh without repairing it, as `scan.mesh`, which checks can't measure.

`pump.asm`:

```
partdown 2
assembly "Pump" {
  use pump = assembly("pump.step", replace: [mount: part("bracket.part")], without: [lid, cap_screw[2]])

  // The lid moves up by 5.
  use lifted = assembly("pump.step", only: [lid])
  frame higher = place(origin: [0, 0, 5], z: [0, 0, 1], x: [1, 0, 0])
  joint lift = fixed(higher, lifted.world, same_way: true)

  // A new part.
  use post = part("post.part")
  frame post_place = place(origin: [80, 0, 0], z: [0, 0, 1])
  joint post_joint = fixed(post_place, post.seat, same_way: true)
  check clearance(post, pump.mount) >= 1
}
```

- `replace:` puts a part in place of all copies, or of one. Draw it in the old part's own axes. To change the old part, export it alone as STEP, and `import` that.
- `without:` leaves parts out, and `only:` leaves out all others, even those with no body. These three options hold only for their own line, so repeat `replace:` for a changed part that moves.
- `material: ["304 stainless", lid: "PLA", seal[1]: ["Viton", 1850 kg/m3]]` gives this line's parts their materials, and so their masses. The one without a name is for all other parts, and can stand alone: `material: "PLA"`. A replacement has only its own file's material. An export doesn't write these into the original file.
- `lifted.world` is the file's origin. Each frame written here is also a frame of the file, in its coordinates, such as `pump.higher` or `lifted.higher`.
- The export is the original file with these changes, so a replaced part keeps its old name and color, unless the old one was a mesh or a surface. A new part doesn't get the old one's material, properties or tolerances, nor its curves if it replaces all copies. The old part, exported alone from this file and then changed, keeps those that still hold. A `material` line replaces the old material, though not in the part's written notes. If the part has other solids too, it is left without one. If the design adds parts or moves the whole file, a new top assembly holds it all.
- `clearance` of named parts takes seconds if neither moves. Through a joint's range it can take minutes, and so can any other check of the assembly, which may build all the file's parts.

## Checks

A `check` line states a requirement, and changes no shape. When you run the checks, each says whether it holds, with the figure or the parts that collide. The editor doesn't run them, so they don't guard a person's later edits or exports.

`checked.asm`:

```
partdown 2
assembly "Checked swing arm" {
  use post = part("post.part")
  use arm = part("arm.part")
  joint swing = revolute(post.seat, arm.underside, limit: -90..90 deg, at: 30 deg)
  check no_collisions()
  check clearance(arm, ground) >= 5
  check size.z < 30
}
```

- `no_collisions()` moves every joint through its whole range. `no_collisions(sweep: [])` is quicker: it looks only at the pose that the joints' `at:` give. To try another pose, change `at:`. `until: [[claw, vial]]` ends the motion where two parts are meant to meet. An overlap of up to 0.03 mm doesn't count. A STEP assembly's own parts are checked against each other only if the design holds nothing else. A design with very large or very many parts is measured more coarsely, and its checks say how coarsely; check a group in its own file for more precision.
- A screw in a tapped hole overlaps it. Say so with a `fit` line.
- `clearance(a, b)` is the least gap of two parts over the joints' ranges. `mass < 200 g` needs a material in each part. `min_wall >= 2` goes in a part's own file. So do `capacity(cup.top) >= 250 mL`, and `overhang <= 45 deg`, for printing along +Z, where bridges and level holes count too. `bolts_on(a, b) >= 4` counts the holes of two parts that line up.
- With many parts or gears a collision check can take a minute. Save the design as soon as it builds, check it afterwards, and then take the line out.
