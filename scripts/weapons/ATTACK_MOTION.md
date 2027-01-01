# Attack motion data (frozen interface)

`scripts/weapons/attack_motion.gd` poses a weapon family's attack from JSON key poses.
Story 015 froze this layout for the next coders.

## Files

| File | Purpose |
|---|---|
| `data/attack_motion/_<family>.json` | Default motion for every weapon whose moveset `archetype` is `<family>` (e.g. `_spear.json`). Required for a family to animate. |
| `data/attack_motion/<weapon_id>.json` | Optional per-weapon override. When it contains the requested attack kind (`light` / `heavy`), that config replaces the family's config for that weapon. |

The family of a weapon comes from `data/movesets.json`: `movesets[weapon_id].archetype`.
`attack_motion.gd` looks for `data/attack_motion/<weapon_id>.json` first, then
`data/attack_motion/_<family>.json`. The data root is the static var
`AttackMotion.data_root` (default `res://data/attack_motion`); call
`AttackMotion.reload_data()` after changing it (tests use a `user://` folder to
check the override).

## Schema

Both file kinds share the same shape:

```json
{
  "version": 1,
  "family": "spear",
  "light": { "keys": [ ... ] },
  "heavy": { "keys": [ ... ] }
}
```

- `version`: integer, currently `1`.
- `family`: family name used when the file is a per-weapon override (optional in
  `_<family>.json`, where the filename supplies it).
- `light`, `heavy`: one attack config each. A per-weapon file may override only
  one kind; the other kind still comes from the family file.

### Attack config

```json
{ "keys": [ { ...key... }, ... ] }
```

`keys` is sorted by strictly increasing `t`, measured in seconds **relative to
contact** (`t = 0` is the moment the blow lands; negative `t` is the wind-up,
positive is follow-through and recovery). The first key must be at or before
`-0.2` s and a key must exist at `t = 0`. The player's own contact timing
(0.28 s light, 0.52 s heavy) is unchanged by this data.

### Key

```json
{
  "t": -0.12,
  "pose": {
    "pelvis": [x, y, z], "torso": [x, y, z], "head": [x, y, z],
    "arm_r": [x, y, z], "fore_r": [x, y, z],
    "arm_l": [x, y, z], "fore_l": [x, y, z],
    "thigh_l": [x, y, z], "shin_l": [x, y, z], "foot_l": [x, y, z],
    "thigh_r": [x, y, z], "shin_r": [x, y, z], "foot_r": [x, y, z]
  },
  "body_dy": -0.05,
  "r_hand": [0.15, 1.30, 0.49],
  "pitch_deg": 0.0,
  "step_l": [-0.04, 0.0, -0.27],
  "step_r": [0.04, 0.0, 0.21]
}
```

- `t`: float, seconds relative to contact (see above).
- `pose`: dictionary of joint name -> Euler XYZ radians, added to the joint's
  rest pose. `pelvis` and `head` are also sparse-interpolated with the other
  keys. `torso` / `pelvis` `y` is the turn (yaw) that sells the twist; `x` is
  the forward/back lean. Hands and legs are overwritten by IK after the pose, so
  their `pose` entries are only the starting motion for non-IK paths.
- `body_dy`: float metres added to the body height for this key (negative = sink
  into the stance, e.g. the deep heavy lunge).
- `r_hand`: `[x, y, z]` model-local target for the **right (rear) palm** in
  metres. The model faces `-Z`, so forward is negative `z`: a thrust draws the
  rear hand to positive `z` at wind-up and drives it to negative `z` at contact.
  The spear shaft passes through the rear palm and points along the model's
  facing, so the tip travels with the rear hand. `x` should stay outside the
  body radius (~0.12 m) so the shaft clears the body.
- `pitch_deg`: float degrees, tilts the shaft direction; `0` thrusts level.
- `step_l`, `step_r`: `[x, y, z]` model-local foot offsets in metres applied to
  the planted foot IK target (via `AttackMotion.foot_offset(player, side)`).
  Use `z < 0` to put the left foot forward and `z > 0` to put the right foot
  back (bow stance); keep `y = 0` so the feet stay on the ground. The front
  hand slides along the shaft (between `MIN_LEFT_GRIP` and the weapon's
  `second_grip`) to remain on the shaft when the rear hand is far forward.

## Missing fields

Missing keys/fields fall back to `0` (`r_hand` defaults to `[0.2, 1.25, 0.2]`,
`second_grip` to `0.4`, weapon `length` to `1.4`). A family without a data file
returns an empty config and the player keeps its default attack motion.

## Reading the data from code

```gdscript
var config := AttackMotion.config_for("salvaged_spear", "light") # {"keys": [...]}
var state := AttackMotion.state_at(player, "light", 0.0)         # interpolated key state at contact
```
