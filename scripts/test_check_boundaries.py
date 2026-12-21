"""Tests for scripts/check_boundaries.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

Every rule is tried on a small tree made for the test, both ways: what is allowed passes and
what is not is reported on the right line.
"""

import contextlib
import io
import os
import shutil
import tempfile
import unittest

import check_boundaries as tool

SOURCES = "ios/Packages/PondKit/Sources/"
APP = "ios/Pond/"
MINI = "ios/Pond/MiniApps/"
SHELL = "ios/Pond/Shell/"


def modules(text):
    return [module for _, module in tool.imports(text)]


class ImportTests(unittest.TestCase):
    def test_the_ways_an_import_can_be_written(self):
        self.assertEqual(tool.imports("import Foundation\n"), [(1, "Foundation")])
        for line, module in (
            ("@testable import InstaDuckCore", "InstaDuckCore"),
            ("@preconcurrency import UserNotifications", "UserNotifications"),
            ("@_exported import PondCore", "PondCore"),
            ("@_spi(Internal) @testable import DailyCore", "DailyCore"),
            ("public import LiftCore", "LiftCore"),
            ("@testable internal import LiftCore", "LiftCore"),
            ("import struct InstaDuckCore.Photo", "InstaDuckCore"),
            ("import class UIKit.UIImage", "UIKit"),
            ("import func Darwin.fsync", "Darwin"),
            ("import typealias PondCore.MemberID", "PondCore"),
            ("import UIKit.UIGestureRecognizerSubclass", "UIKit"),
            ("\t  import   Nuke", "Nuke"),
            ("import Foundation // for Data", "Foundation"),
            ("import Foundation /* for Data */", "Foundation"),
        ):
            self.assertEqual(modules(line + "\n"), [module], line)

    def test_the_name_on_the_next_line_counts(self):
        # The compiler takes both, so the check has to: a rule that a line break gets around
        # is no rule.
        self.assertEqual(tool.imports("import\n  InstaDuckCore\n"), [(2, "InstaDuckCore")])
        self.assertEqual(tool.imports("@testable import\n\n\tstruct\n  DailyCore.Moment\n"), [(4, "DailyCore")])
        self.assertEqual(modules("import // why\n  UIKit\nimport /* why */\n  Nuke\n"), ["UIKit", "Nuke"])

    def test_the_name_in_backticks_counts(self):
        self.assertEqual(tool.imports("import `InstaDuckCore`\n"), [(1, "InstaDuckCore")])
        self.assertEqual(modules("public import struct `DailyCore`.Moment\nimport\n`UIKit`\n"), ["DailyCore", "UIKit"])

    def test_several_on_a_line_and_the_line_each_is_on(self):
        text = "// A file.\n\nimport Foundation; import Observation\n\n\n@testable\nimport DailyCore\n"
        self.assertEqual(tool.imports(text), [(3, "Foundation"), (3, "Observation"), (7, "DailyCore")])

    def test_an_import_inside_a_condition_counts(self):
        text = "import Foundation\n#if canImport(UIKit)\n  import UIKit\n#elseif os(Linux)\nimport Glibc\n#endif\n"
        self.assertEqual(tool.imports(text), [(1, "Foundation"), (3, "UIKit"), (5, "Glibc")])

    def test_whitespace_that_is_not_a_space_or_a_tab_does_not_hide_an_import(self):
        # Swift also takes a form feed and a vertical tab as whitespace.
        text = "\fimport UIKit\n\vimport Security\n@testable\fimport DailyCore\npublic\vimport LiftCore\n"
        self.assertEqual(tool.imports(text), [(1, "UIKit"), (2, "Security"), (3, "DailyCore"), (4, "LiftCore")])

    def test_comments_do_not_count(self):
        text = (
            "// import UIKit\n"
            "/// import SwiftUI in the caller\n"
            "/* import AVFoundation */\n"
            "/*\nimport Security\n*/\n"
            "/* outer /* inner */\nimport Nuke\nstill a comment */\n"
            "import Foundation\n")
        self.assertEqual(tool.imports(text), [(10, "Foundation")])

    def test_text_in_strings_does_not_count(self):
        text = (
            'let a = "import UIKit"\n'
            'let b = """\nimport SwiftUI\n"""\n'
            'let c = #"x"; import Security; let y = "z"#\n'
            'let d = #"""\nimport Nuke\n"""#\n'
            "import Foundation\n")
        self.assertEqual(tool.imports(text), [(9, "Foundation")])

    def test_a_string_cannot_start_a_comment_that_hides_an_import(self):
        # A glob and a URL both hold what would open a comment anywhere else.
        text = 'let glob = "Sources/**/*.swift"\nlet url = "https://example.com"\nimport UIKit\nlet done = "*/"\n'
        self.assertEqual(tool.imports(text), [(3, "UIKit")])
        self.assertEqual(modules('let quote = "say \\"/*\\" twice"\nimport UIKit\n'), ["UIKit"])
        self.assertEqual(modules('let raw = #"a \\ " /* "#\nimport UIKit\n'), ["UIKit"])

    def test_a_comment_cannot_start_a_string_that_hides_an_import(self):
        self.assertEqual(modules('// it\'s "quoted\nimport UIKit\n'), ["UIKit"])
        self.assertEqual(modules('/* """ */\nimport UIKit\n'), ["UIKit"])
        self.assertEqual(modules('let broken = "never closed\nimport UIKit\n'), ["UIKit"])

    def test_code_inside_a_string_is_followed_back_out(self):
        text = 'let a = "\\(names.map { "<\\($0)>" }.joined(separator: ")(")) /* "\nimport UIKit\n'
        self.assertEqual(tool.imports(text), [(2, "UIKit")])
        text = 'let b = """\n  \\(count(of: "x")) import SwiftUI\n  """\nimport Foundation\n'
        self.assertEqual(tool.imports(text), [(4, "Foundation")])
        self.assertEqual(modules('let c = #"\\#(n) \\(not code) " import Nuke"#\nimport Foundation\n'), ["Foundation"])

    def test_words_that_only_look_like_an_import(self):
        text = (
            "let important = 1\n"
            "importer.run()\n"
            "func reimport() {}\n"
            "#if canImport(UIKit)\n#endif\n"
            "library.import(photos)\n"
            "start(\n    import: true\n)\n"
            "case .import:\n")
        self.assertEqual(tool.imports(text), [])

    def test_blanking_keeps_every_line_where_it_was(self):
        text = 'a /* x\ny */ b "s" // c\n"""\nq\n""" d\n'
        blanked = tool.code_only(text)
        self.assertEqual(len(blanked), len(text))
        self.assertEqual(blanked.count("\n"), text.count("\n"))
        self.assertEqual(blanked.split(), ["a", "b", "d"])


class TreeCase(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.root, True)

    def write(self, name, text):
        path = os.path.join(self.root, *name.split("/"))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as out:
            out.write(text)

    def found(self):
        return tool.Check(self.root).violations

    def lines(self):
        return ["%s:%d" % (name, line) for name, line, _ in self.found()]


class PackageTests(TreeCase):
    def test_what_core_targets_may_import(self):
        self.write(SOURCES + "PondCore/HTTP/HTTPTransport.swift",
                   "import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\nimport Observation\nimport Dispatch\n")
        self.write(SOURCES + "InstaDuckCore/Feed.swift", "import Foundation\nimport PondCore\nimport Observation\n")
        self.write(SOURCES + "DailyCore/Moment.swift", "import PondCore\n")
        self.write(SOURCES + "GroceryCore/List.swift", "import Foundation\nimport PondCore\n")
        check = tool.Check(self.root)
        self.assertEqual(check.violations, [])
        self.assertIn("ios/Packages/PondKit/Sources: 4 targets (DailyCore, GroceryCore, InstaDuckCore, PondCore), 4 files", check.notes)

    def test_pond_core_imports_no_mini_app(self):
        self.write(SOURCES + "PondCore/Shell/ShellModel.swift", "import Foundation\nimport InstaDuckCore\n")
        self.write(SOURCES + "InstaDuckCore/Feed.swift", "import PondCore\n")
        ((name, line, message),) = self.found()
        self.assertEqual((name, line), (SOURCES + "PondCore/Shell/ShellModel.swift", 2))
        self.assertIn("PondCore imports InstaDuckCore", message)
        self.assertIn("may import none of them", message)

    def test_no_core_imports_another_mini_apps_core(self):
        self.write(SOURCES + "DailyCore/Moment.swift", "import PondCore\nimport InstaDuckCore\n")
        self.write(SOURCES + "LiftCore/Log.swift", "import PondCore\n\n@testable import QuestionsCore\n")
        self.write(SOURCES + "QuestionsCore/Pick.swift", "import struct DailyCore.Moment\n")
        self.assertEqual(self.lines(), [
            SOURCES + "DailyCore/Moment.swift:2", SOURCES + "LiftCore/Log.swift:3", SOURCES + "QuestionsCore/Pick.swift:1"])
        for _, _, message in self.found():
            self.assertIn("never another mini app's Core", message)

    def test_no_core_imports_a_screen_or_device_framework(self):
        banned = ["SwiftUI", "UIKit", "UserNotifications", "AVFoundation", "Security", "Nuke"]
        for number, module in enumerate(banned):
            self.write(SOURCES + "DailyCore/File%d.swift" % number, "import Foundation\nimport %s\n" % module)
            self.write(SOURCES + "PondCore/File%d.swift" % number, "#if canImport(%s)\nimport %s\n#endif\n" % (module, module))
        found = self.found()
        self.assertEqual(len(found), 2 * len(banned))
        self.assertEqual({line for _, line, _ in found}, {2})
        self.assertEqual({message.split(":")[0] for _, _, message in found},
                         {"%s imports %s" % (target, module) for target in ("DailyCore", "PondCore") for module in banned})
        self.assertTrue(all("builds on Linux" in message for _, _, message in found))

    def test_anything_else_is_refused_with_the_list_of_what_is_allowed(self):
        self.write(SOURCES + "LiftCore/Log.swift", "import Combine\n")
        ((_, _, message),) = self.found()
        self.assertIn("LiftCore imports Combine: a Core target may import only ", message)
        self.assertIn("Foundation", message)
        self.assertIn("PondCore", message)

    def test_tests_and_build_output_are_not_sources(self):
        self.write("ios/Packages/PondKit/Tests/DailyCoreTests/MomentTests.swift", "import XCTest\n@testable import DailyCore\n")
        self.write(SOURCES + "DailyCore/.build/checkouts/Thing.swift", "import UIKit\n")
        self.write(SOURCES + "DailyCore/Resources/notes.txt", "import UIKit\n")
        self.write(SOURCES + "DailyCore/Moment.swift", "import PondCore\n")
        self.assertEqual(self.found(), [])


class MiniAppTests(TreeCase):
    def test_what_a_mini_apps_views_may_import(self):
        for folder in ("InstaDuck", "Daily", "Questions", "Lift", "Grocery"):
            self.write(MINI + folder + "/Features/Deep/View.swift",
                       "import SwiftUI\nimport UIKit\nimport MapKit\nimport Nuke\nimport NukeUI\nimport PondCore\nimport %sCore\n" % folder)
        check = tool.Check(self.root)
        self.assertEqual(check.violations, [])
        self.assertIn("ios/Pond/MiniApps: 5 folders (Daily, Grocery, InstaDuck, Lift, Questions), 5 files", check.notes)

    def test_a_mini_app_does_not_import_another_mini_apps_core(self):
        self.write(MINI + "Daily/DailyView.swift", "import SwiftUI\nimport DailyCore\nimport InstaDuckCore\n")
        self.write(MINI + "InstaDuck/Features/Feed/FeedView.swift", "import SwiftUI\n@testable import LiftCore\n")
        self.write(MINI + "Lift/LiftView.swift", "import SwiftUI\nimport LiftCore\n")
        found = self.found()
        self.assertEqual([(name, line) for name, line, _ in found],
                         [(MINI + "Daily/DailyView.swift", 3), (MINI + "InstaDuck/Features/Feed/FeedView.swift", 2)])
        self.assertIn("MiniApps/Daily imports InstaDuckCore", found[0][2])
        self.assertIn("PondCore and DailyCore", found[0][2])
        self.assertIn("MiniApps/InstaDuck imports LiftCore", found[1][2])

    def test_a_core_that_exists_only_as_a_package_target_is_known_too(self):
        self.write(SOURCES + "TriviaCore/Trivia.swift", "import PondCore\n")
        self.write(MINI + "Daily/DailyView.swift", "import TriviaCore\n")
        ((_, _, message),) = self.found()
        self.assertIn("not another mini app's Core", message)

    def test_a_package_from_outside_is_a_decision_not_an_accident(self):
        self.write(MINI + "Daily/DailyView.swift", "import SwiftUI\nimport Alamofire\nimport NukeExtensions\n")
        found = self.found()
        self.assertEqual([line for _, line, _ in found], [2, 3])
        self.assertIn("MiniApps/Daily imports Alamofire: not a system framework this check knows", found[0][2])

    def test_a_file_in_no_mini_apps_folder_gets_no_core(self):
        self.write(MINI + "Shared.swift", "import SwiftUI\nimport PondCore\nimport DailyCore\n")
        ((name, line, message),) = self.found()
        self.assertEqual((name, line), (MINI + "Shared.swift", 3))
        self.assertIn("outside every mini app's folder", message)


class ShellTests(TreeCase):
    def test_the_shell_knows_mini_apps_only_in_its_registry(self):
        every = "import SwiftUI\nimport PondCore\nimport InstaDuckCore\nimport DailyCore\nimport QuestionsCore\nimport LiftCore\n"
        self.write(SHELL + "Registry.swift", every)
        self.write(SHELL + "ShellView.swift", "import SwiftUI\nimport PondCore\nimport UserNotifications\nimport Security\n")
        self.write(MINI + "Daily/Daily+Registration.swift", "import SwiftUI\nimport PondCore\nimport DailyCore\n")
        check = tool.Check(self.root)
        self.assertEqual(check.violations, [])
        self.assertIn("ios/Pond/Shell: 2 files", check.notes)

    def test_any_other_shell_file_importing_a_mini_app_is_reported(self):
        self.write(SHELL + "ShellView.swift", "import SwiftUI\nimport PondCore\nimport DailyCore\n")
        self.write(SHELL + "Onboarding/JoinView.swift", "import SwiftUI\n#if DEBUG\n@testable import InstaDuckCore\n#endif\n")
        self.write(SHELL + "RegistryView.swift", "import GroceryCore\n")
        self.write(SHELL + "Settings/Registry.swift", "import QuestionsCore\n")
        self.write(SHELL + "PondSettingsView.swift", "import\n  `LiftCore`\n")
        self.assertEqual(self.lines(), [
            SHELL + "PondSettingsView.swift:2", SHELL + "RegistryView.swift:1", SHELL + "ShellView.swift:3",
            SHELL + "Onboarding/JoinView.swift:3", SHELL + "Settings/Registry.swift:1"])
        self.assertTrue(all(message.endswith("only Shell/Registry.swift may import a mini app's Core")
                            for _, _, message in self.found()))

    def test_a_mini_app_does_not_register_itself_from_the_shell(self):
        # Daily+Registration.swift belongs in MiniApps/Daily, where importing DailyCore already
        # passes. In Shell it is one more file that knows a mini app.
        self.write(SHELL + "Daily+Registration.swift", "import SwiftUI\nimport PondCore\nimport DailyCore\n")
        self.write(SHELL + "Registrations/Lift+Registration.swift", "import LiftCore\n")
        self.assertEqual(self.lines(), [SHELL + "Daily+Registration.swift:3", SHELL + "Registrations/Lift+Registration.swift:1"])


class ShellAfterTheSplitTests(TreeCase):
    """Until pull request 7 five Shell files were let through by name while they read the one
    model that lived in InstaDuckCore. The model is split and the list is gone."""

    def test_no_shell_file_is_let_through_by_name_any_more(self):
        self.assertFalse(hasattr(tool, "SHELL_FOR_NOW"))
        once_listed = ["AppConfig.swift", "PondApp.swift", "RootView.swift",
                       "Onboarding/ChooseMemberView.swift", "Onboarding/WelcomeView.swift"]
        for name in once_listed:
            self.write(SHELL + name, "import InstaDuckCore\nimport PondCore\nimport SwiftUI\n")
        check = tool.Check(self.root)
        self.assertEqual(sorted(name for name, _, _ in check.violations), sorted(SHELL + name for name in once_listed))
        self.assertEqual({line for _, line, _ in check.violations}, {1})
        self.assertIn("ios/Pond/Shell: 5 files", check.notes)

    def test_the_registry_is_the_exception_by_its_whole_path(self):
        self.write(SHELL + "Registry.swift", "import InstaDuckCore\nimport PondCore\nimport SwiftUI\n")
        self.write(SHELL + "Settings/RootView.swift", "import InstaDuckCore\n")
        self.write(MINI + "Daily/Registry.swift", "import InstaDuckCore\n")
        self.assertEqual(self.lines(), [MINI + "Daily/Registry.swift:1", SHELL + "Settings/RootView.swift:1"])


class SharedTests(TreeCase):
    """ios/Pond outside MiniApps and Shell: what the shell and every mini app share."""

    def test_what_shared_code_may_import(self):
        self.write(APP + "Design/Theme.swift", "import CoreText\nimport SwiftUI\n")
        self.write(APP + "Design/Format.swift", "import Foundation\nimport PondCore\n")
        self.write(APP + "Components/AvatarView.swift", "import SwiftUI\nimport PondCore\nimport NukeUI\nimport Nuke\n")
        check = tool.Check(self.root)
        self.assertEqual(check.violations, [])
        self.assertIn("ios/Pond outside MiniApps and Shell: 3 files", check.notes)

    def test_shared_code_imports_no_mini_apps_core(self):
        self.write(APP + "Components/AvatarView.swift", "import InstaDuckCore\nimport PondCore\nimport SwiftUI\n")
        self.write(APP + "Design/Format.swift", "import Foundation\n@testable import DailyCore\n")
        self.write(APP + "Components/Rows/DayRow.swift", "import SwiftUI\n\nimport struct LiftCore.Day\n")
        found = self.found()
        self.assertEqual(self.lines(), [
            APP + "Components/AvatarView.swift:1", APP + "Components/Rows/DayRow.swift:3", APP + "Design/Format.swift:2"])
        self.assertEqual([message.split(":")[0] for _, _, message in found], [
            "Components imports InstaDuckCore", "Components imports LiftCore", "Design imports DailyCore"])
        self.assertTrue(all("may not lean on one mini app" in message for _, _, message in found))

    def test_a_folder_added_beside_them_gets_the_rule_without_being_named(self):
        self.write(APP + "Widgets/Countdown.swift", "import SwiftUI\nimport QuestionsCore\n")
        self.write(APP + "Launch.swift", "import GroceryCore\n")
        found = self.found()
        self.assertEqual(self.lines(), [APP + "Launch.swift:1", APP + "Widgets/Countdown.swift:2"])
        self.assertEqual([message.split(":")[0] for _, _, message in found], [
            "a file directly in ios/Pond imports GroceryCore", "Widgets imports QuestionsCore"])

    def test_a_package_from_outside_is_a_decision_here_too(self):
        self.write(APP + "Components/Chart.swift", "import SwiftUI\nimport Lottie\n")
        (name, line, message), = self.found()
        self.assertEqual((name, line), (APP + "Components/Chart.swift", 2))
        self.assertIn("not a system framework this check knows", message)

    def test_a_mini_apps_and_the_shells_files_are_not_looked_at_twice(self):
        self.write(MINI + "InstaDuck/FeedView.swift", "import SwiftUI\nimport PondCore\nimport InstaDuckCore\n")
        self.write(SHELL + "Registry.swift", "import InstaDuckCore\n")
        self.write(APP + "Design/Theme.swift", "import SwiftUI\n")
        check = tool.Check(self.root)
        self.assertEqual(check.violations, [])
        self.assertEqual(check.files, 3)
        self.assertIn("ios/Pond outside MiniApps and Shell: 1 file", check.notes)


class ReadingTests(TreeCase):
    def write_bytes(self, name, data):
        path = os.path.join(self.root, *name.split("/"))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as out:
            out.write(data)

    def test_a_byte_order_mark_does_not_hide_the_first_import(self):
        # Some editors put one at the start of a file. The compiler ignores it; read as plain
        # UTF-8 it is a character in front of `import`, and the first line was not seen.
        mark = b"\xef\xbb\xbf"
        self.write_bytes(SHELL + "ShellView.swift", mark + b"import InstaDuckCore\nimport SwiftUI\n")
        self.write_bytes(APP + "Components/AvatarView.swift", mark + b"import InstaDuckCore\n")
        self.write_bytes(MINI + "Daily/DailyView.swift", mark + b"import LiftCore\n")
        self.write_bytes(SOURCES + "PondCore/Space.swift", mark + b"import SwiftUI\n")
        self.write_bytes(SOURCES + "PondCore/Member.swift", mark + b"import Foundation\n")
        self.assertEqual(self.lines(), [
            SOURCES + "PondCore/Space.swift:1", MINI + "Daily/DailyView.swift:1",
            SHELL + "ShellView.swift:1", APP + "Components/AvatarView.swift:1"])

    def test_bytes_that_are_not_text_do_not_stop_the_run(self):
        self.write_bytes(SHELL + "ShellView.swift", b"import DailyCore\n// \xff\xfe\n")
        self.assertEqual(self.lines(), [SHELL + "ShellView.swift:1"])


class RunTests(TreeCase):
    def run_it(self, root):
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            code = tool.main(["--root", root])
        return code, said.getvalue().splitlines()

    def test_a_tree_without_the_folders_passes_and_says_so(self):
        self.write("ios/Packages/InstaDuckCore/Sources/InstaDuckCore/InstaDuckModel.swift", "import Foundation\n")
        code, said = self.run_it(self.root)
        self.assertEqual(code, 0)
        self.assertEqual(said, [
            "ios/Packages/PondKit/Sources: not there yet, nothing to check",
            "ios/Pond/MiniApps: not there yet, nothing to check",
            "ios/Pond/Shell: not there yet, nothing to check",
            "boundaries: 0 Swift files checked, no violations",
        ])

    def test_violations_are_printed_as_path_line_message_and_fail_the_run(self):
        self.write(SOURCES + "DailyCore/Moment.swift", "import PondCore\nimport SwiftUI\n")
        self.write(MINI + "Lift/LiftView.swift", "import SwiftUI\n\n\nimport DailyCore\n")
        self.write(SHELL + "ShellView.swift", "import LiftCore\n")
        code, said = self.run_it(self.root)
        self.assertEqual(code, 1)
        self.assertIn("ios/Packages/PondKit/Sources/DailyCore/Moment.swift:2: DailyCore imports SwiftUI: "
                      "Core targets are logic that builds on Linux; screens and device frameworks belong in ios/Pond", said)
        self.assertTrue(any(line.startswith("ios/Pond/MiniApps/Lift/LiftView.swift:4: MiniApps/Lift imports DailyCore: ") for line in said))
        self.assertTrue(any(line.startswith("ios/Pond/Shell/ShellView.swift:1: Shell imports LiftCore: ") for line in said))
        self.assertEqual(said[-1], "boundaries: 3 violations in 3 Swift files")

    def test_a_root_that_is_not_there_is_an_error_of_its_own(self):
        code, said = self.run_it(os.path.join(self.root, "nowhere"))
        self.assertEqual(code, 2)


if __name__ == "__main__":
    unittest.main()
