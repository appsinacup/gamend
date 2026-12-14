"""The protobuf tables the JavaScript and Godot clients decode by.

    python3 clients/sdkgen decoders            # rewrite both tables
    python3 clients/sdkgen decoders --check    # fail when one is stale (CI)

Both clients decode a binary socket event the way the native SDKs do
(`src/proto.cpp`): look its message up by topic kind and event, then turn
the message into the event's JSON-mode payload by one generic walk. These
are the two things that walk needs and the `.proto` and `clients/events.json`
already say: which message each event carries (`Model.event_messages()`),
and each message's fields with their label (singular, optional, repeated,
map), which a decoded godobuf or static protobufjs object does not tell.

`gamend_event_messages.js` sits beside `gamend_proto.js`;
`gamend_template/proto/gamend_event_messages.gd` beside the godobuf classes.
Both are committed, so the clients need no generator to build.
"""

import json

from model import CLIENTS, SCALARS, Model, proto_messages

TEMPLATE = None
OUT = CLIENTS
REGENERATE = "python3 clients/sdkgen decoders"

JS = "gamend_event_messages.js"
GODOT = "gamend_template/proto/gamend_event_messages.gd"

NOTE = (
    "Written by clients/sdkgen (decoders) from proto/gamend_realtime.proto and\n"
    "clients/events.json. Do not edit; run `python3 clients/sdkgen decoders`."
)


def tables(model: Model) -> tuple[list[list[str]], dict[str, list[list]]]:
    """The events and the messages: `[kind, event, message]` rows, and per
    message its fields as `[number, name, label, type]`, `type` a scalar
    (`String`, `Int64`, `Bytes`, …) or another message's name."""
    messages = proto_messages()
    names = {name for name, _ in messages}
    fields = {}
    for name, declared in messages:
        rows = []
        for f in sorted(declared, key=lambda f: f["number"]):
            kind = f["type"]
            if kind not in SCALARS and kind not in names:
                raise SystemExit(f"{name}.{f['name']}: unknown type {kind}")
            rows.append([f["number"], f["name"], f["label"], SCALARS.get(kind, kind)])
        fields[name] = rows
    events = []
    for kind, event, message in model.event_messages():
        if message not in names:
            raise SystemExit(f"{event}: {message} is not in proto/gamend_realtime.proto")
        events.append([kind, event, message])
    return events, fields


def write_js(model: Model) -> str:
    events, fields = tables(model)
    rows = "\n".join(f"  {json.dumps(row)}," for row in events)
    messages = "\n".join(
        f"  {name}: {json.dumps(declared)}," for name, declared in sorted(fields.items())
    )
    comment = "\n".join(f"// {line}" for line in NOTE.split("\n"))
    return (
        f"{comment}\n"
        "\n"
        "/** Which message a binary event carries: `[kind, event, message]`, `*` any topic. */\n"
        f"export const EVENT_MESSAGES = [\n{rows}\n]\n"
        "\n"
        "/** Each message's fields: `[number, name, label, type]`. */\n"
        f"export const MESSAGE_FIELDS = {{\n{messages}\n}}\n"
    )


def gd(value) -> str:
    """A GDScript literal of a JSON value: the two read the same for these."""
    return json.dumps(value)


def write_godot(model: Model) -> str:
    events, fields = tables(model)
    rows = "\n".join(f"\t{gd(row)}," for row in events)
    messages = "\n".join(f"\t{gd(name)}: {gd(declared)}," for name, declared in sorted(fields.items()))
    comment = "\n".join(f"## {line}" for line in NOTE.split("\n"))
    return (
        "extends RefCounted\n"
        "\n"
        f"{comment}\n"
        "\n"
        "## Which message a binary event carries: [kind, event, message], \"*\" any topic.\n"
        f"const EVENT_MESSAGES := [\n{rows}\n]\n"
        "\n"
        "## Each message's fields: [number, name, label, type].\n"
        f"const MESSAGE_FIELDS := {{\n{messages}\n}}\n"
    )


def emit(model: Model) -> dict[str, str]:
    return {JS: write_js(model), GODOT: write_godot(model)}


def summary(model: Model) -> str:
    return f"wrote the decoder tables of {len(model.event_messages())} events"
