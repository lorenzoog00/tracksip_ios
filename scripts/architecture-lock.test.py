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


class Ratchet(unittest.TestCase):
    baseline = {'literal_paddings': 10, 'color_hex': 5}

    def test_equal_counts_pass(self):
        self.assertEqual(lock.compare(dict(self.baseline), self.baseline), [])

    def test_a_count_that_rises_fails(self):
        problems = lock.compare({'literal_paddings': 11, 'color_hex': 5}, self.baseline)
        self.assertEqual(len(problems), 1)
        self.assertIn('adds 1', problems[0])

    def test_a_count_that_falls_passes_with_a_note(self):
        counts = {'literal_paddings': 10, 'color_hex': 3}
        self.assertEqual(lock.compare(counts, self.baseline), [])
        self.assertEqual(len(lock.notes(counts, self.baseline)), 1)

    def test_a_count_the_baseline_does_not_know_passes_with_a_note(self):
        counts = {'literal_paddings': 10, 'color_hex': 5, 'new': 0}
        self.assertEqual(lock.compare(counts, self.baseline), [])
        self.assertIn('no baseline', lock.notes(counts, self.baseline)[0])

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
