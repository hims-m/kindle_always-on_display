"""Builds today's Kindle page (1236x1648 grayscale PNG) for Margin notes.

Sections: weather (Open-Meteo), today's classes (CAMU timetable), a short news read
(The Hindu / Times of India RSS: headline, summary and link only), and a five-letter word puzzle.

Every section fails on its own: if CAMU or a feed is down, that box says so and the page still builds.

Usage:
  python build/build.py                # live data, writes out/kindle.png and out/index.html
  python build/build.py --sample       # offline sample data, for checking the layout
Env (live): CAMU_EMAIL, CAMU_PASSWORD
"""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import hashlib
import html
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
from email.utils import parsedate_to_datetime
from pathlib import Path

import requests

ROOT = Path(__file__).resolve().parent
OUT = ROOT.parent / "out"
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))

# ---------------- settings you may want to change ----------------
LOCATION = {"name": "Woxsen University", "lat": 17.5555, "lon": 78.1636}
FEEDS = [  # tried in order; the first fresh story with a real summary wins
    ("The Hindu", "Hyderabad", "https://www.thehindu.com/news/cities/Hyderabad/feeder/default.rss"),
    ("The Hindu", "National", "https://www.thehindu.com/news/national/feeder/default.rss"),
    ("The Hindu", "Sci-Tech", "https://www.thehindu.com/sci-tech/feeder/default.rss"),
    ("Times of India", "Top stories", "https://timesofindia.indiatimes.com/rssfeedstopstories.cms"),
    ("Times of India", "Hyderabad", "https://timesofindia.indiatimes.com/rssfeeds/-2128816011.cms"),
]
# Stories with these words are skipped, so the morning page isn't a crime report. Empty the list to allow all.
SKIP_WORDS = ["rape", "murder", "killed", "suicide", "molest", "stabbed", "assault", "body found", "dies", "dead"]
SIZE = (1236, 1648)  # Kindle Paperwhite 11th/12th gen
UA = "Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"


# ================= weather =================
WMO = {0: "Clear sky", 1: "Mostly clear", 2: "Partly cloudy", 3: "Overcast", 45: "Fog", 48: "Fog",
       51: "Light drizzle", 53: "Drizzle", 55: "Heavy drizzle", 61: "Light rain", 63: "Rain", 65: "Heavy rain",
       66: "Freezing rain", 67: "Freezing rain", 71: "Light snow", 73: "Snow", 75: "Heavy snow", 80: "Rain showers",
       81: "Rain showers", 82: "Heavy showers", 95: "Thunderstorm", 96: "Thunderstorm", 99: "Thunderstorm"}


def weather() -> dict:
    r = requests.get("https://api.open-meteo.com/v1/forecast", timeout=20, params={
        "latitude": LOCATION["lat"], "longitude": LOCATION["lon"], "timezone": "Asia/Kolkata", "forecast_days": 1,
        "current": "temperature_2m,weather_code",
        "daily": "temperature_2m_max,temperature_2m_min,precipitation_probability_max,weather_code",
    })
    r.raise_for_status()
    j = r.json()
    d = j["daily"]
    return {
        "now": round(j["current"]["temperature_2m"]),
        "cond": WMO.get(d["weather_code"][0], "—"),
        "hi": round(d["temperature_2m_max"][0]), "lo": round(d["temperature_2m_min"][0]),
        "rain": d["precipitation_probability_max"][0] or 0,
    }


# ================= CAMU timetable =================
class CamuError(Exception):
    pass


def camu_classes(day: dt.date) -> list[dict]:
    email, pwd = os.environ.get("CAMU_EMAIL", "").strip(), os.environ.get("CAMU_PASSWORD", "")
    if not email or not pwd:
        raise CamuError("Add CAMU_EMAIL and CAMU_PASSWORD secrets")
    base = "https://student.camu.in"
    s = requests.Session()
    s.headers.update({"Accept": "application/json, text/plain, */*", "Content-Type": "application/json;charset=UTF-8",
                      "Origin": base, "Referer": base + "/", "User-Agent": UA})

    def post(path, body):
        r = s.post(base + path, data=json.dumps(body), timeout=30, allow_redirects=False)
        if r.status_code >= 500:
            return r.status_code, r.text
        if r.text.lstrip().startswith("<"):
            raise CamuError("CAMU sent its login page instead of data")
        return r.status_code, r.json()

    _, j = post("/login/validate", {"Email": email, "pwd": pwd, "dtype": "w"})
    d = ((j or {}).get("output") or {}).get("data") or {}
    code = d.get("code")
    if code in ("INVALID_CRED", "INCRT_CRD"):
        # Stop here: three wrong tries lock the CAMU account for 15 minutes.
        raise CamuError("CAMU says the email or password is wrong")
    if code == "ACC_LOCKED":
        raise CamuError("CAMU account is locked for now")
    if code in ("MFA_REQUIRED", "MFA_SETUP_REQUIRED", "LGN_MTHD_NT_ALWD"):
        raise CamuError("CAMU wants a one-time code; can't sign in automatically")
    ld, pg = d.get("logindetails") or {}, (d.get("progressionData") or [None])[0]
    if not ld or not pg:
        raise CamuError(d.get("message") or "CAMU didn't accept the sign-in")

    monday = day - dt.timedelta(days=day.weekday())
    body = {"InId": pg.get("InId") or ld.get("InId"), "PrID": pg.get("PrID"), "CrID": pg.get("CrID"),
            "DeptID": pg.get("DeptID"), "SemID": pg.get("SemID"), "AcYr": pg.get("AcYr"), "StuID": pg.get("StuID"),
            "CmProgID": pg.get("_id"), "start": monday.isoformat(),
            "end": (monday + dt.timedelta(days=6)).isoformat(), "schdlTyp": "slctdSchdl"}
    status, j = post("/api/Timetable/get", body)
    if status >= 500:
        if re.search(r"no timetable found|not finali[sz]ed", str(j), re.I):
            return []  # CAMU hasn't published this week
        raise CamuError(f"CAMU answered HTTP {status}")
    weeks = ((j or {}).get("output") or {}).get("data") or []
    out = []
    for w in weeks if isinstance(weeks, list) else []:
        for x in w.get("Periods") or []:
            if not x.get("start") or x["start"][:10] != day.isoformat():
                continue
            raw = x.get("SubNa") or ""
            room = re.sub(r"\s+", " ", x.get("Location") or "").replace("Classroom ", "").strip()
            out.append({"start": x.get("FrTime") or x["start"][11:16], "end": (x.get("end") or "")[11:16],
                        "subject": raw.split(" (")[0].strip() or raw, "room": room})
    seen, uniq = set(), []
    for c in sorted(out, key=lambda c: c["start"]):
        k = (c["start"], c["subject"])
        if k not in seen:
            seen.add(k)
            uniq.append(c)
    return uniq


# ================= news (RSS: headline + summary + link) =================
def clean(text: str) -> str:
    text = re.sub(r"<[^>]+>", " ", html.unescape(text or ""))
    return re.sub(r"\s+", " ", text).strip()


def news(now: dt.datetime) -> dict:
    errors = []
    for source, section, url in FEEDS:
        try:
            r = requests.get(url, timeout=20, headers={"User-Agent": UA})
            r.raise_for_status()
            root = ET.fromstring(r.content)
        except Exception as e:  # noqa: BLE001 - try the next feed
            errors.append(f"{source} {section}: {type(e).__name__}")
            continue
        for it in root.iter("item"):
            title, desc = clean(it.findtext("title")), clean(it.findtext("description"))
            link = (it.findtext("link") or "").strip()
            try:
                when = parsedate_to_datetime(it.findtext("pubDate") or "")
            except (TypeError, ValueError):
                when = None
            if when and when.tzinfo and now - when > dt.timedelta(hours=30):
                continue
            if len(desc) < 90 or not title or not link:
                continue
            if any(w in (title + " " + desc).lower() for w in SKIP_WORDS):
                continue
            if len(desc) > 480:
                desc = desc[:480].rsplit(" ", 1)[0] + "…"
            return {"source": source, "section": section, "title": title, "summary": desc, "link": link,
                    "when": when.astimezone(IST).strftime("%-I:%M %p") if when else ""}
    raise RuntimeError("; ".join(errors) or "no fresh story with a summary")


def qr_svg(link: str) -> str:
    import segno
    import io
    buf = io.BytesIO()
    segno.make(link, error="m").save(buf, kind="svg", scale=3, border=0, dark="#000", xmldecl=False,
                                     svgns=True, nl=False)
    return buf.getvalue().decode()


# ================= word game =================
def words() -> list[str]:
    return [w for w in (ROOT / "words.txt").read_text().split() if len(w) == 5 and w.isalpha()]


def score(guess: str, answer: str) -> list[str]:
    res, left = ["miss"] * 5, list(answer)
    for i, (g, a) in enumerate(zip(guess, answer)):
        if g == a:
            res[i], left[i] = "hit", None
    for i, g in enumerate(guess):
        if res[i] != "hit" and g in left:
            res[i] = "near"
            left[left.index(g)] = None
    return res


def puzzle(day: dt.date) -> dict:
    ws = sorted(set(words()))
    seed = int(hashlib.sha256(day.isoformat().encode()).hexdigest(), 16)
    answer = ws[seed % len(ws)]
    # two opening guesses that each give at least two clues, but don't solve it
    picks, k = [], seed // 7
    while len(picks) < 2:
        g = ws[k % len(ws)]
        k = k * 31 + 17
        sc = score(g, answer)
        if g != answer and g not in picks and sum(x != "miss" for x in sc) >= 2 and sc.count("hit") <= 2:
            picks.append(g)
    y = day - dt.timedelta(days=1)
    yseed = int(hashlib.sha256(y.isoformat().encode()).hexdigest(), 16)
    return {"rows": [list(zip(g.upper(), score(g, answer))) for g in picks], "yesterday": ws[yseed % len(ws)].upper()}


# ================= page =================
def esc(s) -> str:
    return html.escape(str(s))


def render_html(day: dt.date, wx, classes, story, game) -> str:
    tpl = (ROOT / "template.html").read_text()

    if isinstance(wx, Exception) or wx is None:
        wx_html = '<div class="muted">Weather unavailable</div>'
    else:
        wx_html = (f'<div class="temp">{wx["now"]}°</div><div class="cond">{esc(wx["cond"])}</div>'
                   f'<div class="rule"></div><div class="hilo">H {wx["hi"]}° &nbsp;/&nbsp; L {wx["lo"]}°</div>'
                   f'<div class="small">Rain chance {wx["rain"]}%</div>')

    if isinstance(classes, Exception):
        cls_html, cls_note = f'<div class="empty">Classes unavailable — {esc(classes)}</div>', "CAMU"
    elif not classes:
        cls_html, cls_note = '<div class="empty">No classes on the timetable today.</div>', "FREE DAY"
    else:
        rows = "".join(f'<div class="cls"><span class="t">{esc(c["start"])}</span><span class="s">{esc(c["subject"])}</span>'
                       f'<span class="r">{esc(c["room"])}</span></div>' for c in classes[:6])
        more = f'<div class="small more">+{len(classes) - 6} more</div>' if len(classes) > 6 else ""
        cls_html = rows + more
        cls_note = f'{len(classes)} ON THE SCHEDULE'

    if isinstance(story, Exception):
        news_head, news_html = "NEWS", f'<p class="muted">Couldn\'t load today\'s story ({esc(story)}).</p>'
    else:
        news_head = f'{esc(story["source"]).upper()} &nbsp;/&nbsp; {esc(story["section"]).upper()}'
        news_html = (f'<div class="story"><div class="storytext"><h2>{esc(story["title"])}</h2>'
                     f'<p>{esc(story["summary"])}</p>'
                     f'<div class="when">PUBLISHED {esc(story["when"])} · SUMMARY FROM {esc(story["source"]).upper()}&#39;S RSS FEED</div></div>'
                     f'<div class="qr">{qr_svg(story["link"])}<div>Scan for the<br>full story</div></div></div>')

    cells = ""
    for row in game["rows"]:
        cells += "".join(f'<div class="cell {kind}">{ch}</div>' for ch, kind in row)
    cells += '<div class="cell"></div>' * (5 * (6 - len(game["rows"])))

    fonts = ""
    for f in sorted((ROOT / "fonts").glob("*.woff2")):
        fam, _, w, _ = f.stem.split("-")
        b64 = base64.b64encode(f.read_bytes()).decode()
        fonts += (f'@font-face{{font-family:{fam.capitalize()};font-weight:{w};font-style:normal;'
                  f'src:url(data:font/woff2;base64,{b64}) format("woff2")}}\n')

    return (tpl.replace("{{FONTS}}", fonts).replace("{{DATE}}", day.strftime("%a / %b %d / %Y").upper())
            .replace("{{EDITION}}", f"EDITION {day.strftime('%j').lstrip('0')}")
            .replace("{{WX}}", wx_html).replace("{{WXPLACE}}", esc(LOCATION["name"]).upper())
            .replace("{{CLASSES}}", cls_html).replace("{{CLSNOTE}}", cls_note)
            .replace("{{NEWSHEAD}}", news_head).replace("{{NEWS}}", news_html)
            .replace("{{CELLS}}", cells).replace("{{YESTERDAY}}", game["yesterday"])
            .replace("{{UPDATED}}", dt.datetime.now(IST).strftime("%-I:%M %p")))


def screenshot(page_html: str, png: Path) -> None:
    from playwright.sync_api import sync_playwright
    from PIL import Image
    tmp = png.with_suffix(".rgb.png")
    with sync_playwright() as p:
        b = p.chromium.launch()
        pg = b.new_page(viewport={"width": SIZE[0] // 2, "height": SIZE[1] // 2}, device_scale_factor=2)
        pg.set_content(page_html, wait_until="networkidle")
        pg.evaluate("document.fonts.ready")
        pg.screenshot(path=str(tmp))
        b.close()
    # Kindle wants 8-bit grayscale without alpha; snap to its 16 gray levels for clean e-ink output.
    im = Image.open(tmp).convert("L").resize(SIZE)
    im = im.point(lambda v: round(v / 17) * 17)
    im.save(png, optimize=False)
    tmp.unlink()


def sample_data(day):
    return ({"now": 24, "cond": "Partly cloudy", "hi": 29, "lo": 18, "rain": 10},
            [{"start": "09:00", "end": "10:00", "subject": "Agentic AI", "room": "A-204"},
             {"start": "11:30", "end": "12:30", "subject": "Applied Computer Vision", "room": "Lab 3"},
             {"start": "14:00", "end": "15:00", "subject": "Deep Learning", "room": "B-108"}],
            {"source": "The Hindu", "section": "Sci-Tech", "title": "Sample headline about something relevant today",
             "summary": "This is sample text so you can check the layout offline. The live build puts the first fresh story "
                        "from The Hindu or the Times of India here: its headline and the summary the paper publishes in its feed.",
             "link": "https://www.thehindu.com/", "when": "6:10 AM"})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sample", action="store_true")
    ap.add_argument("--date", help="YYYY-MM-DD, default today in IST")
    a = ap.parse_args()
    now = dt.datetime.now(IST)
    day = dt.date.fromisoformat(a.date) if a.date else now.date()

    if a.sample:
        wx, classes, story = sample_data(day)
    else:
        def safe(fn, *args):
            try:
                return fn(*args)
            except Exception as e:  # noqa: BLE001 - one box failing must not stop the page
                print(f"[warn] {fn.__name__}: {e}", file=sys.stderr)
                return e if fn is not weather else None
        wx, classes, story = safe(weather), safe(camu_classes, day), safe(news, now)

    OUT.mkdir(exist_ok=True)
    page = render_html(day, wx, classes, story, puzzle(day))
    (OUT / "page.html").write_text(page, "utf-8")
    screenshot(page, OUT / "kindle.png")
    (OUT / "index.html").write_text(
        '<!doctype html><meta name="viewport" content="width=device-width"><title>Margin notes</title>'
        '<body style="margin:0;background:#ddd;text-align:center"><img src="kindle.png" style="max-width:100%;max-height:100vh">',
        "utf-8")
    (OUT / "built.txt").write_text(now.isoformat(), "utf-8")
    print("wrote", OUT / "kindle.png")


if __name__ == "__main__":
    main()
