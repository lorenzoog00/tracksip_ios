"""Starts a new screen on the design system; run from any directory with Python 3.

  python3 scripts/new-screen.py NightNotes                   Features/NightNotes/
  python3 scripts/new-screen.py NightNotes --section Night   Features/Night/
  python3 scripts/new-screen.py NightNotes --title "Notes"   the navigation title

Writes three files, each short, with no literal style, so they pass the architecture lock:

  SipTrack/Features/<Section>/<Name>Screen.swift    reads app state, hands plain values on
  SipTrack/Features/<Section>/<Name>Content.swift   draws a Model of plain values; a preview
  siptrackTests/<Name>ScreenshotTests.swift         draws the content at default and AX3

They compile as written: then replace the Model with what the screen shows. The recipe
around it (Mobbin first, the Route, before and after pictures) is the new-screen skill,
.claude/skills/new-screen/SKILL.md. It never overwrites a file.
"""
from pathlib import Path
import argparse
import re
import sys

ROOT = Path(__file__).resolve().parents[1]

SCREEN = '''import SwiftUI

/// {title}. It reads the app's state, turns it into a `{name}Content.Model` of plain values
/// and hands it to `{name}Content`, which draws it. `RouteDestinationView` opens it for its
/// `Route`.
struct {name}Screen: View {{
    @EnvironmentObject private var appState: AppState

    var body: some View {{
        ScrollView {{
            {name}Content(model: model, actions: actions)
        }}
        .background(DSColor.background)
        .navigationTitle("{title}")
        .navigationBarTitleDisplayMode(.inline)
    }}

    /// What the screen shows, read from `appState`.
    private var model: {name}Content.Model {{
        {name}Content.Model(headline: "{title}", items: [])
    }}

    /// What a tap does: push a `Route`, open a sheet, call the app's state.
    private var actions: {name}Content.Actions {{
        {name}Content.Actions(open: {{ _ in }})
    }}
}}
'''

CONTENT = '''import SwiftUI

/// What {title} draws, from plain values. It reads no store, so its preview and its
/// screenshot test draw it from a hand-made `Model`.
struct {name}Content: View {{
    /// Everything the screen shows, as plain values.
    struct Model {{
        struct Item: Identifiable {{
            let id: String
            let title: String
            var detail: String? = nil
        }}

        /// The label over the list.
        let headline: String
        let items: [Item]
    }}

    /// What a tap asks of the screen.
    struct Actions {{
        var open: (Model.Item) -> Void = {{ _ in }}
    }}

    private let model: Model
    private let actions: Actions

    init(model: Model, actions: Actions = Actions()) {{
        self.model = model
        self.actions = actions
    }}

    var body: some View {{
        VStack(alignment: .leading, spacing: 0) {{
            if model.items.isEmpty {{
                DSEmptyState(systemImage: "tray", title: "Nothing here yet",
                             message: "It fills in as you use the app.")
            }} else {{
                DSSectionLabel(model.headline)
                DSListGroup {{
                    ForEach(model.items) {{ item in
                        Button {{ actions.open(item) }} label: {{
                            DSListRow(item.title, subtitle: item.detail.map {{ Text(verbatim: $0) }},
                                      accessory: .chevron)
                        }}
                        .buttonStyle(.dsListRow)
                    }}
                }}
            }}
        }}
        .dsScreenColumn()
    }}
}}

extension {name}Content.Model {{
    /// A full screen, with a title long enough to wrap: for the preview and the pictures.
    static var sample: Self {{
        Self(headline: "{title}", items: [
            Item(id: "first", title: "First", detail: "A second line"),
            Item(id: "second", title: "Second"),
            Item(id: "long", title: "A title long enough to take two lines at large text", detail: "Its detail"),
        ])
    }}

    static var empty: Self {{
        Self(headline: "{title}", items: [])
    }}
}}

#Preview {{
    ScrollView {{
        {name}Content(model: .sample)
    }}
    .background(DSColor.background)
    .preferredColorScheme(.dark)
}}
'''

TEST = '''import SwiftUI
import Testing
@testable import siptrack

/// Draws {title} from hand-made models, each at the default text size and at AX3, into
/// `{folder}/after/` of the `screenshots` artifact. A rebuilt screen first draws the old
/// one into `{folder}/before/` under the same page names, in its own CI run.
@Suite(.serialized)
@MainActor
struct {name}ScreenshotTests {{
    @Test func rendersEveryState() async throws {{
        try await ScreenshotRig.shoot([
            ("typical", AnyView({name}Content(model: .sample))),
            ("empty", AnyView({name}Content(model: .empty))),
        ], into: "{folder}/after")
    }}
}}
'''

NAME = re.compile(r'[A-Z][A-Za-z0-9]*')


def words(name):
    """NightNotes -> ['Night', 'Notes']; AIReport -> ['AI', 'Report']."""
    return re.findall(r'[A-Z]+(?=[A-Z][a-z]|\d|$)|[A-Z]?[a-z]+|\d+', name)


def default_title(name):
    """The screen's title in sentence case: NightNotes -> 'Night notes'."""
    parts = words(name)
    return ' '.join([parts[0]] + [p if p.isupper() else p.lower() for p in parts[1:]])


def plan(name, section=None, title=None):
    """{repository path: text} of the three files, or ValueError for a bad name."""
    if name.endswith(('Screen', 'Content', 'View')):
        raise ValueError(f'{name}: give the bare name; the files add Screen and Content')
    for value, what in ((name, 'name'), (section or name, 'section')):
        if not NAME.fullmatch(value):
            raise ValueError(f'{value}: the {what} is UpperCamelCase letters and digits, such as NightNotes')
    if title is not None and ('"' in title or '\\' in title or not title.strip()):
        raise ValueError('the title is plain words, without quotes or backslashes')
    values = {'name': name, 'title': title or default_title(name),
              'folder': '-'.join(word.lower() for word in words(name))}
    features = f'SipTrack/Features/{section or name}'
    return {
        f'{features}/{name}Screen.swift': SCREEN.format(**values),
        f'{features}/{name}Content.swift': CONTENT.format(**values),
        f'siptrackTests/{name}ScreenshotTests.swift': TEST.format(**values),
    }


def write(files, root):
    """Writes the files under root; refuses before writing anything if one exists."""
    existing = [path for path in files if (root / path).exists()]
    if existing:
        raise FileExistsError('Already there, nothing written: ' + ', '.join(existing))
    for path, text in files.items():
        target = root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding='utf-8', newline='\n')


def main(arguments):
    parser = argparse.ArgumentParser(description='Start a new screen on the design system.')
    parser.add_argument('name', help='UpperCamelCase, without Screen: NightNotes')
    parser.add_argument('--section', help='the folder under SipTrack/Features (default: the name)')
    parser.add_argument('--title', help='the navigation title (default: the name in words)')
    parser.add_argument('--root', type=Path, default=ROOT, help=argparse.SUPPRESS)
    options = parser.parse_args(arguments)
    try:
        files = plan(options.name, options.section, options.title)
        write(files, options.root)
    except (ValueError, FileExistsError) as error:
        print(error, file=sys.stderr)
        return 1
    for path in files:
        print(f'wrote {path}')
    print('Next: the new-screen skill, step 4 (its Route) and step 5 (the Model).')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
