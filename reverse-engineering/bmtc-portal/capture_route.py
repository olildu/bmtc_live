import time, re
from playwright.sync_api import sync_playwright

BASE = 'https://nammabmtcapp.karnataka.gov.in/commuter/'
with sync_playwright() as p:
    b = p.chromium.launch(channel='chrome', headless=True)
    ctx = b.new_context(record_har_path='route-search.har', record_har_content='embed', viewport={'width': 1280, 'height': 900},
                        geolocation={'latitude': 12.9352, 'longitude': 77.6245}, permissions=['geolocation'])
    pg = ctx.new_page()
    pg.on('response', lambda r: 'bmtcmobileapi' in r.url and print('  ', r.status, r.url.split('/')[-1], flush=True))

    # dashboard: list feature tiles
    pg.goto(BASE + 'dashboard', wait_until='networkidle', timeout=60000); time.sleep(3)
    pg.screenshot(path='d0.png')
    print('links:', sorted(set(re.findall(r'href="(/commuter/[^"]+)"', pg.content()))))

    # search by route -> 500-D -> search
    print('== route')
    pg.goto(BASE + 'search-by-route', wait_until='networkidle', timeout=60000); time.sleep(3)
    inp = pg.locator('input:visible').first
    inp.click(); inp.press_sequentially('500-D', delay=150); time.sleep(3)
    pg.screenshot(path='r1.png')
    opts = pg.get_by_text(re.compile(r'^\s*500-D\s*$'))
    print('opts', opts.count())
    if opts.count(): opts.first.click()
    time.sleep(1)
    pg.get_by_role('button', name=re.compile('search', re.I)).first.click()
    time.sleep(10)
    pg.screenshot(path='r2.png')
    open('r2.html', 'w').write(pg.content())
    ctx.close(); b.close()
