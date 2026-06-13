#!/usr/bin/env python3
"""Validate a RunRecord JSON file against schema/run-record.schema.json.

Stdlib-only mini JSON-Schema validator covering the subset this project uses:
type (including arrays for nullable), required, properties, additionalProperties,
items, enum, const. Exit 0 = valid, 1 = invalid, 2 = usage error.
"""
import json
import os
import sys

TYPE_MAP = {
    "object": dict, "array": list, "string": str,
    "number": (int, float), "integer": int, "boolean": bool, "null": type(None),
}


def _type_ok(instance, t):
    # bool is a subclass of int in Python; reject True/False for integer/number
    if t in ("integer", "number") and isinstance(instance, bool):
        return False
    return isinstance(instance, TYPE_MAP[t])


def validate(instance, schema, path, errors):
    if "const" in schema and instance != schema["const"]:
        errors.append(f"{path}: expected const {schema['const']!r}, got {instance!r}")
        return
    if "enum" in schema and instance not in schema["enum"]:
        errors.append(f"{path}: {instance!r} not in enum {schema['enum']}")
        return
    if "type" in schema:
        types = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        if not any(_type_ok(instance, t) for t in types):
            errors.append(f"{path}: expected type {types}, got {type(instance).__name__}")
            return  # type wrong: deeper checks are meaningless
    if isinstance(instance, dict):
        for key in schema.get("required", []):
            if key not in instance:
                errors.append(f"{path}: missing required key '{key}'")
        props = schema.get("properties", {})
        addl = schema.get("additionalProperties")
        for key, val in instance.items():
            if key in props:
                validate(val, props[key], f"{path}.{key}", errors)
            elif isinstance(addl, dict):
                validate(val, addl, f"{path}.{key}", errors)
    if isinstance(instance, list) and "items" in schema:
        for i, el in enumerate(instance):
            validate(el, schema["items"], f"{path}[{i}]", errors)


def load_schema():
    here = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(here, "..", "schema", "run-record.schema.json")) as f:
        return json.load(f)


def main():
    if len(sys.argv) != 2:
        print("usage: validate_run.py <run-record.json>", file=sys.stderr)
        sys.exit(2)
    schema = load_schema()
    with open(sys.argv[1]) as f:
        instance = json.load(f)
    errors = []
    validate(instance, schema, "$", errors)
    if errors:
        print(f"INVALID: {sys.argv[1]}")
        for e in errors:
            print("  " + e)
        sys.exit(1)
    print(f"VALID: {sys.argv[1]}")


if __name__ == "__main__":
    main()
