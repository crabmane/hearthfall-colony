class_name LiminalCrew
extends RefCounted
## The Liminal OS crew living in the colony.
##
## Agents, tasks and approvals use the same names and states as the Liminal OS
## harness (GET /state), so a live feed can replace this scripted one later.
## This prototype is scripted: no model runs, and every screen says so.

const SOURCE_LABEL := "Demo crew · scripted, not live AI"
const DESK_SHIFT_MINUTES := 25.0
const APPROVAL_AT := 0.7

const STARTER := [
	{"name": "June", "profession": "Archivist"},
	{"name": "Kit", "profession": "Engineer"},
	{"name": "Moss", "profession": "Sentinel"},
]

## Tasks each profession can be given. `tool` set means the task writes
## something, so it stops for the owner's approval before it finishes.
const TASKS := {
	"Archivist": [
		{"key": "catalogue", "title": "Catalogue the stores", "minutes": 90.0, "tool": ""},
		{"key": "chronicle", "title": "Write the colony chronicle", "minutes": 140.0, "tool": "write_file", "target": "chronicle.md"},
	],
	"Engineer": [
		{"key": "survey", "title": "Survey the clearing", "minutes": 90.0, "tool": ""},
		{"key": "plans", "title": "Draft cabin plans", "minutes": 150.0, "tool": "write_file", "target": "cabin-plans.md"},
	],
	"Sentinel": [
		{"key": "watch", "title": "Review the night watch", "minutes": 80.0, "tool": ""},
		{"key": "notice", "title": "Post a fire-safety notice", "minutes": 120.0, "tool": "write_file", "target": "fire-notice.md"},
	],
}

var agents: Array = []
var tasks: Array = []
var approvals: Array = []
var next_id: int = 1
## Goes up whenever the lists change shape, so the panel knows to redraw.
var revision: int = 0

## Turns the first three living colonists into June, Kit and Moss.
func found(sim: ColonySim) -> void:
	agents.clear()
	tasks.clear()
	approvals.clear()
	var slot := 0
	for c in sim.colonists:
		if slot >= STARTER.size():
			break
		if bool(c.get("dead", false)):
			continue
		var starter: Dictionary = STARTER[slot]
		var first := str(starter["name"])
		var surname := str(c["name"]).get_slice(" ", 1)
		c["first_name"] = first
		c["name"] = first if surname.is_empty() else "%s %s" % [first, surname]
		agents.append({
			"id": "agent-%d" % (slot + 1),
			"name": first,
			"profession": str(starter["profession"]),
			"state": "idle",
			"colonist_id": int(c["id"]),
		})
		slot += 1
	revision += 1

func agent_by_id(agent_id: String) -> Dictionary:
	for a in agents:
		if str(a["id"]) == agent_id:
			return a
	return {}

func agent_for_colonist(colonist_id: int) -> Dictionary:
	for a in agents:
		if int(a["colonist_id"]) == colonist_id:
			return a
	return {}

func task_templates(agent: Dictionary) -> Array:
	return TASKS.get(str(agent.get("profession", "")), [])

## The task an agent is on now, or {} when free.
func open_task(agent_id: String) -> Dictionary:
	for t in tasks:
		if str(t["agent_id"]) == agent_id and str(t["status"]) in ["queued", "running", "approval"]:
			return t
	return {}

func waiting_approvals() -> Array:
	return approvals.filter(func(a: Dictionary) -> bool: return str(a["decision"]) == "")

func recent_tasks(limit: int = 6) -> Array:
	var out: Array = []
	for i in range(tasks.size() - 1, -1, -1):
		if str(tasks[i]["status"]) in ["done", "failed", "cancelled"]:
			out.append(tasks[i])
			if out.size() >= limit:
				break
	return out

## Whether this colonist should be at the desk: a task of theirs is moving.
func wants_desk(colonist_id: int) -> bool:
	var agent := agent_for_colonist(colonist_id)
	if agent.is_empty():
		return false
	var task := open_task(str(agent["id"]))
	return not task.is_empty() and str(task["status"]) in ["queued", "running"]

func desk_text(colonist_id: int) -> String:
	var agent := agent_for_colonist(colonist_id)
	var task := open_task(str(agent.get("id", "")))
	if task.is_empty():
		return "At the desk"
	return "Task: %s" % str(task["title"])

## Returns "" on success, or a plain reason it was refused.
func give_task(agent_id: String, key: String) -> String:
	var agent := agent_by_id(agent_id)
	if agent.is_empty():
		return "No such crew member."
	if str(agent["state"]) == "offline":
		return "%s is gone and cannot take tasks." % str(agent["name"])
	if not open_task(agent_id).is_empty():
		return "%s is already on a task." % str(agent["name"])
	for template in task_templates(agent):
		if str(template["key"]) != key:
			continue
		tasks.append({
			"id": "task-%d" % next_id,
			"agent_id": agent_id,
			"key": key,
			"title": str(template["title"]),
			"status": "queued",
			"minutes": float(template["minutes"]),
			"progress": 0.0,
			"tool": str(template.get("tool", "")),
			"target": str(template.get("target", "")),
			"approved": false,
			"reason": "",
		})
		next_id += 1
		agent["state"] = "planning"
		revision += 1
		return ""
	return "%s does not know that task." % str(agent["name"])

## decision is "approve" or "deny". Each approval is used once.
func decide(sim: ColonySim, approval_id: String, decision: String) -> String:
	if not decision in ["approve", "deny"]:
		return "Choose approve or deny."
	for approval in approvals:
		if str(approval["id"]) != approval_id:
			continue
		if str(approval["decision"]) != "":
			return "That approval was already answered."
		approval["decision"] = decision
		var task := _task_by_id(str(approval["task_id"]))
		var agent := agent_by_id(str(task.get("agent_id", "")))
		if task.is_empty() or str(task["status"]) != "approval":
			revision += 1
			return ""
		if decision == "approve":
			task["approved"] = true
			task["status"] = "running"
			agent["state"] = "tool"
			sim._log("You approved %s's write to %s." % [str(agent["name"]), str(task["target"])], "info")
		else:
			task["status"] = "cancelled"
			task["reason"] = "Denied by the owner"
			agent["state"] = "idle"
			sim._log("You denied %s's write to %s. Nothing was written." % [str(agent["name"]), str(task["target"])], "info")
		revision += 1
		return ""
	return "No such approval."

## Moves tasks along. Work only counts while the colonist is at the desk.
func tick(sim: ColonySim, game_minutes: float) -> void:
	for agent in agents:
		var c := sim.colonist_by_id(int(agent["colonist_id"]))
		var task := open_task(str(agent["id"]))
		if c.is_empty() or bool(c.get("dead", false)):
			if str(agent["state"]) != "offline":
				agent["state"] = "offline"
				if not task.is_empty():
					task["status"] = "failed"
					task["reason"] = "%s is gone" % str(agent["name"])
				revision += 1
			continue
		if task.is_empty() or str(task["status"]) == "approval":
			continue
		if str(c.get("state", "")) != "agent_work":
			continue
		if str(task["status"]) == "queued":
			task["status"] = "running"
			revision += 1
		task["progress"] = minf(float(task["minutes"]), float(task["progress"]) + game_minutes)
		var fraction := float(task["progress"]) / maxf(1.0, float(task["minutes"]))
		var needs_approval := str(task["tool"]) != "" and not bool(task["approved"])
		if needs_approval and fraction >= APPROVAL_AT:
			_ask_approval(sim, agent, task)
		elif fraction >= 1.0:
			_finish(sim, agent, task, c)
		else:
			var state := "planning" if fraction < 0.15 else ("tool" if bool(task["approved"]) else "working")
			if str(agent["state"]) != state:
				agent["state"] = state
				revision += 1

func _ask_approval(sim: ColonySim, agent: Dictionary, task: Dictionary) -> void:
	task["status"] = "approval"
	agent["state"] = "approval"
	approvals.append({
		"id": "approval-%d" % next_id,
		"task_id": str(task["id"]),
		"tool": str(task["tool"]),
		"summary": "%s wants to write %s" % [str(agent["name"]), str(task["target"])],
		"decision": "",
	})
	next_id += 1
	sim._alert("%s needs your approval" % str(agent["name"]), "%s to finish \"%s\". Open CREW to approve or deny." % [str(approvals[-1]["summary"]), str(task["title"])], "warning", 600.0)
	revision += 1

func _finish(sim: ColonySim, agent: Dictionary, task: Dictionary, c: Dictionary) -> void:
	task["status"] = "done"
	agent["state"] = "idle"
	sim._add_mood(c, "Finished a task", 4.0, 6.0)
	sim._log("%s finished: %s." % [str(agent["name"]), str(task["title"])], "story")
	revision += 1

func _task_by_id(task_id: String) -> Dictionary:
	for t in tasks:
		if str(t["id"]) == task_id:
			return t
	return {}

func to_dict() -> Dictionary:
	return {
		"agents": agents.duplicate(true),
		"tasks": tasks.duplicate(true),
		"approvals": approvals.duplicate(true),
		"next_id": next_id,
	}

## Returns false when the save has no crew, so the caller can found one.
func from_dict(data) -> bool:
	if typeof(data) != TYPE_DICTIONARY or typeof(data.get("agents", null)) != TYPE_ARRAY or data["agents"].is_empty():
		return false
	agents = data["agents"].duplicate(true)
	for a in agents:
		a["colonist_id"] = int(a.get("colonist_id", -1))
	tasks = data.get("tasks", []).duplicate(true)
	for t in tasks:
		t["minutes"] = float(t.get("minutes", 60.0))
		t["progress"] = float(t.get("progress", 0.0))
		t["approved"] = bool(t.get("approved", false))
	approvals = data.get("approvals", []).duplicate(true)
	next_id = int(data.get("next_id", tasks.size() + approvals.size() + 1))
	revision += 1
	return true
