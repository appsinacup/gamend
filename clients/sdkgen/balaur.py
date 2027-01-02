"""The Balaur emitter: Balaur Script over the template's `core::rest`, which
speaks HTTP through the engine's `http` and keeps each call in the activity
log.

The Godot client goes through openapi-generator, which has no Balaur Script
target, so this writes one `.bs` module per tag. A script links one with
`use addons::gamend::lobbies;` and calls `lobbies::create_lobby(..)`; a
module inside the addon links its neighbours by name (`use core;`). A
function is named for its operation without the tag. The realtime events
are one file per channel under `events/` (`use addons::gamend::events::lobby;`,
`lobby::MEMBER_JOINED`) and `events.bs`, the table and the decoder.
`commands.bs` is one function per event a channel answers.
`README.md` is the reference, by tag. Everything else in the addon is the
hand-written `clients/balaur_template/`, copied over the top.

An operation that answers a session the template opens is not emitted:
`client::login_device`, `login_email`, `login_google`, `login_apple`,
`login_steam`, `confirm_registration`, `reset_password`, `login_with_code`, `confirm_email_change` and the refresh inside `core::rest` are
the one way to sign in, and each keeps the session the calls after it carry.
`oauth_session_status` stays: `auth::sign_in` polls it for a provider's page.
"""

import json
import re

from balaur_models import REF, module_name, write_models
from model import CLIENTS, ROOT, Model, body_kind, resolve, snake, wrap

TEMPLATE = CLIENTS / "balaur_template"
OUT = ROOT / "balaur_addons" / "addons" / "gamend"
REGENERATE = "clients/generate_balaur.sh"
# Every file in OUT is this emitter's or the template's, so a file neither
# writes any more (a tag renamed, say) is removed.
OWNS_OUT = True

# A tag whose file would read as something else.
FILE_NAMES = {"push": "push_tokens"}
# What a tag's file must not take: the template's files.
TAKEN = {
    "activity", "auth", "client", "commands", "core", "events", "log_sink", "logs", "prefs",
    "presence", "service", "socket", "version",
}
# Operations the template signs in with, which a game reaches only through it.
# `oauth_api_callback` is `login_steam`: a provider's code is bound to the
# server's own redirect, which redeems it, so a Steam ticket is all a game holds.
SIGN_IN = {
    "login", "device_login", "refresh_token", "confirm_registration", "reset_password", "login_with_code",
    "confirm_current_user_email_change",
    "oauth_google_id_token", "oauth_callback_api_apple_ios", "oauth_api_callback",
}

BANNER = (
    "// Written by clients/sdkgen (balaur) from the OpenAPI document.\n"
    "// Do not edit; edit the generator or the spec and run\n"
    "// clients/generate_balaur.sh.\n"
)

# Balaur Script's keywords and built-in types, which a path parameter or a
# body field could otherwise collide with when it becomes an argument name.
RESERVED = {
    "as", "async", "await", "break", "const", "continue", "else", "extern",
    "false", "fn", "for", "if", "impl", "in", "let", "loop", "mut", "nil",
    "pub", "return", "self", "struct", "true", "use", "while",
    "int", "float", "bool", "str", "any", "Node",
}
MODEL_RESERVED = RESERVED | {"class", "enum", "internal", "match", "DecodeError", "CheckedDecodeData"}


def safe(name: str) -> str:
    return f"{name}_" if name in RESERVED else name


def path_expression(op: dict, with_query: bool) -> str:
    """The path as a Balaur Script string: `{id}` interpolates `id`, which
    is the OpenAPI spelling already, and `{query}` the query string."""
    filled = re.sub(r"\{([^}]+)\}", lambda m: "{" + safe(m.group(1)) + "}", op["path"])
    tail = "{query}" if with_query else ""
    return json.dumps(filled + tail)


def file_of(op: dict) -> str:
    """The file a tag's operations go in: `Admin – KV` is `admin_kv`."""
    tag = snake(op["tag"])
    return FILE_NAMES.get(tag, tag)


def short_name(op: dict, file: str) -> str:
    """The operation without what its file already says:
    `matchmaking_join` in `matchmaking` is `join`, and `admin_list_lobbies`
    in `admin_lobbies` is `list_lobbies`."""
    name = op["id"]
    prefixes = [f"{file}_"] + (["admin_"] if file.startswith("admin_") else [])
    for prefix in prefixes:
        if name.startswith(prefix) and len(name) > len(prefix):
            name = name[len(prefix):]
            break
    return safe(name)


def response_records(model: Model, op: dict, models: dict[str, str]) -> list[tuple[int, str]]:
    response = model.spec["paths"][op["path"]][op["method"].lower()]["responses"]
    records = []
    for status, body in sorted(response.items()):
        schema = (body.get("content") or {}).get("application/json", {}).get("schema", {})
        ref = schema.get("$ref", "")
        if status.isdecimal() and 200 <= int(status) < 300 and ref.startswith(REF):
            name = ref[len(REF):]
            if f"models/{module_name(name)}.bs" in models:
                records.append((int(status), name))
    return records


def emit_function(model: Model, op: dict, file: str, name: str,
                  responses: list[tuple[int, str]]) -> str:
    """One operation as an async function over `core::rest`, answering its
    reply. Path parameters are `str`, as they are in a path; a JSON body and
    the query are maps, so `any`; a body of bytes is the bytes and the
    content type they are sent as, over `core::rest_bytes`."""
    args = [f"{safe(p)}: str" for p in op["path_params"]]
    required_body: list[str] = []
    kind = body_kind(op)
    if kind == "json":
        args.append("params: any")
        required_body = list(resolve(model.spec, op["body"]["schema"]).get("required", []))
    elif kind == "bytes":
        args += ["bytes: bytes", "content_type: str"]
    if op["query"]:
        args.append("options: any")
    # The server keeps a key for a write alone.
    keyed = op["method"] in ("POST", "PUT", "PATCH", "DELETE")
    if keyed:
        args.append("idempotency_key: any")
    called = json.dumps(f"gamend::{file}::{name}")
    out = wrap(op["summary"], 76, "///")
    out.append(f"/// `{op['method']} {op['path']}`")
    out.append(f"pub async fn {name}({', '.join(args)}) -> any {{")
    # An empty id is `.as_str()` of a number, and a path built on it asks for
    # something else.
    for param in op["path_params"]:
        out.append(f'    if {safe(param)} == "" {{')
        out.append(f"        return core::missing({called}, {json.dumps(param)});")
        out.append("    }")
    for field in required_body:
        out.append(f"    if !core::given(params, {json.dumps(field)}) {{")
        out.append(f"        return core::missing({called}, {json.dumps(field)});")
        out.append("    }")
    if op["query"]:
        for field in [q for q, needed in op["query"] if needed]:
            out.append(f"    if !core::given(options, {json.dumps(field)}) {{")
            out.append(f"        return core::missing({called}, {json.dumps(field)});")
            out.append("    }")
        allowed = ", ".join(json.dumps(q) for q, _ in op["query"])
        out.append(f"    let query = core::query(options, [{allowed}]);")
    path = path_expression(op, bool(op["query"]))
    if kind == "bytes":
        key = ", idempotency_key" if keyed else ""
        out.append(f'    let reply = await core::rest_bytes("{op["method"]}", {path}, bytes, content_type{key});')
    else:
        # A left-out body is nil, so a call with none writes none.
        body = ", params" if kind == "json" else ""
        if keyed:
            body = (body or ", nil") + ", idempotency_key"
        out.append(f'    let reply = await core::rest("{op["method"]}", {path}{body});')
    for status, record in responses:
        ty = f"{module_name(record)}::{record}"
        out += [
            f"    if core::response_is(reply, {status}) {{",
            f"        let result = types::decode({ty}, core::body(reply));",
            "        return core::checked_reply(reply, result.errors);",
            "    }",
        ]
    out.append("    reply")
    out.append("}")
    return "\n".join(out)


def by_file(model: Model) -> dict[str, list[tuple[str, dict]]]:
    """Each file's operations, with the name each takes in it."""
    files: dict[str, list[tuple[str, dict]]] = {}
    for op in model.ops:
        if op["id"] in SIGN_IN:
            continue
        file = file_of(op)
        if file in TAKEN:
            raise SystemExit(f"tag {op['tag']!r} would be gamend::{file}; add it to FILE_NAMES")
        name = short_name(op, file)
        taken = [n for n, _ in files.get(file, [])]
        if name in taken:
            raise SystemExit(f"gamend::{file}::{name} is wanted twice; {op['id']} is the second")
        files.setdefault(file, []).append((name, op))
    return files


def write_tags(model: Model, models: dict[str, str]) -> dict[str, str]:
    out = {}
    for file, ops in by_file(model).items():
        tag = ops[0][1]["tag"]
        chunks = [
            # The chunks are joined by one blank line; the banner's own end is not a second.
            BANNER.rstrip("\n"),
            f"// {tag}: one function per operation, `{file}::<name>` once a\n"
            f"// script says `use addons::gamend::{file};`.\n"
            "//\n"
            "// A call takes the path's own parameters as text (`reply[\"id\"].text()`\n"
            "// for an id a reply holds), then `params` for the request body and\n"
            "// `options` for the query where the operation has them; either may be\n"
            "// left out when the call has nothing to put in it. It is async, and\n"
            "// answers what `core::rest` answers: `await lobbies::get_lobby(id)`.\n"
            "// A call that writes takes an `idempotency_key` last, left out too: the\n"
            "// server runs a write once for a key, and answers a retry with the\n"
            "// first reply (`core::rest`).\n"
            "// With a path parameter empty or a required field left out it sends\n"
            "// nothing and logs which, and answers an `error` naming it.\n"
            "\nuse core;",
        ]
        responses = {name: response_records(model, op, models) for name, op in ops}
        modules = {module_name(record) for records in responses.values() for _, record in records}
        if modules:
            chunks[0] += "".join(f"\nuse addons::gamend::models::{name};" for name in sorted(modules))
        chunks += [emit_function(model, op, file, name, responses[name]) for name, op in ops]
        out[f"{file}.bs"] = "\n\n".join(chunks) + "\n"
    return out


def channels_of(model: Model) -> dict[str, dict[str, str]]:
    """Each channel's events, as the constant name and the signal."""
    channels: dict[str, set[str]] = {}
    for row in model.table:
        channels.setdefault(row["channel"], set()).add(row["signal"])
    named: dict[str, dict[str, str]] = {}
    for channel in sorted(channels):
        names: dict[str, str] = {}
        for signal in sorted(channels[channel]):
            name = signal.removeprefix(f"{channel}_").upper()
            if name in names:
                raise SystemExit(f"events::{channel}::{name} is both {names[name]} and {signal}")
            names[name] = signal
        named[channel] = names
    return named


def write_events(model: Model) -> dict[str, str]:
    """`events/<channel>.bs`, one constant per event, and `events.bs`."""
    out = {}
    for channel, names in channels_of(model).items():
        body = "\n".join(f'pub const {name}: str = "{signal}";' for name, signal in names.items())
        out[f"events/{channel}.bs"] = (
            BANNER
            + f"\n// What arrives on `{channel}` topics, as `events::decode` names it:\n"
            + f"// `use addons::gamend::events::{channel};`, then `{channel}::<NAME>`.\n\n"
            + body + "\n"
        )
    by_channel: dict[str, list[str]] = {}
    for row in model.table:
        by_channel.setdefault(row["channel"], []).append(
            f'        SocketEvent {{ channel: "{row["channel"]}", name: "{row["event"]}", '
            f'signal: "{row["signal"]}" }},'
        )
    tables = "".join(
        f"fn {channel}_names() -> [SocketEvent] {{\n    [\n" + "\n".join(rows) + "\n    ]\n}\n\n"
        for channel, rows in by_channel.items()
    )
    parts = ", ".join(f"{channel}_names()" for channel in by_channel)
    out["events.bs"] = (
        BANNER
        + "\n// The realtime events: the table, and the decoder that names a raw socket\n"
        "// message. OpenAPI does not describe the socket, so this comes from\n"
        "// `clients/events.json`. An event the table does not name still\n"
        "// arrives, as `message`.\n\n"
        "struct IncomingMessage { topic: str, event: str, payload: any }\n\n"
        "struct SocketEvent {\n"
        "    channel: str,\n"
        "    name: str,\n"
        "    signal: str,\n"
        "}\n\n"
        "pub struct Message {\n"
        "    pub kind: str,\n"
        "    pub topic: str,\n"
        "    pub event: str,\n"
        "    pub payload: any,\n"
        "}\n\n"
        + tables
        + "/// Every channel's rows, in the table's order.\n"
        "fn names() -> [SocketEvent] {\n"
        "    let all: [SocketEvent] = [];\n"
        f"    for rows in [{parts}] {{\n"
        "        for row in rows {\n"
        "            all.push(row);\n"
        "        }\n"
        "    }\n"
        "    all\n"
        "}\n\n"
        "/// Every row of the table: the channel a topic belongs to, the event the\n"
        "/// server sends, and what this client calls it.\n"
        "pub fn table() -> [[str]] {\n"
        "    let rows: [[str]] = [];\n"
        "    for row in names() {\n"
        "        rows.push([row.channel, row.name, row.signal]);\n"
        "    }\n"
        "    rows\n"
        "}\n\n"
        "/// The channel a topic names: `lobby:12` is `lobby`, `lobbies` is itself.\n"
        "pub fn channel_of(topic: str) -> str {\n"
        '    topic.split(":")[0]\n'
        "}\n\n"
        "/// A socket message as this client names it: `kind` (one of the\n"
        "/// channels' constants, or `message`), `topic`, `event`, and the\n"
        "/// server's `payload` as it came.\n"
        "pub fn decode(topic: str, event: str, payload: any) -> any {\n"
        "    named_message(topic, event, payload)\n"
        "}\n\n"
        "/// A socket frame with a topic and event name, or nil if either is invalid.\n"
        "pub fn decode_message(frame: any) -> Message? {\n"
        "    let incoming = types::decode(IncomingMessage, frame).value;\n"
        "    if incoming == nil {\n"
        "        return nil;\n"
        "    }\n"
        "    let message = incoming.unwrap();\n"
        '    if message.topic == "" || message.event == "" {\n'
        "        return nil;\n"
        "    }\n"
        "    named_message(message.topic, message.event, message.payload)\n"
        "}\n\n"
        "fn named_message(topic: str, event: str, payload: any) -> Message {\n"
        "    let channel = channel_of(topic);\n"
        '    let named = "message";\n'
        "    for row in names() {\n"
        "        if row.channel == channel && row.name == event {\n"
        "            named = row.signal;\n"
        "            break;\n"
        "        }\n"
        "    }\n"
        "    Message { kind: named, topic: topic, event: event, payload: payload }\n"
        "}\n"
    )
    return out


def command_function(row: dict) -> str:
    """One command as a function over `core::push`, answering its id."""
    on_user = row["channel"] == "user"
    args = ["socket: int"]
    if not on_user:
        args.append("id: str")
    fields = [(key, True) for key in row["required"]] + [(key, False) for key in row["optional"]]
    if fields:
        args.append("params: any")
    where = "the user channel" if on_user else f"`{row['channel']}:<id>`"
    out = wrap(f"`{row['event']}` on {where}.", 76, "///")
    if fields:
        listed = ", ".join(f"`{key}`{' (required)' if needed else ''}" for key, needed in fields)
        out += wrap(f"`params`: {listed}.", 76, "///")
    topic = '"user:" + auth::user_id()' if on_user else f'"{row["channel"]}:" + id'
    payload = "params" if fields else "{}"
    out.append(f"pub fn {row['name']}({', '.join(args)}) -> int {{")
    out.append(f'    core::push(socket, {topic}, "{row["event"]}", {payload})')
    out.append("}")
    return "\n".join(out)


def write_commands(model: Model) -> str:
    chunks = [
        BANNER.rstrip("\n"),
        "// Every event a channel answers, one function each, from\n"
        "// `clients/commands.json`. A call answers the id `core::push` answers,\n"
        "// to await with `task::wait`.\n"
        "\nuse auth;\nuse core;",
    ]
    chunks += [command_function(row) for row in model.commands]
    return "\n\n".join(chunks) + "\n"


def write_readme(model: Model, models: dict[str, str], omitted: list[str]) -> str:
    files = by_file(model)
    lines = [
        "# The Gamend SDK for Balaur",
        "",
        "Written by `clients/sdkgen` (balaur), in Balaur Script. Copy this",
        "directory into a project as `addons/gamend/`, beside the Balaur",
        "library's `addons/save/`, which keeps the session and the prefs; the",
        "editor's Library dock adds both. It speaks to the server over the",
        "engine's `http` and `websocket`, so a recorded run replays with no",
        "server. A script links a module with `use addons::gamend::<module>;`,",
        "and awaits a call:",
        "",
        "```rust",
        "use addons::gamend::client;",
        "use addons::gamend::lobbies;",
        "use addons::gamend::events::lobby;",
        "",
        "let login = await client::login_device(engine::device_id());",
        'let reply = await lobbies::quick_join({ "title": "duel", "max_users": 2 });',
        'if e["kind"].as_str() == lobby::MEMBER_JOINED { }',
        "```",
        "",
        f"{sum(len(ops) for ops in files.values())} operations in {len(files)} modules, and "
        f"{len(model.signals())} realtime events, {len(model.commands)} socket commands.",
        "",
        "Beside the generated modules and `events.bs`, written by hand:",
        "",
        "| Module | For |",
        "| --- | --- |",
        "| `gamend::client` | `configure`, signing in by device, email, Google ID token, Apple code or Steam ticket and confirming an email account, the socket, hooks and the key-value cache |",
        "| `gamend::auth` | The session, sign-in through a provider, and the session kept for the next run: its refresh token in the system's secure storage (`secrets::`), the rest in a save slot |",
        "| `gamend::socket` | The realtime socket's node: Phoenix Channels over `websocket`, heartbeats, reconnects and rejoins |",
        "| `gamend::presence` | The user cache |",
        "| `gamend::service` | The client's node, made beside the scene and tagged `local`: the server, the session, the sockets and every cache |",
        "| `gamend::prefs` | The player's prefs on this device |",
        "| `gamend::logs` | This run's log lines (scripts', the engine's, failed calls) shipped to the client logs as the server's policy asks, a line's leading `[category]` or `[category@screen]` filing it, an error flushing at once, numbers said as an `event` row, and what was not sent going on the next launch under its own run id; put `log_sink.bs` on a node that lives as long as the game; `describe`, `at_screen`, `collects` |",
        "| `gamend::commands` | Generated: one function per event a channel answers |",
        "| `gamend::core` | The server, HTTP with the session's token and its refresh (a JSON body, or bytes with `rest_bytes`), a file put where an upload ticket says (`upload`), the query string, the required-field check and the reply helpers, each call kept in the activity log |",
        "| `gamend::activity` | The calls `core` and the socket sent and what `client::route` heard, for the dock |",
        "| `editor/gamend.bs` | The Gamend dock in the Balaur editor: the server, the session, and what the calls answered |",
        "",
    ]
    lines += [
        "## Typed REST data",
        "",
        f"OpenAPI generates {len(models)} value structs under [models/](models/). "
        "Generated calls check successful JSON replies against their OpenAPI record. "
        "`core::ok(reply)` is false for an invalid reply, and `reply.errors` holds its field diagnostics.",
        "",
        "Use a Balaur build that supports checked decoding. Assign a successful generated "
        "reply's body to its model type to read typed fields.",
        "",
        "```rust",
        "use addons::gamend::core;",
        "use addons::gamend::models::server_time_response;",
        "use addons::gamend::time;",
        "",
        "async fn read_clock() -> int? {",
        "    let reply = await time::get_server_time();",
        "    if !core::ok(reply) { return nil; }",
        "    let clock: server_time_response::ServerTimeResponse = core::body(reply);",
        "    clock.data.server_now",
        "}",
        "```",
        "",
        "Read `.errors` for each failing path, expected type and received kind.",
        "",
        "Fields use their wire names. The decoder checks structure and primitive kinds. "
        "OpenAPI formats, enum values and other value constraints still belong to the server. "
        "Optional properties accept nil. Pure map schemas appear as typed map fields in other structs.",
        "",
        "<details>",
        f"<summary>{len(omitted)} schemas without a standalone struct</summary>",
        "",
        ", ".join(f"`{name}`" for name in omitted),
        "",
        "</details>",
        "",
    ]
    for file in sorted(files):
        ops = files[file]
        lines += [
            f"## {file}",
            "",
            f"{ops[0][1]['tag']}.",
            "",
            "| Function | Call | What it does |",
            "| --- | --- | --- |",
        ]
        for name, op in ops:
            args = list(op["path_params"])
            if body_kind(op) == "json":
                args.append("params")
            elif body_kind(op) == "bytes":
                args += ["bytes", "content_type"]
            if op["query"]:
                args.append("options")
            summary = op["summary"].replace("|", "\\|")
            lines.append(f"| `{name}({', '.join(args)})` | `{op['method']} {op['path']}` | {summary} |")
        lines.append("")
    return "\n".join(lines)


def emit(model: Model) -> dict[str, str]:
    models, omitted = write_models(model, BANNER, MODEL_RESERVED)
    return {
        **write_tags(model, models),
        **write_events(model),
        **models,
        "commands.bs": write_commands(model),
        "README.md": write_readme(model, models, omitted),
    }


def summary(model: Model) -> str:
    return (
        f"wrote {sum(len(ops) for ops in by_file(model).values())} operations, {len(model.signals())} events "
        f"and {len(model.commands)} commands"
    )
