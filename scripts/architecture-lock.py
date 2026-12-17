"""Architecture lock; run from any directory with Python 3.

Counts, over the app's Swift sources, what the refactor is removing, and compares each
count with the baseline in architecture-lock.json. A count may only go down:

  python3 scripts/architecture-lock.py            fails when a count rises above the baseline
  python3 scripts/architecture-lock.py --update   lowers the baseline to today's counts

A count above the baseline means the change added what the refactor removes. A count below
it passes, with a note: branches never change architecture-lock.json (it conflicted every
open pull request), and the baseline is lowered on dev, several merges at a time. A count
with no number yet passes too. --update never raises a number.

It also counts every line of Swift under SipTrack/ (swift_lines): the refactor makes the
app smaller, so that total may only go down as well. A new screen pays for its lines by
using the design system and by deleting the old view it replaces.

Inside SipTrack/DesignSystem and SipTrack/Features nothing is counted: the limit there is
zero. SipTrack/DesignSystem/Tokens is left out of everything, since it is where the
literal values live.
"""
from pathlib import Path
import json
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BASELINE = Path(__file__).with_suffix('.json')

SOURCES = ('SipTrack', 'Firebase')
TOKENS = 'SipTrack/DesignSystem/Tokens/'
STRICT = ('SipTrack/DesignSystem/', 'SipTrack/Features/')
VIEWS = 'SipTrack/Views/'
APP_STATE = 'SipTrack/State/AppState.swift'
APP = 'SipTrack/'

# What is written by hand instead of taken from a token, in any file.
STYLE = {
    # Font.system(size:), which also ignores the person's text size.
    'fixed_font_sizes': re.compile(r'\.system\(\s*size\s*:'),
    'color_hex': re.compile(r'\bColor\(\s*hex\s*:'),
    # cornerRadius: 12, .cornerRadius(12), topLeadingRadius: 12.
    'literal_corner_radii': re.compile(r'[cC]ornerRadius\s*[:(]\s*\d|(?:Leading|Trailing)Radius\s*:\s*\d'),
    # .padding(12), .padding(.top, 12), .padding(.top, big ? 12 : 8), .padding(EdgeInsets(top: 12, ...)).
    'literal_paddings': re.compile(r'\.padding\((?:[^()\n]|\([^()\n]*\))*?(?<![\w.])\d'
                                   r'|\.padding\(\s*(?:EdgeInsets|\.init)\([^()\n]*?(?<![\w.])\d'),
}
# What a view must not do: reach for a singleton, or wait with a sleep.
VIEW = {
    'shared_in_views': re.compile(r'\.shared\b'),
    'task_sleep_in_views': re.compile(r'\bTask\.sleep\b'),
}
IMPORTS_SWIFTUI = re.compile(r'^\s*import\s+SwiftUI\b', re.MULTILINE)


def code_lines(text):
    """The lines of a file with their numbers, without the ones that are only a comment."""
    return [(number, line) for number, line in enumerate(text.splitlines(), 1)
            if not line.lstrip().startswith('//')]


def hits(pattern, text):
    """(line number, line) once for every match of the pattern in the file's code."""
    return [(number, line.strip()) for number, line in code_lines(text)
            for _ in pattern.finditer(line)]


def measure(files):
    """Counts over {path: text}, and the offences inside the strict folders.

    Paths are relative to the repository, with forward slashes. In the strict folders the
    styles and `.shared` are refused in every file, and `Task.sleep` in the files that
    import SwiftUI: a store there may wait, a view may not.
    """
    counts = dict.fromkeys([*STYLE, *VIEW, 'app_state_lines', 'swift_lines'], 0)
    offences = []
    for path, text in sorted(files.items()):
        if path.startswith(APP):
            counts['swift_lines'] += len(text.splitlines())
        if path.startswith(TOKENS):
            continue
        if path == APP_STATE:
            counts['app_state_lines'] = len(text.splitlines())
        if path.startswith(STRICT):
            refused = {**STYLE, 'shared_in_views': VIEW['shared_in_views']}
            if IMPORTS_SWIFTUI.search(text):
                refused['task_sleep_in_views'] = VIEW['task_sleep_in_views']
            offences += [f'{path}:{number}: {name}: {line}'
                         for name, pattern in refused.items() for number, line in hits(pattern, text)]
            continue
        for name, pattern in STYLE.items():
            counts[name] += len(hits(pattern, text))
        if path.startswith(VIEWS):
            for name, pattern in VIEW.items():
                counts[name] += len(hits(pattern, text))
    return counts, offences


def compare(counts, baseline):
    """Why the counts do not pass against the baseline; empty when they do."""
    return [f'{name}: {count}, the baseline allows {baseline[name]}. '
            f'This change adds {count - baseline[name]}; take them out.'
            for name, count in counts.items() if name in baseline and count > baseline[name]]


def notes(counts, baseline):
    """The counts that fell, or have no number yet: they pass, for dev to lower."""
    return [f'{name}: {count}, below the baseline {baseline[name]}; dev lowers it.'
            if name in baseline else f'{name}: {count}, no baseline yet; dev adds it.'
            for name, count in counts.items() if count < baseline.get(name, count + 1)]


def lowered(counts, baseline):
    """The baseline after --update, or None when a count is above it: it never goes up."""
    if any(count > baseline.get(name, count) for name, count in counts.items()):
        return None
    return dict(sorted(counts.items()))


def read_sources():
    files = {}
    for folder in SOURCES:
        for file in (ROOT / folder).rglob('*.swift'):
            files[file.relative_to(ROOT).as_posix()] = file.read_text(encoding='utf-8')
    return files


def main(arguments):
    counts, offences = measure(read_sources())
    baseline = json.loads(BASELINE.read_text(encoding='utf-8')) if BASELINE.exists() else {}
    for name, count in counts.items():
        print(f'{name:22} {count:6}   baseline {baseline.get(name, "none")}')
    for offence in offences:
        print(offence)
    if offences:
        print(f'{len(offences)} not allowed in {" or ".join(STRICT)}: use the design tokens, '
              'pass services in, and let the Router present.')
        return 1
    if '--update' in arguments:
        new = lowered(counts, baseline)
        if new is None:
            print('Not updated: a count is above the baseline, and the baseline never goes up.')
            return 1
        BASELINE.write_text(json.dumps(new, indent=2) + '\n', encoding='utf-8', newline='\n')
        print(f'Baseline written to {BASELINE.relative_to(ROOT).as_posix()}')
        return 0
    for note in notes(counts, baseline):
        print(note)
    problems = compare(counts, baseline)
    for problem in problems:
        print(problem)
    if problems:
        return 1
    print('Architecture lock passed')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
