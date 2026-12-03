"""Translate OpenAPI response and request shapes to Balaur value structs."""

import re
from functools import cache

from model import Model

REF = "#/components/schemas/"
PRIMITIVES = {"boolean": "bool", "integer": "int", "number": "float", "string": "str"}
COMPOSITION = {"allOf", "anyOf", "oneOf", "not"}


class Unsupported(ValueError):
    """The wire shape has no faithful Balaur struct representation."""


def module_name(name: str) -> str:
    words = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", name)
    return re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", words).lower()


def write_models(model: Model, banner: str, reserved: set[str]) -> tuple[dict[str, str], list[str]]:
    schemas = model.spec["components"]["schemas"]
    files = {}
    omitted = []

    def field_type(spec: dict, imports: set[str], stack: tuple[str, ...],
                   inline: dict[str, list[str]], name_hint: str) -> str:
        if "allOf" in spec and len(spec["allOf"]) == 1 and set(spec["allOf"][0]) == {"$ref"}:
            spec = {key: value for key, value in spec.items() if key != "allOf"} | spec["allOf"][0]
        if COMPOSITION.intersection(spec):
            raise Unsupported
        if "$ref" in spec:
            ref = spec["$ref"]
            if not ref.startswith(REF) or ref[len(REF):] not in schemas:
                raise Unsupported
            name = ref[len(REF):]
            schema = schemas[name]
            if "properties" in schema:
                render(name, stack)
                imports.add(module_name(name))
                ty = f"{module_name(name)}::{name}"
            else:
                if name in stack:
                    raise Unsupported
                ty = field_type(schema, imports, (*stack, name), inline, name_hint)
        else:
            match spec.get("type"):
                case "array":
                    item = field_type(spec.get("items") or {}, imports, stack, inline, name_hint + "Item")
                    ty = f"[{item}]"
                case "object" if spec.get("properties"):
                    if name_hint in inline:
                        raise Unsupported
                    inline[name_hint] = record_fields(spec, imports, stack, inline, name_hint)
                    ty = name_hint
                case "object":
                    extra = spec.get("additionalProperties", True)
                    if extra is False:
                        raise Unsupported
                    item = (field_type(extra, imports, stack, inline, name_hint + "Value")
                            if isinstance(extra, dict) else "any")
                    ty = "{ str: " + item + " }"
                case kind if kind in PRIMITIVES:
                    ty = PRIMITIVES[kind]
                case None if not spec or "x-free-form" in spec:
                    ty = "any"
                case _:
                    raise Unsupported
        return f"{ty}?" if spec.get("nullable") and ty != "any" and not ty.endswith("?") else ty

    def record_fields(schema: dict, imports: set[str], stack: tuple[str, ...],
                      inline: dict[str, list[str]], name: str) -> list[str]:
        fields = []
        required = set(schema.get("required", []))
        for field, spec in sorted(schema["properties"].items()):
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", field):
                raise Unsupported
            tail = "".join(word[:1].upper() + word[1:] for word in field.split("_"))
            ty = field_type(spec, imports, stack, inline, name + tail)
            qualifier = ""
            if field in required:
                if ty == "any" or ty.endswith("?"):
                    qualifier = "required "
            elif ty != "any" and not ty.endswith("?"):
                ty += "?"
            fields.append(f"    pub {qualifier}{field}: {ty},")
        return fields

    @cache
    def render(name: str, parents: tuple[str, ...]) -> str:
        schema = schemas[name]
        if (name in parents or not re.fullmatch(r"[A-Z][A-Za-z0-9_]*", name)
                or name in reserved or schema.get("type") != "object"
                or not schema.get("properties") or COMPOSITION.intersection(schema)):
            raise Unsupported
        imports: set[str] = set()
        inline: dict[str, list[str]] = {}
        fields = record_fields(schema, imports, (*parents, name), inline, name)

        uses = [f"use {module};" for module in sorted(imports)]
        header = [*uses, ""] if uses else []
        records = {name: fields, **inline}
        for record, record_fields_ in records.items():
            header += [f"pub struct {record} {{", *record_fields_, "}", ""]
        return banner + "\n".join(header).rstrip() + "\n"

    for name in sorted(schemas):
        try:
            source = render(name, ())
        except Unsupported:
            omitted.append(name)
            continue
        path = f"models/{module_name(name)}.bs"
        if path in files:
            raise ValueError(f"Balaur schema module name collides: {name} at {path}")
        files[path] = source
    return files, omitted
