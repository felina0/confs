#!/usr/bin/env python3
"""Copy the current GTK 3 theme colors into dunst, kitty and rofi, plus the icon theme into dunst."""
import argparse
import difflib
import re
import shutil
import sys
import tempfile
from pathlib import Path

ROFI_IMPORT = '@import "gtk-colors.rasi"'


def flatten(c, bg):
    """Hex color with alpha blended into bg: kitty has no #rrggbbaa."""
    return "#" + "".join(
        f"{round((x * c.alpha + y * (1 - c.alpha)) * 255):02x}"
        for x, y in ((c.red, bg.red), (c.green, bg.green), (c.blue, bg.blue)))


def gtk_theme():
    """Return (colors, icon theme name) for the running session."""
    import gi
    gi.require_version("Gtk", "3.0")
    from gi.repository import Gtk

    settings = Gtk.Settings.get_default()
    if settings is None:
        sys.exit("No display: run this inside your desktop session.")
    style = Gtk.Window().get_style_context()

    def lookup(name):
        found, c = style.lookup_color(name)
        if not found:
            sys.exit(f"Theme {settings.props.gtk_theme_name} does not define {name}")
        return c

    bg = lookup("theme_bg_color")
    colors = {name: flatten(lookup(gtk), bg) for name, gtk in {
        "bg": "theme_bg_color", "fg": "theme_fg_color",
        "base": "theme_base_color", "text": "theme_text_color",
        "sel_bg": "theme_selected_bg_color", "sel_fg": "theme_selected_fg_color",
        "border": "borders", "error": "error_color"}.items()}
    return colors, settings.props.gtk_icon_theme_name


def dunstrc(old, c, icons):
    """Set keys per section, leaving comments and every other line alone."""
    base = {"background": c["bg"], "foreground": c["fg"], "highlight": c["sel_bg"]}
    lines = old.splitlines()
    for section, values in {
        # dunst ignores icon_theme unless recursive lookup is on
        "global": {"icon_theme": icons, "enable_recursive_icon_lookup": True},
        "urgency_low": base | {"frame_color": c["border"]},
        "urgency_normal": base | {"frame_color": c["sel_bg"]},
        "urgency_critical": base | {"frame_color": c["error"]},
    }.items():
        header = re.compile(rf"\s*\[{section}\]")
        start = next((i for i, l in enumerate(lines) if header.match(l)), None)
        if start is None:
            lines += ["", f"[{section}]"]
            start = len(lines) - 1
        for key, value in values.items():
            setting = f"{key} = " + ("true" if value is True else f'"{value}"')
            end = next((i for i in range(start + 1, len(lines))
                        if re.match(r"\s*\[", lines[i])), len(lines))
            hits = [i for i in range(start + 1, end)
                    if re.match(rf"\s*{key}\s*=", lines[i])]
            for i in hits:
                lines[i] = re.match(r"\s*", lines[i])[0] + setting
            if not hits:
                lines.insert(start + 1, "    " + setting)
    return "\n".join(lines) + "\n"


def kitty_theme(old, c):
    """Set the colors GTK defines. color0-15 stay: GTK has no terminal palette."""
    lines = old.splitlines()
    for key, value in {
        "background": c["base"], "foreground": c["text"],
        "cursor": c["text"], "cursor_text_color": c["base"],
        "selection_background": c["sel_bg"], "selection_foreground": c["sel_fg"],
        "active_border_color": c["sel_bg"], "inactive_border_color": c["border"],
        "active_tab_background": c["sel_bg"], "active_tab_foreground": c["sel_fg"],
        "inactive_tab_background": c["bg"], "inactive_tab_foreground": c["fg"],
    }.items():
        hits = [i for i, l in enumerate(lines) if re.match(rf"\s*{key}\s", l)]
        for i in hits:
            lines[i] = f"{key} {value}"
        if not hits:
            lines.append(f"{key} {value}")
    return "\n".join(lines) + "\n"


def rofi_colors(c):
    """Override the color variables used by rofi's default theme."""
    v = {"background": c["bg"], "foreground": c["fg"],
         "border-color": c["border"], "separatorcolor": c["border"]}
    for state, fg in (("normal", c["fg"]), ("active", c["sel_bg"]), ("urgent", c["error"])):
        for prefix in ("", "alternate-"):
            v[f"{prefix}{state}-background"] = c["bg"]
            v[f"{prefix}{state}-foreground"] = fg
        v[f"selected-{state}-background"] = c["error"] if state == "urgent" else c["sel_bg"]
        v[f"selected-{state}-foreground"] = c["bg"] if state == "urgent" else c["sel_fg"]
    return "* {\n" + "".join(f"    {k}: {x};\n" for k, x in v.items()) + "}\n"


def rofi_config(old):
    if ROFI_IMPORT in old.splitlines():
        return old
    return old + ("" if old.endswith("\n") or not old else "\n") + ROFI_IMPORT + "\n"


def update(path, make, write):
    if not path.exists():
        print(f"{path} doesn't exist, " + ("creating it" if write else "--write will create it"))
    old = path.read_text() if path.exists() else ""
    new = make(old)
    if new == old:
        print(f"{path} already matches")
        return
    if write:
        if path.exists():
            shutil.copy2(path, f"{path}.bak")
        path.write_text(new)
    sys.stdout.writelines(difflib.unified_diff(
        old.splitlines(True), new.splitlines(True), f"{path} before", f"{path} after"))


def run(config, colors, icons, skip, write):
    dunst, kitty, rofi = (config / app for app in ("dunst", "kitty", "rofi"))
    for app, main_config, targets in (
        ("dunst", dunst / "dunstrc",
         {dunst / "dunstrc": lambda old: dunstrc(old, colors, icons)}),
        ("kitty", kitty / "kitty.conf",
         {kitty / "current-theme.conf": lambda old: kitty_theme(old, colors)}),
        ("rofi", rofi / "config.rasi",
         {rofi / "gtk-colors.rasi": lambda old: rofi_colors(colors),
          rofi / "config.rasi": rofi_config}),
    ):
        if app in skip:
            continue
        if not main_config.exists():
            print(f"{main_config} doesn't exist, skipping {app}")
            continue
        for path, make in targets.items():
            update(path, make, write)
        if app == "kitty":
            for path in sorted(kitty.glob("*-theme.auto.conf")):
                print(f"warning: {path} overrides the colors in current-theme.conf")


def test():
    from types import SimpleNamespace as C
    assert flatten(C(red=1, green=1, blue=1, alpha=0.2),
                   C(red=0, green=0, blue=0, alpha=1)) == "#333333"
    c = dict(bg="#000001", fg="#000002", base="#000003", text="#000004",
             sel_bg="#000005", sel_fg="#000006", border="#000007", error="#000008")
    with tempfile.TemporaryDirectory() as tmp:
        config = Path(tmp)
        for app in ("dunst", "kitty"):
            (config / app).mkdir()
        rc, conf = config / "dunst/dunstrc", config / "kitty/kitty.conf"
        theme = config / "kitty/current-theme.conf"
        original = '[global]\n    # icon_theme = keep\n[urgency_low]\n    background = "#ffffff"\n    timeout = 5\n'
        rc.write_text(original)
        conf.write_text("include current-theme.conf\n")
        theme.write_text("# Galaxy\nbackground #ffffff\ncolor0 #123456\n")

        run(config, c, "Icons", [], write=False)
        assert rc.read_text() == original
        run(config, c, "Icons", ["kitty"], write=True)
        assert "#ffffff" in theme.read_text()
        new = rc.read_text()
        assert '    icon_theme = "Icons"\n    # icon_theme = keep\n' in new, new
        assert '    background = "#000001"\n    timeout = 5\n' in new, new
        assert Path(f"{rc}.bak").read_text() == original
        assert not (config / "rofi").exists()

        (config / "rofi").mkdir()
        (config / "rofi/config.rasi").write_text("configuration {}")
        run(config, c, "Icons", [], write=True)
        assert theme.read_text().startswith("# Galaxy\nbackground #000003\ncolor0 #123456\n")
        assert (config / "rofi/config.rasi").read_text() == f"configuration {{}}\n{ROFI_IMPORT}\n"
        assert "    selected-normal-background: #000005;\n" in (config / "rofi/gtk-colors.rasi").read_text()

        files = [p for p in config.rglob("*") if p.is_file()]
        before = [p.read_text() for p in files]
        run(config, c, "Icons", [], write=True)
        assert [p.read_text() for p in files] == before
    print("ok")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--diff", action="store_true", help="print the changes, write nothing")
    mode.add_argument("--write", action="store_true",
                      help="save the changes and print them; old copies go in *.bak")
    mode.add_argument("--test", action="store_true", help="run the self-test in a temp folder")
    parser.add_argument("--skip", action="append", default=[],
                        choices=("dunst", "kitty", "rofi"), help="leave this app alone; repeatable")
    args = parser.parse_args()
    if args.test:
        return test()
    run(Path.home() / ".config", *gtk_theme(), args.skip, args.write)


if __name__ == "__main__":
    main()
