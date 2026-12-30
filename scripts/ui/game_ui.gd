class_name GameUI
## The one hook world.gd calls: adds the HUD, pause menu, death screen and loading overlay.

static func install(world: Node3D) -> Hud:
	var hud := Hud.new()
	hud.name = "HUD"
	world.add_child(hud)
	var journal := Journal.new()
	journal.name = "Journal"
	world.add_child(journal)
	var pause := PauseMenu.new()
	pause.name = "PauseMenu"
	world.add_child(pause)
	var death := DeathScreen.new()
	death.name = "DeathScreen"
	world.add_child(death)
	var loading := LoadingOverlay.new()
	loading.name = "Loading"
	world.add_child(loading)
	return hud
