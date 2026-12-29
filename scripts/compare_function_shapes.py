#!/usr/bin/env python3
"""Compares the signatures and result types of the functions a build calls
between two local databases (e.g. main's schema and this branch's). Usage: build
both with scripts/run_db_tests.sh <dbname>, generate the contract files with
contract_rpcs.py into /tmp/c_aded618.sql and /tmp/c_d6128ac.sql, then run this."""
import re,subprocess
names=sorted(set(re.findall(r"p.proname = '([a-z_0-9]+)'", open('/tmp/c_aded618.sql').read())))
n4063=set(re.findall(r"p.proname = '([a-z_0-9]+)'", open('/tmp/c_d6128ac.sql').read()))
arr=",".join("'%s'"%x for x in names)
q=("select proname||'|'||pg_get_function_identity_arguments(p.oid)||'|'||pg_get_function_result(p.oid) "
   "from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and proname = any(array["+arr+"]) order by 1")
def run(db):
    r=subprocess.run(['psql','-d',db,'-Atc',q],capture_output=True,text=True)
    d={}
    for l in r.stdout.strip().split('\n'):
        if l:
            n,a,res=l.split('|',2); d.setdefault(n,set()).add((a,res))
    return d,r.stderr
m,e1=run('arangcada_main'); b,e2=run('arangcada_test')
print(e1[:200],e2[:200])
changed=0
for n in names:
    if n in m and m[n]!=b.get(n):
        changed+=1
        print(('4063+4065 ' if n in n4063 else '4065 ')+n,'\n  main:',sorted(m[n]),'\n  new :',sorted(b.get(n,[])))
print('checked',len(names),'functions;',len([n for n in names if n in m]),'exist on main;',changed,'changed')
