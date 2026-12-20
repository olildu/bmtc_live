import time, re, sys
from playwright.sync_api import sync_playwright

B = 'https://nammabmtcapp.karnataka.gov.in/commuter/'
VEH = sys.argv[1] if len(sys.argv) > 1 else 'KA57F3669'

def pick(pg, inp, text, tag):
    inp.click(); inp.press_sequentially(text, delay=120); time.sleep(3)
    pg.screenshot(path=f'{tag}_typed.png')
    for sel in ['mat-option', '[role=option]', '.dropdown-item', 'ul li', '.list-group-item']:
        o = pg.locator(sel + ':visible').filter(has_text=re.compile(text.split()[0], re.I))
        if o.count():
            o.first.click(); print('   picked via', sel, flush=True); time.sleep(1); return True
    print('   no suggestion for', text, flush=True); return False

with sync_playwright() as p:
    b = p.chromium.launch(channel='chrome', headless=True)
    ctx = b.new_context(record_har_path='timetable.har', record_har_content='embed', viewport={'width': 1280, 'height': 900},
                        geolocation={'latitude': 12.9352, 'longitude': 77.6245}, permissions=['geolocation'])
    pg = ctx.new_page()
    pg.on('response', lambda r: 'WebAPI' in r.url and not re.search('Helpline|MapConfig', r.url) and print('  ', r.status, r.url.split('/')[-1], flush=True))

    def flow(name, fields, btn):
        print('==', name, flush=True)
        try:
            pg.goto(B + name, wait_until='networkidle', timeout=60000); time.sleep(4)
            ins = pg.locator('input:visible:not([placeholder="Serach"])').all()
            for i, t in fields:
                pick(pg, ins[i], t, f'{name}_{i}')
            pg.get_by_role('button', name=re.compile(btn, re.I)).first.click()
            time.sleep(10)
        except Exception as e:
            print('   err', str(e)[:200])
        pg.screenshot(path=f'f_{name}.png')

    flow('time-table', [(0, 'Hebbala Bridge'), (1, 'Central Silk Board')], '^search$')
    flow('journey-planner', [(0, 'Hebbala Bridge'), (1, 'Central Silk Board')], '^search$')
    flow('fare-calculator', [(0, 'Hebbala Bridge'), (1, 'Central Silk Board')], 'Get Route')
    print('== track-a-bus', flush=True)
    pg.goto(B + 'track-a-bus', wait_until='networkidle', timeout=60000); time.sleep(4)
    pick(pg, pg.locator('input[placeholder^="Eg"]'), VEH, 'track')
    time.sleep(10); pg.screenshot(path='f_track.png')
    ctx.close(); b.close()
