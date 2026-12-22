extends SceneTree
## Checks the Liminal crew: agents are colonists, tasks only move at the desk,
## writes wait for approval, and the crew survives a save.
##
##   godot --headless --path . --script tests/crew_test.gd

var _failures: int = 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("CREW_FAIL ", what)

func _run_until(sim: ColonySim, done: Callable, steps: int = 6000) -> bool:
	for i in steps:
		sim._process(0.2)
		if done.call():
			return true
	return false

func _run() -> void:
	var sim := ColonySim.new()
	root.add_child(sim)
	sim.new_colony(20260)
	sim.set_process(false)
	sim.set_speed(4)
	var crew: LiminalCrew = sim.crew
	_check(crew != null and crew.agents.size() == 3, "three agents founded")
	_check(sim.colonists.size() == 6, "still six colonists")
	var june: Dictionary = crew.agents[0]
	_check(str(sim.colonist_by_id(int(june["colonist_id"]))["first_name"]) == "June", "June is a colonist")

	_check(crew.give_task("agent-1", "catalogue") == "", "read-only task accepted")
	_check(crew.give_task("agent-1", "chronicle") != "", "second task refused while busy")
	_check(crew.give_task("agent-9", "catalogue") != "", "unknown agent refused")
	var read_task: Dictionary = crew.open_task("agent-1")
	_check(_run_until(sim, func() -> bool: return str(read_task["status"]) == "done"), "read-only task finishes without approval")
	_check(crew.waiting_approvals().is_empty(), "read-only task asked for nothing")

	_check(crew.give_task("agent-2", "plans") == "", "write task accepted")
	var write_task: Dictionary = crew.open_task("agent-2")
	_check(_run_until(sim, func() -> bool: return str(write_task["status"]) == "approval"), "write task stops for approval")
	var held := float(write_task["progress"])
	for i in 400:
		sim._process(0.2)
	_check(is_equal_approx(float(write_task["progress"]), held) and str(write_task["status"]) == "approval", "nothing moves while approval waits")

	var saved: Dictionary = sim._save_data()
	if not saved.is_empty():
		var copy := ColonySim.new()
		root.add_child(copy)
		copy.set_process(false)
		_check(copy._load_data(saved), "save loads")
		_check(copy.crew.agents.size() == 3 and copy.crew.waiting_approvals().size() == 1, "crew and approval survive a save")
		copy.queue_free()
	else:
		_check(false, "save data available")

	var approval: Dictionary = crew.waiting_approvals()[0]
	_check(crew.decide(sim, str(approval["id"]), "maybe") != "", "bad decision refused")
	_check(crew.decide(sim, str(approval["id"]), "approve") == "", "approve accepted")
	_check(crew.decide(sim, str(approval["id"]), "deny") != "", "approval cannot be answered twice")
	_check(_run_until(sim, func() -> bool: return str(write_task["status"]) == "done"), "approved task finishes")

	_check(crew.give_task("agent-3", "notice") == "", "second write task accepted")
	var denied: Dictionary = crew.open_task("agent-3")
	_check(_run_until(sim, func() -> bool: return str(denied["status"]) == "approval"), "second write stops for approval")
	_check(crew.decide(sim, str(crew.waiting_approvals()[0]["id"]), "deny") == "", "deny accepted")
	_check(str(denied["status"]) == "cancelled" and float(denied["progress"]) < float(denied["minutes"]), "denied task is cancelled unfinished")

	await _check_panel()

	print("CREW_TEST ", "PASS" if _failures == 0 else "FAIL (%d)" % _failures)
	quit(1 if _failures > 0 else 0)

## The CREW panel: its buttons give tasks and answer approvals.
func _check_panel() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._start_new_colony()
	await process_frame
	var sim: ColonySim = main.sim
	sim.set_process(false)
	sim.set_speed(4)
	var hud = main.hud
	hud._on_rail_pressed("crew")
	_check(hud.crew_overlay.visible, "CREW opens from the rail")
	var give := _button(hud.crew_body, "CATALOGUE THE STORES")
	_check(give != null, "task button shown")
	if give != null:
		give.pressed.emit()
	_check(not sim.crew.open_task("agent-1").is_empty(), "task button gives the task")
	var write := _button(hud.crew_body, "DRAFT CABIN PLANS")
	if write != null:
		write.pressed.emit()
	_check(_run_until(sim, func() -> bool: return not sim.crew.waiting_approvals().is_empty()), "approval raised")
	hud._refresh_crew()
	await process_frame
	var approve := _button(hud.crew_body, "APPROVE")
	_check(approve != null and _button(hud.crew_body, "DENY") != null, "approve and deny shown")
	if approve != null:
		approve.pressed.emit()
	_check(sim.crew.waiting_approvals().is_empty(), "approve button answers it")
	_check(hud.handle_escape() and not hud.crew_overlay.visible, "escape closes CREW")
	main.queue_free()

func _button(node: Node, starts_with: String) -> Button:
	if node is Button and not node.is_queued_for_deletion() and str(node.text).begins_with(starts_with):
		return node
	for child in node.get_children():
		var found := _button(child, starts_with)
		if found != null:
			return found
	return null
