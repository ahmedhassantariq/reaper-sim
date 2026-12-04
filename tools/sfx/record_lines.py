"""Record the mission radio lines in your own (disguised) voice.

    python -P tools/sfx/record_lines.py

A window lists the radio lines (docs/radio_recording_script.md, same numbers). For each line:
  - HOLD SPACE (or hold the RECORD button) and speak; let go to stop. Push-to-talk, like a radio.
  - PLAY RADIO: your take disguised and through the game's radio sound (what players will hear).
  - PLAY DISGUISED: the disguised voice without the radio effects.
  - PITCH / FORMANT sliders: how far your voice is moved, per station (OPS, INTEL, SPARTAN 21, R21).
    Formants carry most of what makes a voice yours: move them at least 1.5 semitones.
  - ACCEPT: the disguised take (never your original) becomes the game's audio for that line
    (assets/sfx/radio/<id>.mp3, no metadata). The ElevenLabs version, if there was one, is kept in
    .fx_cache/my_voice/replaced/ so it can be put back.
Your original takes are kept only in D:/drone/.fx_cache/my_voice/originals/ (ignored by Godot, not
part of the game). DELETE ORIGINALS removes them all.

Settings per station are saved in data/radio/disguise.json (only the shift amounts; nothing
about you). Accepted lines are listed in data/radio/recorded.json, so tools/sfx/radio_lines.py
never regenerates over them.
"""
import json
import os
import shutil
import sys
import threading
import time
import tkinter as tk
from tkinter import messagebox

import numpy as np
import sounddevice as sd
import soundfile as sf

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import voice_fx  # noqa: E402

ROOT = voice_fx.ROOT
MANIFEST = os.path.join(ROOT, "data", "radio", "manifest.json")
NUMBERS = os.path.join(ROOT, "data", "radio", "script_numbers.json")
DISGUISE = os.path.join(ROOT, "data", "radio", "disguise.json")
RECORDED = os.path.join(ROOT, "data", "radio", "recorded.json")
AUDIO = os.path.join(ROOT, "assets", "sfx", "radio")
PRIVATE = os.path.join(ROOT, ".fx_cache", "my_voice")
ORIGINALS = os.path.join(PRIVATE, "originals")
REPLACED = os.path.join(PRIVATE, "replaced")
SR = 48000
NOTES = {"OPS": "Operations centre: calm, measured, unhurried.",
         "INTEL": "Intelligence cell: crisp and factual, a little faster than OPS.",
         "SPARTAN 21": "Ground controller: firm and clipped, short phrases.",
         "R21": "Your crew: short acknowledgements, matter-of-fact."}

BG, PANEL, TEXT, DIM, GREEN, AMBER, RED = "#0e0f10", "#17191a", "#ccdcd4", "#7a8781", "#a8f2a8", "#ffb833", "#ff4d40"


def load_json(p, default):
    try:
        return json.load(open(p, encoding="utf-8"))
    except (OSError, ValueError):
        return default


class Recorder:
    def __init__(self, root):
        self.root = root
        m = load_json(MANIFEST, {"lines": []})
        by_id = {e["id"]: e for e in m["lines"]}
        nums = load_json(NUMBERS, {})
        self.lines = []
        for n in sorted(nums, key=lambda k: int(k)):
            if nums[n] in by_id:
                self.lines.append((int(n), by_id[nums[n]]))
        if not self.lines:
            self.lines = [(i + 1, e) for i, e in enumerate(m["lines"])]
        self.presets = load_json(DISGUISE, {})
        for k, v in voice_fx.PRESETS.items():
            self.presets.setdefault(k, dict(v))
        self.recorded = load_json(RECORDED, {})
        self.idx = 0
        self.take = None                 # cleaned original take (float32, SR)
        self.frames = []
        self.stream = None
        self.recording = False
        self.level = 0.0
        os.makedirs(ORIGINALS, exist_ok=True)
        os.makedirs(REPLACED, exist_ok=True)
        self._build()
        self._select(0)
        self._tick()

    # ------------------------------------------------------------------ UI --
    def _build(self):
        r = self.root
        r.title("Reaper Sim - record radio lines")
        r.configure(bg=BG)
        r.geometry("1100x620")
        left = tk.Frame(r, bg=PANEL)
        left.pack(side="left", fill="y", padx=10, pady=10)
        tk.Label(left, text="LINES", bg=PANEL, fg=GREEN, font=("Segoe UI", 11, "bold")).pack(anchor="w", padx=8, pady=4)
        self.listbox = tk.Listbox(left, width=46, bg=BG, fg=TEXT, selectbackground="#2a3a2d", font=("Consolas", 10),
                                  activestyle="none", highlightthickness=0, borderwidth=0, takefocus=0, exportselection=False)
        self.listbox.pack(fill="y", expand=True, padx=8, pady=4)
        self.listbox.bind("<<ListboxSelect>>", lambda e: self._select(self.listbox.curselection()[0]) if self.listbox.curselection() else None)
        self._fill_list()
        right = tk.Frame(r, bg=BG)
        right.pack(side="left", fill="both", expand=True, padx=10, pady=10)
        self.head = tk.Label(right, text="", bg=BG, fg=GREEN, font=("Segoe UI", 13, "bold"), anchor="w")
        self.head.pack(fill="x")
        self.note = tk.Label(right, text="", bg=BG, fg=DIM, font=("Segoe UI", 10), anchor="w")
        self.note.pack(fill="x")
        self.say = tk.Label(right, text="", bg=PANEL, fg=TEXT, font=("Segoe UI", 18), wraplength=640, justify="left",
                            anchor="w", padx=14, pady=14)
        self.say.pack(fill="x", pady=10)
        self.status = tk.Label(right, text="", bg=BG, fg=DIM, font=("Consolas", 10), anchor="w")
        self.status.pack(fill="x")
        self.meter = tk.Canvas(right, height=14, bg=PANEL, highlightthickness=0)
        self.meter.pack(fill="x", pady=6)
        row = tk.Frame(right, bg=BG)
        row.pack(fill="x", pady=6)
        self.rec_btn = self._btn(row, "HOLD TO RECORD  (or hold SPACE)", None, RED)
        self.rec_btn.bind("<ButtonPress-1>", lambda e: self._start())
        self.rec_btn.bind("<ButtonRelease-1>", lambda e: self._stop())
        self._btn(row, "PLAY RADIO", self._play_radio, GREEN)
        self._btn(row, "PLAY DISGUISED", self._play_disguised, TEXT)
        self._btn(row, "STOP", sd.stop, DIM)
        sl = tk.Frame(right, bg=BG)
        sl.pack(fill="x", pady=8)
        self.pitch = tk.Scale(sl, from_=-7, to=7, resolution=0.5, orient="horizontal", label="PITCH (semitones)", length=300,
                              bg=BG, fg=TEXT, troughcolor=PANEL, highlightthickness=0, command=lambda v: self._save_preset())
        self.pitch.pack(side="left", padx=6)
        self.formant = tk.Scale(sl, from_=-6, to=6, resolution=0.5, orient="horizontal", label="FORMANT (semitones)", length=300,
                                bg=BG, fg=TEXT, troughcolor=PANEL, highlightthickness=0, command=lambda v: self._save_preset())
        self.formant.pack(side="left", padx=6)
        row2 = tk.Frame(right, bg=BG)
        row2.pack(fill="x", pady=10)
        self._btn(row2, "ACCEPT  (use in the game)", self._accept, GREEN)
        self._btn(row2, "PUT ELEVENLABS BACK", self._restore, DIM)
        self._btn(row2, "< PREV", lambda: self._select(max(self.idx - 1, 0)), TEXT)
        self._btn(row2, "NEXT >", lambda: self._select(min(self.idx + 1, len(self.lines) - 1)), TEXT)
        self._btn(row2, "DELETE ORIGINALS", self._delete_originals, AMBER)
        tk.Label(right, text="Originals stay in .fx_cache/my_voice/originals (not in the game). Only the disguised take is used.",
                 bg=BG, fg=DIM, font=("Segoe UI", 9), anchor="w").pack(fill="x", side="bottom")
        # Push-to-talk must win over every widget: a focused list selects its
        # "active" row on SPACE (that was line 01) and a focused button clicks.
        # A bind tag placed first on every widget handles SPACE (and Up/Down
        # for the previous / next line) and stops the widget's own handling.
        r.bind_class("PTT", "<KeyPress-space>", lambda e: (self._start(), "break")[1])
        r.bind_class("PTT", "<KeyRelease-space>", lambda e: (self._stop(), "break")[1])
        r.bind_class("PTT", "<KeyPress-Up>", lambda e: (self._select(max(self.idx - 1, 0)), "break")[1])
        r.bind_class("PTT", "<KeyPress-Down>", lambda e: (self._select(min(self.idx + 1, len(self.lines) - 1)), "break")[1])
        self._tag_all(r)

    def _tag_all(self, w):
        w.bindtags(("PTT",) + tuple(t for t in w.bindtags() if t != "PTT"))
        for c in w.winfo_children():
            self._tag_all(c)

    def _btn(self, parent, text, cmd, fg):
        b = tk.Button(parent, text=text, command=cmd, bg=PANEL, fg=fg, activebackground="#2a3a2d", activeforeground=fg,
                      relief="flat", padx=12, pady=6, font=("Segoe UI", 10, "bold"), takefocus=0)
        b.pack(side="left", padx=4)
        return b

    def _fill_list(self):
        self.listbox.delete(0, "end")
        for n, e in self.lines:
            mark = "MINE" if e["id"] in self.recorded else ("    " if self._has_audio(e) else "NONE")
            self.listbox.insert("end", "%02d %-4s %-6s %s" % (n, mark, e["callsign"][:6], e["spoken"][:28]))

    def _has_audio(self, e):
        return os.path.exists(os.path.join(AUDIO, e["id"] + ".mp3"))

    def _select(self, i):
        self.idx = i
        n, e = self.lines[i]
        self.listbox.selection_clear(0, "end")
        self.listbox.selection_set(i)
        self.listbox.activate(i)            # the list's own idea of the current row follows too
        self.listbox.see(i)
        self.root.after_idle(self.root.focus_set)   # keyboard back to the window (push-to-talk)
        cs = e["callsign"]
        self.head.config(text="%02d   %s" % (n, cs))
        self.note.config(text=NOTES.get(cs, ""))
        self.say.config(text=e["spoken"])
        p = self.presets.get(cs, voice_fx.PRESETS["OPS"])
        self._loading = True
        self.pitch.set(p["pitch"])
        self.formant.set(p["formant"])
        self._loading = False
        self.take = None
        orig = self._orig_path(e)
        if os.path.exists(orig):
            x, sr = sf.read(orig, dtype="float32")
            self.take = x
        state = "accepted (your voice)" if e["id"] in self.recorded else ("ElevenLabs voice in the game" if self._has_audio(e) else "no audio yet")
        self.status.config(text="%s   %s" % (state, "| take ready: play it" if self.take is not None else "| hold SPACE and read the line"))

    def _orig_path(self, e):
        return os.path.join(ORIGINALS, "%02d_%s.wav" % (self.lines[self.idx][0], e["id"]))

    def _save_preset(self):
        if getattr(self, "_loading", False):
            return
        cs = self.lines[self.idx][1]["callsign"]
        self.presets[cs] = {"pitch": float(self.pitch.get()), "formant": float(self.formant.get())}
        json.dump(self.presets, open(DISGUISE, "w", encoding="utf-8"), indent=1)

    # ---------------------------------------------------------- recording --
    def _start(self):
        if self.recording:
            return                          # key repeat while SPACE is held
        sd.stop()
        self.frames = []
        self.recording = True

        def cb(indata, frames, t, status):
            self.frames.append(indata.copy())
            self.level = float(np.sqrt(np.mean(indata ** 2)))
        try:
            self.stream = sd.InputStream(samplerate=SR, channels=1, dtype="float32", callback=cb)
            self.stream.start()
        except Exception as ex:  # no microphone, device busy
            self.recording = False
            messagebox.showerror("Microphone", "Could not open the microphone:\n%s" % ex)
            return
        self.status.config(text="RECORDING ... let go of SPACE to stop", fg=RED)

    def _stop(self):
        if not self.recording:
            return
        time.sleep(0.15)                    # catch the end of the last word
        self.recording = False
        self.stream.stop()
        self.stream.close()
        self.level = 0.0
        if not self.frames:
            return
        raw = np.concatenate(self.frames)[:, 0]
        x = voice_fx.clean(raw, SR)
        if len(x) < SR * 0.3:
            self.status.config(text="too short or too quiet: try again, closer to the mic", fg=AMBER)
            return
        self.take = x
        e = self.lines[self.idx][1]
        sf.write(self._orig_path(e), x, SR, subtype="PCM_16")
        self.status.config(text="take %.1f s, playing it as the game will ..." % (len(x) / SR), fg=GREEN)
        self.root.after(50, self._play_radio)

    def _processed(self, radio):
        if self.take is None:
            self.status.config(text="no take yet: hold SPACE and read the line", fg=AMBER)
            return None
        y = voice_fx.disguise(self.take, SR, float(self.pitch.get()), float(self.formant.get()))
        return voice_fx.radio_preview(y, SR) if radio else y

    def _play(self, radio):
        def work():
            y = self._processed(radio)
            if y is not None:
                sd.play(y, SR)
        threading.Thread(target=work, daemon=True).start()

    def _play_radio(self):
        self._play(True)

    def _play_disguised(self):
        self._play(False)

    # ------------------------------------------------------------- accept --
    def _accept(self):
        y = self._processed(False)
        if y is None:
            return
        n, e = self.lines[self.idx]
        dst = os.path.join(AUDIO, e["id"] + ".mp3")
        if os.path.exists(dst) and e["id"] not in self.recorded:
            shutil.copy2(dst, os.path.join(REPLACED, e["id"] + ".mp3"))
        voice_fx.write_mp3(y, SR, dst)
        self.recorded[e["id"]] = {"number": n, "callsign": e["callsign"], "pitch": float(self.pitch.get()),
                                  "formant": float(self.formant.get())}
        json.dump(self.recorded, open(RECORDED, "w", encoding="utf-8"), indent=1)
        self._fill_list()
        self.status.config(text="line %02d now uses your disguised voice in the game" % n, fg=GREEN)
        self._select(min(self.idx + 1, len(self.lines) - 1))

    def _restore(self):
        n, e = self.lines[self.idx]
        bak = os.path.join(REPLACED, e["id"] + ".mp3")
        dst = os.path.join(AUDIO, e["id"] + ".mp3")
        if e["id"] in self.recorded:
            if os.path.exists(bak):
                shutil.copy2(bak, dst)
            elif os.path.exists(dst):
                os.remove(dst)              # no ElevenLabs version: radio_lines.py lists it as missing again
            del self.recorded[e["id"]]
            json.dump(self.recorded, open(RECORDED, "w", encoding="utf-8"), indent=1)
            self._fill_list()
            self._select(self.idx)

    def _delete_originals(self):
        if messagebox.askyesno("Delete originals", "Delete every original (undisguised) take in\n%s ?\n"
                               "Accepted lines stay in the game (they are the disguised versions)." % ORIGINALS):
            shutil.rmtree(ORIGINALS, ignore_errors=True)
            os.makedirs(ORIGINALS, exist_ok=True)
            self.take = None
            self._select(self.idx)

    def _tick(self):
        w = self.meter.winfo_width()
        self.meter.delete("all")
        lv = min(1.0, (20 * np.log10(self.level + 1e-6) + 60) / 60) if self.recording else 0.0
        self.meter.create_rectangle(0, 0, w * lv, 14, fill=RED if lv > 0.92 else GREEN, width=0)
        self.root.after(50, self._tick)


if __name__ == "__main__":
    root = tk.Tk()
    Recorder(root)
    root.mainloop()
