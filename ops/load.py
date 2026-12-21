import concurrent.futures as cf
import statistics
import math
import sys
import time
import urllib.request

def run(url, workers, seconds):
    start = time.monotonic()
    def worker(_):
        samples = []
        while time.monotonic()-start < seconds:
            before = time.monotonic()
            try:
                with urllib.request.urlopen(url+'/item', timeout=5) as r:
                    assert b'Notebook' in r.read()
                samples.append((time.monotonic()-before)*1000)
            except (OSError, AssertionError):
                samples.append(None)
        return samples
    with cf.ThreadPoolExecutor(workers) as pool:
        all_times = sum(pool.map(worker, range(workers)), [])
    elapsed = time.monotonic()-start
    good = sorted(x for x in all_times if x is not None)
    errors = len(all_times)-len(good)
    print(f'{time.time():.0f},{workers},{elapsed:.2f},{len(good)},{errors},{len(good)/elapsed:.2f},'
          f'{statistics.mean(good or [math.nan]):.2f},{(good or [math.nan])[math.ceil(len(good)*.95)-1]:.2f}', flush=True)
    return errors

if __name__ == '__main__':
    print('end_epoch,clients,seconds,ok,errors,ok_per_s,mean_ms,p95_ms',flush=True)
    failures = sum(run(sys.argv[1], int(n), float(sys.argv[2])) for n in sys.argv[3:])
    sys.exit(bool(failures))
