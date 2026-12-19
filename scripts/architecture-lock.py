"""Architecture lock; run from any directory with Python 3.

Counts, over the app's Swift sources, what the refactor is removing, and compares each
count with the baseline in architecture-lock.json. A count may only go down:

  python3 scripts/architecture-lock.py            fails when a count is above the baseline
  python3 scripts/architecture-lock.py --update   lowers the baseline to today's counts

A count above the baseline means the change added what the refactor removes, and fails. A
count below it means the change removed some: it passes, and the gain is reported. Pull
requests leave the baseline alone, so parallel ones do not conflict on it; it is lowered on
dev in batches. --update never raises a number.

It also counts every line of Swift under SipTrack/ (swift_lines): the refactor makes the
app smaller, so that total may only go down as well. A new screen pays for its lines by
using the design system and by deleting the old view it replaces.

Inside SipTrack/DesignSystem and SipTrack/Features nothing is counted: the limit there is
zero. SipTrack/DesignSystem/Tokens is left out of everything, since it is where the
literal values live.

Three counts are of whole files that reach past their layer (FILE_RULES): a file that
imports Firebase outside SipTrack/Services and Firebase, a file of SipTrack/Features that
names AppState, a file of SipTrack/Core or SipTrack/Models that imports SwiftUI or UIKit.
When one of them rises, the script lists that rule's files and marks the ones that do not
break it at the base ref (ARCHITECTURE_LOCK_BASE, origin/dev by default; CI passes the
pull request's base): those are the files this change has to fix.
"""
from pathlib import Path
import json
import os
import re
import subprocess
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


def imports(modules):
    """An import of one of these modules on one line: `import X`, `@preconcurrency import X`,
    `import struct X.Y`."""
    return re.compile(r'^\s*(?:@\w+\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?'
                      rf'(?:{modules})\b')


SERVICES = ('SipTrack/Services/', 'Firebase/')
# The files that reach past their layer, each counted once: {name: (where, what, how to fix)}.
FILE_RULES = {
    'firebase_imports_outside_services': (
        lambda path: not path.startswith(SERVICES), imports(r'Firebase\w*'),
        'only SipTrack/Services/ and Firebase/ may import Firebase: put the call behind a service '
        'and pass the service in.'),
    'app_state_in_features': (
        lambda path: path.startswith('SipTrack/Features/'), re.compile(r'\bAppState\b'),
        'a feature gets what it needs from its store or its parameters, not from AppState.'),
    'ui_imports_in_core_models': (
        lambda path: path.startswith(('SipTrack/Core/', 'SipTrack/Models/')), imports('SwiftUI|UIKit'),
        'Core/ and Models/ hold logic and data: move the SwiftUI or UIKit part to a view or to '
        'the design system.'),
}


def code_lines(text):
    """The lines of a file with their numbers, without the ones that are only a comment."""
    return [(number, line) for number, line in enumerate(text.splitlines(), 1)
            if not line.lstrip().startswith('//')]


def hits(pattern, text):
    """(line number, line) once for every match of the pattern in the file's code."""
    return [(number, line.strip()) for number, line in code_lines(text)
            for _ in pattern.finditer(line)]


def offending_files(files):
    """{rule of FILE_RULES: the sorted paths of the files that break it}, over {path: text}."""
    return {name: sorted(path for path, text in files.items() if applies(path) and hits(pattern, text))
            for name, (applies, pattern, _) in FILE_RULES.items()}


def file_report(name, paths, base_paths):
    """The lines that list a rule's files when its count rose, the new ones marked first.

    base_paths is the set of files that broke the rule at the base, or None when the base
    could not be read: then every file is listed, none marked.
    """
    if base_paths is None:
        lines = [f'{name}: the base could not be read, so these are all the files that break it:']
        lines += [f'    {path}' for path in paths]
    else:
        new = [path for path in paths if path not in base_paths]
        lines = [f'{name}: {len(new)} new {"file breaks" if len(new) == 1 else "files break"} it:']
        lines += [f'  + {path}' for path in new]
        lines += [f'    {path}' for path in paths if path in base_paths]
    return lines + [f'  Fix: {FILE_RULES[name][2]}']


def read_at(ref, paths):
    """{path: text} of these files at a git ref, leaving out the ones it does not have.
    None when git cannot read the ref."""
    def git(*arguments):
        return subprocess.run(['git', *arguments], cwd=ROOT, capture_output=True)
    try:
        if git('rev-parse', '--verify', '--quiet', f'{ref}^{{commit}}').returncode != 0:
            return None
    except OSError:
        return None
    files = {}
    for path in paths:
        shown = git('show', f'{ref}:{path}')
        if shown.returncode == 0:
            files[path] = shown.stdout.decode('utf-8', 'replace')
    return files


def measure(files):
    """Counts over {path: text}, and the offences inside the strict folders.

    Paths are relative to the repository, with forward slashes. In the strict folders the
    styles and `.shared` are refused in every file, and `Task.sleep` in the files that
    import SwiftUI: a store there may wait, a view may not.
    """
    counts = dict.fromkeys([*STYLE, *VIEW, *FILE_RULES, 'app_state_lines', 'swift_lines'], 0)
    counts.update({name: len(paths) for name, paths in offending_files(files).items()})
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
    problems = []
    for name, count in counts.items():
        allowed = baseline.get(name)
        if allowed is None:
            problems.append(f'{name}: {count}, and the baseline has no number for it. Run with --update.')
        elif count > allowed:
            problems.append(f'{name}: {count}, the baseline allows {allowed}. '
                            f'This change adds {count - allowed}; take them out.')
    return problems


def gains(counts, baseline):
    """The counts below the baseline: they pass, and are reported so dev can lower it."""
    return [f'{name}: {count}, {baseline[name] - count} below the baseline of {baseline[name]}.'
            for name, count in counts.items()
            if name in baseline and count < baseline[name]]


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
    sources = read_sources()
    counts, offences = measure(sources)
    baseline = json.loads(BASELINE.read_text(encoding='utf-8')) if BASELINE.exists() else {}
    for name, count in counts.items():
        print(f'{name:33} {count:6}   baseline {baseline.get(name, "none")}')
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
    problems = compare(counts, baseline)
    for problem in problems:
        print(problem)
    risen = {name: paths for name, paths in offending_files(sources).items()
             if name in baseline and counts[name] > baseline[name]}
    if risen:
        base = os.environ.get('ARCHITECTURE_LOCK_BASE') or 'origin/dev'
        at_base = read_at(base, sorted({path for paths in risen.values() for path in paths}))
        print(f'Files compared with {base}' if at_base is not None else f'{base} could not be read')
        for name, paths in risen.items():
            base_paths = None if at_base is None else set(offending_files(at_base)[name])
            print('\n'.join(file_report(name, paths, base_paths)))
    if problems:
        return 1
    for gain in gains(counts, baseline):
        print(gain)
    print('Architecture lock passed')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
