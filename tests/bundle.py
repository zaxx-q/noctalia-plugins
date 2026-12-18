#!/usr/bin/env python3
"""Bundle the plugin + fake host + one test file into a single Luau chunk and run it.

Noctalia resolves require("./x.luau") relative to the requiring file and gives each
entry its own runtime. The Luau CLI can't do either, so this rewrites requires to a
per-entry loader. Usage: bundle.py <test.luau> [...]
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PLUGIN = os.environ.get("PLUGIN_DIR") or os.path.join(HERE, "..", "drift")
ENTRIES = [name for name in ("service", "panel", "bar") if os.path.isfile(os.path.join(PLUGIN, name + ".luau"))]
LUAU = os.environ.get("LUAU") or os.path.join(os.environ.get("LUAU_DIR", "/tmp/luau"), "luau")
REQ = re.compile(r'require\("(\./[^"]+\.luau)"\)')

def rewrite(src, file_rel):
    base = os.path.dirname(file_rel)
    def sub(m):
        target = os.path.normpath(os.path.join(base, m.group(1)))
        assert target.endswith(".luau"), target
        return '__require("%s")' % target[:-5]
    return REQ.sub(sub, src)

DEFS = os.path.join(HERE, "..", "noctalia.d.luau")
UI_FUNCS = {"column": "UiFlexProps", "row": "UiFlexProps", "scroll": "UiScrollProps", "box": "UiBoxProps",
            "label": "UiLabelProps", "glyph": "UiGlyphProps", "image": "UiImageProps",
            "spacer": "UiSpacerProps", "button": "UiButtonProps", "input": "UiInputProps",
            "pixelStream": "UiPixelStreamProps", "select": "UiSelectProps", "progress": "UiProgressProps"}

def ui_schema():
    """Allowed prop names per ui.* function, parsed from Noctalia's own type definitions."""
    text = open(DEFS).read()
    blocks = {}
    for m in re.finditer(r"^export type (Ui\w+Props) = \{\n(.*?)^\}", text, re.S | re.M):
        blocks[m.group(1)] = set(re.findall(r"^\s{2}([A-Za-z_]\w*)\??:", m.group(2), re.M))
    blocks["UiSpacerProps"] = blocks["UiCommonProps"]  # `export type UiSpacerProps = UiCommonProps`
    lua = ["T.uiSchema = {"]
    for fn, ty in UI_FUNCS.items():
        names = ", ".join('%s = true' % n for n in sorted(blocks[ty]))
        lua.append("  %s = { %s }," % (fn, names))
    lua.append("}")
    return "\n".join(lua) + "\n"

def read(rel):
    with open(os.path.join(PLUGIN, rel)) as f:
        return f.read()

def modules():
    out = {}
    stack = [entry + ".luau" for entry in ENTRIES]
    seen = set(stack)
    while stack:
        rel = stack.pop()
        for m in REQ.finditer(read(rel)):
            target = os.path.normpath(os.path.join(os.path.dirname(rel), m.group(1)))
            if target not in seen:
                seen.add(target); stack.append(target)
    for rel in sorted(seen):
        if rel.startswith("lib/"):
            out[rel] = read(rel)
    return out

def build(test_path):
    parts = [open(os.path.join(HERE, "mock.luau")).read()]
    en = open(os.path.join(PLUGIN, "translations", "en.json")).read()
    assert "]===]" not in en
    parts.append("T.en = noctalia.json.decode([===[\n%s\n]===])\n" % en)
    parts.append(ui_schema())
    parts.append("local __defs = {}\n")
    for rel, src in modules().items():
        parts.append('__defs["%s"] = function(__require)\n%s\nend\n' % (rel[:-5], rewrite(src, rel)))
    parts.append("""
local function __makeRequire()
  local cache = {}
  local function __require(name)
    if cache[name] == nil then
      local def = __defs[name]
      assert(def, "no module " .. name)
      cache[name] = def(__require)
    end
    return cache[name]
  end
  return __require
end
T.module = function(name) return __makeRequire()(name) end
""")
    for entry in ENTRIES:
        # A service's update timer exists before its script runs (see mock.luau).
        prelude = "  T.hostStartService()\n" if entry == "service" else ""
        parts.append("function T.load_%s()\n%s  local __require = __makeRequire()\n%s\nend\n" % (entry, prelude, rewrite(read(entry + ".luau"), entry + ".luau")))
    parts.append(open(test_path).read())
    return "\n".join(parts)

def main():
    status = 0
    os.makedirs(os.path.join(HERE, "out"), exist_ok=True)
    for test in sys.argv[1:]:
        name = os.path.splitext(os.path.basename(test))[0]
        out = os.path.join(HERE, "out", name + ".bundle.luau")
        with open(out, "w") as f:
            f.write(build(test))
        print("== %s" % name)
        r = subprocess.run([LUAU, out], capture_output=True, text=True)
        sys.stdout.write(r.stdout)
        if r.returncode != 0:
            sys.stdout.write(r.stderr)
            status = 1
    sys.exit(status)

main()
