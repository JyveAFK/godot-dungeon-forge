# Dungeon Forge for Godot 4.8

A Godot 4.8 / GDScript port of [threejs-procedural-dungeon](https://github.com/majidmanzarpour/threejs-procedural-dungeon)
by Majid Manzarpour (MIT). It's a deterministic procedural dungeon generator you can watch build itself room by room.

Rooms are scattered and pushed apart, then Delaunay-triangulated and reduced to a minimum spanning tree.
Some loops are added back, rooms get roles (entrance, combat, elite, treasure, shrine, boss), and the
result is carved into a tile grid and dressed with theme props, liquids, lights and particles. Every
stage draws from a single `mulberry32` stream, so a seed always rebuilds the same dungeon.

The generator matches the JavaScript original exactly: the same seed and settings give the same tile
grid, rooms, props and name in both versions. `tests/parity_test.gd` checks this.

![Dungeon Forge in Godot: seed 1337, Ancient theme](docs/preview.jpg)

*Seed 1337, Ancient theme, captured with Godot 4.8-rc1's Compatibility renderer on a software GPU.*

## Running it

1. Open Godot 4.8 and **Import** this folder (`project.godot`).
2. Press **F5**. The dungeon, meshes and textures are generated in code. The environment, key
   light, camera and post-FX pass are nodes in `main.tscn` that you can edit in the inspector.
   Each theme still sets fog, background, ambient colour and light colour/energy when it forges.

## Controls

| Action | Input |
| --- | --- |
| Pan | left-drag |
| Zoom | mouse wheel / trackpad pinch |
| Orbit | right-drag or shift + left-drag |
| Random seed and forge | `R` or **Roll** |
| Cycle theme | `T` |
| Graph overlay | `G` |
| Difficulty heatmap | `H` |
| Post FX | `P` |
| Skip build animation | `Space` |

The panel at the top left has the same controls as the original: seed, theme (AUTO, Ancient,
Molten, Frost, Grim, Verdant), object layers, rooms (12 to 80), loopiness, decor density, and the
overlay, heatmap, animation and post-FX toggles. It also shows live stats.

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
  geo_kit.gd            procedural meshes (chamfered blocks, spires, chests, braziers...)
  tex_kit.gd            procedural textures (stone, cracks, rune circle, portal swirl, glow)
  dungeon_view.gd       MultiMesh scene building, liquids, particles, lights, overlay, build reveal
  ui_panel.gd           control and telemetry panel
  main.gd               camera rig, input, wiring (uses the nodes in main.tscn)
shaders/                liquid, particles (GL points), glow, additive decals, post pass
tests/                  parity test and its fixtures (generated from the JS original)
```

## Tests

```bash
godot --headless --import                          # first run only: builds the class cache
godot --headless -s res://tests/parity_test.gd     # generator vs the JavaScript original
godot --headless -s res://tests/smoke_test.gd      # forges every theme, flips every toggle and hotkey
```

The parity test runs 76 cases: 9 seeds × 4 room/loop/decor settings, plus every theme on two seeds.
It compares them with output recorded from the original JavaScript and exits non-zero on any
mismatch. With Godot 4.8-rc1, all 76 cases match and the smoke test runs without script errors.

## Differences from the three.js version

The generator is a 1:1 port. The rendering is as close as Godot allows, with these changes:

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
