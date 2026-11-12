"""Build a local Studio place with the uptime test and accelerated timers."""

import re
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path


SCRIPT_DIR = Path(__file__).resolve().parent
PROJECT = SCRIPT_DIR.parent.parent
BUILD = PROJECT / "build"
TIME_SCALE = 1800


def replace_value(source, key, value, section=None):
    prefix = rf"\b{section} = \{{\s*" if section else r"\b"
    pattern = rf"({prefix}{key} = )[^,\n]+,"
    source.text, count = re.subn(pattern, rf"\g<1>{value},", source.text, count=1)
    if count != 1:
        raise ValueError(f"Missing setting {section or ''}.{key}")


def module_source(root, name, marker):
    for item in root.iter("Item"):
        if item.get("class") != "ModuleScript":
            continue
        props = item.find("Properties")
        if props.findtext("string[@name='Name']") == name:
            source = props.find("string[@name='Source']")
            if source is not None and marker in source.text:
                return source
    raise ValueError(f"Missing Config module {name}")


def add_script(root, parent_class, script_class, name, file):
    parent = next(item for item in root.iter("Item") if item.get("class") == parent_class)
    item = ET.SubElement(parent, "Item", {"class": script_class, "referent": f"RBX_{name}"})
    props = ET.SubElement(item, "Properties")
    ET.SubElement(props, "string", {"name": "Name"}).text = name
    ET.SubElement(props, "string", {"name": "Source"}).text = (SCRIPT_DIR / file).read_text(encoding="utf-8")


def main():
    BUILD.mkdir(exist_ok=True)
    original = BUILD / "UptimeBase.rbxlx"
    output = BUILD / "UptimeSoak.rbxlx"
    subprocess.run(["rojo", "build", "-o", str(original)], cwd=PROJECT, check=True)
    place = ET.parse(original)
    root = place.getroot()
    debug = module_source(root, "Debug", "SoakTimeScale")
    for key, value in {
        "LogLevel": '"Warn"',
        "SoakTimeScale": TIME_SCALE,
        "TrackConnections": "true",
        "IntervalSeconds": 20,
        "RestoreTimeScale": f"1/{TIME_SCALE}",
        "RebuildTimeScale": f"1/{TIME_SCALE}",
        "RefillTimeScale": f"1/{TIME_SCALE}",
        "SkipPickWindow": "true",
        "ForceMonsterId": '"Bio_Land_T1"',
        "IgnoreKeepOut": "true",
        "ForceItemId": '"Civ_Vehicle_1"',
    }.items():
        replace_value(debug, key, value)
    replace_value(debug, "Enabled", "false", "CombatDummies")
    replace_value(debug, "Enabled", "true", "Uptime")
    for name, marker, key, value in (
        ("Vehicle", "WreckSeconds", "WreckSeconds", 0.25),
        ("Vehicle", "WreckSeconds", "Cooldown", 0.25),
        ("Faction", "RespawnCooldown", "RespawnCooldown", 0.25),
        ("Faction", "SwitchDelay", "SwitchDelay", 0.25),
        ("Farm", "Refill", "PromptHoldSeconds", 0.15),
        ("Farm", "Refill", "CheckInterval", 0.25),
        ("Base", "RebuildSeconds", "CheckInterval", 0.25),
        ("Destruction", "RestoreSeconds", "CheckInterval", 0.25),
    ):
        replace_value(module_source(root, name, marker), key, value)
    add_script(root, "ServerScriptService", "Script", "UptimeSoakServer", "server.luau")
    add_script(root, "StarterPlayerScripts", "LocalScript", "UptimeSoakClient", "client.luau")
    place.write(output, encoding="utf-8")
    print(output)


if __name__ == "__main__":
    main()
