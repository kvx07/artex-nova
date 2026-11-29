"""Render film.html frame by frame with headless Chrome.

usage:
  render.py frames OUT_DIR [--fps 30] [--workers 4] [--start S] [--end E]
  render.py stills OUT_DIR t1 t2 ...        # quick previews at given seconds
  add --html PAGE --size WxH to render another page (e.g. posters/hero_anim.html, 1600x760)
"""
import argparse, asyncio, pathlib, time
from playwright.async_api import async_playwright

HERE = pathlib.Path(__file__).resolve().parent
W, H = 1920, 1080
URL = (HERE / "film.html").as_uri()


async def open_page(browser):
    page = await browser.new_page(viewport={"width": W, "height": H}, device_scale_factor=1)
    await page.goto(URL)
    await page.wait_for_function("window.renderFrame !== undefined")
    await page.evaluate("document.fonts.ready")
    # make sure every screenshot is decoded before the first frame
    await page.evaluate("""Promise.all([...new Set([...document.querySelectorAll('*')]
        .map(e => getComputedStyle(e).backgroundImage).filter(b => b.startsWith('url('))
        .map(b => b.slice(5, -2)))].map(src => new Promise(r => { const i = new Image(); i.onload = i.onerror = r; i.src = src; }))).then(() => 1)""")
    duration = await page.evaluate("window.DURATION")
    for k in (0.01, 0.4, 0.65, 0.93):   # warm every scene once (decodes, layer creation)
        await page.evaluate(f"renderFrame({k * duration})")
    return page


async def shoot(page, t, path):
    await page.evaluate(f"renderFrame({t})")
    await page.evaluate("new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
    await page.screenshot(path=str(path), type="png", clip={"x": 0, "y": 0, "width": W, "height": H})


async def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["frames", "stills"])
    ap.add_argument("out")
    ap.add_argument("times", nargs="*", type=float)
    ap.add_argument("--fps", type=int, default=30)
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--start", type=float, default=0)
    ap.add_argument("--end", type=float, default=None)
    ap.add_argument("--html", default="film.html", help="page to render (exposes renderFrame(t) and DURATION)")
    ap.add_argument("--size", default="1920x1080")
    a = ap.parse_args()
    global W, H, URL
    W, H = map(int, a.size.split("x"))
    page, _, query = a.html.partition("?")
    URL = (HERE / page).resolve().as_uri() + (f"?{query}" if query else "")
    out = pathlib.Path(a.out); out.mkdir(parents=True, exist_ok=True)

    async with async_playwright() as p:
        browser = await p.chromium.launch(channel="chrome", args=["--allow-file-access-from-files"])
        if a.mode == "stills":
            page = await open_page(browser)
            for t in a.times:
                await shoot(page, t, out / f"still_{t:06.2f}.png")
            return
        page0 = await open_page(browser)
        duration = await page0.evaluate("window.DURATION")
        end = a.end if a.end is not None else duration
        frames = list(range(round(a.start * a.fps), round(end * a.fps)))
        pages = [page0] + [await open_page(browser) for _ in range(a.workers - 1)]
        t0 = time.time()

        async def worker(k):
            for n, i in enumerate(frames[k::a.workers]):
                path = out / f"f{i:05d}.png"
                if path.exists():
                    continue
                await shoot(pages[k], i / a.fps, path)
                if k == 0 and n % 60 == 0:
                    done = len(list(out.glob("f*.png")))
                    print(f"{done}/{len(frames)} frames, {time.time() - t0:.0f}s", flush=True)

        await asyncio.gather(*(worker(k) for k in range(a.workers)))
        print(f"done {len(frames)} frames in {time.time() - t0:.0f}s")
        await browser.close()


asyncio.run(main())
