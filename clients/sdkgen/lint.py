"""Whether every SDK reaches everything the server offers.

    python3 clients/sdkgen lint               # what this checkout can read
    python3 clients/sdkgen lint --generated   # and openapi-generator's output (CI)

Four surfaces, from the same files the generators read: the OpenAPI document's
operations and schemas, the events the socket sends (`clients/events.json`) and
the events it answers (`clients/commands.json`). Of the events the socket sends,
each one that goes out as protobuf must also have a decoder in every SDK that
reads protobuf (issue #99: an event the C++, C# and Rust tables left out
reached the game as raw bytes). The C++ and Balaur SDKs are
checked through what their emitters write, the Godot and JavaScript clients
through their hand-written halves. What openapi-generator writes is not in the
repository, so `--generated` reads it where it lies on disk. One more check
holds the SDKs that keep the session by hand (C++, C#, Rust): every operation
that answers a session is one their `Auth` makes, so what it answers is kept.

Exits 1 and names what is missing. A new operation, schema or event fails here
until each SDK has it.
"""

import re
from collections.abc import Callable, Iterable
from pathlib import Path

import balaur
import balaur_models
import cpp
import csharp
import decoders
import rust
import ts
from model import CLIENTS, SESSION_OPS, Model, is_envelope, refs

GODOT = CLIENTS / "gamend_template"
GODOT_OUT = CLIENTS / "godot"
JS_OUT = CLIENTS / "javascript" / "src"

SDKS = ("JavaScript", "TypeScript", "Godot", "C++", "C#", "Rust", "Balaur")
PUBLIC_METHOD = re.compile(r"^  (?:async |get )?([a-zA-Z]\w*)\(.*\) \{$", re.MULTILINE)
FACADE_CALL = re.compile(r'_call_api\(\s*\w+\.new\(_config\),\s*"(\w+)"')


class Report:
    def __init__(self) -> None:
        self.cells: dict[str, dict[str, str]] = {}
        self.problems: list[str] = []

    def label(self, surface: str, sdk: str, text: str) -> None:
        self.cells.setdefault(surface, {})[sdk] = text

    def need(
        self, surface: str, sdk: str, wanted: Iterable[str], have: Callable[[str], bool]
    ) -> None:
        """Every one of `wanted` must satisfy `have`."""
        items = list(wanted)
        missing = [item for item in items if not have(item)]
        self.label(surface, sdk, f"{len(items) - len(missing)}/{len(items)}")
        if missing:
            self.problems.append(f"{sdk} {surface}: missing {', '.join(sorted(missing))}")

    def print(self) -> None:
        width = max(len(surface) for surface in self.cells) + 2
        print("".ljust(width) + "".join(sdk.ljust(12) for sdk in SDKS))
        for surface, cells in self.cells.items():
            print(surface.ljust(width) + "".join(cells.get(sdk, "-").ljust(12) for sdk in SDKS))
        for problem in self.problems:
            print(f"\n{problem}")


def text_of(paths: Iterable[Path]) -> str:
    return "\n".join(path.read_text() for path in paths)


def camel(name: str) -> str:
    return re.sub(r"_(\w)", lambda m: m.group(1).upper(), name)


def operations(report: Report, model: Model, generated: bool) -> None:
    surface = f"operations ({len(model.ops)})"
    ids = [op["id"] for op in model.ops]

    if generated and JS_OUT.is_dir():
        api = text_of(sorted((JS_OUT / "api").glob("*.js")))
        report.need(surface, "JavaScript", ids, lambda i: f" {camel(i)}(" in api)
        check_signatures(report, model, api)
    else:
        report.label(surface, "JavaScript", "generated")

    declared = ts.emit(model)["index.d.ts"]
    report.need(
        surface,
        "TypeScript",
        ids,
        lambda i: f" {camel(i)}(" in declared and f" {camel(i)}WithHttpInfo(" in declared,
    )

    # What a game calls is the façade, written by hand, so it is what can lag.
    called = set(FACADE_CALL.findall((GODOT / "GamendApi.gd").read_text()))
    report.need(surface, "Godot", ids, lambda i: i in called)
    stale = called - set(ids)
    if stale:
        report.problems.append(
            f"Godot {surface}: GamendApi.gd calls what the API lacks: {', '.join(sorted(stale))}"
        )
    check_facade_arguments(report, model, surface, generated)
    if generated and (GODOT_OUT / "apis").is_dir():
        apis = text_of(sorted((GODOT_OUT / "apis").glob("*.gd")))
        missing = [i for i in ids if f"func {i}(" not in apis]
        if missing:
            report.problems.append(f"Godot {surface}: not generated: {', '.join(missing)}")

    header = cpp.emit(model)["include/gamend/api.hpp"]
    report.need(surface, "C++", [model.name(op) for op in model.ops], lambda n: f" {n}(" in header)

    # A game SDK carries no admin API, so C# answers to the player operations.
    api_cs = csharp_file(model, "Api.g.cs")
    names = [name for _, name in csharp.names(model.player())]
    report.need(surface, "C#", names, lambda n: f" {n}(" in api_cs)

    api_rs = rust_file(model, "api.rs")
    names = [name for _, name in rust.names(model.player())]
    report.need(surface, "Rust", names, lambda n: f"fn {n}(" in api_rs)

    written = balaur.emit(model)
    report.need(
        surface,
        "Balaur",
        [f"{file}.bs::{name}" for file, ops in balaur.by_file(model).items() for name, _ in ops],
        lambda item: f"pub async fn {item.split('::')[1]}(" in written[item.split("::")[0]],
    )


def generated_parameters(model: Model, op_id: str) -> list[str]:
    """The arguments openapi-generator's GDScript function takes before its two
    callbacks: the required ones first (`sortParamsByRequiredFlag`), each group
    in the document's order, the body last of its group."""
    for path, item in model.spec["paths"].items():
        for op in item.values():
            if isinstance(op, dict) and op.get("operationId") == op_id:
                params = [(p["name"], bool(p.get("required"))) for p in op.get("parameters", [])]
                body = op.get("requestBody")
                if body:
                    params.append(("<body>", bool(body.get("required"))))
                return [n for n, r in params if r] + [n for n, r in params if not r]
    return []


def facade_arguments(text: str, at: int) -> list[str] | None:
    """The items of the list literal `_call_api(api, "op", [...])` passes from
    `at` (just after the operation's name); [] for no list, None for a list
    built elsewhere."""
    rest = text[at:].lstrip()
    if rest.startswith(")"):
        return []
    rest = rest[1:].lstrip() if rest.startswith(",") else rest
    if not rest.startswith("["):
        return None
    items, depth, start, i = [], 0, 1, 0
    while i < len(rest):
        c = rest[i]
        if c == '"':
            i = rest.index('"', i + 1)
        elif c in "[({":
            depth += 1
        elif c in "])}":
            depth -= 1
            if depth == 0:
                items.append(rest[start:i].strip())
                return [item for item in items if item]
        elif c == "," and depth == 1:
            items.append(rest[start:i].strip())
            start = i + 1
        i += 1
    return None


GDSCRIPT_FUNC = re.compile(r"^func (\w+)\(\n(.*?)^\)", re.MULTILINE | re.DOTALL)
GDSCRIPT_PARAM = re.compile(r"^\t(\w+)\s*[:=,]", re.MULTILINE)


def written_parameters() -> dict[str, list[str]]:
    """What openapi-generator wrote, where it lies on disk (`--generated`): each
    function's parameters before its callbacks, in snake_case."""
    found = {}
    for path in sorted((GODOT_OUT / "apis").glob("*.gd")):
        for match in GDSCRIPT_FUNC.finditer(path.read_text()):
            names = [n for n in GDSCRIPT_PARAM.findall(match.group(2))]
            names = [n for n in names if n not in ("on_success", "on_failure")]
            found[match.group(1)] = [re.sub(r"(?<!^)([A-Z])", r"_\1", n).lower() for n in names]
    return found


def check_facade_arguments(
    report: Report, model: Model, surface: str, generated: bool = False
) -> None:
    """`_call_api` appends the two callbacks to the list and `callv`s it, so a
    list one short puts `on_success` where an optional parameter goes: the call
    never answers. The list must match the generated function's parameters, by
    count, and by place where an argument is named after its parameter."""
    text = (GODOT / "GamendApi.gd").read_text()
    written = written_parameters() if generated and (GODOT_OUT / "apis").is_dir() else {}
    wrong = []
    for match in FACADE_CALL.finditer(text):
        op_id = match.group(1)
        args = facade_arguments(text, match.end())
        params = generated_parameters(model, op_id)
        params = written.get(op_id, params)
        if args is None or not params and op_id not in {op["id"] for op in model.ops}:
            continue
        if len(args) != len(params):
            wrong.append(f"{op_id} passes {len(args)} of ({', '.join(params)})")
            continue
        for index, arg in enumerate(args):
            name = re.sub(r"(?<!^)([A-Z])", r"_\1", arg).lower()
            if re.fullmatch(r"\w+", arg) and name in params and params.index(name) != index:
                wrong.append(f"{op_id} passes {arg} where ({', '.join(params)}) has {params[index]}")
                break
    if wrong:
        report.problems.append(f"Godot {surface}: GamendApi.gd's arguments: {'; '.join(wrong)}")


def csharp_file(model: Model, name: str) -> str:
    return csharp.emit(model)[f"{csharp.GENERATED}/{name}"]


def rust_file(model: Model, name: str) -> str:
    return rust.emit(model)[f"{rust.GENERATED}/{name}"]


def check_signatures(report: Report, model: Model, api: str) -> None:
    """The declarations against what openapi-generator wrote: a parameter in the
    wrong place or an `opts` key spelled otherwise type-checks and then fails."""
    wrong = []
    for op in model.ops:
        name = camel(op["id"])
        call = f"{name}WithHttpInfo({', '.join(ts.signature(model, op))}) {{"
        if call not in api:
            wrong.append(call)
        start = api.find(call)
        body = api[start : api.find("return this.apiClient.callApi", start)]
        for key, _, _ in ts.opts_entries(ts.operation_of(model, op)):
            if start >= 0 and f"opts['{key}']" not in body:
                wrong.append(f"{name}: opts.{key}")
    if wrong:
        report.problems.append(f"TypeScript declarations differ from the JavaScript: {', '.join(wrong)}")


def client_methods(report: Report) -> None:
    """Every public method of the hand-written JavaScript has its declaration."""
    source = text_of(CLIENTS / name for name in ("realtime.js", "session.js", "webrtc.js"))
    names = sorted(set(PUBLIC_METHOD.findall(source)) - {"constructor"})
    declared = ts.HAND_WRITTEN.read_text()
    report.need(
        f"client methods ({len(names)})",
        "TypeScript",
        names,
        lambda n: re.search(rf"\b{n}\b", declared),
    )


def schemas(report: Report, model: Model, generated: bool) -> None:
    every = model.spec["components"]["schemas"]
    surface = f"schemas ({len(every)})"

    # openapi-generator writes no class for a schema that is only a map
    # (currency -> balance): whatever uses it holds a plain map.
    classes = [
        name
        for name, schema in every.items()
        if schema.get("properties") or "additionalProperties" not in schema
    ]

    if generated and JS_OUT.is_dir():
        report.need(surface, "JavaScript", classes, lambda s: (JS_OUT / "model" / f"{s}.js").exists())
    else:
        report.label(surface, "JavaScript", "generated")

    declared = ts.emit(model)["index.d.ts"]
    report.need(
        surface,
        "TypeScript",
        every,
        lambda s: f"class {s} {{" in declared or f"type {s} =" in declared,
    )

    # A generated model is `Gamend<Schema>`, and two scripts cannot share a
    # `class_name`: the clash fails the addon's compile, not the generator.
    written = set(
        re.findall(r"^class_name (\w+)", text_of(sorted(GODOT.glob("*.gd"))), re.MULTILINE)
    )
    clashing = sorted(s for s in every if f"Gamend{s}" in written)
    if clashing:
        report.problems.append(
            f"Godot {surface}: a hand-written class has the model's name: {', '.join(clashing)}"
        )
    if generated and (GODOT_OUT / "models").is_dir():
        report.need(surface, "Godot", classes, lambda s: (GODOT_OUT / "models" / f"Gamend{s}.gd").exists())
    else:
        report.label(surface, "Godot", "generated")

    # `{data}` and `{data, meta}` get no struct: `Response::as` and `page` read them.
    models = cpp.emit(model)["include/gamend/models.hpp"]
    report.need(
        surface,
        "C++",
        every,
        lambda s: is_envelope(every[s]) or f"struct {s} {{" in models or f"using {s} =" in models,
    )
    player = model.player().spec["components"]["schemas"]
    classes_cs = set(re.findall(r"\bclass (\w+)", csharp_file(model, "Models.g.cs")))
    report.need(surface, "C#", player, lambda s: is_envelope(player[s]) or s in classes_cs)
    types_rs = set(re.findall(r"pub (?:struct|type) (\w+)", rust_file(model, "models.rs")))
    report.need(surface, "Rust", player, lambda s: is_envelope(player[s]) or s in types_rs)
    models, _ = balaur_models.write_models(model, balaur.BANNER, balaur.MODEL_RESERVED)
    records = [name for name, schema in every.items() if schema.get("properties")]
    report.need(
        surface,
        "Balaur",
        records,
        lambda name: f"models/{balaur_models.module_name(name)}.bs" in models,
    )


def server_events(report: Report, model: Model) -> None:
    surface = f"server events ({len(model.table)})"

    # A JSON frame reaches `channel.on` as it came; only protobuf needs a decoder.
    binary = [row["event"] for row in model.table if row["message"]]
    decoding = f"protobuf decoders ({len(binary)})"
    # Every SDK that reads protobuf decodes by `Model.event_messages()`: the
    # native ones from their schema files, JavaScript and Godot from the
    # committed tables `sdkgen decoders` writes (read from disk, so a stale
    # one fails). Every binary event must resolve to its message there, the
    # topic's kind first, then `*`, as their decoders look it up.
    rows = model.event_messages()

    def resolves(row: dict) -> bool:
        hits = [m for k, e, m in rows if e == row["event"] and k == row["channel"]]
        hits = hits or [m for k, e, m in rows if e == row["event"] and k == "*"]
        return hits[:1] == [row["message"]]

    wrong = [row["event"] for row in model.table if row["message"] and not resolves(row)]
    tables = {
        "JavaScript": ((CLIENTS / decoders.JS).read_text(), '["{k}", "{e}", "{m}"]'),
        "Godot": ((CLIENTS / decoders.GODOT).read_text(), '["{k}", "{e}", "{m}"]'),
        "C++": (cpp.emit(model)["src/proto_schema.cpp"], '{{"{k}", "{e}", "{m}"}}'),
        "C#": (csharp_file(model, "ProtoSchema.g.cs"), '("{k}", "{e}", "{m}")'),
        "Rust": (rust_file(model, "proto_schema.rs"), '("{k}", "{e}", "{m}")'),
    }
    for sdk, (text, row) in tables.items():
        emitted = {(k, e) for k, e, m in rows if row.format(k=k, e=e, m=m) in text}
        report.need(
            decoding,
            sdk,
            binary,
            lambda e, emitted=emitted: e not in wrong and any(ev == e for _, ev in emitted),
        )

    declared = ts.emit(model)["index.d.ts"]
    report.need(surface, "TypeScript", [row["event"] for row in model.table], lambda e: f'"{e}"' in declared)

    routing = text_of(GODOT / name for name in ("GamendApi.gd", "GamendWebRTC.gd", "GamendSignalingClient.gd"))
    report.need(surface, "Godot", [row["event"] for row in model.table], lambda e: f'"{e}"' in routing)

    events = cpp.emit(model)["include/gamend/events.hpp"]
    report.need(
        surface,
        "C++",
        [row["event"] for row in model.table],
        lambda e: f', "{e}", ' in events,
    )

    events_cs = csharp_file(model, "Events.g.cs")
    report.need(surface, "C#", [row["event"] for row in model.table], lambda e: f', "{e}", ' in events_cs)

    events_rs = rust_file(model, "events.rs")
    report.need(surface, "Rust", [row["event"] for row in model.table], lambda e: f'event: "{e}"' in events_rs)

    table = balaur.emit(model)["events.bs"]
    report.need(
        surface,
        "Balaur",
        [row["event"] for row in model.table],
        lambda e: f'name: "{e}", signal: ' in table,
    )


def commands(report: Report, model: Model) -> None:
    surface = f"socket commands ({len(model.commands)})"
    events = [row["event"] for row in model.commands]

    js = text_of(CLIENTS / name for name in ("realtime.js", "webrtc.js"))
    report.need(surface, "JavaScript", events, lambda e: f"'{e}'" in js)

    godot = text_of(sorted(GODOT.glob("*.gd")))
    report.need(surface, "Godot", events, lambda e: f'"{e}"' in godot)

    header = cpp.emit(model)["include/gamend/commands.hpp"]
    report.need(surface, "C++", events, lambda e: f'"{e}"' in header)

    commands_cs = csharp_file(model, "Commands.g.cs")
    report.need(surface, "C#", events, lambda e: f'"{e}"' in commands_cs)

    commands_rs = rust_file(model, "commands.rs")
    report.need(surface, "Rust", events, lambda e: f'"{e}"' in commands_rs)

    written = balaur.emit(model)["commands.bs"]
    report.need(surface, "Balaur", events, lambda e: f'"{e}"' in written)


# What `Auth` is written in, per SDK whose session is kept by hand.
AUTH_SOURCES = {
    "C++": CLIENTS / "cpp_template" / "src" / "auth.cpp",
    "C#": CLIENTS / "csharp_template" / "src" / "Gamend" / "Auth.cs",
    "Rust": CLIENTS / "rust_template" / "src" / "auth.rs",
}
SESSION_REPLIES = {"SessionResponse", "OAuthSessionStatusResponse"}


def session_operations(report: Report, model: Model) -> None:
    """Every operation that answers a session is one `Auth` makes, so what it
    answers is kept, and the game told, as a login's is. A path parameter is
    whatever `Auth` puts there (`steam` in `/auth/{provider}/callback`)."""
    answering = sorted(
        op.get("operationId", "")
        for item in model.spec["paths"].values()
        for method, op in item.items()
        if isinstance(op, dict)
        and any(
            name in SESSION_REPLIES
            for code, reply in op.get("responses", {}).items()
            if code.startswith("2")
            for name in refs(reply)
        )
    )
    unlisted = [i for i in answering if i not in SESSION_OPS]
    if unlisted:
        report.problems.append(
            f"session operations: answer a session but are not in SESSION_OPS: {', '.join(unlisted)}"
        )
    paths = {op["id"]: op["path"] for op in model.ops if op["id"] in SESSION_OPS}
    surface = f"session operations ({len(paths)})"
    for sdk, source in AUTH_SOURCES.items():
        written = source.read_text()

        def made(op_id: str, written: str = written) -> bool:
            parts = re.split(r"\{[^}]+\}", paths[op_id])
            return f'"{parts[0]}' in written and (not parts[-1] or f'{parts[-1]}"' in written)

        report.need(surface, sdk, paths, made)


def run(model: Model, generated: bool) -> int:
    report = Report()
    operations(report, model, generated)
    session_operations(report, model)
    schemas(report, model, generated)
    server_events(report, model)
    commands(report, model)
    client_methods(report)
    report.print()
    return 1 if report.problems else 0
