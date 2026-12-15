extends SceneTree

# Loads every script in the generated addon, which compiles it. A generator
# fault (a type that does not exist, a statically wrong expression) fails
# here rather than in a game's editor.

func _init() -> void:
	var failed := 0
	var total := 0
	var proto_ok := false
	var stack := ["res://addons/gamend"]
	while not stack.is_empty():
		var dir_path: String = stack.pop_back()
		var dir := DirAccess.open(dir_path)
		for sub in dir.get_directories():
			stack.append(dir_path.path_join(sub))
		for file in dir.get_files():
			if not file.ends_with(".gd"):
				continue
			total += 1
			var path := dir_path.path_join(file)
			var script: GDScript = load(path)
			if script == null or not script.can_instantiate():
				failed += 1
				print("FAILED: ", path)
			elif path == "res://addons/gamend/GamendProto.gd":
				proto_ok = true
	if proto_ok:
		failed += _decodes()
	failed += _locale()
	failed += _refresh_failures()
	print("checked=", total, " failed=", failed)
	quit(1 if failed > 0 else 0)


# `set_locale` names the language in the headers every call starts from, and
# "" takes it out again.
func _locale() -> int:
	var api = load("res://addons/gamend/GamendApi.gd").new()
	var headers: Dictionary = api._config.headers_base
	var ok: bool = not headers.has("Accept-Language")
	api.set_locale("zh-CN")
	ok = ok and headers.get("Accept-Language") == "zh-CN" and api.get_locale() == "zh-CN"
	api.set_locale("")
	ok = ok and not headers.has("Accept-Language") and api.get_locale() == ""
	if not ok:
		print("FAILED: set_locale: ", headers)
	return 0 if ok else 1


# Only a refresh the server refused signs the player out: a rate limit, an
# address ban, a server error or no answer at all keeps the session.
func _refresh_failures() -> int:
	var api = load("res://addons/gamend/GamendApi.gd").new()
	var signed_out := [0]
	api.auth_failed.connect(func(): signed_out[0] += 1)
	var failed := 0
	for c in [[401, 1], [403, 0], [429, 0], [503, 0], [0, 0]]:
		signed_out[0] = 0
		var error = api._make_api_error("test", "refresh", FAILED)
		error.response_code = c[0]
		api._on_refresh_failed(error, "test")
		if signed_out[0] != c[1]:
			failed += 1
			print("FAILED: refresh answered ", c[0], ": auth_failed ", signed_out[0], " times, not ", c[1])
	return failed


# Binary events decode by the generated table, as JSON mode shapes them
# (issue #99: an event a table left out reached the game as raw bytes).
func _decodes() -> int:
	var proto = load("res://addons/gamend/GamendProto.gd")
	var pb = load("res://addons/gamend/proto/gamend_realtime_pb.gd")
	var cases := []

	var read = pb.NotificationsRead.new()
	read.add_ids("n1")
	read.set_unread_count(2)
	cases.append(["notifications_read", proto.decode_event("user:u1", "notifications_read", read.to_bytes()),
		{"ids": ["n1"], "unread_count": 2}])

	var lobby = pb.Lobby.new()
	lobby.set_id("l1")
	cases.append(["lobby unchanged", proto.decode_event("lobby:l1", "updated", lobby.to_bytes()),
		{"id": "l1"}])
	lobby.set_has_members(true)
	cases.append(["lobby emptied", proto.decode_event("lobby:l1", "updated", lobby.to_bytes()),
		{"id": "l1", "has_members": true, "members": []}])

	var user = pb.User.new()
	user.set_id("u1")
	user.new_linked_providers().set_google(true)
	var linked = {"google": true, "facebook": false, "discord": false, "apple": false,
		"steam": false, "device": false, "github": false}
	cases.append(["user", proto.decode_event("user:u1", "updated", user.to_bytes()),
		{"id": "u1", "linked_providers": linked}])

	cases.append(["unmapped", proto.decode_event("lobby:l1", "unmapped", PackedByteArray()), null])

	var failed := 0
	for c in cases:
		if JSON.stringify(c[1]) != JSON.stringify(c[2]):
			failed += 1
			print("FAILED: decode ", c[0], ": ", JSON.stringify(c[1]), " != ", JSON.stringify(c[2]))
	print("decoded=", cases.size(), " failed=", failed)
	return failed
