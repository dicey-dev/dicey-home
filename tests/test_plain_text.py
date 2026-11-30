"""Static guards for Omarchy's Plugin UI Safety rules.

Every QML text sink must opt out of Text.AutoText so untrusted window titles,
app names, notifications, MPRIS metadata and search results can never be
parsed as rich text. Theme colours must come from the namespaced
``Commons.Color`` import so a shadowing ``Color`` never resolves elsewhere.
"""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
TEXT_TYPES = ("Text", "Label", "TextEdit", "TextArea")
TEXT_ELEMENT = re.compile(r"(?<![\w.])(" + "|".join(TEXT_TYPES) + r")\s*\{")
PLAIN_TEXT = re.compile(r"(?:^|[;\s{])textFormat\s*:\s*Text\.PlainText\b")
ANY_TEXT_FORMAT = re.compile(r"\btextFormat\s*:\s*([\w.]+)")
BARE_COLOR = re.compile(r"(?<![\w.$])Color\.[A-Za-z_]")


def runtime_qml():
    return sorted(ROOT.glob("*.qml")) + sorted((ROOT / "home").glob("*.qml"))


def runtime_scripts():
    return runtime_qml() + sorted(ROOT.glob("*.js")) + sorted((ROOT / "home").glob("*.js"))


def mask(source):
    """Blank out comments and string literals, keeping offsets and newlines."""
    out = list(source)
    i, n = 0, len(source)
    while i < n:
        two = source[i:i + 2]
        if two == "//":
            end = source.find("\n", i)
            end = n if end < 0 else end
            out[i:end] = " " * (end - i)
            i = end
        elif two == "/*":
            end = source.find("*/", i + 2)
            end = n if end < 0 else end + 2
            out[i:end] = [c if c == "\n" else " " for c in source[i:end]]
            i = end
        elif source[i] in "\"'":
            quote, j = source[i], i + 1
            while j < n and source[j] != quote and source[j] != "\n":
                j += 2 if source[j] == "\\" else 1
            out[i + 1:j] = " " * (j - i - 1)
            i = j + 1
        else:
            i += 1
    return "".join(out)


def own_properties(body):
    """Return a block body with every nested `{...}` removed."""
    flat, depth = [], 0
    for char in body:
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
        elif depth == 0:
            flat.append(char)
    return "".join(flat)


def text_elements(source):
    """Yield (type, line, own-properties) for each Text-like element."""
    masked = mask(source)
    for match in TEXT_ELEMENT.finditer(masked):
        start, depth = match.end(), 1
        i = start
        while i < len(masked) and depth:
            depth += {"{": 1, "}": -1}.get(masked[i], 0)
            i += 1
        yield match.group(1), masked.count("\n", 0, match.start()) + 1, own_properties(masked[start:i - 1])


def unsafe_text_elements(path):
    source = path.read_text(encoding="utf-8")
    return [f"{path.relative_to(ROOT)}:{line} {kind}" for kind, line, body in text_elements(source)
            if not PLAIN_TEXT.search(body)]


def bare_colors(path):
    masked = mask(path.read_text(encoding="utf-8"))
    return [f"{path.relative_to(ROOT)}:{masked.count(chr(10), 0, m.start()) + 1}"
            for m in BARE_COLOR.finditer(masked)]


class PlainTextTests(unittest.TestCase):
    def test_runtime_files_exist(self):
        names = {path.relative_to(ROOT).as_posix() for path in runtime_qml()}
        self.assertTrue({"Launcher.qml", "BarWidget.qml", "home/NotificationCenter.qml"} <= names)

    def test_every_text_sink_is_plain_text(self):
        offenders = [hit for path in runtime_qml() for hit in unsafe_text_elements(path)]
        self.assertEqual(offenders, [], "set textFormat: Text.PlainText on these elements")

    def test_no_text_sink_opts_back_into_rich_text(self):
        offenders = []
        for path in runtime_qml() + [ROOT / "Makeover.js"]:
            masked = mask(path.read_text(encoding="utf-8"))
            for m in ANY_TEXT_FORMAT.finditer(masked):
                if m.group(1) != "Text.PlainText":
                    offenders.append(f"{path.relative_to(ROOT)}:{masked.count(chr(10), 0, m.start()) + 1} {m.group(1)}")
        self.assertEqual(offenders, [])

    def test_generated_launcher_text_is_plain_text(self):
        # Makeover.js emits QML source inside template literals; scan the raw
        # template text (string contents are the QML being generated).
        source = (ROOT / "Makeover.js").read_text(encoding="utf-8")
        offenders = []
        for match in TEXT_ELEMENT.finditer(source):
            end = source.find("}", match.end())
            if not PLAIN_TEXT.search(source[match.end():end]):
                offenders.append(f"Makeover.js:{source.count(chr(10), 0, match.start()) + 1}")
        self.assertEqual(offenders, [])

    def test_no_bare_color_singleton(self):
        offenders = [hit for path in runtime_scripts() for hit in bare_colors(path)]
        self.assertEqual(offenders, [], "use Commons.Color.<prop> instead of Color.<prop>")

    def test_scanner_catches_regressions(self):
        rich = 'Item {\n  Text { text: "<img src=x>" }\n  Label {\n    Text { textFormat: Text.PlainText }\n  }\n}\n'
        self.assertEqual([(kind, line) for kind, line, body in text_elements(rich) if not PLAIN_TEXT.search(body)],
                         [("Text", 2), ("Label", 3)])
        safe = 'Text {\n  // textFormat: Text.RichText\n  textFormat: Text.PlainText; text: "{" }\n'
        self.assertTrue(all(PLAIN_TEXT.search(body) for _, _, body in text_elements(safe)))
        self.assertEqual(len(BARE_COLOR.findall(mask("color: Color.menu.text; c: Commons.Color.accent; t: tileColor.r"))), 1)
        self.assertEqual(BARE_COLOR.findall(mask('s: "Color.menu" // Color.x')), [])


if __name__ == "__main__":
    unittest.main()
