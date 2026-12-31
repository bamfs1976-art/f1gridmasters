"""Screenshot the 2027 app on a phone-size screen with sample data (no live calls)."""
import json, sys, time
from playwright.sync_api import sync_playwright

import mimetypes, os
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'app')
SITE = 'https://gm.test'
UMD = open('/home/claude/shots27/node_modules/@supabase/supabase-js/dist/umd/supabase.js').read()
now = time.time()
iso = lambda secs: time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(now + secs))

DRIVERS = [("RUS","George","Russell","Mercedes"),("ANT","Kimi","Antonelli","Mercedes"),("NOR","Lando","Norris","McLaren"),
 ("PIA","Oscar","Piastri","McLaren"),("LEC","Charles","Leclerc","Ferrari"),("HAM","Lewis","Hamilton","Ferrari"),
 ("VER","Max","Verstappen","Red Bull"),("HAD","Isack","Hadjar","Red Bull"),("LAW","Liam","Lawson","Racing Bulls"),
 ("LIN","Arvid","Lindblad","Racing Bulls"),("ALO","Fernando","Alonso","Aston Martin"),("STR","Lance","Stroll","Aston Martin"),
 ("GAS","Pierre","Gasly","Alpine"),("COL","Franco","Colapinto","Alpine"),("ALB","Alexander","Albon","Williams"),
 ("SAI","Carlos","Sainz","Williams"),("BEA","Oliver","Bearman","Haas"),("CAM","Rafael","Camara","Haas"),
 ("HUL","Nico","Hulkenberg","Audi"),("BOR","Gabriel","Bortoleto","Audi"),("BOT","Valtteri","Bottas","Cadillac"),("PER","Sergio","Perez","Cadillac")]
NAMES = ["Matthew","Lindsey","Kevin","Mark","Adam","Anthony","Darryl","Joe","Richard","Craig","Sean","Gareth","Rhys","John","Jon W","Rob"]
SUB = {"Matthew","Lindsey","Kevin","Mark","Adam","Richard","Craig","Sean","Rhys"}

def ctx(status='active', me=True):
    return {"season":2027,"season_status":status,"archived_seasons":[2026],"me":{"id":"x","name":"Anthony"} if me else None,
            "in_season":status != 'setup',"is_admin":True,
            "drivers":[{"code":c,"first":f,"last":l,"team":t} for c,f,l,t in DRIVERS]}

def board(state):
    race = {"id":"r3","season":2027,"round":3,"name":"Australia","country":"Australia","circuit":"Albert Park",
            "starts_at":"2027-04-04T04:00:00Z","deadline_at":"2027-04-01T20:00:00Z","status":state}
    if state == 'upcoming':
        race.update(id="r1", round=1, name="Bahrain", circuit="Sakhir", starts_at="2027-03-14T15:00:00Z", deadline_at="2027-03-11T21:00:00Z")
    picks = ["RUS","ANT","NOR","PIA","LEC","HAM","VER","HAD","LAW","GAS","ALO","LIN","BEA","SAI","COL","HUL"]
    fin = {"RUS":1,"ANT":2,"LEC":3,"NOR":4,"HAM":5,"PIA":6,"VER":7,"HAD":8,"LAW":9,"GAS":10}
    players = []
    for i, n in enumerate(NAMES):
        p = {"slot":i+1,"player":n,"submitted":n in SUB,"is_me":n == "Anthony"}
        if state != 'open':
            d = picks[i]; p.update(driver=d, choice=(i % 3) + 1, source='draft', finish=fin.get(d),
                                     points=[10,9,8,7,6,5,4,3,2,1][fin[d]-1] if d in fin else 0)
        players.append(p)
    return {"race":race,"submitted_count":len(SUB),"players":players}

STANDINGS = [("Richard",19),("Mark",17),("Sean",16),("Anthony",15),("Lindsey",14),("Rhys",12),("Darryl",11),("Adam",10),
             ("John",9),("Craig",8),("Gareth",7),("Rob",6),("Kevin",5),("Jon W",4),("Joe",3),("Matthew",2)]
HOF = [("Richard",116),("Mark",92),("Sean",88),("Anthony",86),("Lindsey",85),("Rhys",84),("Darryl",79),("Adam",77),
       ("John",74),("Craig",71),("Gareth",71),("Rob",70),("Kevin",69),("Jon W",65),("Joe",58),("Matthew",41)]
REAL_SR={"Jon W":10,"Rob":11,"Matthew":6,"Kevin":12,"John":13,"Joe":14,"Richard":17,"Rhys":13,"Adam":14,"Anthony":15,"Lindsey":17,"Gareth":14,"Craig":11,"Mark":16,"Sean":17,"Darryl":13}
def table(rows, pre=False, sr=None):
    out = []
    for n, pts in rows:
        rank = 1 + sum(1 for _, p in rows if p > pts)
        out.append({"rank_pos":rank,"player":n,"points":0 if pre else pts,"scoring_races":0 if pre else (sr or {}).get(n, 2),"is_me":n == "Anthony"})
    return out

CAL = ["Bahrain","Saudi Arabia","Australia","Japan","China","Miami","Canada","Monaco","Portugal","Britain","Austria","Belgium",
       "Hungary","Italy","Madrid","Azerbaijan","Türkiye","Singapore","USA","Mexico City","Sao Paulo","Las Vegas","Qatar","Abu Dhabi"]
STARTS = ['2027-03-14 15:00', '2027-03-21 17:00', '2027-04-04 04:00', '2027-04-11 05:00', '2027-04-18 07:00', '2027-05-02 20:00', '2027-05-23 18:00', '2027-06-06 13:00', '2027-06-20 13:00', '2027-07-04 14:00', '2027-07-11 13:00', '2027-07-25 13:00', '2027-08-01 13:00', '2027-09-05 13:00', '2027-09-12 13:00', '2027-09-26 11:00', '2027-10-03 12:00', '2027-10-10 12:00', '2027-10-24 19:00', '2027-10-31 20:00', '2027-11-07 17:00', '2027-11-21 04:00', '2027-12-05 16:00', '2027-12-12 13:00']
def thursday(start):
    from datetime import datetime, timedelta, timezone
    from zoneinfo import ZoneInfo
    d = datetime.fromisoformat(start).replace(tzinfo=timezone.utc).astimezone(ZoneInfo('Europe/London'))
    d = (d - timedelta(days=(d.isoweekday() - 4) % 7)).replace(hour=21, minute=0)
    return d.astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
def feed(state, setup):
    """Sample data for the one-page Home (migration 019)."""
    mine = {1:("NOR",4,7), 2:("HAM",2,9)}
    cal = []
    for i, n in enumerate(CAL):
        r = i + 1
        done = not setup and r < 3 or (r == 3 and state == 'complete' and not setup)
        m = mine.get(r) if done else None
        if done and r == 3: m = ("HAM",5,6)
        cal.append({"id":f"r{r}","round":r,"name":n,"circuit":n,"starts_at":STARTS[i].replace(' ','T') + ':00Z',
            "deadline_at":thursday(STARTS[i]),
            "status":'complete' if done else ('open' if r == 3 and not setup else 'upcoming'),"provisional":n == "Türkiye","time_confirmed":False,
            "my_slot":None if setup else (6 - r + 3 - 1) % 16 + 1,"my_driver":m and m[0],"my_finish":m and m[1],"my_points":m and m[2]})
    last = {"VER":[1,2,1,4,1],"ANT":[3,5,4,1,3],"NOR":[5,1,2,5,5],"PIA":[None,6,3,3,2],"RUS":[6,4,9,2,4],"HAM":[2,9,7,6,6],"LEC":[4,8,10,7,7],
            "HAD":[9,3,None,8,8],"LAW":[7,7,None,9,None],"GAS":[None,None,5,None,9]}
    form = [{"code":c,"finishes":last.get(c,[None]*5),"average":round(sum(11-f for f in last.get(c,[]) if f)/5,1)} for c,*_ in DRIVERS]
    form.sort(key=lambda f: (-f["average"], f["code"]))
    return {"calendar":cal,"form":form,"entrants":["Adam","Anthony","Craig","Joe","John","Kevin","Mark","Matthew","Rhys","Richard","Rob","Sean"] if setup else []}

def overview(kind):
    CONF = {"Anthony","Adam","Craig","John","Kevin","Mark","Matthew","Rhys","Richard","Rob"}
    players = [{"id":f"p{i}","name":n,"base_position":i+1 if kind!='setup' else None,"entry":("confirmed" if n in CONF else "pending") if kind=='setup' else "confirmed",
                "link_active":False,"devices":0,"last_claim":None} for i,n in enumerate(sorted(NAMES) if kind=='setup' else NAMES)]
    races = []
    if kind == 'active':
        res = ["VER","PIA","ANT","RUS","NOR","HAM","LEC","HAD","GAS","BEA"]
        races = [{"id":"r24","round":24,"name":"Abu Dhabi","status":"results_pending","starts_at":"2027-12-12T13:00:00Z","deadline_at":"2027-12-09T21:00:00Z",
                  "results":[{"pos":i+1,"code":c,"source":"jolpica"} for i,c in enumerate(res)],"fetch":{"status":"done","note":None,"at":None}}]
    return {"season":2027,"status":"setup" if kind in ('setup','drawn') else 'active',"drawn":kind!='setup',"players":players,"races":races}

# Page-level checks: sideways scroll, text under 13px, targets under 44px, contrast under 4.5:1.
CHECK = """() => {
  const out = new Set(), doc = document.documentElement;
  if (doc.scrollWidth > doc.clientWidth) out.add('scrolls sideways ' + doc.scrollWidth);
  const rgb = c => { const m = c.match(/[\\d.]+/g).map(Number); return m.length < 4 ? [...m, 1] : m; };
  const over = (a, b) => [0,1,2].map(i => a[i] * a[3] + b[i] * (1 - a[3])).concat(1);
  const lum = c => { const f = c.slice(0,3).map(v => (v/=255) <= .03928 ? v/12.92 : ((v+.055)/1.055)**2.4); return .2126*f[0]+.7152*f[1]+.0722*f[2]; };
  const bg = el => { const st = []; for (let e = el; e; e = e.parentElement){ const c = rgb(getComputedStyle(e).backgroundColor); if (c[3]) st.push(c); if (c[3] === 1) break; }
    return st.reverse().reduce((b, c) => over(c, b), [0,0,0,1]); };
  for (const el of document.querySelectorAll('body *')){
    const r = el.getBoundingClientRect(), s = getComputedStyle(el);
    if (!r.width || s.visibility === 'hidden' || el.closest('.vh,svg,script')) continue;
    if (el.matches('button,summary,input') && (r.height < 43.5 || r.width < 43.5)) out.add('small target ' + el.textContent.trim().slice(0,24) + ' ' + Math.round(r.width) + 'x' + Math.round(r.height));
    if (![...el.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())) continue;
    if (parseFloat(s.fontSize) < 13) out.add('small text ' + el.textContent.trim().slice(0,24));
    if (el.scrollWidth > el.clientWidth + 1 && s.overflow === 'hidden') out.add('cut text ' + el.textContent.trim().slice(0,24));
    if (el.disabled) continue;
    const b = bg(el), a = lum(over(rgb(s.color), b)), c = lum(b), k = (Math.max(a,c)+.05)/(Math.min(a,c)+.05);
    if (k < 4.5) out.add('contrast ' + k.toFixed(2) + ' ' + el.textContent.trim().slice(0,24));
  }
  return [...out];
}"""

def run(name, state='open', season_status='active', mine=None, click=None, full=False, admin=None, download=None, theme='dark', width=390, no_feed=False):
    calls = []
    with sync_playwright() as p:
        b = p.chromium.launch()
        pg = b.new_page(viewport={"width":width,"height":844}, device_scale_factor=2)
        logs = []
        pg.on('console', lambda m: logs.append(f'{m.type}: {m.text}') if m.type in ('error','warning') else None)
        pg.on('pageerror', lambda e: logs.append(f'pageerror: {e}'))
        pg.route('https://cdn.jsdelivr.net/**', lambda r: r.fulfill(body=UMD, content_type='application/javascript'))
        def site(route):
            path = os.path.join(ROOT, route.request.url[len(SITE):].split('?')[0].lstrip('/') or 'index.html')
            if not os.path.exists(path): return route.fulfill(status=404)
            route.fulfill(body=open(path, 'rb').read(), content_type=mimetypes.guess_type(path)[0] or 'font/woff2')
        pg.route(SITE + '/**', site)
        def api(route):
            url = route.request.url; fn = url.split('/rpc/')[-1].split('?')[0]
            calls.append((fn, route.request.post_data))
            data = {"get_app_context": ctx(season_status),
                    "get_current_race": "r3",
                    "get_race_board": board(state),
                    "get_my_preferences": [mine] if mine else [],
                    "get_standings": table(HOF, sr=REAL_SR) if '2026' in (route.request.post_data or '') else ([] if season_status == 'setup' else table(STANDINGS)),
                    "save_preferences": [{"version":1,"submitted_at":iso(0)}],
                    "admin_overview": overview(admin) if admin else None}.get(fn)
            if fn == 'get_home_feed':
                if no_feed: return route.fulfill(status=404, content_type='application/json', body='{"code":"PGRST202","message":"no function"}')
                data = feed(state, season_status == 'setup')
            if fn == 'get_race_board' and season_status == 'setup': data = {**board('upcoming'), "players": []}
            route.fulfill(status=200, content_type='application/json', body=json.dumps(data))
        pg.route('https://hvmowagjznrgbkhwzcuy.supabase.co/**', api)
        session = {"access_token":"t","refresh_token":"r","token_type":"bearer","expires_in":3600,"expires_at":4102444800,
                   "user":{"id":"u","aud":"authenticated","role":"authenticated","is_anonymous":True}}
        pg.add_init_script(f"localStorage.setItem('sb-hvmowagjznrgbkhwzcuy-auth-token', {json.dumps(json.dumps(session))})")
        pg.add_init_script(f"localStorage.setItem('gm27-theme', '{theme}')")
        pg.clock.set_fixed_time('2027-03-31T16:50:00Z' if state != 'upcoming' else '2026-12-20T12:00:00Z'); pg.goto(SITE + '/'); pg.wait_for_timeout(900)
        for c in (click or []):
            if isinstance(c, int): pg.wait_for_timeout(c)
            else: pg.click(c); pg.wait_for_timeout(250)
        problems = pg.evaluate(CHECK)
        if download:
            with pg.expect_download() as dl: pg.click(download)
            dl.value.save_as(f'/home/claude/shots27/{name}-card.png')
        pg.screenshot(path=f'/home/claude/shots27/{name}.png', full_page=full)
        b.close()
    print(name, 'console:', logs or 'clean', '| layout:', problems or 'clean', '| calls:', [c[0] for c in calls if c[0].startswith('save')] or '')
    return calls

MINE = {"ranked_codes":["RUS","ANT","NOR","PIA","VER","LEC"],"submitted_at":iso(-60),"version":1}
def admin_shots(theme='dark'):
    to_admin = ['[data-tab="more"]','[data-go="admin"]']
    run('09-admin-links', season_status='setup', state='upcoming', admin='setup', theme=theme, click=to_admin, full=True)
    run('10-admin-drawn', season_status='setup', state='upcoming', admin='drawn', theme=theme, click=to_admin, download='#drawcard')
    run('11-admin-confirm', admin='active', theme=theme, click=to_admin, full=True)
    run('12-admin-enter', admin='active', theme=theme, click=to_admin + ['[data-enter]'] + [f'[data-rdel="{9-i}"]' for i in range(4)])

def player_shots(tag='', **kw):
    run('01-home-open' + tag, full=True, **kw)
    run('02-picks-empty' + tag, click=['[data-tab="picks"]'], full=True, **kw)
    run('03-picks-ranked' + tag, click=['[data-tab="picks"]','[data-start="form"]','[data-move="2"][data-dir="-1"]','[data-add="LEC"]'], full=True, **kw)
    calls = run('04-submitted' + tag, mine=MINE, click=['[data-tab="picks"]','[data-del="5"]','[data-add="HAM"]','#submit',800], full=True, **kw)
    sent = [json.loads(c[1])['p_codes'] for c in calls if c[0] == 'save_preferences']
    assert sent == [["RUS","ANT","NOR","PIA","VER","HAM"]], sent
    run('05-revealed' + tag, state='complete', full=True, **kw)
    run('06-standings' + tag, click=['[data-tab="standings"]'], full=True, **kw)
    run('07-past-season' + tag, click=['[data-tab="standings"]','[data-season="2026"]'], full=True, **kw)
    run('08-preseason' + tag, season_status='setup', state='upcoming', full=True, **kw)
    run('13-races' + tag, click=['[data-tab="races"]'], full=True, **kw)
    run('14-more' + tag, click=['[data-tab="more"]'], full=True, **kw)

if __name__ == '__main__':
    player_shots(); player_shots('-light', theme='light'); player_shots('-320', width=320)
    run('15-no-feed', no_feed=True, full=True)
    run('16-back-button', click=['[data-tab="races"]','li [data-go="race"]'], full=True)
    admin_shots(); admin_shots('light')
