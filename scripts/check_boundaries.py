#!/usr/bin/env python3
"""Checks which Swift module imports which, so one mini app cannot lean on another.

    python3 scripts/check_boundaries.py              # this repository
    python3 scripts/check_boundaries.py --root DIR   # another tree

The rules are those of docs/design/lean.md, section 1:

  ios/Packages/PondKit/Sources/<Target>/
      PondCore may import only modules that exist on Linux and on an iPhone alike (NEUTRAL
      below). Every other target may import those and PondCore. So no Core target imports
      another mini app's Core, and none imports SwiftUI, UIKit, UserNotifications, AVFoundation,
      Security or Nuke: the whole package builds and is tested on Linux.

  ios/Pond/MiniApps/<X>/
      A file may import system frameworks, Nuke, NukeUI, PondCore and <X>Core, nothing else.
      The folder InstaDuck goes with InstaDuckCore, Daily with DailyCore, and so on.

  ios/Pond/Shell/
      No file imports a mini app's Core, except Registry.swift: that is where the shell is told
      which mini apps exist. A mini app registers itself from its own folder under MiniApps.

  ios/Pond/ outside MiniApps and Shell (Design, Components, and any folder added beside them)
      What every mini app and the shell share. A file may import system frameworks, Nuke, NukeUI
      and PondCore, and no mini app's Core: a shared view that needs something of one mini app
      is that mini app's view and belongs in its folder, or takes the thing as a parameter.

Every import counts, whatever it is written with (@testable, public, `import struct A.B`, the
name on the next line or in backticks) and wherever it stands (inside #if as well). Text in
comments and in strings does not count.

Each violation is printed as path:line: message, and the exit code is 1 when there is one.
A folder that does not exist yet is said to be missing and is not an error. A file that starts
with a byte order mark is read like any other. Standard library only.
"""

import argparse
import os
import re
import sys

PACKAGE_SOURCES = "ios/Packages/PondKit/Sources"
APP = "ios/Pond"
MINI_APPS = APP + "/MiniApps"
SHELL = APP + "/Shell"
REGISTRY = SHELL + "/Registry.swift"

# Modules that are the same thing on Linux and on an iPhone, or the C library under the name it
# has on each. A Core target may import these; anything else would stop it building on Linux or
# would let screen or device code into the logic.
NEUTRAL = frozenset("""
    Foundation FoundationEssentials FoundationNetworking Observation Dispatch
    Swift Synchronization RegexBuilder Glibc Musl Darwin
""".split())

# The Core targets of the plan. Others are found by looking: every folder under the package's
# Sources, and <X>Core for every folder under MiniApps.
KNOWN_CORES = frozenset("PondCore InstaDuckCore DailyCore QuestionsCore LiftCore GroceryCore".split())
SHARED_CORE = "PondCore"

# Named in the design as never belonging in a Core target. The rule above already refuses them;
# the list only makes the message say why.
NOT_FOR_CORE = frozenset("SwiftUI UIKit UserNotifications AVFoundation Security Nuke NukeUI".split())

# The only packages from outside that the app's views may import.
THIRD_PARTY = frozenset("Nuke NukeUI".split())

# Apple's frameworks a view file may import. A list and not "anything unknown": an unknown name
# is as likely to be a new dependency as a framework, and a new dependency should be a decision.
# A framework that is missing here is added here.
SYSTEM = NEUTRAL | frozenset("""
    SwiftUI UIKit Combine CoreGraphics CoreText CoreImage CoreLocation CoreMotion CoreHaptics
    CoreMedia CoreVideo CoreData CoreServices CoreSpotlight CoreTransferable CoreML CoreAudio
    QuartzCore ImageIO UniformTypeIdentifiers MapKit Photos PhotosUI AVFoundation AVKit AVFAudio
    AudioToolbox MediaPlayer UserNotifications BackgroundTasks Security CryptoKit LocalAuthentication
    AuthenticationServices StoreKit WidgetKit ActivityKit AppIntents Intents Charts TipKit SwiftData
    Symbols SafariServices WebKit MessageUI LinkPresentation QuickLook PDFKit PencilKit Vision
    VisionKit NaturalLanguage Translation Speech Accelerate simd Metal MetalKit Network
    SystemConfiguration MetricKit os OSLog EventKit Contacts ContactsUI HealthKit GameKit SpriteKit
    SceneKit DeveloperToolsSupport Accessibility
""".split())

STRING_START = re.compile(r'(#*)("""|")')
IMPORT = re.compile(
    r"(?:^|[;{}])[ \t\f\v]*"                                         # where a statement starts
    r"(?:@[A-Za-z_]\w*(?:\([^)\n]*\))?[ \t\f\v]*)*"                  # @testable, @_spi(Name), ...
    r"(?:(?:public|package|internal|fileprivate|private)[ \t\f\v]+)?"
    r"import\s+"                                                     # the name may be on the next line
    r"(?:(?:typealias|struct|class|enum|protocol|actor|let|var|func|macro)\s+)?"
    r"`?([A-Za-z_]\w*)",                                             # the module; A.B is module A
    re.MULTILINE)


def code_only(text):
    """The source with every comment and every string blanked out, line for line.

    Comments nest in Swift, strings can hold "/*" and "//" (a glob, a URL), and a string can hold
    code again inside \\( ). All three are followed, because an import hidden by a misread
    comment is a hole in the check."""
    out = list(text)
    end = len(text)
    waiting = []  # strings whose \( ... ) we are inside: [hashes, is multi-line, open parentheses]

    def blank(start, stop):
        for at in range(start, stop):
            if out[at] != "\n":
                out[at] = " "

    def string(start, hashes, multiline):
        """Blanks a string's text from `start`; returns where code goes on."""
        close = ('"""' if multiline else '"') + hashes
        escape = "\\" + hashes
        at = start
        while at < end:
            if text.startswith(close, at):
                blank(start, at + len(close))
                return at + len(close)
            if text.startswith(escape, at):
                after = at + len(escape)
                if text.startswith("(", after):
                    blank(start, after + 1)
                    waiting.append([hashes, multiline, 1])
                    return after + 1
                at = after + 1
                continue
            if text[at] == "\n" and not multiline:
                break  # not closed on its line: not a string we understand, stop blanking here
            at += 1
        blank(start, at)
        return at

    at = 0
    while at < end:
        if text.startswith("//", at):
            stop = text.find("\n", at)
            stop = end if stop < 0 else stop
            blank(at, stop)
            at = stop
        elif text.startswith("/*", at):
            depth, stop = 1, at + 2
            while stop < end and depth:
                if text.startswith("/*", stop):
                    depth, stop = depth + 1, stop + 2
                elif text.startswith("*/", stop):
                    depth, stop = depth - 1, stop + 2
                else:
                    stop += 1
            blank(at, stop)
            at = stop
        elif text[at] in '"#' and STRING_START.match(text, at):
            opening = STRING_START.match(text, at)
            blank(at, opening.end())
            at = string(opening.end(), opening.group(1), opening.group(2) == '"""')
        elif waiting and text[at] == "(":
            waiting[-1][2] += 1
            at += 1
        elif waiting and text[at] == ")":
            waiting[-1][2] -= 1
            at += 1
            if waiting[-1][2] == 0:
                hashes, multiline, _ = waiting.pop()
                at = string(at, hashes, multiline)
        else:
            at += 1
    return "".join(out)


def imports(text):
    """[(line, module)] for every import statement in a Swift source."""
    code = code_only(text)
    return [(code.count("\n", 0, found.start(1)) + 1, found.group(1)) for found in IMPORT.finditer(code)]


def swift_files(folder):
    """Every .swift file under a folder, in a fixed order. Build output is not source."""
    found = []
    for where, folders, names in os.walk(folder):
        folders[:] = sorted(name for name in folders if not name.startswith(".") and name != "build")
        found += [os.path.join(where, name) for name in sorted(names) if name.endswith(".swift")]
    return found


def subfolders(folder):
    return sorted(name for name in os.listdir(folder)
                  if os.path.isdir(os.path.join(folder, name)) and not name.startswith("."))


def listed(names):
    return ", ".join(sorted(names))


def count(number, word):
    return "%d %s%s" % (number, word, "" if number == 1 else "s")


class Check:
    """One run over a tree: what was looked at (`notes`) and what is wrong (`violations`)."""

    def __init__(self, root):
        self.root = os.path.abspath(root)
        self.notes = []
        self.violations = []  # (path relative to the root, line, message)
        self.files = 0
        sources, mini_apps = self.path(PACKAGE_SOURCES), self.path(MINI_APPS)
        self.targets = subfolders(sources) if os.path.isdir(sources) else []
        self.folders = subfolders(mini_apps) if os.path.isdir(mini_apps) else []
        cores = KNOWN_CORES | set(self.targets) | {name + "Core" for name in self.folders}
        self.mini_cores = cores - {SHARED_CORE}
        self.package()
        self.mini_apps()
        self.shell()
        self.shared()

    def path(self, relative):
        return os.path.join(self.root, *relative.split("/"))

    def each_import(self, folder, skipping=()):
        for path in swift_files(folder):
            if os.path.relpath(path, self.root).replace(os.sep, "/").startswith(skipping):
                continue
            self.files += 1
            # utf-8-sig: a byte order mark in front of the first import would otherwise hide it.
            with open(path, encoding="utf-8-sig", errors="replace") as source:
                text = source.read()
            name = os.path.relpath(path, self.root).replace(os.sep, "/")
            for line, module in imports(text):
                yield path, name, line, module

    def missing(self, relative):
        if os.path.isdir(self.path(relative)):
            return False
        self.notes.append("%s: not there yet, nothing to check" % relative)
        return True

    def package(self):
        if self.missing(PACKAGE_SOURCES):
            return
        before = self.files
        for target in self.targets:
            allowed = NEUTRAL if target == SHARED_CORE else NEUTRAL | {SHARED_CORE}
            for _, name, line, module in self.each_import(os.path.join(self.path(PACKAGE_SOURCES), target)):
                if module in allowed or module == target:
                    continue
                if module in self.mini_cores and target == SHARED_CORE:
                    why = "PondCore is underneath every mini app and may import none of them"
                elif module in self.mini_cores:
                    why = "a Core target may import PondCore, never another mini app's Core"
                elif module in NOT_FOR_CORE:
                    why = "Core targets are logic that builds on Linux; screens and device frameworks belong in ios/Pond"
                else:
                    why = "a Core target may import only %s" % listed(allowed)
                self.violations.append((name, line, "%s imports %s: %s" % (target, module, why)))
        self.notes.append("%s: %s (%s), %s" % (
            PACKAGE_SOURCES, count(len(self.targets), "target"), listed(self.targets) or "none",
            count(self.files - before, "file")))

    def mini_apps(self):
        if self.missing(MINI_APPS):
            return
        before = self.files
        top = self.path(MINI_APPS)
        for _, name, line, module in self.each_import(top):
            inside = name[len(MINI_APPS) + 1:].split("/")
            # A file directly in MiniApps belongs to no mini app, so it gets no Core of its own.
            own = inside[0] + "Core" if len(inside) > 1 else None
            if module in SYSTEM or module in THIRD_PARTY or module == SHARED_CORE or module == own:
                continue
            may = "PondCore and %s" % own if own else "PondCore"
            if module in self.mini_cores:
                why = "these views may use %s, not another mini app's Core" % may
            else:
                why = ("not a system framework this check knows, and not Nuke, NukeUI, %s "
                       "(a real system framework is added to SYSTEM in scripts/check_boundaries.py)" % may.replace(" and ", " or "))
            self.violations.append((name, line, "%s imports %s: %s" % (
                MINI_APPS.split("/")[-1] + "/" + inside[0] if own else "a file outside every mini app's folder", module, why)))
        self.notes.append("%s: %s (%s), %s" % (
            MINI_APPS, count(len(self.folders), "folder"), listed(self.folders) or "none",
            count(self.files - before, "file")))

    def shell(self):
        if self.missing(SHELL):
            return
        before = self.files
        for _, name, line, module in self.each_import(self.path(SHELL)):
            if module not in self.mini_cores or name == REGISTRY:
                continue
            self.violations.append((name, line, (
                "Shell imports %s: only %s may import a mini app's Core" % (module, REGISTRY[len("ios/Pond/"):]))))
        self.notes.append("%s: %s" % (SHELL, count(self.files - before, "file")))

    def shared(self):
        """Everything of the app target that is neither a mini app's nor the shell's."""
        top = self.path(APP)
        if not os.path.isdir(top):
            return  # the two folders above have already been said to be missing
        own = (MINI_APPS + "/", SHELL + "/")
        before, folders = self.files, set()
        for _, name, line, module in self.each_import(top, skipping=own):
            inside = name[len(APP) + 1:].split("/")
            where = inside[0] if len(inside) > 1 else "a file directly in %s" % APP
            folders.add(where)
            if module in SYSTEM or module in THIRD_PARTY or module == SHARED_CORE:
                continue
            if module in self.mini_cores:
                why = ("what the shell and every mini app share may not lean on one mini app; move the "
                       "part that needs it into %s/<that mini app>, or take what it needs as a parameter" % MINI_APPS)
            else:
                why = ("not a system framework this check knows, and not Nuke, NukeUI or PondCore "
                       "(a real system framework is added to SYSTEM in scripts/check_boundaries.py)")
            self.violations.append((name, line, "%s imports %s: %s" % (where, module, why)))
        self.notes.append("%s outside MiniApps and Shell: %s" % (APP, count(self.files - before, "file")))


def main(arguments=None):
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    options = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    options.add_argument("--root", default=here, help="the top of the tree to check (default: this repository)")
    chosen = options.parse_args(arguments)
    if not os.path.isdir(chosen.root):
        print("There is no folder %s." % chosen.root)
        return 2
    check = Check(chosen.root)
    for note in check.notes:
        print(note)
    for name, line, message in check.violations:
        print("%s:%d: %s" % (name, line, message))
    if check.violations:
        print("boundaries: %s in %s" % (count(len(check.violations), "violation"), count(check.files, "Swift file")))
        return 1
    print("boundaries: %s checked, no violations" % count(check.files, "Swift file"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
