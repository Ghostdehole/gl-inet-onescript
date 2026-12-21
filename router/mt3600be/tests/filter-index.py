"""Offline checks for the router's advertising sidecar contract, including v1."""
from hashlib import sha256
import json
from pathlib import Path
import unittest

from lupa.lua51 import LuaRuntime, LuaError


ENGINE = Path(__file__).resolve().parents[1] / 'personal/rules/engine'
PROFILES = ['balanced-combined', 'cn-app-lite', 'global-pro', 'global-pro-plus']
GUARDS = ['ad-guard-cn', 'ad-guard-world']
LIFE = dict(source_utc='2026-12-01T00:00:00Z', refresh_utc='2026-12-01T08:00:00Z',
            expires_utc='2026-12-03T00:00:00Z')


def compact(obj):
    return json.dumps(obj, sort_keys=True, separators=(',', ':'))


def file(path):
    return dict(path=path, bytes=12, sha256=sha256(path.encode()).hexdigest())


def guard(name):
    return dict(id=name, part='names', count=1, files={
        'srs': file(f'sing-box/{name}.srs'), 'sing-box': file(f'sing-box/{name}.json'),
        'mrs': file(f'mrs/{name}.domain.mrs')})


def fixture(legacy=False):
    groups = {}
    for name in PROFILES + ['phishing-active', 'threat-mini']:
        shard = guard(name + '-001')
        groups[name] = dict(enabled=False, policy='reject', family='filter', part='names',
                            shards=[shard], count=1, srs_bytes=12)
    ads = groups['balanced-combined']
    ads['validity'] = dict(LIFE, timestamp_basis='upstream_last_modified',
                           on_expiry=['global-pro', 'cn-app-lite'])
    groups['phishing-active'].update(source='pd/dns/content_active.txt',
        validity=dict(LIFE, timestamp_basis='last_file_commit', on_expiry=[]))
    if not legacy:
        ads.update(ad_guard_for=PROFILES.copy(), ad_guards=list(map(guard, GUARDS)))
    return groups


class FilterIndex(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lua = LuaRuntime(unpack_returned_tuples=True)
        cls.lua.globals().parse = lambda text: cls.lua.table_from(json.loads(text), recursive=True)
        cls.lua.execute("package.loaded['luci.jsonc']={parse=parse};"
                        "os.date=function() return '2026-12-02T00:00:00Z' end")
        cls.filters = cls.lua.execute((ENGINE / 'filters.lua').read_text(encoding='utf-8'))

    def bind(self, groups, profile='filters', legacy=False):
        # Each mutation gets a consistent identity, testing semantic validation.
        key = '202612010000-0123456789ab'
        version = 'v1-' if legacy else ''
        core = dict(canonical_tag='rules-' + key, feed_tag=f'feeds-{version}{key}-' + '0' * 16,
                    client_checksums_sha256='1' * 64, data_checksums_sha256='2' * 64)
        x = dict(schema=1, scope='sidecar', enabled=False, adg_filter_bytes=0, core=core,
                 shard_limit_bytes=3145728, groups=groups,
                 tools={'sing-box': '1.14.9', 'sing-box-compat': '1.14.7'})
        body = compact(x)
        tag = f'extensions-{version}{key}-' + sha256(body.encode()).hexdigest()[:16]
        path = tag if legacy else core['canonical_tag']
        x.update(tag=tag, pinned=f'https://raw.githubusercontent.com/Ghostdehole/routing-rules/{tag}/',
                 download=f'https://github.com/Ghostdehole/routing-rules/releases/download/{path}/')
        _, raw, rows, live = self.filters.bind(compact(x), self.lua.table_from(core), profile)
        self.assertEqual(raw, body)
        self.assertTrue(live)
        return [rows[i] for i in range(1, len(rows) + 1)]

    def test_current_and_legacy(self):
        rows = self.bind(fixture())
        self.assertEqual([r.name for r in rows if r.guard], [g + '.srs' for g in GUARDS])
        self.assertEqual([r.name for r in rows if r.guarded],
                         [k + '-001.srs' for k in ('balanced-combined', 'global-pro', 'cn-app-lite')])
        old = self.bind(fixture(legacy=True), legacy=True)
        self.assertEqual(len(old), 3)
        self.assertFalse(any(r.guard or r.guarded for r in old))

    def test_phishing_is_independent(self):
        groups = fixture(legacy=True)
        with self.assertRaises(LuaError):
            self.bind(groups)
        rows = self.bind(groups, 'phishing')
        self.assertEqual([r.name for r in rows], ['phishing-active-001.srs'])
        self.assertFalse(rows[0].guard or rows[0].guarded)

    def test_scope(self):
        for scope in (PROFILES[:-1], list(reversed(PROFILES)), PROFILES + ['threat-mini'],
                      PROFILES + ['phishing-active'], PROFILES + [PROFILES[0]]):
            groups = fixture()
            groups['balanced-combined']['ad_guard_for'] = scope
            with self.subTest(scope=scope), self.assertRaises(LuaError):
                self.bind(groups)
        for key in ('ad_guard_for', 'ad_guards'):
            groups = fixture()
            groups['phishing-active'][key] = groups['balanced-combined'][key]
            with self.subTest(key=key), self.assertRaises(LuaError):
                self.bind(groups)

    def test_guard_shape(self):
        for name, change in {
            'missing': lambda g: g.pop(),
            'order': lambda g: g.reverse(),
            'unknown': lambda g: g.__setitem__(1, guard('ad-guard-test')),
            'duplicate': lambda g: g.__setitem__(1, g[0]),
            'action': lambda g: g[1].update(action='direct'),
            'ranges': lambda g: g[1].update(part='ranges'),
            'fraction': lambda g: g[1].update(count=1.5),
            'boolean': lambda g: g[1].update(count=True),
            'too many': lambda g: g[1].update(count=2049),
            'missing file': lambda g: g[1]['files'].pop('mrs'),
            'extra file': lambda g: g[1]['files'].update(raw={}),
        }.items():
            groups = fixture()
            change(groups['balanced-combined']['ad_guards'])
            with self.subTest(case=name), self.assertRaises(LuaError):
                self.bind(groups)

    def test_guard_files(self):
        for fmt in ('srs', 'sing-box', 'mrs'):
            first = guard(GUARDS[0])['files'][fmt]
            for bad in (dict(sha256=first['sha256']), dict(path=first['path']), dict(sha256='x' * 64),
                        dict(bytes=0), dict(bytes=4.5), dict(bytes=3145729)):
                groups = fixture()
                groups['balanced-combined']['ad_guards'][1]['files'][fmt].update(bad)
                with self.subTest(fmt=fmt, bad=bad), self.assertRaises(LuaError):
                    self.bind(groups)


if __name__ == '__main__':
    unittest.main()
