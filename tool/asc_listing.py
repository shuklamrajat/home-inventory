#!/usr/bin/env python3
"""Fill an app's App Store page through the App Store Connect API.

  asc_listing.py BUNDLE_ID STORE_DIR BUILD_NUMBER

From STORE_DIR/app-store.md (checked by tool/check_listings.py) it sets, on
the version that is still being prepared:
  - the version string to the app's own (pubspec version, e.g. 0.1.0), so it
    matches the uploaded build, and the copyright line
  - English (U.S.) description, keywords, promotional text and support URL
  - subtitle and privacy policy URL, and the primary and secondary category
  - the iPhone 6.9" and iPad 13" screenshots from
    STORE_DIR/app-store-screenshots/{iphone,ipad}/NN.png, replacing any there
  - the build with BUILD_NUMBER as the version's build
It never submits anything for review, and it touches nothing outside this
one app. Age rating, App Privacy, price and the review contact are set in
App Store Connect itself (the API either lacks them or they are one-off).

Needs KEY_PATH, KEY_ID, ISSUER_ID and VERSION in the environment.
"""
import hashlib
import os
import re
import sys
import time

import requests

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asc_signing import call  # noqa: E402

CATEGORIES = {'Business': 'BUSINESS', 'Finance': 'FINANCE', 'Utilities': 'UTILITIES',
              'Lifestyle': 'LIFESTYLE', 'Productivity': 'PRODUCTIVITY'}
SHOT_TYPES = {'iphone': ('APP_IPHONE_67', (1320, 2868)), 'ipad': ('APP_IPAD_PRO_3GEN_129', (2064, 2752))}


def read_listing(store_dir):
    s = open(os.path.join(store_dir, 'app-store.md')).read()
    fields = {}
    for m in re.finditer(r'^\| ([^|]+?)(?: \(\d+\))? \| (.*?) \|', s, re.M):
        fields[m.group(1).strip()] = m.group(2).strip()
    desc = re.search(r'## Description\s*```text\n(.*?)\n```', s, re.S).group(1).strip()
    want = ['Subtitle', 'Promotional text', 'Keywords', 'Primary category', 'Secondary category',
            'Privacy policy URL', 'Support URL', 'Copyright']
    missing = [k for k in want if not fields.get(k, '').strip()]
    if missing:
        raise SystemExit(f'app-store.md is missing {missing}')
    if not fields['Support URL'].startswith('https://'):
        raise SystemExit('Support URL must be a web address')
    return fields, desc


def apple_text(text):
    """The Play description minus emoji, which Apple refuses in descriptions."""
    out = re.sub('[\U0001F000-\U0001FAFF\u2600-\u27BF\u2B00-\u2BFF\uFE0F\u200D\u2049\u203C\u2139\u2194-\u21AA\u231A-\u23FF]', '', text)
    return '\n'.join(ln.strip() if ln.strip() else '' for ln in out.split('\n'))


def png_size(path):
    with open(path, 'rb') as f:
        head = f.read(24)
    return int.from_bytes(head[16:20], 'big'), int.from_bytes(head[20:24], 'big')


def upload_shots(loc_id, kind, files):
    display, size = SHOT_TYPES[kind]
    sets = call('GET', f'/appStoreVersionLocalizations/{loc_id}/appScreenshotSets')['data']
    st = next((x for x in sets if x['attributes']['screenshotDisplayType'] == display), None)
    if st is None:
        st = call('POST', '/appScreenshotSets', {'data': {
            'type': 'appScreenshotSets', 'attributes': {'screenshotDisplayType': display},
            'relationships': {'appStoreVersionLocalization': {'data': {'type': 'appStoreVersionLocalizations', 'id': loc_id}}}}})['data']
    for old in call('GET', f"/appScreenshotSets/{st['id']}/appScreenshots")['data']:
        call('DELETE', f"/appScreenshots/{old['id']}")
    ids = []
    for path in files:
        if png_size(path) != size:
            raise SystemExit(f'{path} is {png_size(path)}, {display} needs {size}')
        data = open(path, 'rb').read()
        shot = call('POST', '/appScreenshots', {'data': {
            'type': 'appScreenshots', 'attributes': {'fileName': os.path.basename(path).replace('.png', f'-{kind}.png'), 'fileSize': len(data)},
            'relationships': {'appScreenshotSet': {'data': {'type': 'appScreenshotSets', 'id': st['id']}}}}})['data']
        for op in shot['attributes']['uploadOperations']:
            part = data[op['offset']:op['offset'] + op['length']]
            r = requests.request(op['method'], op['url'], data=part,
                                 headers={h['name']: h['value'] for h in op['requestHeaders']}, timeout=120)
            if r.status_code >= 300:
                raise SystemExit(f'screenshot part upload failed: {r.status_code}')
        call('PATCH', f"/appScreenshots/{shot['id']}", {'data': {
            'type': 'appScreenshots', 'id': shot['id'],
            'attributes': {'uploaded': True, 'sourceFileChecksum': hashlib.md5(data).hexdigest()}}})
        ids.append(shot['id'])
    # Wait until Apple has processed every picture, so a broken one shows here.
    for _ in range(60):
        states = [call('GET', f'/appScreenshots/{i}')['data']['attributes']['assetDeliveryState']['state'] for i in ids]
        if all(s == 'COMPLETE' for s in states):
            break
        if any(s == 'FAILED' for s in states):
            raise SystemExit(f'Apple could not process a {kind} screenshot: {states}')
        time.sleep(5)
    else:
        raise SystemExit(f'{kind} screenshots still processing after 5 minutes: {states}')
    call('PATCH', f"/appScreenshotSets/{st['id']}/relationships/appScreenshots",
         {'data': [{'type': 'appScreenshots', 'id': i} for i in ids]})
    print(f'{display}: {len(ids)} screenshots processed')


def main(bundle, store_dir, build_number):
    version = os.environ['VERSION']
    fields, desc = read_listing(store_dir)
    app = call('GET', f'/apps?filter[bundleId]={bundle}')['data']
    app = next(a for a in app if a['attributes']['bundleId'] == bundle)
    aid = app['id']
    print('App:', app['attributes']['name'])

    vers = call('GET', f'/apps/{aid}/appStoreVersions?filter[platform]=IOS')['data']
    editable = [v for v in vers if v['attributes']['appStoreState'] in ('PREPARE_FOR_SUBMISSION', 'DEVELOPER_REJECTED', 'REJECTED', 'METADATA_REJECTED')]
    if len(editable) != 1:
        raise SystemExit(f'expected one version being prepared, found {[(v["attributes"]["versionString"], v["attributes"]["appStoreState"]) for v in vers]}')
    v = editable[0]
    call('PATCH', f"/appStoreVersions/{v['id']}", {'data': {'type': 'appStoreVersions', 'id': v['id'], 'attributes': {
        'versionString': version, 'copyright': fields['Copyright']}}})
    print(f"Version {v['attributes']['versionString']} -> {version}")

    locs = call('GET', f"/appStoreVersions/{v['id']}/appStoreVersionLocalizations")['data']
    loc = next(x for x in locs if x['attributes']['locale'] == 'en-US')
    call('PATCH', f"/appStoreVersionLocalizations/{loc['id']}", {'data': {'type': 'appStoreVersionLocalizations', 'id': loc['id'], 'attributes': {
        'description': apple_text(desc), 'keywords': fields['Keywords'], 'promotionalText': fields['Promotional text'],
        'supportUrl': fields['Support URL']}}})
    print('Description, keywords, promotional text and support URL set')

    infos = call('GET', f'/apps/{aid}/appInfos')['data']
    info = next(i for i in infos if i['attributes'].get('appStoreState', i['attributes'].get('state')) not in ('READY_FOR_SALE', 'READY_FOR_DISTRIBUTION'))
    call('PATCH', f"/appInfos/{info['id']}", {'data': {'type': 'appInfos', 'id': info['id'], 'relationships': {
        'primaryCategory': {'data': {'type': 'appCategories', 'id': CATEGORIES[fields['Primary category']]}},
        'secondaryCategory': {'data': {'type': 'appCategories', 'id': CATEGORIES[fields['Secondary category']]}}}}})
    ilocs = call('GET', f"/appInfos/{info['id']}/appInfoLocalizations")['data']
    iloc = next(x for x in ilocs if x['attributes']['locale'] == 'en-US')
    call('PATCH', f"/appInfoLocalizations/{iloc['id']}", {'data': {'type': 'appInfoLocalizations', 'id': iloc['id'], 'attributes': {
        'subtitle': fields['Subtitle'], 'privacyPolicyUrl': fields['Privacy policy URL']}}})
    print(f"Subtitle, privacy policy URL, categories {fields['Primary category']} / {fields['Secondary category']} set")

    for kind in ('iphone', 'ipad'):
        d = os.path.join(store_dir, 'app-store-screenshots', kind)
        files = sorted(os.path.join(d, f) for f in os.listdir(d) if f.endswith('.png'))
        if not 3 <= len(files) <= 10:
            raise SystemExit(f'{kind}: {len(files)} screenshots, Apple takes 3 to 10')
        upload_shots(loc['id'], kind, files)

    notes_path = os.path.join(store_dir, 'review-notes.txt')
    if os.path.exists(notes_path):
        notes = open(notes_path).read().strip()
        if len(notes) > 4000:
            raise SystemExit(f'review notes are {len(notes)} characters, Apple takes 4000')
        det = call('GET', f"/appStoreVersions/{v['id']}/appStoreReviewDetail")['data']
        call('PATCH', f"/appStoreReviewDetails/{det['id']}", {'data': {'type': 'appStoreReviewDetails', 'id': det['id'],
            'attributes': {'notes': notes}}})
        print(f'App Review notes set ({len(notes)} characters)')

    builds = call('GET', f'/builds?filter[app]={aid}&filter[version]={build_number}')['data']
    if not builds:
        raise SystemExit(f'no build {build_number} found')
    b = builds[0]
    if b['attributes'].get('processingState') != 'VALID':
        raise SystemExit(f"build {build_number} is {b['attributes'].get('processingState')}")
    call('PATCH', f"/appStoreVersions/{v['id']}/relationships/build", {'data': {'type': 'builds', 'id': b['id']}})
    print(f'Build {build_number} attached to version {version}. Nothing was submitted for review.')


if __name__ == '__main__':
    main(*sys.argv[1:4])
