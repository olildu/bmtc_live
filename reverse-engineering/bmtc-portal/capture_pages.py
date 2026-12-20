import time
from playwright.sync_api import sync_playwright
B='https://nammabmtcapp.karnataka.gov.in/commuter/'
with sync_playwright() as p:
    b=p.chromium.launch(channel='chrome',headless=True)
    ctx=b.new_context(record_har_path='pages.har',record_har_content='embed',viewport={'width':1280,'height':900},geolocation={'latitude':12.9352,'longitude':77.6245},permissions=['geolocation'])
    pg=ctx.new_page()
    pg.on('response',lambda r:'bmtcmobileapi' in r.url and print('  ',r.status,r.url.split('/')[-1],flush=True))
    for n in ['around-bus-station','time-table','journey-planner','fare-calculator','track-a-bus']:
        print('==',n); pg.goto(B+n,wait_until='networkidle',timeout=60000); time.sleep(5)
        pg.screenshot(path=f'p_{n}.png')
        for i,el in enumerate(pg.locator('input:visible, select:visible, button:visible').all()[:15]):
            try: print('   el',i,el.evaluate("e=>e.tagName+' '+(e.placeholder||e.innerText||e.name||'').slice(0,40)"))
            except: pass
    ctx.close(); b.close()
