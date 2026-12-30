#!/usr/bin/env python3
import re, sys
from datetime import datetime

log_path = sys.argv[1]
lines = open(log_path, encoding='utf-8', errors='replace').read().splitlines()
pat = re.compile(r'^(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+)\s+(\d+)\s+(\d+)\s+[A-Z]\s')
records = []
for line in lines:
    m = pat.match(line)
    if not m:
        continue
    t = datetime.strptime('2026-' + m.group(1), '%Y-%m-%d %H:%M:%S.%f')
    records.append((t, int(m.group(2)), line))

boot_i = None
for i, (t, pid, line) in enumerate(records):
    if 'feed.bootstrap.start' in line:
        boot_i = i
if boot_i is None:
    print('NO_BOOTSTRAP')
    sys.exit(2)
boot_t, boot_pid, _ = records[boot_i]
run = [(t, line) for t, pid, line in records[boot_i:] if pid == boot_pid]
boot = next((line for _, line in run if 'feed.bootstrap.restored' in line), '')
first_entry = ''
m = re.search(r'first=([^\s]+)', boot)
if m:
    first_entry = m.group(1)

def msg(line):
    if 'flutter settings log message: ' in line:
        return line.split('flutter settings log message: ', 1)[1]
    if 'Flutter: ' in line:
        return line.split('Flutter: ', 1)[1]
    return line

pages = []
# initial active page
first_active = next((line for _, line in run if 'reel.load_start' in line and 'active=true' in line), '')
if first_active:
    first_id = re.search(r'reel=(\S+)', msg(first_active))
    pages.append({'entry': first_id.group(1) if first_id else first_entry, 't': boot_t, 'latency': None, 'log_start': True})
last_switch = None
switches = []
for t, line in run:
    text = msg(line)
    m = re.search(r'feed\.page from=(\d+) to=(\d+) entry=(\S+)', text)
    if m:
        switches.append((t, m.group(3)))
        continue
    m = re.search(r'reel\.first_frame_event reel=(\S+) active=true', text)
    if m and switches:
        sw_t, sw_entry = switches[-1]
        if pages and pages[-1]['entry'] == sw_entry and pages[-1]['latency'] is None:
            pages[-1]['t'] = sw_t
            pages[-1]['latency'] = (t - sw_t).total_seconds() * 1000
# rebuild page list from switches, then assign first frames
pages = []
if first_entry:
    pages.append({'entry': first_entry, 't': boot_t, 'latency': None, 'start': True})
for sw_t, entry in switches:
    pages.append({'entry': entry, 't': sw_t, 'latency': None})
first_events = []
for t, line in run:
    m = re.search(r'reel\.first_frame_event reel=(\S+) active=(true|false)', msg(line))
    if not m:
        continue
    first_events.append((t, m.group(1), m.group(2) == 'true'))
for p in pages:
    # A texture page that rendered its first frame while preloaded already has
    # the frame ready when it becomes active; the native side only emits the
    # first-frame event once.
    pre = [
        t
        for t, entry, active in first_events
        if entry == p['entry'] and not active and t <= p['t']
    ]
    if pre:
        p['latency'] = 0.0
        p['prerendered'] = True
        continue
    for t, entry, active in first_events:
        if entry == p['entry'] and active and p['latency'] is None and p['t'] <= t:
            p['latency'] = (t - p['t']).total_seconds() * 1000
            break
# initial page first frame after last bootstrap may be preloaded entry; use first event for that entry
if pages:
    p = pages[0]
    for t, line in run:
        m = re.search(r'reel\.first_frame_event reel=(\S+) active=true', msg(line))
        if m and m.group(1) == p['entry']:
            p['latency'] = (t - boot_t).total_seconds() * 1000
            break

ok = sum(1 for p in pages if p['latency'] is not None and p['latency'] <= 1000)
fail = [p for p in pages if p['latency'] is None or p['latency'] > 1000]
pre = sum(1 for p in pages if p.get('prerendered'))
print(f'boot_entry={first_entry} pages={len(pages)} ok={ok} fail={len(fail)} pre={pre}')
for i, p in enumerate(pages):
    lat = '--' if p['latency'] is None else f"{p['latency']:.0f}ms"
    print(f"  {i}: {lat:>7} {p['entry']}")
text = '\n'.join(line for _, line in run)
print('watchdog=', len(re.findall(r'reel\.frame_watchdog', text)),
      'recover=', len(re.findall(r'reel\.recover_error', text)),
      'events_error=', len(re.findall(r'Events\.ERROR', text)),
      'engine_errors=', len(re.findall(r'\[ERROR', text)),
      '40601000=', len(re.findall(r'40601000', text)))
