class_name GamendProto
extends RefCounted

## Protobuf event decoding for gamend realtime transports.
##
## Decodes by the server's `GamendWeb.EventCodec` mapping (wire contract:
## proto/gamend_realtime.proto in the gamend repo), as the generated
## `proto/gamend_event_messages.gd` gives it: no code per event. Used by
## GamendWebSocket when constructed with format "protobuf" and by
## GamendWebRTC DataChannels negotiated with protocol "protobuf".
##
## Decoded payloads match the JSON-mode payload keys, with two documented
## differences: timestamps are unix-millisecond ints (`*_ms` fields) and
## metadata/data values are already parsed.

const PB = preload("res://addons/gamend/proto/gamend_realtime_pb.gd")
const TABLES = preload("res://addons/gamend/proto/gamend_event_messages.gd")

## Game-registered metadata schemas: entity ("user"/"lobby"/"group"/"party")
## -> generated godobuf message class (e.g. MyGamePb.UserMeta) or a
## Callable(PackedByteArray) -> Variant.
static var _meta_schemas := {}


## Registers the game's metadata schema for an entity (mirrors the server
## plugin's UserMeta/LobbyMeta/GroupMeta/PartyMeta registration). With a
## message class the decoded payload's "metadata" becomes the typed message
## instance; with a Callable, whatever it returns. Without a registration,
## binary metadata is left on the payload as raw "metadata_pb" bytes.
static func register_meta_schema(entity: String, schema) -> void:
	_meta_schemas[entity] = schema


## Game-registered KV data schemas (mirrors the plugin's kv_schemas/0):
## exact key or "*"-suffixed prefix -> godobuf message class or Callable.
static var _kv_exact := {}
static var _kv_prefixes := []


## Registers the game's KV data schema for a key or "*"-suffixed key prefix
## (e.g. "loadout" or "match:*"). Exact keys win; longest prefix wins.
static func register_kv_schema(pattern: String, schema) -> void:
	if pattern.ends_with("*"):
		_kv_prefixes.append([pattern.substr(0, pattern.length() - 1), schema])
		_kv_prefixes.sort_custom(func(a, b): return a[0].length() > b[0].length())
	else:
		_kv_exact[pattern] = schema


static func _kv_schema_for(key: String) -> Variant:
	if _kv_exact.has(key):
		return _kv_exact[key]
	for entry in _kv_prefixes:
		if key.begins_with(entry[0]):
			return entry[1]
	return null


## Decodes a binary event payload received on `topic` for `event`.
## Returns a Dictionary, or null when the event has no protobuf mapping.
##
## One walk for every event, the way every Gamend SDK shapes it
## (`clients/cpp_template/src/proto.cpp`): what came on the wire, then
## proto3's left-out zeros (JSON mode sends them), except an explicitly
## optional field and a list or map beside a `has_X` that is not true (the
## server left it out as unchanged, not empty). Which message an event
## carries, and each message's fields, are `gamend_event_messages.gd`,
## generated from the `.proto` and the server's event table.
static func decode_event(topic: String, event: String, data: PackedByteArray) -> Variant:
	var name := _message_of(topic.split(":", true, 1)[0], event)
	if _classes.is_empty():
		var script: Script = PB
		_classes = script.get_script_constant_map()
	if name == "" or not _classes.has(name):
		return null
	var msg = _classes[name].new()
	if msg.from_bytes(data) != PB.PB_ERR.NO_ERRORS:
		push_warning("GamendProto: failed to decode %s %s" % [event, name])
		return null
	return _shape(name, msg)


## The godobuf message classes by name.
static var _classes := {}


## Which message a binary `event` on a `kind` of topic carries, or "". A
## topic-specific row wins over "*", as in the server's clause order.
static func _message_of(kind: String, event: String) -> String:
	for row in TABLES.EVENT_MESSAGES:
		if row[0] == kind and row[1] == event:
			return row[2]
	for row in TABLES.EVENT_MESSAGES:
		if row[0] == "*" and row[1] == event:
			return row[2]
	return ""


static func _shape(message: String, msg) -> Dictionary:
	var fields: Array = TABLES.MESSAGE_FIELDS[message]
	var out := {}
	var bytes := {}
	for field in fields:
		var number: int = field[0]
		var name: String = field[1]
		var label: String = field[2]
		var type: String = field[3]
		var service = msg.data[number]
		var value = service.field.value
		if label == "Map":
			if value.size() > 0:
				var map := {}
				for entry in value:
					map[entry.get_key()] = _convert(type, entry.get_value())
				out[name] = map
		elif label == "Repeated":
			if value.size() > 0:
				var list := []
				for item in value:
					list.append(_convert(type, item))
				out[name] = list
		elif service.state == PB.PB_SERVICE_STATE.FILLED:
			if type == "Bytes":
				bytes[name] = value
			else:
				out[name] = _convert(type, value)
	var names := bytes.keys()
	names.sort()
	for name in names:
		_put_bytes(out, message, name, bytes[name])
	for field in fields:
		var name: String = field[1]
		var label: String = field[2]
		var type: String = field[3]
		if (label == "Repeated" or label == "Map") and _withheld(fields, out, name):
			continue
		if label == "Repeated":
			if not out.has(name):
				out[name] = []
		elif label == "Map":
			if not out.has(name):
				out[name] = {}
		elif label == "Singular":
			if type == "Bytes":
				if not bytes.has(name):
					_put_bytes(out, message, name, PackedByteArray())
			elif not out.has(name) and not TABLES.MESSAGE_FIELDS.has(type):
				out[name] = _default_of(type)
	return out


static func _convert(type: String, value) -> Variant:
	if TABLES.MESSAGE_FIELDS.has(type):
		return _shape(type, value)
	return value


static func _default_of(type: String) -> Variant:
	match type:
		"Bool":
			return false
		"String":
			return ""
	return 0


## A list or map the server left out as unchanged: the message has a
## `has_<name>` flag beside it and it is not true (`Lobby.has_members`).
static func _withheld(fields: Array, out: Dictionary, name: String) -> bool:
	var flag := "has_" + name
	for field in fields:
		if field[1] == flag:
			return out.get(flag) != true
	return false


## A bytes field: `X_json` parsed as `X` ({} when empty or not JSON), a
## game's own protobuf through the schema it registered, anything else left
## as bytes.
static func _put_bytes(out: Dictionary, message: String, name: String, bytes: PackedByteArray) -> void:
	if name.ends_with("_json"):
		var parsed = {}
		if not bytes.is_empty():
			var json := JSON.new()
			if json.parse(bytes.get_string_from_utf8()) == OK:
				parsed = json.data
		out[name.substr(0, name.length() - 5)] = parsed
		return
	if bytes.is_empty():
		return
	var own = _decode_own(message, name, bytes, out)
	if own != null:
		out[name.substr(0, name.length() - 3) if name.ends_with("_pb") else name] = own
	else:
		out[name] = bytes


## A game's own protobuf in a bytes field, by the schema it registered: a
## metadata map's by the message it rides in (a Lobby's is the lobby's, a
## member's or a brief's the user's), a KV entry's by its key. null without one.
static func _decode_own(message: String, field: String, bytes: PackedByteArray, decoded: Dictionary) -> Variant:
	if field == "metadata_pb":
		var entity: String = {"Lobby": "lobby", "Group": "group", "Party": "party"}.get(message, "user")
		return _with_schema(_meta_schemas.get(entity), bytes, entity)
	if field == "data_pb" and message == "KvEntry":
		return _with_schema(_kv_schema_for(decoded.get("key", "")), bytes, "KV data")
	return null


static func _with_schema(schema, bytes: PackedByteArray, what: String) -> Variant:
	if schema == null:
		return null
	if schema is Callable:
		return schema.call(bytes)
	var msg = schema.new()
	if msg.from_bytes(bytes) != PB.PB_ERR.NO_ERRORS:
		push_warning("GamendProto: failed to decode %s" % what)
		return null
	return msg


## Encodes an RPC call for the protobuf "events" DataChannel protocol.
static func encode_rpc_call(id: int, plugin: String, fn: String, args: Array, idempotency_key: String = "") -> PackedByteArray:
	var env = PB.RtcEnvelope.new()
	var call = env.new_call_hook()
	call.set_id(id)
	call.set_plugin(plugin)
	call.set_fn(fn)
	call.set_args_json(JSON.stringify(args).to_utf8_buffer())
	if idempotency_key != "":
		call.set_idempotency_key(idempotency_key)
	return env.to_bytes()


## Encodes a typed RPC call. Encode the bytes with the game's schema
## (convention: <FnName>Request / <FnName>Reply, registered by the plugin);
## hooks without a registered schema error with hook_schema_missing.
static func encode_rpc_call_raw(id: int, plugin: String, fn: String, bytes: PackedByteArray, idempotency_key: String = "") -> PackedByteArray:
	var env = PB.RtcEnvelope.new()
	var call = env.new_call_hook()
	call.set_id(id)
	call.set_plugin(plugin)
	call.set_fn(fn)
	call.set_args_raw(bytes)
	if idempotency_key != "":
		call.set_idempotency_key(idempotency_key)
	return env.to_bytes()


## Decodes an RPC reply/error envelope.
## Returns {id: int, ok: bool, data: Variant} / {id: int, ok: false, error: String},
## or null when the frame is not an RPC reply.
static func decode_rpc_reply(data: PackedByteArray) -> Variant:
	var env = PB.RtcEnvelope.new()
	if env.from_bytes(data) != PB.PB_ERR.NO_ERRORS:
		return null
	if env.has_hook_reply():
		var reply = env.get_hook_reply()
		if reply.has_data_raw():
			return {"id": reply.get_id(), "ok": true, "raw": true, "data": reply.get_data_raw()}
		return {"id": reply.get_id(), "ok": true, "data": _json_bytes(reply.get_data_json())}
	if env.has_hook_error():
		var err = env.get_hook_error()
		return {"id": err.get_id(), "ok": false, "error": err.get_error()}
	return null


static func _json_bytes(bytes: PackedByteArray, default = null) -> Variant:
	if bytes.is_empty():
		return default
	return JSON.parse_string(bytes.get_string_from_utf8())
