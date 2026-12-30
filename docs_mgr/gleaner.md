# TASK: Line Gleaner (id `gleaner`), a salvage drone that hunts in tethered strings

Concept (original): pre-collapse rail-line inspection drones that SEXTANT reprogrammed to strip metal. They fly in a "string" of 3, linked by a glowing tow-cable spooled from the lead drone, and they reel prey in. Each drone is a flat, kite-shaped hull (~0.9 m wide, 0.25 m thick) with two folded grapple claws under its belly, a single cyan inspection lamp at the nose, ragged strips of reflective rail-warning tape trailing behind like a kite tail, and a cable spool with a pulsing battery cell on its back (the weak point). It hovers ~1.4 m above the ground (the model's lowest point is at z=1.0, so the GLB origin is on the ground beneath it).
Silhouette: a flat floating chevron with a tail: nothing like a quadcopter, nothing humanoid.

Required parts (each with pivot): `torso` (the hull), `head` (the nose lamp housing, can tilt), `arm_l`, `arm_r` (grapple claws, pivot at the belly hinge), `tail` (the tape tail, pivot at the hull rear), `weak_point` (battery cell on the spool, emit_cyan material).
Triangle budget: <= 3000 (there are many of them).
behaviour (JSON): "pack". faction "construct". tier 1-2. pack_size [3,3]. Low health (~25), fast (move_speed ~7).
Attacks (at least 2): "snare" (the lead fires its tow-cable at the player: telegraph = nose lamp turns from cyan to hot white and the claws open, ~0.6 s; on hit it slows the player), "dive" (folds claws, tilts nose down and dives through the player: telegraph = tail tape stiffens, the hull rises 0.5 m, ~0.5 s).
Weak point: the battery cell, multiplier 2.5, exposed "always" (it is on top, so hits from above or behind find it).
Death FX: the battery pops in a cyan arc-flash (short OmniLight burst), the hull spins down trailing smoke and tape, a few scrap fragments.
