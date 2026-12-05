"""The owner's day: habits, feelings shared in conversation, what was filed and discussed, and the
daily journal note in the vault (Journal/YYYY/MM/YYYY-MM-DD.md).

State lives in Juno's support folder (day/YYYY-MM-DD.json, habits.json) and the journal note is rendered
from it after every change, so the note is always current and the owner can still edit the free-text
parts (Summary, Tomorrow) in Obsidian: those are read back before each render. Nothing leaves the Mac.
"""
from __future__ import annotations

import json
import re
import time
from datetime import date, datetime, timedelta
from pathlib import Path

# ---------------- habits ----------------
_NUM = {"once": 1, "one": 1, "twice": 2, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7}
_TRACK = re.compile(r"\b(?:track|start tracking|add (?:a )?habit(?: of)?|new habit:?)\s+(?:my\s+)?(.+?)(?:[,.]?\s+(\d|once|one|twice|two|three|four|five|six|seven)"
                    r"\s*(?:times?|x)?\s*(?:a|per)\s*week|[,.]?\s+(every day|daily|each day|weekdays))?\s*[.!]?$", re.I)
_STOP = re.compile(r"\b(?:stop tracking|remove (?:the )?habit|delete (?:the )?habit)\s+(?:my\s+)?(.+?)[.!]?$", re.I)
_DID = re.compile(r"\b(?:i\s+)?(?:did|done|finished|completed|ticked off|tick off|check off|checked off|had)\s+(?:my\s+|the\s+)?(.+?)"
                  r"(?:\s+(?:today|this morning|tonight|already))?[.!]?$", re.I)


def _norm(s: str) -> str:
    return re.sub(r"[^a-z0-9 ]", "", s.lower()).strip()


class Habits:
    def __init__(self, path: Path):
        self.path = path
        try:
            self.data = json.loads(path.read_text())
        except Exception:
            self.data = {"habits": [], "log": {}}

    def save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(json.dumps(self.data, indent=1))

    @property
    def habits(self) -> list[dict]:
        return self.data["habits"]

    def find(self, name: str) -> dict | None:
        n = _norm(name)
        if not n:
            return None
        best = None
        for h in self.habits:
            hn = _norm(h["name"])
            if hn == n or hn in n or n in hn or (set(hn.split()) & set(n.split()) and len(hn) > 2):
                if best is None or len(hn) > len(_norm(best["name"])):
                    best = h
        return best

    def add(self, name: str, per_week: int) -> dict:
        h = self.find(name)
        if h:
            h["per_week"] = per_week
        else:
            h = {"id": f"h{int(time.time() * 1000) % 10_000_000}", "name": name.strip().rstrip(".").capitalize()[:60],
                 "per_week": per_week, "created": date.today().isoformat()}
            self.habits.append(h)
        self.save()
        return h

    def remove(self, name: str) -> dict | None:
        h = self.find(name)
        if h:
            self.data["habits"] = [x for x in self.habits if x is not h]
            self.save()
        return h

    def check(self, h: dict, day: str | None = None) -> bool:
        day = day or date.today().isoformat()
        done = self.data["log"].setdefault(day, [])
        if h["id"] in done:
            return False
        done.append(h["id"])
        self.save()
        return True

    def done_on(self, h: dict, day: str) -> bool:
        return h["id"] in self.data["log"].get(day, [])

    def streak(self, h: dict) -> int:
        """Days in a row up to today (or yesterday, if today isn't done yet)."""
        d = date.today()
        if not self.done_on(h, d.isoformat()):
            d -= timedelta(days=1)
        n = 0
        while self.done_on(h, d.isoformat()):
            n += 1
            d -= timedelta(days=1)
        return n

    def week(self, h: dict) -> list[bool]:
        """Monday..Sunday of this week."""
        mon = date.today() - timedelta(days=date.today().weekday())
        return [self.done_on(h, (mon + timedelta(days=i)).isoformat()) for i in range(7)]

    def summary(self) -> list[dict]:
        today = date.today().isoformat()
        return [{"id": h["id"], "name": h["name"], "per_week": h["per_week"], "today": self.done_on(h, today),
                 "streak": self.streak(h), "week": self.week(h)} for h in self.habits]

    def parse(self, text: str) -> tuple[str, dict] | None:
        """A habit command in what was said: ('add'|'stop'|'done', habit), else None."""
        t = (text or "").strip()
        m = _TRACK.search(t)
        if m and len(m.group(1).split()) <= 6:
            per = 7 if m.group(3) else (_NUM.get((m.group(2) or "").lower()) or int(m.group(2)) if m.group(2) and m.group(2).isdigit() else _NUM.get((m.group(2) or "").lower(), 7))
            return "add", self.add(m.group(1), per)
        m = _STOP.search(t)
        if m:
            h = self.remove(m.group(1))
            return ("stop", h) if h else None
        if self.habits:
            for part in re.split(r"\b(?:and|also|,)\b", t, flags=re.I):
                m = _DID.search(part.strip())
                if m:
                    h = self.find(m.group(1))
                    if h:
                        self.check(h)
                        return "done", h
        return None


# ---------------- feelings ----------------
_FEEL = re.compile(r"\b(i(?:'m| am| feel| felt|'ve been| have been)|feeling|honestly,? i'?m)\s+(?:really |so |a bit |kind of |pretty |quite |very )?"
                   r"(tired|exhausted|wiped out|drained|stressed|anxious|worried|nervous|overwhelmed|sad|down|low|lonely|frustrated|angry|"
                   r"annoyed|bored|stuck|lost|happy|great|good|excited|proud|relieved|calm|grateful|motivated|energi[sz]ed|okay|fine|sick|unwell)\b", re.I)
_MOOD = {"great": 5, "excited": 5, "proud": 5, "happy": 4, "grateful": 4, "motivated": 4, "energised": 4, "energized": 4, "relieved": 4,
         "good": 4, "calm": 4, "okay": 3, "fine": 3, "bored": 2, "tired": 2, "stuck": 2, "lost": 2, "worried": 2, "nervous": 2,
         "down": 2, "low": 2, "frustrated": 2, "annoyed": 2, "sick": 2, "unwell": 2, "stressed": 1, "anxious": 1, "overwhelmed": 1,
         "exhausted": 1, "wiped out": 1, "drained": 1, "sad": 1, "lonely": 1, "angry": 1}


def feeling(text: str) -> tuple[str, int] | None:
    """A feeling the owner shared about themselves: (word, mood 1-5), else None."""
    m = _FEEL.search(text or "")
    if not m:
        return None
    w = m.group(2).lower()
    return w, _MOOD.get(w, 3)


# ---------------- the day and its journal note ----------------
def _md_escape(s: str) -> str:
    return (s or "").replace("\n", " ").strip()


class Day:
    def __init__(self, support: Path, vault: Path, name: str = "Juno"):
        self.support, self.vault, self.name = support, vault, name
        self.habits = Habits(support / "habits.json")
        self._load()

    # state
    def _load(self) -> None:
        self.day = date.today().isoformat()
        self.path = self.support / "day" / f"{self.day}.json"
        try:
            self.data = json.loads(self.path.read_text())
        except Exception:
            self.data = {"date": self.day, "feelings": [], "filed": [], "ideas": [], "sources": [], "topics": [],
                         "conversations": [], "summary": "", "tomorrow": "", "mood": None, "energy": None, "tags": []}

    def _roll(self) -> None:
        if date.today().isoformat() != self.day:
            self._load()

    def save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(json.dumps(self.data, indent=1, ensure_ascii=False))
        try:
            self.render()
        except OSError:
            pass

    def _now(self) -> str:
        return time.strftime("%H:%M")

    # events from conversations
    def add_feeling(self, text: str, word: str, mood: int) -> None:
        self._roll()
        self.data["feelings"].append({"time": self._now(), "word": word, "text": text[:400]})
        moods = [_MOOD.get(f["word"], 3) for f in self.data["feelings"]]
        self.data["mood"] = round(sum(moods) / len(moods), 1)
        self.save()

    def add_filed(self, item: dict, where: str, link: str = "") -> None:
        self._roll()
        self.data["filed"].append({"time": self._now(), "text": item.get("text", ""), "kind": item.get("kind", ""),
                                   "where": where, "link": link, "area": item.get("area", "")})
        if item.get("kind") == "idea":
            self.data["ideas"].append({"time": self._now(), "text": item.get("text", "")})
        self.save()

    def remove_filed(self, text: str) -> None:
        self.data["filed"] = [f for f in self.data["filed"] if f["text"] != text]
        self.save()

    def add_sources(self, sources: list[dict]) -> None:
        self._roll()
        known = {s["url"] for s in self.data["sources"]}
        for s in sources[:8]:
            u = s.get("url") or ""
            if u and u not in known:
                self.data["sources"].append({"title": (s.get("title") or s.get("site") or u)[:120], "url": u})
                known.add(u)
        self.save()

    def add_conversation(self, note: Path, summary: str = "") -> None:
        self._roll()
        link = note.stem
        if not any(c["note"] == link for c in self.data["conversations"]):
            self.data["conversations"].append({"time": self._now(), "note": link, "summary": summary[:300]})
        else:
            for c in self.data["conversations"]:
                if c["note"] == link and summary:
                    c["summary"] = summary[:300]
        self.save()

    def habit_event(self) -> None:
        self._roll()
        self.save()

    # the note
    @property
    def note_path(self) -> Path:
        d = datetime.strptime(self.day, "%Y-%m-%d")
        return self.vault / "Journal" / d.strftime("%Y") / d.strftime("%m") / f"{self.day}.md"

    def _read_owner_edits(self) -> None:
        """Summary and Tomorrow are the owner's to edit too: keep what's in the note."""
        try:
            s = self.note_path.read_text()
        except OSError:
            return
        for key, head in (("summary", "Summary"), ("tomorrow", "Tomorrow")):
            m = re.search(rf"^## {head}\n(.*?)(?=^## |\Z)", s, re.S | re.M)
            if m:
                body = m.group(1).strip()
                if body and not body.startswith("_"):
                    self.data[key] = body

    def render(self) -> Path:
        self._read_owner_edits()
        d = datetime.strptime(self.day, "%Y-%m-%d")
        D = self.data
        hs = self.habits.summary()
        mood_word = None if D.get("mood") is None else ("low" if D["mood"] < 2 else "mixed" if D["mood"] < 3 else "steady" if D["mood"] < 4 else "good")
        tags = sorted(set(["journal"] + [f["area"].lower() for f in D["filed"] if f.get("area")] + D.get("tags", [])))
        fm = ["---", f"date: {self.day}", f"mood: {mood_word or ''}", f"energy: {D.get('energy') or ''}",
              f"tags: [{', '.join(tags)}]", f"habits_done: {sum(1 for h in hs if h['today'])}/{len(hs)}", "---"]
        out = fm + [f"# {d.strftime('%A %-d %B %Y')}", ""]
        out += ["## Summary", D.get("summary") or f"_{self.name} writes this at the evening wrap-up; edit it any time._", ""]
        out += ["## Thoughts & feelings"]
        out += [f"- {f['time']} · {f['word']}: {_md_escape(f['text'])}" for f in D["feelings"]] or ["_Nothing shared yet._"]
        out += ["", "## Habits"]
        for h in hs:
            week = "".join("■" if x else "□" for x in h["week"])
            out.append(f"- [{'x' if h['today'] else ' '}] {h['name']} · {h['streak']}-day streak · week {week}")
        if not hs:
            out.append(f"_No habits yet. Say \"track my workout, 4 times a week\" to {self.name}._")
        out += ["", "## Done / Filed"]
        out += [f"- {f['time']} · {_md_escape(f['text'])} → {f['where']}" + (f" ({f['link']})" if f.get("link") else "") for f in D["filed"]] or ["_Nothing filed yet._"]
        out += ["", "## Notes & ideas"]
        out += [f"- {_md_escape(i['text'])}" for i in D["ideas"]] or ["_None yet._"]
        out += ["", "## Sources consulted"]
        out += [f"- [{_md_escape(s['title'])}]({s['url']})" for s in D["sources"]] or ["_None today._"]
        out += ["", "## Conversations"]
        out += [f"- {c['time']} · [[{c['note']}]]" + (f": {_md_escape(c['summary'])}" if c.get("summary") else "") for c in D["conversations"]] or ["_None yet._"]
        out += ["", "## Tomorrow", D.get("tomorrow") or "_Planned at the wrap-up._", ""]
        p = self.note_path
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text("\n".join(out))
        return p

    # end of day (wrap-up): summary, mood, tomorrow, in the owner's voice
    def finalise(self, generate) -> None:
        D = self.data
        facts = {"feelings": [f["word"] + ": " + f["text"] for f in D["feelings"]][-10:],
                 "filed": [f["text"] + " -> " + f["where"] for f in D["filed"]][-20:],
                 "habits": [f"{h['name']}: {'done' if h['today'] else 'not done'}, streak {h['streak']}" for h in self.habits.summary()],
                 "conversations": [c.get("summary") or c["note"] for c in D["conversations"]][-10:]}
        prompt = ("Write the owner's journal for today in their own voice (first person, plain, no flattery). Add no times, places or details that are not in the facts. Use only these "
                  f"facts:\n{json.dumps(facts, ensure_ascii=False)}\n\nAnswer with JSON only: {{\"summary\": \"2 to 4 sentences\", "
                  "\"tomorrow\": \"1 to 3 short items separated by ' · '\", \"energy\": 1-5}}")
        try:
            raw = generate([{"role": "user", "content": prompt}], 300)
            m = re.search(r"\{.*\}", re.sub(r"<think>.*?</think>", "", raw, flags=re.S), re.S)
            obj = json.loads(m.group(0)) if m else {}
        except Exception:
            obj = {}
        if obj.get("summary") and not D.get("summary"):
            D["summary"] = str(obj["summary"]).strip()[:800]
        if obj.get("tomorrow") and not D.get("tomorrow"):
            D["tomorrow"] = str(obj["tomorrow"]).strip()[:300]
        if isinstance(obj.get("energy"), (int, float)):
            D["energy"] = int(obj["energy"])
        self.save()

    def snapshot(self) -> dict:
        """For the app's Day panel."""
        return {"date": self.day, "habits": self.habits.summary(), "filed": self.data["filed"][-20:],
                "feelings": self.data["feelings"][-5:], "note": str(self.note_path), "mood": self.data.get("mood")}
