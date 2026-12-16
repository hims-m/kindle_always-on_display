# Margin notes: a daily page for a Kindle Paperwhite (11th/12th gen)

Every morning a GitHub Action builds a 1236×1648 grayscale page with:

1. **Weather** for Woxsen University (Open-Meteo, °C)
2. **Today's classes** from your CAMU timetable
3. **A short read**: the newest story from The Hindu (Hyderabad, National, Sci-Tech) or the Times of India.
   The public page only shows the headline and the summary from the paper's RSS feed; the Kindle downloads the full story itself.
4. **Five letters**: a daily six-try word game you play on the Kindle. Yesterday's answer appears on the page.

A KOReader plugin on the Kindle shows the page, lets you tap the story to read it in full and tap the game to play,
and uses the page as the sleep screen. It refreshes when you wake the Kindle on Wi-Fi.

---

## Part 1: GitHub (about 10 minutes)

1. Create a new **public** repository called `margin-notes`, then upload everything in this folder, including the hidden `.github` folder.
   *Public is needed for free GitHub Pages. The page shows your class names, rooms and the weather to anyone who has the link. Your CAMU password stays hidden.*
2. Go to **Settings → Secrets and variables → Actions → New repository secret** and add two secrets:
   - `CAMU_EMAIL`: your CAMU email
   - `CAMU_PASSWORD`: your CAMU password
3. Go to **Settings → Pages**. Under *Build and deployment → Source*, choose **GitHub Actions**.
4. Go to **Actions → Daily Kindle page → Run workflow** to build the first page.
5. When it turns green, open `https://YOUR-GITHUB-NAME.github.io/margin-notes/`. You should see today's page.

From then on it rebuilds on its own at about 04:47 and 11:47 IST.

If the classes box says *"CAMU wants a one-time code"*, your CAMU account has two-step sign-in turned on, and the build can't get past that.
If it says the password is wrong, fix the secret **before** the next run. Three wrong attempts lock CAMU for 15 minutes.

## Part 2: Kindle (KOReader plugin)

1. Plug the Kindle into your computer.
2. Copy the folder `kindle/marginnotes.koplugin` into the Kindle's `koreader/plugins/` folder.
3. Eject the Kindle. In KOReader, open the menu, tap **🔧 Tools → More tools → Exit**, and start KOReader again.
   The plugin loads, downloads today's page if Wi-Fi is on, and opens it.

**Using it**
- **Tap the story** to read the whole article. It's downloaded on the Kindle; nothing is published.
- **Tap the word game** to play. Your guesses are saved, so you can come back to it.
- **Tap the title** ("Margin notes") to close the page. **Hold** anywhere for *Refresh now*.
- When the Kindle sleeps, today's page is the sleep screen. When you wake it, the page opens and refreshes over Wi-Fi.
- Settings live in **🔧 Tools → More tools → Margin notes**.

If your GitHub name or repo name changes, edit `BASE` near the top of `marginnotes.koplugin/main.lua`.

### Settings
- Weather location, news feeds and the skip-word list: top of `build/build.py`
- Build times: the `cron` lines in `.github/workflows/daily.yml` (in UTC; IST is UTC+5:30)

### Check the layout on a computer
```
pip install -r requirements.txt && python -m playwright install chromium
python build/build.py --sample     # writes out/kindle.png with sample data
```

Fonts: Lora and Inter, both under the SIL Open Font License (see `build/fonts`).
