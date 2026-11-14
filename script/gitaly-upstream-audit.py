#!/usr/bin/env python3
"""Read-only, local-history triage. Rankings are review hints, not port approval."""
import argparse
import collections
import json
from pathlib import Path
import re
import subprocess


ROOT = Path(__file__).resolve().parents[1]
PREFIX = 'golang/gitaly/'


def git(repo, *args):
    return subprocess.check_output(['git', '-C', str(repo), *args])


def normalize(data):
    # Compare source semantics without turning module renames into conflicts.
    return re.sub(rb'(gitlab\.com/gitlab-org/gitaly|gitskiff\.dev/gitaly)/v\d+',
                  b'UPSTREAM_GITALY', data)


def source(path):
    return path.endswith('.go') and not path.endswith('.pb.go') and '/testdata/' not in path


def tree(repo, ref, prefix=''):
    args = ['ls-tree', '-r', '-z', ref, '--']
    if prefix:
        args.append(prefix)
    result = {}
    for record in git(repo, *args).split(b'\0'):
        if record:
            header, name = record.split(b'\t', 1)
            path = name.decode()
            result[path[len(prefix):] if prefix else path] = header.split()[2].decode()
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--upstream', type=Path, default=ROOT.parent / 'gitaly')
    parser.add_argument('--target', default='HEAD')
    parser.add_argument('--since', default='2026-05-01', help='Commit-date window, not proof of a baseline')
    parser.add_argument('--limit', type=int, default=30)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    target = git(args.upstream, 'rev-parse', '--verify', args.target + '^{commit}').decode().strip()
    imported = git(ROOT, 'log', '--reverse', '--format=%H', '--', PREFIX).decode().splitlines()[0]
    original = tree(ROOT, imported, PREFIX)
    current = tree(ROOT, 'HEAD', PREFIX)
    custom = {p for p in original.keys() | current.keys() if original.get(p) != current.get(p)}
    # Tag sampling measures exact blob agreement, not ancestry. An imported
    # fork may already contain edits and a mixture of upstream versions.
    tags = git(args.upstream, 'tag', '-l', 'v*').decode().splitlines()
    samples = []
    for tag in tags:
        if not re.fullmatch(r'v(?:15|16|17|18|19)\.\d+\.0', tag):
            continue
        upstream_tree = tree(args.upstream, tag)
        common = {p for p in original.keys() & upstream_tree.keys() if source(p)}
        matches = sum(original[p] == upstream_tree[p] for p in common)
        samples.append({'tag': tag, 'common_source_files': len(common), 'identical_blobs': matches})

    log = git(args.upstream, 'log', target, '--no-merges', '--since=' + args.since,
              '--format=%H%x00%cs%x00%s%x00', '--name-only').decode()
    # Each commit header has three NUL separators; paths are line-separated.
    records = re.findall(r'([0-9a-f]{40})\x00([^\x00]+)\x00([^\x00]+)\x00([^\x00]*?)(?=[0-9a-f]{40}\x00|\Z)', log)
    ranked = []
    for sha, date, title, names in records:
        files = [p for p in names.splitlines() if p]
        relevant = [p for p in files if source(p) and (ROOT / PREFIX / p).is_file()]
        if not relevant:
            continue
        reasons = []
        score = 0
        for pattern, weight, reason in [
            (r'corrupt|data loss|security|vulnerab|deadlock|panic|race|leak', 8, 'correctness/reliability'),
            (r'fix|avoid|cancel|shutdown|release.*lock', 4, 'bug/lifecycle fix'),
            (r'optim|performance|cache|repack|pack.objects|catfile', 3, 'hot-path/performance'),
        ]:
            if re.search(pattern, title, re.I):
                score += weight
                reasons.append(reason)
        if not score:
            continue
        if any(p.startswith(('internal/git/', 'internal/gitaly/service/operations/',
                             'internal/gitaly/service/hook/', 'internal/gitaly/repoutil/')) for p in relevant):
            score += 2
        architectural = bool(re.search(r'mvcc|raft|wal|write.ahead|reftable|transaction', title, re.I))
        if architectural:
            score -= 5
            reasons.append('architecture prerequisites: inspect before porting')
        overlap = [p for p in relevant if p in custom]
        ranked.append({'sha': sha, 'date': date, 'title': title, 'score': score,
                       'reasons': reasons, 'files': files, 'local_paths': relevant,
                       'changed_since_import': overlap})
    ranked.sort(key=lambda r: (r['score'], r['date'], r['sha']), reverse=True)
    candidates = ranked[:max(0, args.limit)]
    for candidate in candidates:
        comparison = collections.Counter()
        commit_paths = tree(args.upstream, candidate['sha'])
        parent_paths = tree(args.upstream, candidate['sha'] + '^')
        # This compares each source file to the candidate and its first parent,
        # not to the latest tree. Equality never proves the fix is unnecessary.
        for path in candidate['local_paths']:
            if path not in commit_paths:
                comparison['deleted_upstream'] += 1
                continue
            local = normalize((ROOT / PREFIX / path).read_bytes())
            after = normalize(git(args.upstream, 'show', candidate['sha'] + ':' + path))
            if local == after:
                comparison['identical_to_commit'] += 1
                continue
            if path in parent_paths:
                before = normalize(git(args.upstream, 'show', candidate['sha'] + '^:' + path))
                comparison['identical_to_parent' if local == before else 'diverged'] += 1
            else:
                comparison['diverged'] += 1
        candidate['normalized_file_comparison'] = dict(comparison)
    report = {
        'upstream_target': target, 'fork_head': git(ROOT, 'rev-parse', 'HEAD').decode().strip(),
        'fork_import': imported, 'since': args.since,
        'working_tree_clean': not bool(git(ROOT, 'status', '--porcelain', '--', PREFIX).strip()),
        'baseline_warning': 'Exact upstream base unconfirmed; tag agreement and title scoring are heuristics.',
        'best_tag_samples': sorted(samples, key=lambda s: s['identical_blobs'], reverse=True)[:10],
        'custom_source_paths': sorted(p for p in custom if source(p)),
        'scored_commit_count': len(ranked), 'candidates': candidates,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    print('Report: %s; %d scored commits, %d candidates. Base is unconfirmed.' %
          (args.output, len(ranked), len(candidates)))


if __name__ == '__main__':
    main()
