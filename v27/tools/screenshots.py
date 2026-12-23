"""Screenshot the 2027 app on a phone-size screen with sample data (no live calls)."""
import json, sys, time
from playwright.sync_api import sync_playwright

APP = '/home/claude/f1gridmasters/v27/app/index.html'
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

def run(name, state='open', season_status='active', mine=None, click=None, full=False, admin=None, download=None):
    calls = []
    with sync_playwright() as p:
        b = p.chromium.launch()
        pg = b.new_page(viewport={"width":390,"height":844}, device_scale_factor=2)
        logs = []
        pg.on('console', lambda m: logs.append(f'{m.type}: {m.text}') if m.type in ('error','warning') else None)
        pg.on('pageerror', lambda e: logs.append(f'pageerror: {e}'))
        pg.route('https://cdn.jsdelivr.net/**', lambda r: r.fulfill(body=UMD, content_type='application/javascript'))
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
            route.fulfill(status=200, content_type='application/json', body=json.dumps(data))
        pg.route('https://hvmowagjznrgbkhwzcuy.supabase.co/**', api)
        session = {"access_token":"t","refresh_token":"r","token_type":"bearer","expires_in":3600,"expires_at":4102444800,
                   "user":{"id":"u","aud":"authenticated","role":"authenticated","is_anonymous":True}}
        pg.add_init_script(f"localStorage.setItem('sb-hvmowagjznrgbkhwzcuy-auth-token', {json.dumps(json.dumps(session))})")
        pg.clock.set_fixed_time('2027-03-31T16:50:00Z' if state != 'upcoming' else '2026-12-20T12:00:00Z'); pg.goto('file://' + APP); pg.wait_for_timeout(900)
        for c in (click or []):
            if isinstance(c, int): pg.wait_for_timeout(c)
            else: pg.click(c); pg.wait_for_timeout(250)
        if download:
            with pg.expect_download() as dl: pg.click(download)
            dl.value.save_as(f'/home/claude/shots27/{name}-card.png')
        pg.screenshot(path=f'/home/claude/shots27/{name}.png', full_page=full)
        b.close()
    print(name, 'console:', logs or 'clean', '| calls:', [c[0] for c in calls if c[0].startswith('save')] or '')
    return calls

def admin_shots():
    run('09-admin-links', season_status='setup', state='upcoming', admin='setup', click=['[data-tab="more"]','[data-go="admin"]'])
    run('10-admin-drawn', season_status='setup', state='upcoming', admin='drawn', click=['[data-tab="more"]','[data-go="admin"]'], download='#drawcard')
    run('11-admin-confirm', admin='active', click=['[data-tab="more"]','[data-go="admin"]'], full=True)
    run('12-admin-enter', admin='active', click=['[data-tab="more"]','[data-go="admin"]','[data-enter]']+[f'[data-rdel="{9-i}"]' for i in range(4)])

if __name__ == '__main__' and len(sys.argv) > 1: admin_shots(); sys.exit()
if __name__ == '__main__':
    run('01-home-open')
    run('02-picks-empty', click=['[data-go="picks"]'])
    calls = run('03-picks-ranked', click=['[data-go="picks"]'] + [f'[data-add="{c}"]' for c in ["RUS","NOR","ANT","PIA","VER","LEC"]]
                + ['[data-move="2"][data-dir="-1"]'])
    run('04-submitted', mine={"ranked_codes":["RUS","ANT","NOR","PIA","VER","LEC"],"submitted_at":iso(-60),"version":1},
        click=['[data-go="picks"]'] + [f'[data-add="{c}"]' for c in []] + ['#submit', 800])
    run('05-revealed', state='complete')
    run('06-standings', click=['[data-tab="standings"]'])
    run('07-hall-of-fame', click=['[data-tab="history"]'])
    run('08-preseason', season_status='setup', state='upcoming')
