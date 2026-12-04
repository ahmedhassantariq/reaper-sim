"""Radio voice lines (ElevenLabs) for the mission radio.

    python -P tools/sfx/radio_lines.py            # collect lines, write the manifest, list what is missing
    python -P tools/sfx/radio_lines.py --generate # also generate the missing ones (needs ELEVENLABS_API_KEY)

Collects every line the radio can say:
  - mission/*.json: event radio calls, objective ack / nack, success / failure, the crew's reply buttons;
  - mission/mission_director.gd: its built-in replies (send_radio(_controller(), "...")), spoken by
    every controller callsign the missions use. Replies with numbers in them (%d / %s: the CDE
    refusal, CLEARED HOT) get one fixed spoken version (SPOKEN_OVERRIDE) and match by pattern;
    the exact numbers stay in the COMMS text.
and writes data/radio/manifest.json: per line the callsign, the displayed text (or a pattern), the
spoken text (pronunciation-friendly: "S-P-I", "two-one"), the voice and the audio file
assets/sfx/radio/<id>.mp3. id = hash of voice + spoken text, so a changed line gets a new file and
an unchanged one is never generated twice.

Voices and the model are in data/radio/voices.json. The lines shipped so far were generated with
ElevenLabs' eleven_v4 model through the ElevenLabs connector; --generate uses the public REST API
with the model named there (API key from the environment, never stored in the project).
The radio sound itself (band-pass, compression, squelch) is applied in the game (mission/radio_voice.gd),
so the files are the clean voice.
"""
import glob
import hashlib
import json
import os
import re
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
VOICES = os.path.join(ROOT, "data", "radio", "voices.json")
MANIFEST = os.path.join(ROOT, "data", "radio", "manifest.json")
AUDIO_DIR = os.path.join(ROOT, "assets", "sfx", "radio")
DIRECTOR = os.path.join(ROOT, "mission", "mission_director.gd")
RECORDED = os.path.join(ROOT, "data", "radio", "recorded.json")       # lines in the user's own (disguised) voice
NUMBERS = os.path.join(ROOT, "data", "radio", "script_numbers.json")  # script number -> line id (kept stable)
SCRIPT = os.path.join(ROOT, "docs", "radio_recording_script.md")

NOTES = {"OPS": "Operations centre. Calm, measured, unhurried; the voice that runs the mission.",
         "INTEL": "Intelligence cell. Crisp and factual; a little faster than OPS.",
         "SPARTAN 21": "Ground controller (JTAC). Firm and clipped; short phrases.",
         "R21": "Your own crew (the drone). Short acknowledgements, matter-of-fact.",
         "VIPER 2-1": "JTAC with a patrol under fire. Urgent but controlled, short phrases; gunfire nearby."}
ORDER = ["OPS", "INTEL", "SPARTAN 21", "R21"]

# Lines with numbers: what the voice says instead (the text shows the details).
SPOKEN_OVERRIDE = {
    "NEGATIVE. CDE %d: %d CIVILIANS IN THE EFFECT RADIUS, %d NEAR. HOLD AND REASSESS.":
        "Negative. C-D-E too high, civilians in the effect radius. Hold and reassess.",
    "%s, CLEARED HOT. CDE %d. CLEARANCE VALID %d SECONDS, ONE WEAPON.":
        "Cleared hot. One weapon.",
    "NEGATIVE. OFF HEADING. ATTACK HEADING %03d, FINAL ATTACK HEADING %03d TO %03d.":
        "Negative. Off heading. Check your final attack heading.",
}

# Director replies only a JTAC (roe.control "JTAC") gives: generated for those controllers only.
JTAC_ONLY = ["NINE-LINE", "READ BACK LINES", "CALL CONTACT ON THE TARGET", "OFF HEADING"]
# Director replies about a BDA: only for controllers of missions with a bda objective.
BDA_ONLY = ["BDA", "TARGET AREA FIRST", "OTHER SOURCES DISAGREE"]

# The crew's own lines with numbers in them (the director builds them): (callsign, shown as, regex, spoken).
CREW_PATTERNS = [
    ("R21", "BDA: %d STRUCTURES DESTROYED, %d VEHICLES DESTROYED, %d PERSONS DOWN. (PRIMARY TARGET ...)",
     r"^BDA: \d+ STRUCTURES DESTROYED, \d+ VEHICLES DESTROYED, \d+ PERSONS DOWN\..*$",
     "B-D-A follows, as sent."),
]

# Say these as letters / words.
SPELL = {"SPI": "S-P-I", "PID": "P-I-D", "CDE": "C-D-E", "FOV": "F-O-V", "RTB": "R-T-B", "AGM": "A-G-M",
         "GBU": "G-B-U", "ULTN": "ultra narrow", "NARO": "narrow", "MEDM": "medium", "ISR": "I-S-R", "HVT": "H-V-T", "ID": "I-D",
         "IED": "I-E-D", "EOD": "E-O-D", "JTAC": "J-tac", "BDA": "B-D-A"}
DIGITS = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]


def digits(s):
    return "-".join(DIGITS[int(c)] for c in s)


def spoken(text):
    """Display text (radio caps) -> what the voice should read."""
    t = text.strip()
    # Convoy callsigns: DUSTY 1 -> Dusty one, DUSTY 1-1 -> Dusty one-one.
    t = re.sub(r"\b(DUSTY|VIPER) (\d)(?:-(\d))?\b", lambda m: m.group(1).capitalize() + " " + DIGITS[int(m.group(2))] + ("-" + DIGITS[int(m.group(3))] if m.group(3) else ""), t)
    t = re.sub(r"\b([A-Z]+)-(\d+)\b", lambda m: SPELL.get(m.group(1), m.group(1)) + " " + digits(m.group(2)), t)  # AGM-114
    # Letters already spelled with hyphens (I-D, C-D-E) stay capitals.
    held = []
    def hold(m):
        held.append(m.group(0))
        return "HELDLETTERS%dX" % (len(held) - 1)
    t = re.sub(r"\b(?:[A-Z]-)+[A-Z]\b", hold, t)
    words = []
    for w in re.split(r"(\W+)", t):
        if w.upper() in SPELL:
            words.append(SPELL[w.upper()])
        elif re.fullmatch(r"R\d+", w):
            words.append("R " + digits(w[1:]))                      # callsign R21 -> R two-one
        elif w.isupper():
            words.append(w.lower())                                 # radio caps (also a lone A, the S of 'S)
        else:
            words.append(w)
    t = "".join(words)
    t = re.sub(r"(?i)HELDLETTERS(\d+)X", lambda m: held[int(m.group(1))], t)
    t = re.sub(r"\b(\d{2,})\b", lambda m: digits(m.group(1)), t)     # 21 -> two-one, 120 -> one-two-zero
    t = re.sub(r"\bi\b", "I", t)
    # Sentence case (all caps reads as shouting or gets spelled out).
    t = re.sub(r"(^|[.!?]\s+)([a-z])", lambda m: m.group(1) + m.group(2).upper(), t)
    for name in ["jackal", "alpha", "bravo", "charlie", "delta", "ops", "intel", "spartan", "village", "town", "west", "east", "south", "dusty", "viper"]:
        t = re.sub(r"\b%s\b" % name, name.capitalize(), t)
    return t


def line_id(voice, text):
    return hashlib.sha1((voice + "|" + text).encode("utf-8")).hexdigest()[:12]


def template_regex(tpl):
    rx = re.escape(tpl)
    rx = rx.replace(re.escape("%03d"), r"\d+").replace(re.escape("%d"), r"\d+").replace(re.escape("%s"), r".+")
    return "^" + rx + "$"


def collect():
    voices = json.load(open(VOICES, encoding="utf-8"))
    lines = []           # (callsign, text, match_regex or None, source[, spoken text given by the file])
    controllers = set()
    gated = set()        # controllers of missions with roe.clear_after (the "not yet" refusal)
    jtacs = set()        # controllers of missions under JTAC control (9-line replies)
    bdas = set()         # controllers of missions with a BDA objective
    has_bda = False
    for path in sorted(glob.glob(os.path.join(ROOT, "mission", "*.json"))):
        m = json.load(open(path, encoding="utf-8"))
        src = os.path.basename(path)
        ctl = m.get("controller", "OPS")
        controllers.add(ctl)
        if m.get("roe", {}).get("clear_after"):
            gated.add(ctl)
        if m.get("roe", {}).get("control") == "JTAC":
            jtacs.add(ctl)
        if m.get("roe", {}).get("not_yet"):
            lines.append((ctl, m["roe"]["not_yet"], None, src))
        if any(o.get("kind") == "bda" for o in m.get("objectives", [])):
            bdas.add(ctl)
            has_bda = True
        for e in m.get("events", []):
            for d in e.get("do", []):
                if "radio" in d:
                    lines.append((d["radio"][0], d["radio"][1], None, src))
                if "nine_line" in d:
                    nl = d["nine_line"]
                    # Coordinates and numbers: the file gives the spoken version.
                    lines.append((nl["from"], nl["say"], None, src, nl.get("spoken")))
                    lines.append(("R21", nl["readback"], None, src, nl.get("readback_spoken")))
                    lines.append((nl["from"], nl["ack"], None, src))
        for o in m.get("objectives", []):
            for k in ("ack", "nack"):
                if k in o:
                    lines.append((ctl, o[k], None, src))
        for k in ("success", "failure"):
            if m.get(k):
                lines.append((ctl, m[k], None, src))
        for r in m.get("replies", []):
            lines.append(("R21", r[1], None, src))
    # The director's own replies, for every controller in use.
    code = open(DIRECTOR, encoding="utf-8").read()
    lits = set(re.findall(r'send_radio\(_controller\(\), "([^"]+)"', code))
    lits |= set(re.findall(r'o\.get\("(?:ack|nack)", "([^"]+)"\)', code))
    for tpl in sorted(lits):
        for ctl in sorted(controllers):
            if "WAIT FOR THE OPEN ROAD" in tpl and ctl not in gated:
                continue
            if any(k in tpl for k in BDA_ONLY) and ctl not in bdas:
                continue
            if any(k in tpl for k in JTAC_ONLY) and ctl not in jtacs:
                continue
            if "%" in tpl:
                lines.append((ctl, tpl, template_regex(tpl), "mission_director.gd"))
            else:
                lines.append((ctl, tpl, None, "mission_director.gd"))
    if has_bda:
        for cs, shown, rx, say in CREW_PATTERNS:
            lines.append((cs, shown, rx, "mission_director.gd", say))
    out = []
    seen = set()
    for ln in lines:
        cs, text, rx, src = ln[:4]
        v = voices["callsigns"].get(cs, voices["callsigns"][voices.get("default", "OPS")])
        say = SPOKEN_OVERRIDE.get(text) if rx else spoken(text)
        if len(ln) > 4 and ln[4]:
            say = ln[4]
        if say is None:
            say = spoken(re.sub(r"%[ds]", "", text))
        lid = line_id(v["voice_id"], say)
        key = (cs, text)
        if key in seen:
            continue
        seen.add(key)
        e = {"id": lid, "callsign": cs, "text": text, "spoken": say, "voice": v["name"], "voice_id": v["voice_id"],
             "file": "res://assets/sfx/radio/%s.mp3" % lid, "source": src}
        if rx:
            e["match"] = rx
        out.append(e)
    return voices, out


def number_lines(lines):
    """Stable script numbers: a line keeps its number while it exists; new lines get the next ones."""
    try:
        old = json.load(open(NUMBERS, encoding="utf-8"))
    except (OSError, ValueError):
        old = {}
    ids = {e["id"] for e in lines}
    nums = {n: i for n, i in old.items() if i in ids}
    have = set(nums.values())
    nxt = max([int(n) for n in nums] + [0]) + 1
    for cs in ORDER + sorted({e["callsign"] for e in lines} - set(ORDER)):
        for e in lines:
            if e["callsign"] == cs and e["id"] not in have:
                nums[str(nxt)] = e["id"]
                have.add(e["id"])
                nxt += 1
    json.dump(dict(sorted(nums.items(), key=lambda kv: int(kv[0]))), open(NUMBERS, "w", encoding="utf-8"), indent=1)
    return {i: int(n) for n, i in nums.items()}


def write_script(lines, num, recorded):
    """docs/radio_recording_script.md: what to read for tools/sfx/record_lines.py."""
    out = ["# Radio recording script - Reaper Sim", "",
           "Read with `python -P tools/sfx/record_lines.py` (hold SPACE to talk, PLAY RADIO to hear it as the game will,",
           "ACCEPT to use the disguised take). Record **clean**: the game adds the radio effects. The numbers stay the same",
           "when lines are added. Written by tools/sfx/radio_lines.py.", "",
           "## How to record", "",
           "- **Room:** quiet and soft (curtains, a bed, clothes). Fans and air conditioning off.",
           "- **Microphone:** a hand's width (15-20 cm) from your mouth, a little to the side so breath doesn't hit it.",
           "- **Level:** firm radio voice, not shouting. The meter should move well into the green, never red.",
           "- **Takes:** record again as often as you like; ACCEPT uses the take you last heard.", "",
           "## Delivery", "",
           "Radio procedure: short and calm, even when it's urgent. Pause slightly at each full stop. Say letters separately where",
           "written (S-P-I, P-I-D, C-D-E, I-D). \"R two-one\" is the drone, \"Spartan two-one\" the ground controller.", ""]
    for cs in ORDER + sorted({e["callsign"] for e in lines} - set(ORDER)):
        group = sorted([e for e in lines if e["callsign"] == cs], key=lambda e: num[e["id"]])
        if not group:
            continue
        out += ["## %s - %s" % (cs, NOTES.get(cs, "")), "", "| # | Say this | Shows on screen as | Status |", "|---|---|---|---|"]
        for e in group:
            shown = e["text"].replace("%d", "n").replace("%s", "WEAPON")
            st = "recorded" if e["id"] in recorded else ("ElevenLabs" if os.path.exists(os.path.join(AUDIO_DIR, e["id"] + ".mp3")) else "no audio")
            out.append("| %02d | %s | %s | %s |" % (num[e["id"]], e["spoken"], shown, st))
        out.append("")
    out += ["## Notes", "",
            "- Lines with numbers in them (CLEARED HOT, the CDE refusal) are spoken the same way every time; the exact numbers only show on screen.",
            "- Voice every station yourself (the recorder moves each station's pitch and formants differently), or only some; the rest keep their ElevenLabs voices."]
    open(SCRIPT, "w", encoding="utf-8").write("\n".join(out) + "\n")


def generate(entry, model, key):
    url = "https://api.elevenlabs.io/v1/text-to-speech/%s?output_format=mp3_44100_128" % entry["voice_id"]
    body = json.dumps({"text": entry["spoken"], "model_id": model}).encode("utf-8")
    req = urllib.request.Request(url, data=body, headers={"xi-api-key": key, "Content-Type": "application/json",
                                                          "Accept": "audio/mpeg"})
    with urllib.request.urlopen(req, timeout=120) as r:
        data = r.read()
    open(os.path.join(AUDIO_DIR, entry["id"] + ".mp3"), "wb").write(data)


def main():
    voices, lines = collect()
    os.makedirs(AUDIO_DIR, exist_ok=True)
    try:
        recorded = json.load(open(RECORDED, encoding="utf-8"))
    except (OSError, ValueError):
        recorded = {}
    for e in lines:
        if e["id"] in recorded:
            e["recorded"] = True             # the user's own (disguised) voice: never regenerated
    num = number_lines(lines)
    write_script(lines, num, recorded)
    missing = [e for e in lines if not e.get("recorded") and not os.path.exists(os.path.join(AUDIO_DIR, e["id"] + ".mp3"))]
    json.dump({"comment": "Radio voice lines (tools/sfx/radio_lines.py). Audio: ElevenLabs, see CREDITS.md.",
               "lines": lines}, open(MANIFEST, "w", encoding="utf-8"), indent=1, ensure_ascii=False)
    chars = sum(len(e["spoken"]) for e in missing)
    print("radio lines: %d (%d with patterns, %d in your recorded voice), missing audio: %d (%d characters)" % (
        len(lines), sum(1 for e in lines if "match" in e), sum(1 for e in lines if e.get("recorded")), len(missing), chars))
    for e in missing:
        print("  MISSING %s  %-10s %-12s %s" % (e["id"], e["callsign"], e["voice"].split(" ")[0], e["spoken"]))
    if "--generate" in sys.argv and missing:
        key = os.environ.get("ELEVENLABS_API_KEY", "")
        if not key:
            sys.exit("set ELEVENLABS_API_KEY to generate (the key is never written to the project)")
        for e in missing:
            generate(e, voices.get("model", "eleven_multilingual_v2"), key)
            print("  generated", e["id"])


if __name__ == "__main__":
    main()
