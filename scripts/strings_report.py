#!/usr/bin/env python3
"""Reports how far each language in a String Catalog is, and finds broken translations.

    strings_report.py Localization/Localizable.xcstrings  # exits 1 if a translation is broken
    strings_report.py --same old new                       # exits 1 if the two catalogs differ

Tests: python3 Tests/strings_report_test.py
"""
import json
import re
import sys

SPECIFIER = re.compile(r"%(?:(\d+)\$)?(?:(lld|d|@)|#@(\w+)@)")


def arguments(text, substitutions=None):
    """The arguments a string uses, as {position: its types}. A position with two types can crash the app."""
    found, unnumbered = {}, 0
    for number, kind, name in SPECIFIER.findall(text.replace("%%", "")):
        details = (substitutions or {}).get(name, {})
        # Only placeholders without a number of their own are counted in order, as macOS does.
        position = int(number) if number else details.get("argNum")
        if position is None:
            unnumbered += 1
            position = unnumbered
        if name:
            # A substitution such as %#@apps@ stands for the argument it names.
            kind = details.get("formatSpecifier", "undefined")
        found.setdefault(position, set()).add("lld" if kind == "d" else kind)
    return found


def stray(text):
    """Whether a % is left over that isn't %% or a placeholder Disbar uses, such as %s."""
    return "%" in SPECIFIER.sub("", text.replace("%%", ""))


def units(node):
    """Every (text, state) under a localization, not counting substitutions."""
    if "stringUnit" in node:
        yield node["stringUnit"]["value"], node["stringUnit"]["state"]
    for forms in node.get("variations", {}).values():
        for form in forms.values():
            yield from units(form)


def states(localization):
    """The state of every piece of text in a localization, including its substitutions."""
    for node in (localization, *localization.get("substitutions", {}).values()):
        for _, state in units(node):
            yield state


def without_other(node):
    """Whether a set of plural forms has no “other”, which every language needs."""
    return any((kind == "plural" and "other" not in forms) or any(map(without_other, forms.values()))
               for kind, forms in node.get("variations", {}).items())


def has_plural_forms(node):
    return any(kind == "plural" or any(map(has_plural_forms, forms.values()))
               for kind, forms in node.get("variations", {}).items())


def problems(key, localization):
    expected = arguments(key)
    substitutions = localization.get("substitutions", {})
    main = list(units(localization))
    if not main:
        yield "has no text"
    if any(map(without_other, (localization, *substitutions.values()))):
        yield "has plural forms without “other”"
    # xcstringstool refuses the first of these, and can't tell which number to use in the second.
    if has_plural_forms(localization) and list(expected.values()).count({"lld"}) != 1:
        yield "has plural forms, but the English doesn't have exactly one number"

    for text, _ in main:
        if not text.strip():
            yield "is empty"
            continue
        # Plural forms need their number too: in Russian, “one” is also used for 21.
        if arguments(text, substitutions) != expected or stray(text):
            yield f"has different placeholders: {text!r}"
        if text.count("**") != key.count("**"):
            yield f"has different **bold** marks: {text!r}"

    for name, details in substitutions.items():
        forms = list(units(details))
        if not forms:
            yield f"has no text for %#@{name}@"
        for text, _ in forms:
            if not text.strip():
                yield f"has an empty form for %#@{name}@"
            # %arg is the substitution's own number. Another placeholder in here can crash the app.
            elif "%arg" not in text or "%" in text.replace("%%", "").replace("%arg", ""):
                yield f"needs %arg and no other placeholder in %#@{name}@: {text!r}"


def report(path):
    with open(path, encoding="utf-8") as file:
        catalog = json.load(file)
    source = catalog["sourceLanguage"]
    entries = {k: v for k, v in catalog["strings"].items() if v.get("shouldTranslate", True)}
    current = {k: v for k, v in entries.items() if v.get("extractionState") != "stale"}
    languages = sorted({l for v in entries.values() for l in v.get("localizations", {})} - {source})

    print(f"{len(current)} strings to translate. Languages: {', '.join([source, *languages])}")
    for key in sorted(entries.keys() - current.keys()):
        print(f"  no longer in the code: {key!r}")

    broken = False
    for language in [source, *languages]:
        # Text in any state is compiled into the app, so all of it has to work, even “new”.
        found = {k: v["localizations"][language] for k, v in current.items() if language in v.get("localizations", {})}
        bad = [f"{key!r} {problem}" for key, text in found.items() for problem in problems(key, text)]
        broken = broken or bool(bad)
        if language != source:
            unfinished = [k for k, text in found.items() if "new" in states(text)]
            unreviewed = [k for k, text in found.items() if "needs_review" in states(text) and k not in unfinished]
            missing = [k for k in current if k not in found]
            confirmed = len(found) - len(unfinished) - len(unreviewed)
            print(f"\n{language}: {confirmed} of {len(current)} confirmed, {len(unreviewed)} to review, "
                  f"{len(unfinished)} unfinished, {len(missing)} missing")
            for title, keys in (("to review", unreviewed), ("unfinished", unfinished), ("missing", missing)):
                for key in keys:
                    print(f"  {title}: {key!r}")
        for problem in bad:
            print(f"  BROKEN {language}: {problem}")
    return 1 if broken else 0


def same(first, second):
    with open(first, encoding="utf-8") as a, open(second, encoding="utf-8") as b:
        old, new = json.load(a)["strings"], json.load(b)["strings"]
    for key in sorted(old.keys() | new.keys()):
        if key not in old:
            print(f"  not in the catalog: {key!r}")
        elif key not in new or old[key] != new[key]:
            print(f"  changed or no longer in the code: {key!r}")
    return 0 if old == new else 1


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--same":
        sys.exit(same(sys.argv[2], sys.argv[3]))
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sys.exit(report(sys.argv[1]))
