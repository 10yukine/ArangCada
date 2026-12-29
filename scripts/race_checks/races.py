"""Overlapping-request checks for ArangCada, on a throwaway local database with made-up accounts.
usage: python3 -I races.py <dbname>   (never point it at a hosted database: it only takes a local socket name)"""
import sys, threading, random, time, collections, uuid
import psycopg2
DB = sys.argv[1]; assert '/' not in DB and '=' not in DB
def conn(): 
    c = psycopg2.connect(dbname=DB); return c
adm = conn(); adm.autocommit = True; ac = adm.cursor()
def q(sql, *a):
    ac.execute(sql, a or None); return ac.fetchall() if ac.description else None
def uid(k, n): return f'00000000-0000-0000-00{k}-{n:012d}'
NR, ND = 40, 12
R = [uid('a1', i) for i in range(1, NR+1)]; D = [uid('d1', i) for i in range(1, ND+1)]; A = [uid('e1', 1), uid('e1', 2)]
LIVE = "('requested','searching_driver','driver_assigned','accepted','driver_en_route','arrived','in_progress','emergency_reported')"
q("select set_config('session_replication_role','origin',false)")
if not q("select 1 from public.profiles where id=%s", R[0]):
    for k, ids, role in (('1', R, 'commuter'), ('2', D, 'driver'), ('3', A, 'admin')):
        for i, u in enumerate(ids):
            q("insert into auth.users (id,email,raw_user_meta_data) values (%s,%s,jsonb_build_object('display_name',%s,'mobile_number',%s))",
              u, f'race-{role}-{i}@example.test', f'Race {role} {i}', f'+6391{k}55{i:05d}')
            q("update public.profiles set phone_verified_at=now(), role=%s where id=%s", role, u)
    z = q("select id from public.toda_zones where code='CAL-POB-01'")[0][0]
    for u in D:
        q("insert into public.driver_profiles (id,toda_zone_id,promoted_by,verification_status) values (%s,%s,%s,'approved')", u, z, A[0])
        q("""insert into public.driver_documents (driver_id,document_type,storage_path,status,expires_on)
             select %s,t,%s||'/'||t||'-1.jpg','approved',current_date+300 from unnest(public.driver_required_document_types()) t""", u, u)
LNG, LAT = q("select st_x(terminal_point), st_y(terminal_point) from public.toda_zones where code='CAL-POB-01'")[0]
assert all(q("select public.can_driver_go_online(%s)", d)[0][0] for d in D), 'drivers not eligible'
REQ = "select id,status,driver_id from public.request_ride(%s,%s,%s,%s,'P','D',%s,1,null)"
def req(u, key): return (u, REQ, (LAT, LNG, LAT+0.004, LNG+0.004, key))
def trip(u, fn, t): return (u, f"select id,status,driver_id from public.{fn}(%s)", (t,))
def reset(drivers=(), age=0):
    q("set session_replication_role=replica")
    for t in ('sos_reports','trip_ratings','complaints','commuter_strikes','driver_feedback_obligations','trip_messages','trip_events','trips'):
        q(f"delete from public.{t}")
    q("set session_replication_role=origin")
    q("delete from public.driver_availability")
    q("update public.profiles set status='active' where id::text like '00000000-0000-0000-00%%'")
    for d in drivers:
        q("""insert into public.driver_availability (driver_id,toda_zone_id,is_online,latitude,longitude,last_seen_at)
             select id,toda_zone_id,true,%s,%s,now() from public.driver_profiles where id=%s""", LAT, LNG, d)
def mk(r, d, st, extra=''):
    t = str(uuid.uuid4())
    q(f"""insert into public.trips (id,rider_id,driver_id,toda_zone_id,status,ride_type,pickup,dropoff,accept_by,idempotency_key,rider_display_name,driver_display_name {',' + extra.split('=')[0] if extra else ''})
      select %s,%s,%s,z.id,%s,'special',z.terminal_point,z.terminal_point,now()+interval '20 seconds',%s,'r','d' {',' + extra.split('=')[1] if extra else ''} from public.toda_zones z where z.code='CAL-POB-01'""", t, r, d, st, t)
    q("update public.driver_availability set is_online=false where driver_id=%s", d); return t
pool = []
def race(calls, hold=0.03, jitter=0.004):
    """Every call opens its own transaction first, then all fire together; each holds its locks a moment before commit."""
    while len(pool) < len(calls): pool.append(conn())
    b = threading.Barrier(len(calls)); out = [None]*len(calls)
    def run(i):
        c = pool[i]; u, s, a = calls[i]
        try:
            with c.cursor() as k:
                if u: k.execute("select set_config('request.jwt.claim.sub',%s,true),set_config('role','authenticated',true)", (u,))
                else: k.execute("select 1")
                b.wait(); time.sleep(random.random()*jitter); k.execute(s, a); r = k.fetchone() if k.description else None
                time.sleep(random.random()*hold); c.commit(); out[i] = ('ok', r)
        except psycopg2.Error as e:
            c.rollback(); out[i] = (e.pgcode, str(e).split('\n')[0])
    ts = [threading.Thread(target=run, args=(i,)) for i in range(len(calls))]; [t.start() for t in ts]; [t.join() for t in ts]
    return out
fails = []
def check(name, ok, note=''):
    print(('PASS ' if ok else 'FAIL ')+name+(f'  [{note}]' if note else ''), flush=True)
    if not ok: fails.append(name)
def tally(rs): return dict(collections.Counter(r[0] for r in rs))
def main():
    n = 25
    # 1 two drivers, one ride
    bad = 0; tl = collections.Counter()
    for _ in range(n):
        reset(D[:2]); t = mk(R[0], D[0], 'driver_assigned')
        o = race([trip(D[1],'accept_ride',t), trip(D[0],'accept_ride',t), trip(D[1],'accept_ride',t), trip(D[0],'accept_ride',t)])
        s = q("select status,driver_id::text from public.trips where id=%s", t)[0]
        ev = q("select count(*) from public.trip_events where trip_id=%s and event_type='ride.accepted'", t)[0][0]
        bad += s != ('accepted', D[0]) or ev != 1 or o[0][0] != '42501' or o[1][0] != 'ok' or o[3][0] != 'ok'; tl.update(r[0] for r in o)
    check('two drivers accept one ride: only the offered driver gets it, once', bad == 0, f'{n} rounds {dict(tl)}')
    # 2 many riders, few drivers
    bad = 0; tl = collections.Counter(); short = 0
    for _ in range(n):
        reset(D[:5]); o = race([req(r, str(uuid.uuid4())) for r in R[:20]]); tl.update(r[0] for r in o)
        dup = q(f"select count(*) from (select driver_id from public.trips where driver_id is not null and status in {LIVE} group by 1 having count(*)>1) x")[0][0]
        got = q("select count(*) from public.trips where status='driver_assigned'")[0][0]; tot = q("select count(*) from public.trips")[0][0]
        bad += dup > 0 or got > 5 or tot != 20; short += got < 5
    check('20 passengers book at once, 5 drivers: nobody gets two rides, every booking saved', bad == 0 and set(tl) == {'ok'}, f'{n} rounds {dict(tl)}, rounds with an idle driver left: {short}')
    # 3 same passenger pressing twice
    bad = 0; tl = collections.Counter()
    for _ in range(n):
        reset(D[:3]); k = str(uuid.uuid4()); o = race([req(R[0], k)]*4); tl.update(r[0] for r in o)
        bad += q("select count(*) from public.trips")[0][0] != 1 or len({r[1][0] for r in o if r[0]=='ok'}) != 1
    check('one passenger, same press sent 4 times: one ride', bad == 0 and set(tl) == {'ok'}, f'{dict(tl)}')
    bad = 0; tl = collections.Counter(); lost = 0
    for _ in range(n):
        reset(D[:4]); o = race([req(R[0], str(uuid.uuid4())) for _ in range(4)]); tl.update(r[0] for r in o)
        bad += q(f"select count(*) from public.trips where status in {LIVE}")[0][0] != 1
        lost += q("select count(*) from public.driver_availability where not is_online")[0][0] != 1
    check('one passenger on two phones: one ride, no driver taken for the refused one', bad == 0 and lost == 0, f'{dict(tl)}')
    # 4 one driver comes free, 15 waiting searches retry
    bad = 0; tl = collections.Counter()
    for _ in range(n):
        reset(D[:1]); ts = []
        for r in R[:15]: ts.append((r, mk(r, None, 'searching_driver')))
        o = race([trip(r,'retry_dispatch',t) for r, t in ts]); tl.update(r[0] for r in o)
        bad += q("select count(*) from public.trips where status='driver_assigned'")[0][0] > 1
    check('15 waiting passengers, one free driver: one match at most', bad == 0 and set(tl) == {'ok'}, f'{dict(tl)}')
    # 5 accept against cancel, decline, expiry, sweep
    def duel(name, mkcalls, st='driver_assigned', okend=(), n=40, pre=None, drivers=2, allow=('22023','42501')):
        end = collections.Counter(); tl = collections.Counter(); stuck = 0; msgs = set()
        for _ in range(n):
            reset(D[:drivers]); t = mk(R[0], D[0], st)
            if pre: pre(t)
            o = race(mkcalls(t)); tl.update(r[0] for r in o); msgs |= {r[1] for r in o if r[0] not in ('ok',)+allow}
            s = q("select status,driver_id is not null from public.trips where id=%s", t)
            e = s[0][0] if s else 'gone'; end[e] += 1
            a = q("select is_online from public.driver_availability where driver_id=%s", D[0])
            if a and a[0][0] and e in ('accepted','driver_en_route','arrived','in_progress','driver_assigned'): stuck += 1
        unexpected = set(tl) - {'ok', *allow}
        check(name, not unexpected and stuck == 0 and set(end) <= set(okend), f'ends {dict(end)}, answers {dict(tl)}' + (f', driver online on a live ride: {stuck}' if stuck else '') + (f', {sorted(msgs)}' if msgs else ''))
    duel('accept against passenger cancel', lambda t: [trip(D[0],'accept_ride',t), trip(R[0],'cancel_ride',t)], okend=('cancelled_by_rider',))
    duel('accept against decline (two phones)', lambda t: [trip(D[0],'accept_ride',t), trip(D[0],'decline_ride',t)], okend=('accepted','no_driver_available'))
    ex = lambda t: q("update public.trips set accept_by=clock_timestamp()+interval '6 milliseconds' where id=%s", t)
    duel('accept at the 30-second deadline against expiry from both phones', lambda t: [trip(D[0],'accept_ride',t), trip(R[0],'expire_ride',t), trip(D[0],'expire_ride',t)], okend=('accepted','no_driver_available','driver_assigned'), pre=ex)
    old = lambda t: q("update public.trips set requested_at=now()-interval '2 hours', accept_by=clock_timestamp()+interval '6 milliseconds' where id=%s", t)
    duel('accept against the old-search sweep', lambda t: [trip(D[0],'accept_ride',t), (None,'select public.close_stale_searches()',())], okend=('accepted','no_driver_available','driver_assigned'), pre=old)
    duel('start against passenger cancel', lambda t: [trip(D[0],'start_trip',t), trip(R[0],'cancel_ride',t)], st='arrived', okend=('in_progress','cancelled_by_rider'))
    duel('both sides cancel together', lambda t: [(D[0],"select id,status from public.cancel_ride_as_driver(%s,'vehicle_problem')",(t,)), trip(R[0],'cancel_ride',t)], st='accepted', okend=('cancelled_by_driver','cancelled_by_rider'))
    fin = lambda t: q("update public.trips set completion_available_at=now()-interval '1 second' where id=%s", t)
    duel('both sides finish together', lambda t: [trip(D[0],'complete_trip',t), trip(R[0],'complete_trip',t), trip(D[0],'complete_trip',t)], st='in_progress', okend=('completed',), pre=fin)
    hb = "select driver_id from public.set_driver_availability(%s,%s,%s)"
    duel('driver heartbeat against accept', lambda t: [trip(D[0],'accept_ride',t), (D[0],hb,(True,LAT,LNG)), (D[0],"select driver_id from public.publish_driver_location(%s,%s,%s,5)",(t,LAT,LNG))], okend=('accepted',))
    duel('accept against the same passenger booking again', lambda t: [trip(D[0],'accept_ride',t), req(R[0], str(uuid.uuid4()))], okend=('accepted',), allow=('22023','42501','23505'), n=60)
    sus = lambda u: (A[0],"select public.admin_set_profile_status(%s,'suspended','race')",(u,))
    duel('accept against an admin suspending the driver', lambda t: [trip(D[0],'accept_ride',t), sus(D[0])], okend=('cancelled_by_driver','no_driver_available'))
    duel('start against an admin suspending the driver', lambda t: [trip(D[0],'start_trip',t), sus(D[0])], st='arrived', okend=('cancelled_by_driver','in_progress'))
    duel('accept against an admin suspending the passenger', lambda t: [trip(D[0],'accept_ride',t), sus(R[0])], okend=('accepted','driver_assigned'))
    # 6 dispatch against driver leaving / suspended
    def disp(name, other, n=40):
        tl = collections.Counter(); left = 0; msgs = set(); dbl = 0
        for _ in range(n):
            reset(D[:1]); o = race([req(R[0], str(uuid.uuid4())), other]); tl.update(r[0] for r in o); msgs |= {r[1] for r in o if r[0] not in ('ok','22023','42501')}
            left += q("select count(*) from public.trips t where status='driver_assigned' and not public.can_driver_go_online(t.driver_id)")[0][0]
            dbl += q(f"select count(*) from public.driver_availability a join public.trips t on t.driver_id=a.driver_id where a.is_online and t.status in {LIVE}")[0][0]
        check(name, not (set(tl)-{'ok','22023','42501'}) and dbl == 0, f'{dict(tl)}, offers left with a suspended driver: {left}, online while on an offer: {dbl}' + (f', {sorted(msgs)}' if msgs else ''))
    disp('booking against the driver going offline', (D[0],hb,(False,None,None)))
    disp('booking against a driver heartbeat', (D[0],hb,(True,LAT,LNG)))
    disp('booking against an admin suspending that driver', sus(D[0]))
    # 7 ratings, SOS
    reset(); tl = collections.Counter(); bad = 0
    for _ in range(n):
        reset(D[:1]); t = mk(R[0], D[0], 'in_progress'); q("update public.trips set status='completed',completed_at=now() where id=%s", t)
        o = race([(R[0],"select id from public.submit_trip_rating(%s,5,null)",(t,))]*3); tl.update(r[0] for r in o)
        bad += q("select count(*) from public.trip_ratings where trip_id=%s", t)[0][0] != 1
    check('rating sent 3 times: one rating', bad == 0 and not set(tl)-{'ok','22023'}, f'{dict(tl)}')
    for nm, keys, want in (('SOS sent 4 times by one press', ['same']*4, 1), ('after-trip SOS from two phones', ['k1','k2','k3'], 1)):
        tl = collections.Counter(); bad = 0
        for j in range(n):
            reset(D[:1]); t = mk(R[0], D[0], 'in_progress'); q("update public.trips set status='completed',completed_at=now() where id=%s", t)
            o = race([(R[0],"select id from public.create_sos_report(%s,'x',null,null,null,%s)",(t,k+t)) for k in keys]); tl.update(r[0] for r in o)
            bad += q("select count(*) from public.sos_reports where trip_id=%s", t)[0][0] != want
        check(nm+': one report', bad == 0 and not set(tl)-{'ok','22023'}, f'{dict(tl)}')
    tl = collections.Counter(); bad = 0
    for j in range(n):
        reset(D[:1]); t = mk(R[0], D[0], 'in_progress'); fin(t)
        o = race([(R[0],"select id from public.create_sos_report(%s,'x',null,null,null,%s)",(t,'r'+t)), (D[0],"select id from public.create_sos_report(%s,'x',null,null,null,%s)",(t,'d'+t)), trip(D[0],'complete_trip',t)]); tl.update(r[0] for r in o)
        bad += q("select count(*) from public.sos_reports where trip_id=%s", t)[0][0] != 2
    check('SOS from both people while the ride finishes: both saved', bad == 0 and set(tl) == {'ok'}, f'{dict(tl)}')
    print('\nFAILED:', fails or 'none')
if __name__ == '__main__': main()
