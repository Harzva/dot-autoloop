"""Check the public snapshot without any original project directories."""
import hashlib
import json
from datetime import datetime
from pathlib import Path
from statistics import median
import unittest

from evidence.snapshot import snapshot


ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / 'evidence'
REPORT = json.loads((DATA / 'report.json').read_text(encoding='utf-8'))


def sha(name):
    return hashlib.sha256((DATA / name).read_bytes()).hexdigest()


class StoryTests(unittest.TestCase):
    def test_reader_is_up_to_date(self):
        self.assertEqual(snapshot(), (DATA / 'view.js').read_text(encoding='utf-8'))
        for name in ['dot-paper', 'dot-summary', 'dot-day18', 'dot-report', 'runs', 'atlas']:
            self.assertTrue((ROOT / 'docs' / 'screens' / (name + '.png')).read_bytes().startswith(b'\x89PNG'))

    def test_elapsed_time_and_counts(self):
        d = REPORT['aaai']
        stamps = [datetime.fromisoformat(s) for s in d['checkpoints']]
        self.assertEqual(len(stamps), 100)
        diffs = [(b-a).total_seconds()/60 for a,b in zip(stamps, stamps[1:])]
        self.assertGreater(min(diffs), 0)
        self.assertEqual([sum(diffs), median(diffs), max(diffs)], [11999, 120, 240])
        self.assertEqual([d['minutes'], d['medianGap'], d['maxGap']], [11999, 120, 240])
        self.assertEqual([sum(s.day == day for s in stamps) for day in range(10, 19)],
                         [7, 12, 12, 12, 12, 12, 12, 12, 9])

    def test_draft_pairs(self):
        d = REPORT['aaai']
        self.assertEqual(d['pairs'], 110)
        self.assertEqual(len(d['files']), d['pairs'])
        for kind in ('md', 'html'):
            hashes = {row[kind] for row in d['files']}
            self.assertEqual(len(hashes), d['pairs'])
            for value in hashes:
                self.assertRegex(value, r'^[0-9a-f]{64}$')

    def test_other_sources(self):
        rows = REPORT['spider']
        self.assertEqual(len(rows), 48)
        times = [datetime.fromisoformat(r[0]) for r in rows]
        self.assertEqual(times, sorted(set(times)))
        self.assertEqual((times[-1]-times[0]).total_seconds(), 36*3600+27*60+42)
        self.assertEqual([rows[-1][k]-rows[0][k] for k in (1,2)], [1587, 990])
        self.assertEqual([r[1] for r in REPORT['drills']['checks']], ['通过']*16+['阻塞'])
        self.assertEqual([r['count'] for r in REPORT['audio']['drafts'].values()], [31,31,3,2])
        self.assertEqual(REPORT['audio']['verified'], 32)
        self.assertEqual(REPORT['audio']['promoted'], 0)

    def test_token_inputs(self):
        self.assertEqual(REPORT['chat']['sourceSha256'], sha('chat.txt'))
        self.assertEqual(REPORT['handoff']['sourceSha256'], REPORT['aaai']['checkpointSha256'])
        for key, file, diff in [('chat', 'short.txt', 221), ('handoff', 'brief.txt', 10720)]:
            row = REPORT[key]
            self.assertEqual(row['summarySha256'], sha(file))
            self.assertEqual(row['before']-row['after'], diff)
            self.assertEqual(row['delta'], diff)
            self.assertEqual(row['percent'], round(100*diff/row['before'],1))
