# Lanterns Above the Mist

An original 3D third-person **cultivation (xianxia) action RPG** built in Godot 4.8. You are a young cultivator in a world of mist-wrapped karst peaks, floating islands and ruined sects. You fight spirit beasts with spells and sword arts, rise through nine realms of cultivation, and choose how the story ends at the ninth lantern.

The game was built by a team of AI agents that I directed and ran (see [How it was built](#how-it-was-built)).

![The sect compound by day and night](docs/screenshots/sect_compound.jpg)

## Features

- **Spells as the main attack.** Five elemental techniques: Cinder Sparrows (fire), Hoarfrost Needles (ice), Stonewake (earth), Loomlight Thunder (lightning) and Tide Bell (water). Each one costs qi from a bar that refills over time. You learn them from technique scrolls found in the world and set them on a hotbar.
- **Real-time melee.** Fists and sword arts, with dodges and hit-pause. Three perfect dodges in a row trigger the *Three-Stroke Seal*, which calls spirit lightning down on marked enemies.
- **Movement kit.** Run, a mid-air leap, air dash, wall-run, mantling, wading through water, and **sword flight**: stand on your sword to fly over the map.
- **Cultivation progression.** Nine realms, from *Dew Gathering* to *Sky Sea*, each with stages. You break through each realm by surviving a tribulation storm. You can also meditate, cultivate at spirit springs, absorb beast cores, unlock perks and brew pills at an alchemy kiln.
- **Spirit beasts.** A bestiary of distinct creatures, each with a signature attack you can read and dodge. There are elite beast kings and a boss, the Unstruck Bell. Enemy behaviour uses LimboAI behaviour trees.
- **Story.** NPCs with branching dialogue, main and side quests (24 in total), the Shardscale Guild shop, ambient NPC lines that react to your progress and the weather, opening and ending cinematics, and **two endings**.
- **World.** A day/night cycle with mist, moonlight, rain, wet ground and puddles. There are a sea of clouds, floating islands, bamboo groves, waterfalls and spirit springs, and a ruined sect with a mountain gate, a pagoda, stone lanterns and a meditation dais.
- **Navigation.** A minimap, a full scroll map, fast travel by sword flight, *Spirit Sense* to reveal points of interest, and discoveries to find.
- **Polish.** A title screen, settings (graphics quality including SDFGI, audio, key rebinding), three save slots with save migration, full gamepad support, photo mode, robe dyes and emotes. It exports as a macOS app.

| | |
|---|---|
| ![Spirit beasts](docs/screenshots/beasts.jpg) | ![Sword flight](docs/screenshots/sword_flight.jpg) |
| ![Spell hotbar, qi and HUD at dusk](docs/screenshots/spells_hud.jpg) | ![Robe dyes and emotes](docs/screenshots/robes_emotes.jpg) |

![Mountain rain and wet ground](docs/screenshots/rain.jpg)
![Times of day and weather](docs/screenshots/day_night.jpg)

## Controls

| Action | Keyboard / mouse |
|---|---|
| Move / run | WASD or arrow keys (hold to run), Shift to walk |
| Attack | Left mouse or F |
| Jump / leap / mantle | Space |
| Dodge | C or Left Alt |
| Cast spell in slot 1–6 | 1–6 |
| Cast selected spell | Right mouse |
| Sword art | T |
| Sword flight | G (Space rise, X descend, Shift boost) |
| Meditate | Q |
| Talk / pick up | E |
| Pack / journal / map | Tab or I / J / M |
| Expand minimap | N |
| Spirit Sense | V |
| Perks | K |
| Robe dye / emotes | B / Z |
| Photo mode | F1 |
| Quicksave / quickload | F5 / F9 |
| Pause and settings | P (Esc releases the mouse) |

A gamepad works throughout. Spells are cast by holding LT and pressing a face button, or with D-pad Left. RT is Spirit Sense, D-pad Up expands the minimap, D-pad Right is the sword art and D-pad Down opens perks. All controls can be rebound in Settings.

## Running it

Requirements: [Godot 4.8](https://godotengine.org/), Python 3 with Pillow, and `gltfpack`.

```sh
git clone https://github.com/LiangShuang04/lanterns-above-the-mist.git
cd lanterns-above-the-mist
tools/install_addons.sh          # Terrain3D, Voxel Tools, Effekseer, LimboAI (pinned, checksum-verified)
python3 tools/fetch_assets.py    # CC0 Poly Haven scans (~95 MB); without them the game uses plain materials
godot --headless --path . --import
godot --path .
```

## Tests

The project has around 60 automated test suites, plus a scripted playthrough that completes every quest and both endings:

```sh
for t in tests/*.gd; do godot --headless --path . --script res://$t; done
godot --headless --path . --script res://tools/story_playtest.gd
godot --path . --script res://tools/shots.gd -- /tmp/shots check   # fixed-view screenshots + fps
```

## How it was built

I set up and directed a three-level team of AI agents that worked in parallel through one night of development:

- **A command hub** (Claude Opus). It planned the work, wrote briefs for each team, reviewed every submission, and merged it to `main`. It reviewed by reading the full diff, running all the tests and the full playthrough, and looking at the game in a window. It wrote no game code itself.
- **Eight team leaders** (Claude Sonnet), one each for character, enemies, spells, graphics, story, gameplay, map and release. Each one ran in its own git worktree and terminal pane. They wrote task specs, reviewed their coders' work, sent fixes back, and reported finished milestones to the hub.
- **Coders**: open models run through opencode. They wrote the code, each in its own worktree with sandboxed permissions (edit only inside its worktree, no network, a short allowlist of commands).

The rules the agents followed included:
- search for an existing library or engine feature before writing code;
- web-check every design for originality;
- one agent per worktree;
- tests that don't depend on the clock;
- no code that launches external programs;
- the full test suite plus the quest playthrough before any merge.

The hub's briefs, launch scripts, review procedure and logs are public at **[LiangShuang04/rpg-hub](https://github.com/LiangShuang04/rpg-hub)**.

3D models were made with [Sculta](https://github.com/wrong-nebula/sculta) from code (`assets/models/*.sculta`).

## Known issues

- In mid-air the character's knees bend backwards. The planned fix is a ready-made animation set or leg IK in place of the hand-made jump pose.
- Only the first areas of the nine realms are filled with content.
- Combat balance has been checked by scripted tests, not yet by long hand-played sessions.

## Project layout

```
scenes/          Godot scenes
scripts/         GDScript (player, character, combat, enemies, gameplay, story, map, ui, graphics)
data/            game content as JSON (spells, beasts, quests, dialogue, items, realms, ...)
assets/models/   Sculta sources (.sculta) and exported .glb models
tests/           automated test suites
tools/           install, asset fetch, screenshot, perf and playtest scripts
```

## Credits

- Engine: [Godot 4.8](https://godotengine.org/) with Jolt physics.
- Addons: [Terrain3D](https://github.com/TokisanGames/Terrain3D), [Voxel Tools](https://github.com/Zylann/godot_voxel), [Effekseer](https://github.com/effekseer/EffekseerForGodot4) and [LimboAI](https://github.com/limbonaut/limboai). Each is used under its own licence.
- Textures: CC0 scans from [Poly Haven](https://polyhaven.com/).
- Everything in the game's world, story, names and creatures is original.
