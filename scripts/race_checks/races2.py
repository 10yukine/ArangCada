"""Second set: account deletion, admins, documents, phones, and a mixed load. usage: python3 -I races2.py <dbname>"""
import sys, os, random, time, uuid, collections, threading, importlib.util
spec = importlib.util.spec_from_file_location('races', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'races.py'))
g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
q, race, reset, mk, trip, req, tally, check, R, D, A, LIVE, LAT, LNG = (getattr(g, x) for x in 'q race reset mk trip req tally check R D A LIVE LAT LNG'.split())
C = collections.Counter
def dele(u): return (None, "select public.delete_account(%s)", (u,))
def bad_msgs(o, ok): return {f'{r[0]}: {r[1]}' for r in o if r[0] not in ok}
# expiry at the deadline, with a deadline that really falls inside the race
end = C(); tl = C(); late = 0
for _ in range(60):
    reset(D[:1]); t = mk(R[0], D[0], 'driver_assigned')
    calls = [trip(D[0],'accept_ride',t), trip(R[0],'expire_ride',t), trip(D[0],'expire_ride',t), (None,'select 1',())]
    q("update public.trips set accept_by=clock_timestamp()+make_interval(secs=>%s) where id=%s", random.uniform(0.0005,0.004), t)
    o = race(calls, hold=0.01, jitter=0.008); tl.update(r[0] for r in o); s = q("select status from public.trips where id=%s", t)[0][0]; end[s] += 1
    late += (o[0][0]=='ok') != (s=='accepted')
check('accept right at the deadline: phone answer matches the saved ride', late == 0 and not set(tl)-{'ok','22023','42501'}, f'ends {dict(end)}')
# delete account
NEW = [g.uid('b1', i) for i in range(1, 200)]; made = 0
def newuser(role):
    global made; u = NEW[made]; made += 1
    if q("select 1 from public.profiles where id=%s", u): return newuser(role)
    q("insert into auth.users (id,email,raw_user_meta_data) values (%s,%s,jsonb_build_object('display_name','Tmp','mobile_number',%s))", u, f'tmp-{u[-6:]}@example.test', f'+6399{made:08d}')
    q("update public.profiles set phone_verified_at=now(), role=%s where id=%s", role, u)
    if role == 'driver':
        q("insert into public.driver_profiles (id,toda_zone_id,promoted_by,verification_status) select %s,id,%s,'approved' from public.toda_zones where code='CAL-POB-01'", u, A[0])
        q("insert into public.driver_documents (driver_id,document_type,storage_path,status,expires_on) select %s,t,%s||'/'||t||'-1.jpg','approved',current_date+300 from unnest(public.driver_required_document_types()) t", u, u)
    return u
tl = C(); ms = C(); orphan = 0
for _ in range(25):
    u = newuser('driver'); reset([u]); o = race([req(R[0], str(uuid.uuid4())), dele(u)]); tl.update((i, r[0]) for i, r in enumerate(o)); ms.update(bad_msgs(o, ('ok','55000')))
    orphan += q("select count(*) from public.trips where status='driver_assigned' and driver_id is null")[0][0]
check('booking against that driver deleting their account', orphan == 0 and all(k[1] in ('ok','55000') for k in tl), f'(0=booking,1=delete) {dict(tl)}, ride left with no driver: {orphan}, {dict(ms)}')
tl = C(); ms = C(); orphan = 0
for _ in range(25):
    u = newuser('commuter'); reset(D[:1]); o = race([req(u, str(uuid.uuid4())), dele(u)]); tl.update((i, r[0]) for i, r in enumerate(o)); ms.update(bad_msgs(o, ('ok','55000','42501')))
    orphan += q(f"select count(*) from public.trips where status in {LIVE} and rider_id is null")[0][0]
check('passenger books and deletes the account together', orphan == 0 and all(k[1] in ('ok','55000','42501') for k in tl), f'{dict(tl)}, live ride with no passenger: {orphan}, {dict(ms)}')
# two admins, stale screens
reset(D[:1]); t = mk(R[0], D[0], 'in_progress'); q("select set_config('request.jwt.claim.sub',%s,false)", R[0])
sid = q("select id from public.create_sos_report(%s,'x',null,null,null,%s)", t, 'adm'+t)[0][0]
seen = q("select updated_at::text from public.sos_reports where id=%s", sid)[0][0]
U="select id from public.update_sos_status(%s,%s,%s,%s::timestamptz)"
o1=race([(A[0],U,(sid,'escalated','Police called, unit on the way',seen))]); o2=race([(A[1],U,(sid,'acknowledged',None,seen))]); print('INFO', o1, o2)
s = q("select status,admin_note from public.sos_reports where id=%s", sid)[0]
check('a second admin on an old screen cannot undo an escalated SOS or wipe its note', s == ('escalated','Police called, unit on the way'), f'now {s}')
tl=C(); bad=0
for i in range(40):
    reset(D[:1]); t=mk(R[0],D[0],'in_progress'); q("select set_config('request.jwt.claim.sub',%s,false)", R[0])
    x=q("select id from public.create_sos_report(%s,'x',null,null,null,%s)",t,'two'+t)[0][0]; seen=q("select updated_at::text from public.sos_reports where id=%s",x)[0][0]
    o=race([(A[0],U,(x,'escalated','first',seen)),(A[1],U,(x,'acknowledged','second',seen))]); tl.update(r[0] for r in o)
    f=q("select status,admin_note from public.sos_reports where id=%s",x)[0]
    win=[w for w,r in zip([('escalated','first'),('acknowledged','second')],o) if r[0]=='ok']; bad += win!=[f]
check('two admins press at the same moment: one wins, the other is refused', bad==0, f'{dict(tl)}, wrong {bad}')
# document swapped while an admin approves
d = D[3]; doc, path = q("select id,storage_path from public.driver_documents where driver_id=%s and document_type='drivers_license'", d)[0]
q("update public.driver_documents set status='pending', storage_path=%s||'/drivers_license-seen.jpg' where id=%s", d, doc)
q("update public.driver_documents set status='pending', storage_path=%s||'/drivers_license-unseen.jpg' where id=%s", d, doc)
o = race([(A[0],"select status,storage_path from public.admin_review_driver_document(%s,true,null)",(doc,))])
print('INFO single-document approval names no file, so it approved', o[0])
q("update public.driver_documents set status='approved', storage_path=%s, expires_on=current_date+300 where id=%s", path, doc)
# same number verified on two accounts
tl = C(); bad = 0
for i in range(15):
    a, b = newuser('commuter'), newuser('commuter'); q("update public.profiles set phone_verified_at=null where id in (%s,%s)", a, b)
    ph = f'6391777{i:05d}'
    o = race([(None,"update auth.users set phone=%s, phone_confirmed_at=now() where id=%s returning id",(ph if k==0 else '+'+ph,u)) for k, u in enumerate((a,b))]); tl.update(r[0] for r in o)
    bad += q("select count(*) from public.profiles where id in (%s,%s) and phone_verified_at is not null", a, b)[0][0] > 1
check('two accounts verify one number together: only one gets it', bad == 0 and set(tl) <= {'ok','23505'}, f'{dict(tl)}')
# mixed load
reset(D); stop = time.time()+30; tl = C(); ms = C(); lock = threading.Lock(); viol = C()
def worker(k):
    c = g.conn(); rnd = random.Random(k); cur = c.cursor()
    while time.time() < stop:
        try:
            cur.execute("select id,rider_id,driver_id,status from public.trips where status in "+LIVE+" order by random() limit 1"); w = cur.fetchone(); c.rollback()
            z = rnd.random()
            if w is None or z < .25: call = req(rnd.choice(R), str(uuid.uuid4()))
            elif z < .40: call = trip(w[2] or D[0], 'accept_ride', w[0])
            elif z < .46: call = trip(w[1], 'cancel_ride', w[0])
            elif z < .52: call = trip(w[2] or D[0], 'decline_ride', w[0])
            elif z < .60: call = trip(w[1], 'retry_dispatch', w[0])
            elif z < .72: call = (w[2] or D[0], "select driver_id from public.publish_driver_location(%s,%s,%s,5)", (w[0], LAT, LNG))
            elif z < .78: call = trip(w[2] or D[0], 'mark_arrived', w[0])
            elif z < .84: call = trip(w[2] or D[0], 'start_trip', w[0])
            elif z < .88: call = trip(w[2] or D[0], 'complete_trip', w[0])
            elif z < .98: call = (rnd.choice(D), "select driver_id from public.set_driver_availability(true,%s,%s)", (LAT, LNG))
            elif z < .99: call = (None, "select public.close_stale_searches()", ())
            else: call = (None, "select public.apply_account_schedule()", ())
            if call[0]: cur.execute("select set_config('request.jwt.claim.sub',%s,true),set_config('role','authenticated',true)", (call[0],))
            cur.execute(call[1], call[2]); time.sleep(rnd.random()*.004); c.commit(); r = ('ok', None)
        except g.psycopg2.Error as e:
            c.rollback(); r = (e.pgcode, str(e).split('\n')[0])
        with lock:
            tl[r[0]] += 1
            if r[0] not in ('ok','22023','42501'): ms[f'{r[0]} {call[1][:60]} {r[1][:90]}'] += 1
    c.close()
ts = [threading.Thread(target=worker, args=(k,)) for k in range(24)]; [x.start() for x in ts]
while time.time() < stop:
    time.sleep(.5)
    viol['two rides'] += q(f"select count(*) from (select driver_id from public.trips where driver_id is not null and status in {LIVE} group by 1 having count(*)>1) x")[0][0]
    viol['online on a ride'] += q(f"select count(*) from public.driver_availability a join public.trips t on t.driver_id=a.driver_id where a.is_online and t.status in {LIVE}")[0][0]
[x.join() for x in ts]
ev = q("select count(*) from (select trip_id,event_type from public.trip_events where event_type in ('ride.accepted','ride.completed','ride.started','ride.cancelled_by_rider') group by 1,2 having count(*)>1) x")[0][0]
check('30 seconds of mixed traffic, 40 passengers, 12 drivers, 24 connections', not +viol and ev == 0 and not set(tl)-{'ok','22023','42501','23505'}, f'{sum(tl.values())} calls {dict(tl)}, broken states {dict(+viol)}, repeated events {ev}, {dict(ms)}')
print('statuses', q("select status,count(*) from public.trips group by 1 order by 2 desc"))
print('\nFAILED:', g.fails or 'none')
