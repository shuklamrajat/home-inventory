"""What iOS has stored to show later for one app, one line each:
<UTC time> <id> | <title> | <words>, soonest first. Reads the notification
store of a simulator, which is a keyed archive inside a property list; the
whole of it goes beside the output as .raw.json so an odd one can be read."""
import datetime as dt
import json
import pathlib
import plistlib
import sys
from zoneinfo import ZoneInfo


def plain(node, objects, depth=0):
    """Follows a keyed archive's references into ordinary values."""
    if depth > 40:
        return '...'
    if isinstance(node, plistlib.UID):
        return plain(objects[node.data], objects, depth + 1)
    if isinstance(node, dict) and set(node) == {'CF$UID'}:  # plutil's way of writing a reference in XML
        return plain(objects[node['CF$UID']], objects, depth + 1)
    if isinstance(node, dict):
        if 'NS.keys' in node and 'NS.objects' in node:
            keys = [plain(k, objects, depth + 1) for k in node['NS.keys']]
            return {str(k): plain(v, objects, depth + 1) for k, v in zip(keys, node['NS.objects'])}
        if 'NS.objects' in node:
            return [plain(v, objects, depth + 1) for v in node['NS.objects']]
        if 'NS.time' in node:
            return dt.datetime(2001, 1, 1, tzinfo=dt.timezone.utc) + dt.timedelta(seconds=node['NS.time'])
        if 'NS.string' in node:
            return node['NS.string']
        return {k: plain(v, objects, depth + 1) for k, v in node.items() if k != '$class'}
    if isinstance(node, list):
        return [plain(v, objects, depth + 1) for v in node]
    return None if node == '$null' else node


def open_up(value):
    if isinstance(value, bytes):
        try:
            value = plistlib.loads(value)
        except Exception:
            return value.hex()[:80]
    if isinstance(value, dict) and '$objects' in value:
        return {k: open_up(plain(v, value['$objects'])) for k, v in value['$top'].items()}
    if isinstance(value, dict):
        return {k: open_up(v) for k, v in value.items()}
    if isinstance(value, list):
        return [open_up(v) for v in value]
    return value


def find(node, out):
    if isinstance(node, dict):
        if any('Title' in k for k in node) and any('Trigger' in k for k in node):
            out.append(node)
            return
        for v in node.values():
            find(v, out)
    elif isinstance(node, list):
        for v in node:
            find(v, out)


def part(node, *names):
    """The first value under a key ending in one of [names], at any depth."""
    if isinstance(node, dict):
        for k, v in node.items():
            if any(k.lower().endswith(n.lower()) for n in names) and v is not None and not isinstance(v, (dict, list)):
                return v
        for v in node.values():
            got = part(v, *names)
            if got is not None:
                return got
    return None


def when(n):
    trigger = {k: v for k, v in n.items() if 'Trigger' in k}
    parts = trigger.get('TriggerDateComponents')
    if isinstance(parts, dict) and isinstance(parts.get('NS.year'), int):
        zone = parts.get('NS.timezone') or {}
        t = dt.datetime(*(parts.get(f'NS.{k}', 0) for k in ('year', 'month', 'day', 'hour', 'minute')))
        # No zone of its own: a clock time, wherever the phone is.
        return (t.replace(tzinfo=ZoneInfo(zone['NS.name'])) if zone else t.astimezone()).astimezone(dt.timezone.utc)
    for k, v in trigger.items():
        if isinstance(v, dt.datetime):
            return v if v.tzinfo else v.replace(tzinfo=dt.timezone.utc)
    return None


text = pathlib.Path(sys.argv[1]).read_text()
raw, found = {}, []
for piece in text.split('# ')[1:]:
    name, _, body = piece.partition('\n')
    if not body.strip():
        continue
    try:
        raw[name] = open_up(plistlib.loads(body.encode()))
    except Exception as e:  # kept, so the run shows what it couldn't read
        raw[name] = f'unreadable: {e}'
# iOS keeps every app's reminders side by side and lists whose folder is whose.
# Another app's leftovers on the same simulator are not this app's.
folders = next((v.get('root') for k, v in raw.items() if k.endswith('/Library.plist') and isinstance(v, dict)), None) or {}
if folders and len(sys.argv) > 2:
    mine = folders.get(sys.argv[2])
    raw = {k: v for k, v in raw.items() if mine and f'/{mine}/' in k}
for name, value in raw.items():
    if 'Pending' in name:
        find(value, found)
pathlib.Path(sys.argv[1]).with_suffix('.raw.json').write_text(json.dumps(raw, default=str, indent=1))
lines = []
for n in found:
    t = when(n)
    lines.append(f"{t:%Y-%m-%dT%H:%MZ} {n.get('AppNotificationIdentifier')} | {n.get('AppNotificationTitle')} | {n.get('AppNotificationMessage')}" if t else f'unknown-time {json.dumps(n, default=str)[:300]}')
if lines:
    print("\n".join(sorted(lines)))
