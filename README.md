# Timberline: Bowhunt

A 3D wilderness bowhunting experience built in **Godot 4.8** (Forward+ Vulkan), featuring realistic multi-stage archery mechanics, seamless first-person / third-person camera switching, a hold-breath stabilization system, interactive woodland acoustics, and reactive white-tailed deer herds.

## Download & Play (Windows)

Download the standalone `TimberlineBowhunt.exe` from the **[Latest Release](https://github.com/sholberg92/timberline-bowhunt/releases/latest)** — no Godot installation required.

Or open the project directly in **Godot 4.8-stable**.

## Features

- **Main Menu, Loading Screens & Pause Menu:** Live 3D golden-hour misty forest backdrop, threaded asynchronous scene loading with hunting tips, and in-game pause menu.
- **Full Controls Remapping:** Rebind any keyboard or mouse action with automatic conflict swapping, mouse & aim sensitivity sliders, invert-Y option, and persistent settings (`user://settings.cfg`).
- **Comprehensive Graphics Options:** Quality presets (`Low` / `Medium` / `High` / `Ultra`), Window Mode, Resolution, VSync, Render Scale, MSAA, Shadow Quality, SSAO, SDFGI, Volumetric Fog, Glow/Bloom, dynamic Foliage Density, and Field of View.
- **Hunting Lodge, Sleep Cycle & Wall-Mounted Bow Rack:** Walk into the timber lodge beside the trailhead overlooking the valley. Sleep in the cabin bed (`E`) to advance time of day (`Golden Hour` → `Twilight Dusk` → `Dawn Mist` → `High Morning`), refill your quiver, and refresh deer herds. Swap freely (`E`) between **3 distinct bows** hanging on the wall rack:
  - **Timberline Recurve:** Balanced laminated walnut hunter (`68 m/s`, balanced draw & stability).
  - **Ashwood War Longbow:** Traditional instinctive flat-longbow (`84 m/s`, high damage, heavier draw).
  - **Apex Hunting Compound:** Machined cam bow with 3-pin glowing fiber sight and 75% let-off hold stability.
- **Minimalist Diegetic HUD & Clean Menus:** Curved draw-tension & hold-breath arcs hug the sight reticle only when needed, paired with quiet iconographic stealth/quiver glyphs, sleek contextual `[E]` interact prompts with bow stat comparison bars, and uncluttered floating menus.
- **2-Bone IK Hunter, Quiver & Flexing Bows:** Analytic 2-bone arm IK locks the draw hand cleanly onto the quiver mouth, bowstring nock, and cheek anchor across all 10 archery states (`IDLE` → `REACH_QUIVER` → `PULL_ARROW` → `NOCK_ARROW` → `READY_NOCKED` → `DRAWING` → `HOLDING` → `RELEASING` → `FOLLOW_THROUGH` + `LET_DOWN`).
- **Seamless 1P / 3P View Switching (`V`):** Switch anytime between third-person over-the-shoulder view and unobstructed first-person bow sight view.
- **Hold Breath Mechanic (`Shift` while aiming/drawing):** Reduces Lissajous aim sway by 82%, tightens focus FOV, deepens edge vignette, and tracks lung capacity with heartbeat audio feedback.
- **Wooded Nature Level & Interactive Twigs:** 260×260m rolling valley with sunlit meadow, winding creek, multi-biome terrain shader, instanced Douglas firs, oaks, boulders, logs, ferns, wind-swaying grass, and 85 dry twig clusters that snap loudly when stepped on carelessly (or only rustle softly when crouching slowly).
- **Noise-Reactive White-Tailed Deer AI:** 20-bone rigged Stags & Does reacting naturally to movement speed, twig snaps, bowstring twang, herd alarms, and line-of-sight across `GRAZING`, `WANDERING`, `ALERT_LISTEN`, `INVESTIGATE_STARE`, `FLEEING` (with white-tail flagging), `WOUNDED`, and `DOWNED` states, complete with heart/lung vital hitboxes.

## Default Controls

| Action | Key |
|---|---|
| Move | `W` `A` `S` `D` |
| Sprint | `Shift` |
| Crouch / Stealth | `C` |
| Slow Stalk | `Alt` |
| Jump | `Space` |
| Switch First-Person / Third-Person | `V` |
| Pull & Nock Arrow (or Restock) | `R` |
| Draw & Release Bow | Hold & Release `Left Click` |
| Aim Focus | Hold `Right Click` |
| Hold Breath (while aiming/drawing) | Hold `Shift` |
| Let Down / Cancel Draw | `Q` |
| Interact (Lodge Bed / Wall Bow Rack) | `E` |
| Pause / Settings | `Esc` |

## Rebuilding 3D Assets & Audio

All 3D `.glb` assets and `.wav` sound effects are reproducibly generated via the scripts in `tools/`:
- `tools/generate_hunter_assets.py` (Blender 5.2)
- `tools/generate_deer_assets.py` (Blender 5.2)
- `tools/generate_nature_assets.py` (Blender 5.2)
- `tools/generate_audio.py` (Python 3)
