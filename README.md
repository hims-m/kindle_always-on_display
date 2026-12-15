# Margin notes: a daily page for a Kindle Paperwhite (11th/12th gen)

Every morning a GitHub Action builds a 1236×1648 grayscale page with:

1. **Weather** for Woxsen University (Open-Meteo, °C)
2. **Today's classes** from your CAMU timetable
3. **A short read**: the newest story from The Hindu (Hyderabad, National, Sci-Tech) or the Times of India.
   The page shows the headline and the summary the paper publishes in its RSS feed, plus a QR code that opens the full story on your phone.
4. **Five letters**: a daily word puzzle with two guesses filled in. Yesterday's answer appears at the bottom.

The Kindle downloads the page at 06:30 and 12:30 IST and sleeps the rest of the time, so the battery should last weeks.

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

## Part 2: Kindle (KOReader + KUAL already installed)

1. Open `kindle/margin-notes/config.sh` and set `IMAGE_URL` to
   `https://YOUR-GITHUB-NAME.github.io/margin-notes/kindle.png`.
2. Plug the Kindle into your computer and copy:
   - `kindle/margin-notes/` → the Kindle's root, giving `/mnt/us/margin-notes/`
   - `kindle/extensions/margin-notes/` → the Kindle's `extensions/` folder
3. Eject the Kindle, turn on Wi-Fi, open **KUAL → Margin notes → Test: show today's page once**.
   The page should appear. Tap or press power to go back.
   If nothing shows, open `margin-notes/logs/test.log` over USB.
4. When the test works, choose **KUAL → Margin notes → Start daily display**.
   About 10 seconds later the Kindle takes over the screen and goes to sleep. It wakes at each refresh time.

**To get your normal Kindle back:** hold the power button for about 20 seconds until it restarts.

### Settings
- Refresh times: `REFRESH_TIMES` in `config.sh`
- Weather location, news feeds and the skip-word list: top of `build/build.py`
- Build times: the `cron` lines in `.github/workflows/daily.yml` (in UTC; IST is UTC+5:30)

### Check the layout on a computer
```
pip install -r requirements.txt && python -m playwright install chromium
python build/build.py --sample     # writes out/kindle.png with sample data
```

### If the Kindle can't download
The Kindle's built-in `curl` should handle GitHub's HTTPS on Paperwhite 11/12 firmware. If `logs/dash.log` shows `fetch failed` every time, check the URL in a browser first.

Fonts: Lora and Inter, both under the SIL Open Font License (see `build/fonts`).
