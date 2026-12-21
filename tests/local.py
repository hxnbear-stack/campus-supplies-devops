import os, sys, subprocess, tempfile, urllib.request, urllib.error, json
from contextlib import ExitStack
from pathlib import Path

def launch(role, port='0'):
    proc = subprocess.Popen([sys.executable,'app/server.py'],env=dict(os.environ, PORT=port, ROLE=role,BIND='127.0.0.1'),
        stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True)
    def stop():
        proc.terminate()
        proc.wait()
    stack.callback(stop)
    url = 'http://127.0.0.1:'+str(int(proc.stdout.readline()))
    os.environ[role.upper()+'_URL'] = url
    return url,stop

def get(path, method='GET'):
    with urllib.request.urlopen(urllib.request.Request(web+path,method=method),timeout=8) as r:
        return r.read()

with tempfile.TemporaryDirectory(dir='.') as tmp, ExitStack() as stack:
    os.environ['DATABASE']=str(Path(tmp).absolute()/'lab.db')
    db,stop=launch('db')
    launch('catalog')
    launch('orders')
    web,_=launch('web')
    assert b'Campus supplies' in get('/')
    assert json.loads(get('/item'))['price']==150
    assert json.loads(get('/orders'))==[]
    assert json.loads(get('/orders','POST'))=={'id':1}
    assert b'lab_requests_total 4' in get('/metrics')
    print('PASS page, catalog, empty history, reservation, metrics',flush=True)
    stop()
    try:
        get('/ready')
        raise AssertionError('unexpected readiness')
    except urllib.error.HTTPError as exc:
        assert exc.code==503
    launch('db',db.split(':')[-1])
    assert json.loads(get('/orders'))==[dict(id=1,name='Notebook')]
    print('PASS database outage 503 and persistence after process restart',flush=True)
    if len(sys.argv)>1:
        subprocess.run([sys.executable,'ops/load.py',web,*sys.argv[1:]],check=True)
    if os.getenv('PREVIEW'):
        import time
        print(web,flush=True)
        time.sleep(240)
