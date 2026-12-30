# TASK: Ballast Tamper (id `tamper`), a corrupted track-maintenance mech

Concept (original): a rail ballast-tamping machine (real ones hammer gravel under sleepers with vibrating steel tines) that SEXTANT pulled off the line and put on four stubby walking legs that end in old flanged rail wheels. It is low and wide (~1.6 m tall, 2.4 m long, 1.5 m wide), a slab-sided yellow-orange maintenance chassis gone brown with rust, a hazard-striped front bumper, a bank of eight vertical tamping tines hanging under its nose like a portcullis of steel teeth, a small operator cab on top (empty, glass cracked, a cyan SEXTANT eye-lens glowing inside where the driver sat), hydraulic hoses, and a hydraulic reservoir tank on its back that glows amber when it overheats (the weak point).
Silhouette: a low crab-like slab with a "comb" of teeth at the front: nothing like a humanoid mech or a spider tank.

Required parts (each with pivot): `torso` (chassis), `head` (the cab, can swivel), `thigh_l`, `thigh_r` (front legs), `shin_l`, `shin_r` (rear legs), `tines` (the tine bank, pivot at its top hinge so it can rise and slam), `weak_point` (reservoir tank, emit_amber material).
Triangle budget: <= 8000.
behaviour (JSON): "brute". faction "construct". tier 3. pack_size [1,1]. High health (~260), slow (move_speed ~2.6).
Attacks (at least 3): "tamp" (raises the tines high, they vibrate and whine, then slams them into the ground in front: ~1.0 s telegraph, a line of gravel spikes erupts 4 m forward), "sweep" (swivels the whole tine bank sideways like a rake, ~0.7 s), "vent" (after two tamps it overheats: the reservoir hatch opens, steam vents, it stands still 2.5 s; this is the punish window).
Weak point: the reservoir, multiplier 3.0, exposed "after:tamp" (only during the vent/overheat window; otherwise armoured).
Death FX: the reservoir bursts in amber steam and sparks, the tines drop loose, the cab eye flickers out cyan → dark.
