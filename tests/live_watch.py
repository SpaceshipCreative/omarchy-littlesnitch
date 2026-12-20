"""Optional read-only smoke check. Print counts only. Requires a local daemon."""
import json
from pathlib import Path
import signal
import subprocess
import sys

mode = 'behavior' if '--behavior' in sys.argv else 'watch'
signal.alarm(40)
with subprocess.Popen([Path(__file__).resolve().parents[1] / 'snitch-bridge'],
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as child:
    try:
        assert json.loads(child.stdout.readline())['status'] == 'online'
        print(json.dumps(dict(channel=1, kind="subscribe", mode=mode)), file=child.stdin, flush=True)
        samples = 0
        for line in child.stdout:
            frame = json.loads(line)
            if frame['channel'] != 1:
                continue
            assert frame['status'] == 'online'
            peers = frame['peers']
            assert len(peers) <= 128
            print('Observed', len(peers), 'destinations, learned', frame['learned'], flush=True)
            samples += 1
            if samples == 6:
                break
        assert samples == 6
    finally:
        child.terminate()
