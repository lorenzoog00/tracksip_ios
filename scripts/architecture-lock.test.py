"""Tests of the architecture lock; run from any directory with Python 3."""
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import unittest

spec = spec_from_file_location('architecture_lock', Path(__file__).with_name('architecture-lock.py'))
lock = module_from_spec(spec)
spec.loader.exec_module(lock)

OLD_VIEW = 'SipTrack/Views/Home/HomeView.swift'


def counts(text, path=OLD_VIEW):
    return lock.measure({path: text})[0]


def offences(text, path):
    return lock.measure({path: text})[1]


class Patterns(unittest.TestCase):
    def test_fixed_font_sizes(self):
        self.assertEqual(counts('Text("a").font(.system(size: 14, weight: .bold))')['fixed_font_sizes'], 1)
        self.assertEqual(counts('let f = Font.system(size: size * 0.4)')['fixed_font_sizes'], 1)
        self.assertEqual(counts('Text("a").font(.headline)\nText("b").dsText(.body)')['fixed_font_sizes'], 0)
        self.assertEqual(counts('UIFont.systemFont(ofSize: 14)')['fixed_font_sizes'], 0)

    def test_color_hex(self):
        self.assertEqual(counts('Color(hex: "#FFF"); Color( hex: value)')['color_hex'], 2)
        self.assertEqual(counts('init(hex: String) {}\nDSColor.accent')['color_hex'], 0)

    def test_literal_corner_radii(self):
        text = '\n'.join([
            'RoundedRectangle(cornerRadius: 16, style: .continuous)',
            '.cornerRadius(12)',
            '.clipShape(.rect(cornerRadius: 8))',
            'UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 0)',
        ])
        self.assertEqual(counts(text)['literal_corner_radii'], 5)
        text = '\n'.join([
            'RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)',
            '.cornerRadius(radius)',
            'func card(cornerRadius: CGFloat = 16) {}',
            '.blur(radius: 12).shadow(radius: 4)',
        ])
        self.assertEqual(counts(text)['literal_corner_radii'], 0)

    def test_literal_paddings(self):
        text = '\n'.join([
            '.padding(16)',
            '.padding(.horizontal, 16)',
            '.padding([.top, .bottom], 8)',
            '.padding(.top, -4)',
            '.padding(.bottom, isLarge ? 12 : 8)',
            '.padding(.bottom, inset + 12)',
            '.padding(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))',
            '.padding(.top, 4).padding(.bottom, 8)',
        ])
        self.assertEqual(counts(text)['literal_paddings'], 9)
        text = '\n'.join([
            '.padding()',
            '.padding(.horizontal)',
            '.padding(DSSpacing.m)',
            '.padding(.top, DSSpacing.xs)',
            '.padding(.bottom, -vertical)',
            '.padding(.top, inset2)',
            '.padding(.leading, layout.inset(for: column))',
            '.padding(.top, spacing).frame(height: 44)',
        ])
        self.assertEqual(counts(text)['literal_paddings'], 0)

    def test_comment_lines_do_not_count(self):
        text = '// .padding(16) was here\n    /// Color(hex: "#FFF")\nText("a") // not Task.sleep'
        result = counts(text)
        self.assertEqual(result['literal_paddings'], 0)
        self.assertEqual(result['color_hex'], 0)
        # Only a whole-line comment is skipped.
        self.assertEqual(result['task_sleep_in_views'], 1)


class Scopes(unittest.TestCase):
    def test_singletons_and_sleeps_count_in_views_only(self):
        text = 'FirebaseManager.shared.send()\ntry await Task.sleep(for: .seconds(1))\nlet sharedNight = 1'
        in_view = counts(text)
        self.assertEqual((in_view['shared_in_views'], in_view['task_sleep_in_views']), (1, 1))
        in_store = counts(text, 'SipTrack/Social/FriendsStore.swift')
        self.assertEqual((in_store['shared_in_views'], in_store['task_sleep_in_views']), (0, 0))

    def test_styles_count_in_every_app_file(self):
        self.assertEqual(counts('.padding(8)', 'Firebase/FirebaseManager.swift')['literal_paddings'], 1)
        self.assertEqual(counts('.padding(8)', 'SipTrack/Constants/AppNotice.swift')['literal_paddings'], 1)

    def test_app_state_is_measured_in_lines(self):
        self.assertEqual(counts('a\r\nb\r\nc\r\n', lock.APP_STATE)['app_state_lines'], 3)
        self.assertEqual(counts('a\nb\nc', lock.APP_STATE)['app_state_lines'], 3)

    def test_every_line_of_the_app_counts_toward_its_size(self):
        files = {OLD_VIEW: 'a\nb', 'SipTrack/Features/Friends/FriendsView.swift': 'import SwiftUI\n\n// c',
                 'SipTrack/DesignSystem/Tokens/DSSize.swift': 'd', 'Firebase/FirebaseManager.swift': 'e\nf'}
        self.assertEqual(lock.measure(files)[0]['swift_lines'], 6)

    def test_tokens_hold_the_literals(self):
        text = '.font(.system(size: size, weight: weight))\nColor(hex: "#000")\n.padding(4)'
        path = 'SipTrack/DesignSystem/Tokens/DSTextStyle.swift'
        result, refused = lock.measure({path: text})
        self.assertEqual(refused, [])
        self.assertFalse(any(value for name, value in result.items() if name != 'swift_lines'))

    def test_nothing_is_allowed_in_the_new_folders(self):
        text = 'import SwiftUI\n.padding(12)\n.font(.system(size: 14))\nHaptics.shared.tap()\nTask.sleep(1)'
        for path in ('SipTrack/DesignSystem/Components/DSAvatar.swift',
                     'SipTrack/Features/Friends/FriendsView.swift'):
            result, refused = lock.measure({path: text})
            self.assertEqual(len(refused), 4)
            self.assertTrue(refused[0].startswith(f'{path}:'))
            # Refused, so not added to the counts the baseline holds; only its size is.
            self.assertEqual({name: value for name, value in result.items() if value}, {'swift_lines': 5})

    def test_a_store_in_a_feature_may_wait_but_not_reach_for_a_singleton(self):
        path = 'SipTrack/Features/Friends/FindFriendsStore.swift'
        self.assertEqual(offences('import Observation\ntry await Task.sleep(for: .milliseconds(300))', path), [])
        self.assertEqual(len(offences('import Observation\nFirebaseManager.shared.search()', path)), 1)

    def test_clean_new_code_passes(self):
        text = 'import SwiftUI\n.padding(DSSpacing.m)\n.dsText(.body)\nRoundedRectangle(cornerRadius: DSRadius.card)'
        self.assertEqual(offences(text, 'SipTrack/Features/Friends/FriendsView.swift'), [])


class Layers(unittest.TestCase):
    """The rules counted in whole files: each file counts once, whatever it holds."""

    def files(self, name, files):
        return lock.offending_files(files)[name]

    def test_firebase_imports_count_outside_the_services(self):
        imports = 'import FirebaseFirestore\nimport FirebaseAuth\n@preconcurrency import FirebaseStorage'
        files = {'SipTrack/Social/FriendsStore.swift': imports,
                 'SipTrack/Views/Social/ActivityPhotoView.swift': 'import struct FirebaseFirestore.Timestamp',
                 'SipTrack/Services/Friends/FriendsService.swift': 'import FirebaseFirestore',
                 'Firebase/FirebaseManager.swift': 'import Firebase'}
        self.assertEqual(self.files('firebase_imports_outside_services', files),
                         ['SipTrack/Social/FriendsStore.swift', 'SipTrack/Views/Social/ActivityPhotoView.swift'])
        self.assertEqual(lock.measure(files)[0]['firebase_imports_outside_services'], 2)

    def test_what_only_looks_like_a_firebase_import_does_not_count(self):
        text = '\n'.join(['// import FirebaseAuth', 'let manager = FirebaseManager.shared',
                          'let note = "import Firebase later"'])
        self.assertEqual(self.files('firebase_imports_outside_services', {OLD_VIEW: text}), [])

    def test_app_state_counts_in_features_only(self):
        files = {'SipTrack/Features/Stats/StatsScreen.swift': '@Environment(AppState.self) var appState',
                 'SipTrack/Features/Calendar/CalendarScreen.swift': 'let s: AppState\nappState: AppState',
                 'SipTrack/Features/Night/NightStore.swift': '/// Counted as `AppState.totalDrinks(for:)` does.',
                 'SipTrack/Features/Night/NightScreen.swift': 'let state = AppStateSnapshot()\nlet appState = 1',
                 OLD_VIEW: '@EnvironmentObject var appState: AppState'}
        self.assertEqual(self.files('app_state_in_features', files),
                         ['SipTrack/Features/Calendar/CalendarScreen.swift', 'SipTrack/Features/Stats/StatsScreen.swift'])

    def test_app_state_in_a_feature_is_counted_not_refused(self):
        counts, refused = lock.measure({'SipTrack/Features/Stats/StatsScreen.swift': 'import SwiftUI\nAppState.self'})
        self.assertEqual(refused, [])
        self.assertEqual(counts['app_state_in_features'], 1)

    def test_ui_imports_count_in_core_and_models(self):
        files = {'SipTrack/Core/Haptics.swift': 'import UIKit',
                 'SipTrack/Models/DrinkType.swift': 'import Foundation\nimport SwiftUI',
                 'SipTrack/Core/BAC.swift': 'import Foundation\n// import SwiftUI once',
                 'SipTrack/Core/Combined.swift': 'import Combine\nimport SwiftUIIntrospect',
                 OLD_VIEW: 'import SwiftUI'}
        self.assertEqual(self.files('ui_imports_in_core_models', files),
                         ['SipTrack/Core/Haptics.swift', 'SipTrack/Models/DrinkType.swift'])


class FileReport(unittest.TestCase):
    paths = ['SipTrack/Ads/TikTokSecret.swift', 'SipTrack/Features/Feed/FeedView.swift']

    def test_new_files_are_marked_first(self):
        lines = lock.file_report('firebase_imports_outside_services', self.paths, {'SipTrack/Ads/TikTokSecret.swift'})
        self.assertEqual(lines[0], 'firebase_imports_outside_services: 1 new file breaks it:')
        self.assertEqual(lines[1], '  + SipTrack/Features/Feed/FeedView.swift')
        self.assertEqual(lines[2], '    SipTrack/Ads/TikTokSecret.swift')
        self.assertTrue(lines[-1].startswith('  Fix: only SipTrack/Services/'))

    def test_without_a_base_every_file_is_listed(self):
        lines = lock.file_report('app_state_in_features', self.paths, None)
        self.assertIn('could not be read', lines[0])
        self.assertEqual(lines[1:3], [f'    {path}' for path in self.paths])

    def test_a_missing_ref_reads_as_no_base(self):
        self.assertIsNone(lock.read_at('refs/heads/no-such-branch-for-the-lock', ['SipTrack/SipTrackApp.swift']))


class Ratchet(unittest.TestCase):
    baseline = {'literal_paddings': 10, 'color_hex': 5}

    def test_equal_counts_pass(self):
        self.assertEqual(lock.compare(dict(self.baseline), self.baseline), [])

    def test_a_count_that_rises_fails(self):
        problems = lock.compare({'literal_paddings': 11, 'color_hex': 5}, self.baseline)
        self.assertEqual(len(problems), 1)
        self.assertIn('adds 1', problems[0])

    def test_a_count_that_falls_passes_and_is_reported(self):
        counts = {'literal_paddings': 10, 'color_hex': 3}
        self.assertEqual(lock.compare(counts, self.baseline), [])
        self.assertEqual(len(lock.gains(counts, self.baseline)), 1)
        self.assertIn('color_hex', lock.gains(counts, self.baseline)[0])

    def test_a_count_the_baseline_does_not_know_fails(self):
        self.assertEqual(len(lock.compare({'literal_paddings': 10, 'color_hex': 5, 'new': 0}, self.baseline)), 1)

    def test_update_lowers_and_never_raises(self):
        self.assertEqual(lock.lowered({'literal_paddings': 7, 'color_hex': 5}, self.baseline),
                         {'color_hex': 5, 'literal_paddings': 7})
        self.assertIsNone(lock.lowered({'literal_paddings': 7, 'color_hex': 6}, self.baseline))
        # The first baseline is whatever is measured.
        self.assertEqual(lock.lowered({'literal_paddings': 7}, {}), {'literal_paddings': 7})


class Repository(unittest.TestCase):
    def test_the_committed_baseline_matches_the_sources(self):
        self.assertEqual(lock.main([]), 0)


if __name__ == '__main__':
    unittest.main()
