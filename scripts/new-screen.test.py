"""Tests of the screen generator; run from any directory with Python 3.

It writes a screen into a temporary folder, then checks what it wrote: the three files, no
offence against the architecture lock, and only design-system names that exist today. The
macOS job of ci.yml compiles a generated screen and draws it; this is the quick check.
"""
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import re
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent


def load(name, file):
    spec = spec_from_file_location(name, SCRIPTS / file)
    module = module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


generator = load('new_screen', 'new-screen.py')
lock = load('architecture_lock', 'architecture-lock.py')

FILES = ['SipTrack/Features/NightNotes/NightNotesScreen.swift',
         'SipTrack/Features/NightNotes/NightNotesContent.swift',
         'siptrackTests/NightNotesScreenshotTests.swift']


def generated(*arguments):
    """{path: text} of what the generator wrote for these arguments, and its exit code."""
    with tempfile.TemporaryDirectory() as folder:
        code = generator.main([*arguments, '--root', folder])
        files = {path.relative_to(folder).as_posix(): path.read_text(encoding='utf-8')
                 for path in Path(folder).rglob('*') if path.is_file()}
    return files, code


class Generator(unittest.TestCase):
    def test_writes_the_three_files(self):
        files, code = generated('NightNotes')
        self.assertEqual(code, 0)
        self.assertEqual(sorted(files), sorted(FILES))
        self.assertIn('struct NightNotesScreen: View', files[FILES[0]])
        self.assertIn('NightNotesContent(model: model, actions: actions)', files[FILES[0]])
        self.assertIn('.navigationTitle("Night notes")', files[FILES[0]])
        self.assertIn('struct Model {', files[FILES[1]])
        self.assertIn('#Preview {', files[FILES[1]])
        self.assertIn('into: "night-notes/after"', files[FILES[2]])

    def test_section_and_title(self):
        files, code = generated('NightNotes', '--section', 'Night', '--title', 'Your notes')
        self.assertEqual(code, 0)
        screen = files['SipTrack/Features/Night/NightNotesScreen.swift']
        self.assertIn('.navigationTitle("Your notes")', screen)

    def test_passes_the_architecture_lock(self):
        files, _ = generated('NightNotes')
        counts, offences = lock.measure(files)
        self.assertEqual(offences, [])
        # Inside Features nothing is counted, apart from the size.
        self.assertEqual({name: value for name, value in counts.items() if value},
                         {'swift_lines': sum(len(files[path].splitlines()) for path in FILES[:2])})

    def test_stays_short(self):
        files, _ = generated('NightNotes')
        self.assertLessEqual(sum(len(text.splitlines()) for text in files.values()), 140)

    def test_uses_only_what_the_design_system_has(self):
        files, _ = generated('NightNotes')
        source = '\n'.join(path.read_text(encoding='utf-8') for path in (ROOT / 'SipTrack').rglob('*.swift'))
        tests = (ROOT / 'siptrackTests' / 'ScreenshotRig.swift').read_text(encoding='utf-8')
        text = '\n'.join(files.values())
        for name in sorted(set(re.findall(r'\bDS[A-Z]\w*', text))):
            self.assertRegex(source, rf'\b(?:struct|enum|class|extension)\s+{name}\b', name)
        for name in sorted(set(re.findall(r'\.(ds[A-Z]\w*)', text))):
            self.assertRegex(source, rf'\b(?:func|static var|static let|case)\s+{name}\b', name)
        for name in sorted(set(re.findall(r'\bDSColor\.(\w+)', text))):
            self.assertRegex(source, rf'static let {name}\b', name)
        for name in ('AppState', 'Route', 'RouteDestinationView'):
            self.assertRegex(source, rf'\b(?:class|enum|struct)\s+{name}\b', name)
        self.assertIn('static func shoot(_ pages: [Page], into folder: String', tests)

    def test_never_overwrites(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(generator.main(['NightNotes', '--root', folder]), 0)
            screen = Path(folder, FILES[0])
            screen.write_text('mine', encoding='utf-8')
            self.assertEqual(generator.main(['NightNotes', '--root', folder]), 1)
            self.assertEqual(screen.read_text(encoding='utf-8'), 'mine')

    def test_refuses_a_bad_name(self):
        for name in ('nightNotes', 'Night-Notes', 'NightNotesScreen', 'NightNotesView'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                generator.plan(name)
        with self.assertRaises(ValueError):
            generator.plan('NightNotes', title='Say "hi"')

    def test_titles_in_sentence_case(self):
        self.assertEqual(generator.default_title('NightNotes'), 'Night notes')
        self.assertEqual(generator.default_title('AIReport'), 'AI report')
        self.assertEqual(generator.default_title('Coach'), 'Coach')


if __name__ == '__main__':
    unittest.main()
