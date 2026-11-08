"""Print the visible text and bounds from a `maestro hierarchy` JSON file."""

import json
import sys


def walk(node, found):
    attributes = node.get("attributes", {})
    text = attributes.get("accessibilityText") or attributes.get("text") or attributes.get("hintText")
    if text:
        found.append((text[:60], attributes.get("bounds")))
    for child in node.get("children", []):
        walk(child, found)


def main():
    with open(sys.argv[1], encoding="utf-8") as file:
        hierarchy = json.load(file)
    found = []
    walk(hierarchy, found)
    seen = set()
    for item in found:
        if item in seen or item[1] == "[0,0][0,0]":
            continue
        seen.add(item)
        print(item)


if __name__ == "__main__":
    main()
