# Dungeon Forge for Godot 4.8

A Godot 4.8 / GDScript port of [threejs-procedural-dungeon](https://github.com/majidmanzarpour/threejs-procedural-dungeon)
by Majid Manzarpour (MIT). It's a deterministic procedural dungeon generator you can watch build itself room by room.

Rooms are scattered and pushed apart, then Delaunay-triangulated and reduced to a minimum spanning tree.
Some loops are added back, rooms get roles (entrance, combat, elite, treasure, shrine, boss), and the
result is carved into a tile grid and dressed with theme props, liquids, lights and particles. Every
stage draws from a single `mulberry32` stream, so a seed always rebuilds the same dungeon.

The generator matches the JavaScript original exactly: the same seed and settings give the same tile
grid, rooms, props and name in both versions. `tests/parity_test.gd` checks this. The one
deliberate difference is doorway arch placement, which fixes a bug in the original (see below).

![Dungeon Forge in Godot: seed 1337, Ancient theme](docs/preview.jpg)

*Seed 1337, Ancient theme, captured with Godot 4.8-rc1's Compatibility renderer on a software GPU.*

## Running it

1. Open Godot 4.8 and **Import** this folder (`project.godot`).
2. Press **F5**. The dungeon, meshes and textures are generated in code. The environment, key
   light, camera and post-FX pass are nodes in `main.tscn` that you can edit in the inspector.
   Each theme still sets fog, background, ambient colour and light colour/energy when it forges.

## Controls

The camera is a Blender-style controller (`scripts/blender_cam.gd`) on the **Camera** node.

| Action | Input |
| --- | --- |
| Fly | hold right mouse: mouse to look, `W` `A` `S` `D` to move, `E` / `Space` up, `Q` down, `Shift` faster, wheel sets fly speed |
| Orbit | middle-drag (or `Alt` + left-drag) |
| Pan | `Shift` + middle-drag (or `Alt` + `Shift` + left-drag) |
| Zoom | mouse wheel / trackpad pinch |
| Perspective / orthographic | `Numpad 5` (flying switches to perspective) |
| Frame the dungeon | `Home` / `Numpad .` |
| Random seed and forge | `R` or **Roll** |
| Cycle theme | `T` |
| Cycle ceilings | `C` |
| Graph overlay | `G` |
| Difficulty heatmap | `H` |
| Post FX | `P` |
| Skip build animation | `Space` |

Hotkeys are ignored while you fly, so `Space` and the movement keys only move the camera. A new
seed or room count reframes the camera; changing theme or toggles keeps your view. The camera's
speeds, sensitivities and options (`Emulate Three Button Mouse`, `Auto Perspective`) are in the
inspector, and its field of view sets the perspective lens.

The panel at the top left has the same controls as the original: seed, theme (AUTO, Ancient,
Molten, Frost, Grim, Verdant), object layers, rooms (12 to 80), loopiness, decor density, and the
overlay, heatmap, animation and post-FX toggles. It also shows live stats. Below the sliders are the
ceiling mode and ceiling height controls (see Ceilings).

## Ceilings

![Raised walls, solid roofs, and a cutaway barrel vault from inside the boss room](docs/ceilings.jpg)

Ceilings are off by default. Pick a mode in the panel, press `C` to cycle, or set **Ceiling Mode**
and **Ceiling Height Scale** in the **Ceilings** group on the **Main** node:

- **Off**: the original walls, about 2 units tall.
- **Raised walls**: each wall rises to the ceiling height planned for the rooms and corridors next
  to it, but nothing covers the rooms.
- **Cutaway ceilings**: raised walls plus ceilings that face down. You see them from inside, but they
  are invisible from the overhead camera and cast no shadow, so the top-down view still works.
- **Solid roofs**: raised walls plus closed roofs with an outer shell that casts shadows. From above
  you see the domes and vaults; inside, only torches and the faint ceiling bounce light the rooms.

Heights come from the same room data the generator uses (`scripts/dungeon_ceilings.gd`):

| Room | Height | Shape |
| --- | --- | --- |
| Corridors | oppressive (2.1 to 2.6) | flat |
| Treasure | oppressive or low | vault or flat |
| Crypts (rooms with graves) | low or medium | barrel vault |
| Small / medium / large combat | oppressive to medium / low to high / medium to cathedral, higher for hard rooms | round rooms domed; octagons mostly domed; rectangles flat, vaulted or domed |
| Entrance | medium or high | flat or vault |
| Elite | medium to cathedral | by shape |
| Shrine | high or cathedral | dome |
| Lake halls | at least high | dome |
| Boss | cathedral (8.5 to 11.5) | dome or vault |

**Ceiling height** (50 to 200%) squashes or stretches every height above the 2.1 minimum. The
ceiling plan draws from its own seeded stream, so a seed always gives the same ceilings, and
turning ceilings on doesn't change the layout, props or parity with the JavaScript original.
Tall walls are stacked from blocks about 2 units high, so a custom `wall` part keeps its
proportions. The ceiling mesh is generated (stone mapped in world space, tinted with the theme's wall
colour) and isn't a custom part slot yet.

## Theme overrides

The **Main** node has a **Theme Overrides** group in the inspector:

- **Theme Overrides Environment** (on by default): each theme sets the WorldEnvironment's
  background, fog and ambient light when it forges. Turn it off to keep what you set on the
  WorldEnvironment node.
- **Theme Overrides Sun** (on by default): each theme sets the Sun's colour and energy. Turn it
  off to keep the Sun node's values.

## Using your own meshes and scenes

Every dungeon part can be replaced, per theme. On the **Main** node, open **Custom Parts** and
create a `DungeonThemeParts` resource in **Default Parts** (used by every theme) or in a theme's
own slot (**Ancient Parts**, **Molten Parts**, ...). Each part slot takes a **Mesh** or a
**PackedScene**:

- Leave a slot empty to use the generated part. A theme's own resource is checked first, then
  Default Parts, then the generated mesh.
- **Scene Mode** chooses how PackedScenes are used. *Merge Meshes* (default) flattens every
  MeshInstance3D in the scene into one mesh drawn with a MultiMesh, which is fast for thousands
  of tiles but ignores scripts, lights and collision. *Instance Nodes* instances the whole scene
  once per placement, which keeps scripts, lights, collision and animation but costs one node tree
  per placement. Use it for torches or chests rather than floor and wall tiles.
- **Use Theme Tint**: off (default) keeps your parts' own materials, and surfaces without a
  material get the generated one. On draws them with the theme's material and per-tile colours.
- The difficulty heatmap only recolours floors drawn with a MultiMesh and the theme tint.

Authoring conventions (1 unit = 1 grid tile, +Y up, origin at the base): `floor_tile` has its top
at y = 0; `wall` is a 1 × 1 × 1 block from y = 0 to 1, stretched in Y to the wall height (about 2);
wall-mounted parts (torch, banners, icicles, roots) face +Z away from the wall; everything else
stands on y = 0 at its tile centre. Slots are grouped as Architecture, Lighting, Props, Theme
Props, and Rooms & Spawns. See `scripts/dungeon_theme_parts.gd` for the full list.

## Using the generator in your own game

`DungeonGenerator` is pure data with no rendering, so you can use it on its own:

```gdscript
var d := DungeonGenerator.generate({
	"seed": 1337,
	"room_count": 42,        # 12..80
	"loop_chance": 0.15,     # 0..1, Delaunay edges added back as loops
	"decor_density": 0.6,    # 0..1
	"theme_key": DungeonThemes.auto_key(1337),  # or "ancient", "molten", "frost", "grim", "verdant"
})
# d.W, d.H              grid size
# d.grid[y * d.W + x]   DungeonGenerator.VOID / FLOOR / WALL / POOL
# d.room_id, d.corridor, d.doorway, d.bfs (distance from the entrance), d.lake_mask
# d.rooms               {id, cx, cy, w, h, shape, type, depth, difficulty, ...}
# d.edges               {a, b, is_loop, is_critical}
# d.entrance, d.boss    room indices
# d.props, d.spawns, d.torches, d.pools, d.lake_cells, d.arches
# d.name, d.valid, d.stats
```

## Project layout

```
project.godot
main.tscn               WorldEnvironment, Sun (DirectionalLight3D), Camera (orthographic) and
                        PostFX nodes; edit tone mapping, glow, shadows and camera here
scripts/
  rng.gd                mulberry32 (bit-exact with the JS version), Math.imul, Math.round
  delaunay.gd           Bowyer-Watson triangulation
  themes.gd             theme data, AUTO theme hash, colour helpers
  dungeon_generator.gd  the pipeline: scatter -> separate -> Delaunay -> MST + loops
                        -> semantics -> carve -> BFS validation -> decorate
  dungeon_ceilings.gd   ceiling plan: height class and flat/vault/dome per room, corridors
  geo_kit.gd            procedural meshes (chamfered blocks, spires, chests, braziers...)
  tex_kit.gd            procedural textures (stone, cracks, rune circle, portal swirl, glow)
  dungeon_theme_parts.gd  per-theme custom part slots (Mesh or PackedScene)
  part_meshes.gd        merges custom scenes into meshes, fills in missing materials
  dungeon_view.gd       MultiMesh scene building, liquids, particles, lights, overlay, build reveal
  ui_panel.gd           control and telemetry panel
  blender_cam.gd        Blender-style camera controller (fly, orbit, pan, zoom, persp/ortho)
  main.gd               hotkeys, panel wiring, framing (uses the nodes in main.tscn)
shaders/                liquid, particles (GL points), glow, additive decals, ceiling, post pass
tests/                  parity test and its fixtures (generated from the JS original)
```

## Tests

```bash
godot --headless --import                          # first run only: builds the class cache
godot --headless -s res://tests/parity_test.gd     # generator vs the JavaScript original
godot --headless -s res://tests/smoke_test.gd      # every theme, toggle and hotkey, theme overrides, custom parts, camera, ceilings
```

The parity test runs 76 cases: 9 seeds × 4 room/loop/decor settings, plus every theme on two seeds.
It compares them with output recorded from the original JavaScript and exits non-zero on any
mismatch. With Godot 4.8-rc1, all 76 cases match and the smoke test runs without script errors.

## Differences from the three.js version

The generator is a 1:1 port apart from one bug fix:

- **Doorway arches.** The original chose each arch's direction from whichever side of the doorway
  cell it checked first (east/west before north/south) and never checked where the posts landed.
  Where a corridor runs alongside a room or turns into it at a corner, that put frames in the
  open floor, turned along the corridor instead of across it (about a third of all arches). The
  port only places an arch across a straight opening of 1 to 3 cells with a wall on both sides.
  Every correctly placed original arch is kept, a few missed ones are added, and the generator
  draws no random numbers here, so the rest of the dungeon is unchanged. The parity fixture's
  `arches` and `archHash` come from `tests/tools/fixed_arches.mjs`, which applies the fixed rule
  to the JavaScript generator's output; `archesOriginal` keeps the original count.

The rendering is as close as Godot allows, with these changes:

- **Lighting.** three.js uses a physically based light model with its own intensity units. Godot's
  units are different, so light strength is converted: Godot doesn't divide diffuse light by π,
  so the gains are about 4× the authored theme values. Tune `OMNI_K`, `DIR_K` and `AMBIENT_K` at
  the top of `scripts/dungeon_view.gd`. The hemisphere light is approximated with a flat ambient
  colour that blends the sky and ground colours.
- **Post FX.** Bloom uses the Environment's glow instead of the hand-written bright-pass and blur.
  Tilt-shift, colour grade, vignette and grain are a screen shader (`shaders/post.gdshader`).
  ACES tone mapping comes from the Environment.
- **Fog.** three.js `FogExp2` is squared exponential and Godot's fog is plain exponential, so the
  density is converted to give the same haze at the fixed camera distance.
- **Instancing.** `InstancedMesh` becomes `MultiMeshInstance3D` with per-instance colours. The build
  reveal rewrites instance transforms each frame, as the original does.
- **Textures.** The canvas-2D textures are redrawn by a small software painter at startup, which
  takes about a second.
- Godot has no "prefers reduced motion" setting, so turn off **Animate build** if you want instant forges.

## License

MIT. See [LICENSE](LICENSE). The original three.js project is © 2026 Majid Manzarpour, also MIT.
