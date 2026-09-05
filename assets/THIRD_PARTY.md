# Third-party assets

All files listed here are released under Creative Commons Zero 1.0 (CC0).
Attribution is not required, but the creators deserve credit.

## Quaternius — Modular Sci-Fi MegaKit

Source: https://quaternius.com/packs/modularscifimegakit.html
Mirror used: https://store.godotengine.org/asset/quaternius/modular-sci-fi-megakit/

Models are authored at real-world scale, so they are placed at scale 1.0.

- `models/quaternius_megakit/Prop_Computer.glb` — `Props/Prop_Computer`
- `models/quaternius_megakit/Prop_Fan_Small.glb` — `Props/Prop_Fan_Small`
- `models/quaternius_megakit/Prop_Barrel_Large.glb` — `Props/Prop_Barrel_Large`
- `models/quaternius_megakit/Prop_Rail_3.glb` — `Props/Prop_Rail_3`
- `models/quaternius_megakit/Prop_AccessPoint.glb` — `Props/Prop_AccessPoint`
- `models/quaternius_megakit/Prop_Vent_Big.glb` — `Props/Prop_Vent_Big`
- `models/quaternius_megakit/Column_Pipes.glb` — `Columns/Column_Pipes`

Each model was repacked from the kit's `.gltf` + `.bin` pair into a single
self-contained `.glb`, with images, textures, samplers and materials removed.
The kit's glTF export references PBR trim atlases that are not shipped next to
the `.gltf` files, and `Room` overrides every prop with the project's own grid
shader, so stripping them removes a broken dependency rather than any detail.
It also keeps each prop between 22 KB and 40 KB (the pipe column, 250 KB).

## rubberduck — 50 CC0 Sci-Fi SFX

Source: https://opengameart.org/content/50-cc0-sci-fi-sfx

- `audio/rubberduck/alert_beep.ogg` — `beep_02.ogg`
- `audio/rubberduck/confirmation.ogg` — `terminal_02.ogg`
- `audio/rubberduck/ui_switch.ogg` — `terminal_07.ogg`
- `audio/rubberduck/radio_call.ogg` — `terminal_05.ogg`
- `audio/rubberduck/radio_cancel.ogg` — `terminal_08.ogg`
- `audio/rubberduck/radar_jam.ogg` — `loop_machine_02.ogg`
- `audio/rubberduck/ambience.ogg` — `loop_ambient_01.ogg`

## rubberduck — 100 CC0 metal and wood SFX

Source: https://opengameart.org/content/100-cc0-metal-and-wood-sfx

- `audio/rubberduck/footstep_metal.ogg` — `metal_hit_05.ogg`
- `audio/rubberduck/wall_knock.ogg` — `metal_hit_02.ogg`

License: https://creativecommons.org/publicdomain/zero/1.0/
