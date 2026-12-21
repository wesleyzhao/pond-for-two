#!/usr/bin/env python3
"""What the testflight workflow (.github/workflows/testflight.yml) tells whoever started it.

Whoever starts a run may be able to read only two things of it afterwards: the name and
conclusion of every step, and the annotations of every job. No log, no artifact. So everything
worth knowing about a run is said here as annotations, the lines GitHub's runner turns the
workflow commands `::notice` and `::error` into. The workflow's own steps stay a few lines of
shell; what they find is put into words here, where scripts/test_testflight_report.py can check
it on any machine.

    python3 scripts/testflight_report.py preflight [upload|status]
        Are the repository secrets there and shaped like what they are, and does
        testflight.json name an app? One ::error:: with everything that is wrong, or nothing.
    ... 2>&1 | python3 scripts/testflight_report.py stamp <notes>/progress.txt
        Passes the upload script's lines on and writes each down with the time it came. No
        line it passes on can be taken for a workflow command by the runner.
    python3 scripts/testflight_report.py status <file with the status script's output> <its exit code> [upload|status]
        One ::notice title=status:: with the newest builds, or one ::error:: that also says
        what the script's shortest answers mean. The last word says what the look was for.
    python3 scripts/testflight_report.py uploaded <notes>
        One ::notice title=uploaded:: with what was sent and how long it took.
    python3 scripts/testflight_report.py failed <notes>
        ::error:: annotations: which phase failed and what the upload script said, the errors
        of the logs without repeats, and the last 25 lines of the failing log.

<notes> is a folder outside the tree that the workflow makes: progress.txt (written by `stamp`)
and xcode.txt (what `xcodebuild -version` and `sw_vers` said).

Three rules hold for every line this file prints:
  - the team id, the key id and the Issuer ID are replaced by what they are, and so is any line
    of the private key, which nothing here reads on purpose, and anything shaped like a sign-in
    token, which is made from that key and opens App Store Connect for up to twenty minutes;
  - a path inside the repository is written from its top, so no annotation depends on where a
    runner keeps its checkout or what the repository is called;
  - GitHub keeps at most 10 annotations of a level per step and 50 per job, so related lines
    share one annotation, and each stays under ROOM characters.

Standard library only, and nothing newer than the Python that comes with Xcode.
"""

import json
import os
import plistlib
import re
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONFIG_NAME = "testflight.json"

# The most characters of one annotation, and of one line taken from a log.
ROOM = 3800
WIDTH = 300

SECRETS = ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_PRIVATE_KEY", "APPLE_TEAM_ID")
# Asking Apple where the builds stand needs no team.
NEEDED = {"upload": SECRETS, "status": SECRETS[:3]}
IDS = (("APPLE_TEAM_ID", "<team id>"), ("ASC_KEY_ID", "<key id>"), ("ASC_ISSUER_ID", "<issuer id>"))

# What each value looks like when Apple makes it. Only the shape is ever said, never the value.
SHAPES = {
    "ASC_KEY_ID": (re.compile(r"[A-Z0-9]{8,12}\Z"), "a key id (about ten capital letters and digits)"),
    "ASC_ISSUER_ID": (re.compile(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\Z"),
                      "an Issuer ID (36 characters: letters a to f and digits, in five groups with dashes between)"),
    "APPLE_TEAM_ID": (re.compile(r"[A-Z0-9]{10}\Z"), "a team id (ten capital letters and digits)"),
}

STARTED, ENDED = "-- started", "-- ended"
PROGRESS = "==> "
# The first words of the upload script's progress lines that open a phase, in the order the
# phases come. scripts/test_testflight_report.py runs the real script to hold these to its words.
OPENS = (("Installing XcodeGen", "xcodegen"), ("Generating the Xcode project", "xcodegen"),
         ("Building build ", "archive"), ("Signing build ", "export"))
ORDER = ("setup", "xcodegen", "archive", "export")
SENT = " was sent to Apple"

# A line of a log that says what went wrong.
ERROR = re.compile(r"(?:^|[\s:])(?:fatal )?error: |Error Domain=|ITMS-\d+|\*\* [A-Z ]+ FAILED \*\*|^ld: |Undefined symbols?|errSec")
# An error of the export step that is about sending the app, not about signing it.
ABOUT_UPLOAD = re.compile(r"upload|ITMS-|ITunes|ContentDelivery|App Store Connect|bundle version|redundant|already been used|validat", re.I)
# What Xcode's tools put in front of their own lines: the time and the process.
CLOCK = re.compile(r"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+ \S+\[\d+:\d+\] ")

# How the runner finds a workflow command in a line a step prints (actions/runner,
# src/Runner.Common/ActionCommand.cs): "::" at the start once the white space in front is taken
# off, or "##[" anywhere in the line. It compares the way .NET compares words, where a character
# that is not written (a zero-width space, a soft hyphen, a control character) counts for
# nothing, so such characters are looked through here as well.
UNWRITTEN = r"[^\x20-\x7e]"
COMMAND_AT_START = re.compile(r"[^\x21-\x7e]*:%s*:" % UNWRITTEN)
COMMAND_ANYWHERE = re.compile(r"(#%s*#%s*)\[" % (UNWRITTEN, UNWRITTEN))

# What a sign-in token looks like wherever a tool prints one. Apple's tools sign in with a token
# made from the private key: three runs of letters and digits with dots between, the first
# always starting "eyJ". Its first two runs hold the key id and the Issuer ID in another
# spelling, so a token cut short is replaced as well. A request shows a token after the word
# Bearer. No such line has been seen in a log; if one came, the token would still open App Store
# Connect when the annotation is read.
TOKEN = re.compile(r"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{12,}(?:\.[A-Za-z0-9_-]+){0,2}")
BEARER = re.compile(r"(Bearer[ \t]+)[A-Za-z0-9._~+/=-]{20,}", re.I)


# ---- what may be said, and how ----------------------------------------------------------------

def scrub(text, environ=None):
    """The text with the team id, the key id, the Issuer ID, the key's own lines and any sign-in
    token replaced."""
    environ = os.environ if environ is None else environ
    # Tokens first: an id put into the middle of one would leave its two ends standing.
    text = BEARER.sub(lambda found: found.group(1) + "<token>", TOKEN.sub("<token>", text))
    for name, what in IDS:
        value = (environ.get(name) or "").strip()
        if len(value) >= 4:
            text = re.sub(re.escape(value), lambda found, what=what: what, text, flags=re.I)
    for part in (environ.get("ASC_PRIVATE_KEY") or "").replace("\\n", "\n").split():
        if len(part) >= 16 and not part.startswith("-----"):
            text = text.replace(part, "<private key>")
    return text


def tops():
    """Every way the top of the repository can be written, longest first."""
    found = set()
    for path in (os.environ.get("GITHUB_WORKSPACE"), ROOT):
        if path:
            found.update((path.rstrip("/"), os.path.realpath(path)))
    return sorted((path for path in found if len(path) > 1), key=len, reverse=True)


def relative(text):
    """Paths inside the repository from its top, and the home folder as ~."""
    for top in tops():
        text = text.replace(top + "/", "").replace(top, ".")
    home = (os.environ.get("HOME") or "").rstrip("/")
    if len(home) > 1:
        text = text.replace(home + "/", "~/")
    return text


def clean(line, width=WIDTH):
    """One line of a log, fit to be said: no time stamp, no long path, no id, not endless."""
    line = scrub(relative(CLOCK.sub("", line.rstrip()))).replace("\t", "    ")
    return line if len(line) <= width else line[:width - 3] + "..."


def data(text):
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def annotation(level, title, lines):
    """One workflow command. The message's line breaks are written the way the runner wants."""
    text = scrub("\n".join(lines))
    if len(text) > ROOM:
        text = text[:ROOM - 12].rstrip() + "\n(cut here)"
    title = data(scrub(title)).replace(":", "%3A").replace(",", "%2C")
    return "::%s title=%s::%s" % (level, title, data(text))


def say(text):
    print(scrub(text), flush=True)


def harmless(line):
    """One line of someone else's text, fit for the log: the runner takes no command from it.

    A space after "##" breaks the old form of a command wherever it stands, and "| " in front
    breaks the new one, which the runner still finds behind spaces and tabs. A line with neither
    is passed on as it is. An annotation of this file is not passed through here: it is a command,
    and what a build said is only the escaped message of it."""
    line = COMMAND_ANYWHERE.sub(lambda found: found.group(1) + " [", line)
    return "| " + line if COMMAND_AT_START.match(line) else line


def pack(lines, most, room=ROOM):
    """The lines shared out over at most `most` annotations: (the shares, how many lines did not fit)."""
    shares, share, size = [], [], 0
    for index, line in enumerate(lines):
        if share and size + len(line) + 1 > room:
            shares.append(share)
            share, size = [], 0
            if len(shares) == most:
                return shares, len(lines) - index
        share.append(line)
        size += len(line) + 1
    if share:
        shares.append(share)
    return shares, 0


def several(level, title, lines, most):
    """Up to `most` annotations with these lines, numbered when there is more than one."""
    # Room is left for the line that says how many did not fit.
    shares, left = pack(lines, most, ROOM - 60)
    if left:
        shares[-1].append("(%d more lines are not shown)" % left)
    return [annotation(level, title if len(shares) == 1 else "%s (%d of %d)" % (title, at + 1, len(shares)), share)
            for at, share in enumerate(shares)]


def newest(lines, most, room=ROOM - 60):
    """As many of the last lines as `most` annotations hold, and how many before them were left out.

    Of a log's end and of what a script said, the end is what matters, so the start gives way."""
    left = 0
    while lines and pack(lines[left:], most, room)[1]:
        left += 1
    return lines[left:], left


def minutes(seconds):
    seconds = int(round(seconds))
    return "%d s" % seconds if seconds < 60 else "%d min %02d s" % divmod(seconds, 60)


# ---- what the tree and the notes say ------------------------------------------------------------

def config():
    """testflight.json as far as it can be read; what is wrong with it is preflight's to say."""
    try:
        with open(os.path.join(ROOT, CONFIG_NAME), encoding="utf-8") as source:
            values = json.load(source)
    except (OSError, ValueError):
        return {}
    return values if isinstance(values, dict) else {}


def word(values, key, default):
    value = values.get(key)
    return value.strip() if isinstance(value, str) and value.strip() else default


def logs_folder():
    return os.path.join(ROOT, word(config(), "iosDir", "ios"), "build", "testflight")


def lines_of(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as source:
            return source.read().splitlines()
    except OSError:
        return None


def read_progress(notes):
    """[(seconds, line)]: everything `stamp` wrote down, in order."""
    found = []
    for line in lines_of(os.path.join(notes, "progress.txt")) or []:
        stamp, tab, text = line.partition("\t")
        try:
            found.append((float(stamp), text))
        except ValueError:
            continue
    return found


def machine(notes):
    """Which Xcode on which macOS, on one line."""
    said = [line.strip() for line in lines_of(os.path.join(notes, "xcode.txt")) or [] if line.strip()]
    said = [re.sub(r":\s+", " ", line) for line in said]
    image = " ".join(part for part in (os.environ.get("ImageOS"), os.environ.get("ImageVersion")) if part)
    if image:
        said.append("runner image " + image)
    return ", ".join(said) if said else "Xcode version not recorded"


def spans(progress):
    """How long each part took, in seconds; a part that never began is not there."""
    if not progress:
        return {}
    start, end = progress[0][0], progress[-1][0]

    def first(test):
        return next((at for at, line in progress if test(line)), None)

    built = first(lambda line: line.startswith(PROGRESS + "Building build "))
    signing = first(lambda line: line.startswith(PROGRESS + "Signing build "))
    sent = first(lambda line: line.startswith(PROGRESS) and SENT in line)
    found = {"all": end - start}
    if built is not None:
        found["project"] = built - start
        found["build"] = (signing if signing is not None else end) - built
    if signing is not None:
        found["upload"] = (sent if sent is not None else end) - signing
    return found


def took(progress):
    found = spans(progress)
    if not found:
        return "How long it took was not recorded."
    parts = [(name, found[key]) for key, name in (("project", "to make the project"), ("build", "to build"),
                                                    ("upload", "to sign and send")) if key in found]
    return "Took %s%s." % (minutes(found["all"]),
                           ": " + ", ".join("%s %s" % (minutes(seconds), name) for name, seconds in parts) if parts else "")


def said_lines(progress, most=30):
    """What the upload script said, each line with the time since it started."""
    if not progress:
        return []
    start = progress[0][0]
    found = ["+%d:%02d  %s" % (divmod(int(at - start), 60) + (clean(line),))
             for at, line in progress if line not in (STARTED, ENDED)]
    return found[-most:]


# ---- preflight ------------------------------------------------------------------------------------

def key_trouble(text):
    """What is wrong with the private key as stored, or None. Nothing of the key is said."""
    if "-----BEGIN" not in text:
        return ("is not the text of a .p8 file: it has no -----BEGIN PRIVATE KEY----- line. "
                "Store the whole file as it is, not its name and not an encoded copy")
    if "\\n" in text and "\n" not in text.strip():
        return "was stored with its line breaks written out as \\n. Store the file as it is, on several lines"
    try:
        done = subprocess.run(["openssl", "pkey", "-noout"], input=(text.strip() + "\n").encode(),
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if done.returncode != 0:
        return "is not a private key openssl can read. Store the whole .p8 file as it is, every line of it"
    return None


def preflight(what, environ=None):
    """(what is wrong, as lines; the app's bundle id). Says no value of any secret."""
    environ = os.environ if environ is None else environ
    wrong = []
    missing = [name for name in NEEDED[what] if not (environ.get(name) or "").strip()]
    if missing:
        wrong.append("Missing repository secrets: %s." % ", ".join(missing))
    for name in NEEDED[what]:
        value = environ.get(name) or ""
        if not value.strip():
            continue
        if name == "ASC_PRIVATE_KEY":
            trouble = key_trouble(value)
            if trouble:
                wrong.append("%s %s." % (name, trouble))
            continue
        shape, looks_like = SHAPES[name]
        if value != value.strip():
            wrong.append("%s was stored with a space or a line break around it. Store it again without." % name)
        elif not shape.match(value):
            wrong.append("%s does not look like %s; what is stored has %d characters. Was another value pasted there?"
                         % (name, looks_like, len(value)))
    sys.path.insert(0, os.path.join(ROOT, "scripts", "setup"))
    from ios_setup import App, BadConfig
    bundle = None
    try:
        app = App.load(os.path.join(ROOT, CONFIG_NAME))
        bundle = app.bundle_id
        if what == "upload" and not os.path.isdir(os.path.join(ROOT, app.ios_dir)):
            wrong.append('%s says the project is in "%s", and this tree has no such folder.' % (CONFIG_NAME, app.ios_dir))
    except BadConfig as trouble:
        wrong.append(relative(str(trouble)))
    return wrong, bundle


NO_MAC = "Nothing was asked of Apple and no Mac was started."
# Said in full, because a copy of this tree in another repository may have no README to point to.
HOW_TO_STORE = (
    "The workflow reads four repository secrets, stored under Settings, Secrets and variables, Actions, "
    "New repository secret (or with: gh secret set NAME): "
    "ASC_KEY_ID, the id of the App Store Connect API key; "
    "ASC_ISSUER_ID, the Issuer ID shown above the list of keys in App Store Connect; "
    "ASC_PRIVATE_KEY, the whole text of that key's .p8 file with its line breaks; "
    "APPLE_TEAM_ID, the ten-character team id. "
    "The top of .github/workflows/testflight.yml says the same.")


def run_preflight(arguments):
    what = arguments[0] if arguments else "upload"
    if what not in NEEDED:
        sys.exit(harmless('"%s" is not something this workflow does. It does: %s.' % (what, ", ".join(sorted(NEEDED)))))
    wrong, bundle = preflight(what)
    if wrong:
        wrong.append(NO_MAC)
        if any(name in line for line in wrong for name in SECRETS):
            wrong.append(HOW_TO_STORE)
        say(annotation("error", "preflight", wrong))
        return 1
    say("The secrets are set and shaped like what they are; %s names %s." % (CONFIG_NAME, bundle))
    return 0


# ---- the upload script's lines, with the time -----------------------------------------------------

def run_stamp(arguments):
    """Standard input to standard output, line by line, and to the notes with the time of each."""
    path = arguments[0]
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    source = open(sys.stdin.fileno(), encoding="utf-8", errors="replace", closefd=False)
    with open(path, "a", encoding="utf-8") as notes:
        def note(text):
            notes.write("%.1f\t%s\n" % (time.time(), text))
            notes.flush()

        note(STARTED)
        for line in source:
            line = scrub(line.rstrip("\r\n"))
            note(line)
            # The upload script puts the first errors of the compiler and of Apple into its own
            # lines, so text from outside does pass here.
            print(harmless(line), flush=True)
        note(ENDED)
    return 0


# ---- status ---------------------------------------------------------------------------------------

NO_ANSWER = "App Store Connect answered %s:"
# What the status script's shortest answers mean; it gives only the number Apple's server sent.
ANSWERS = (
    ("0", '"answered 0" means that no answer came at all: this runner could not reach '
          "api.appstoreconnect.apple.com. That is a failure of the network or of Apple's service, not a bad key "
          "and not a missing app. Start the workflow again; nothing has to be changed first."),
    ("401", "401 means that Apple did not take the token made from the secrets: the key id, the Issuer ID and "
            "the private key do not belong together, or the key was revoked in App Store Connect. With \"no detail\" "
            "after it, it can also mean that openssl could not sign with the key, so that nothing was sent."),
    ("403", "403 means that Apple took the key and the key may not do this: its role in App Store Connect "
            "does not reach the app's builds."),
)


def run_status(arguments):
    path, code = arguments[0], int(arguments[1])
    before = arguments[2] if len(arguments) > 2 else "status"
    said = [clean(line) for line in lines_of(path) or [] if line.strip()]
    bundle = word(config(), "bundleId", "the app")
    if code == 0:
        say(annotation("notice", "status", ["%s in App Store Connect, newest first:" % bundle] + said[:10] + [
            "The second word is Apple's processing (VALID: done). testers: is what the internal testers "
            "have (IN_BETA_TESTING: they can install it).",
        ]))
        return 0
    lines = ["App Store Connect was asked where the builds of %s stand, and the status script stopped (exit %d):"
             % (bundle, code)] + (said[-15:] or ["It said nothing."])
    if code == 2:
        lines.append("Exit 2 is the script's way of saying that Apple finished processing the build and refused it.")
    for answer, meaning in ANSWERS:
        if any(NO_ANSWER % answer in line for line in said):
            lines.append(meaning)
    if before == "upload":
        lines.append("This was the look that comes before an upload, so no Mac was started and nothing was built.")
    say(annotation("error", "status", lines))
    return code


# ---- uploaded -------------------------------------------------------------------------------------

def property_list(path):
    try:
        with open(path, "rb") as source:
            values = plistlib.load(source)
    except Exception:  # A file that is not a property list can fail in more ways than plistlib names.
        return {}
    return values if isinstance(values, dict) else {}


def built_app(out):
    """What the archive says about the app in it: {bundle, version, build}, as far as it can be read.

    The archive's own Info.plist is asked first and the app's second; each holds all three."""
    archive = os.path.join(out, "app.xcarchive")
    about = property_list(os.path.join(archive, "Info.plist")).get("ApplicationProperties")
    places = [about if isinstance(about, dict) else {}]
    apps = os.path.join(archive, "Products", "Applications")
    try:
        places += [property_list(os.path.join(apps, name, "Info.plist")) for name in sorted(os.listdir(apps)) if name.endswith(".app")]
    except OSError:
        pass
    names = (("bundle", "CFBundleIdentifier"), ("version", "CFBundleShortVersionString"), ("build", "CFBundleVersion"))
    found = {}
    for values in places:
        for name, key in names:
            if name not in found and values.get(key):
                found[name] = str(values[key])
    return found


def run_uploaded(arguments):
    notes = arguments[0]
    out = logs_folder()
    values = config()
    progress = read_progress(notes)
    last = (lines_of(os.path.join(out, "last-build.txt")) or [""])[0].split()
    if len(last) != 2:
        say(annotation("error", "uploaded", [
            "The upload script ended well, but %s does not hold a build number and a commit, so what was sent "
            "cannot be said from here." % relative(os.path.join(out, "last-build.txt")),
        ] + said_lines(progress)))
        return 1
    number, commit = last
    app = built_app(out)
    bundle = app.get("bundle") or word(values, "bundleId", "bundle id not read")
    final = next((line[len(PROGRESS):] for at, line in reversed(progress) if line.startswith(PROGRESS) and SENT in line), None)
    lines = [
        "Build %s of %s (%s), version %s, was sent to Apple." % (
            number, word(values, "name", "the app"), bundle, app.get("version") or "not read from the archive"),
        "Source commit: %s" % commit,
        machine(notes),
        took(progress),
    ]
    if app.get("build") and app["build"] != number:
        lines.append("The app inside says build %s, not %s." % (app["build"], number))
    if final:
        lines.append("The script's last line: %s" % clean(final))
    lines.append("Apple still has to process it, which this run does not wait for: "
                 "start the workflow again with what=status to see where it stands.")
    say(annotation("notice", "uploaded", lines))
    return 0


# ---- failed ---------------------------------------------------------------------------------------

def errors_in(lines, plain=False):
    """The lines of a log that say what went wrong. `plain` logs are short and all of them count."""
    found, following = [], 0
    for line in lines:
        if plain:
            if line.strip():
                found.append(line)
        elif "The following build commands failed" in line:
            found.append(line)
            following = 6
        elif following and line.startswith(("\t", "    ")):
            found.append(line)
            following -= 1
        else:
            following = 0
            if ERROR.search(line):
                found.append(line)
    return found


def export_or_upload(out):
    """The export step signs and sends in one command; its errors say which of the two failed."""
    text = []
    for name in ("export-unsigned.log", "export-development.log"):
        text += lines_of(os.path.join(out, name)) or []
    wrong = [line for line in text if ERROR.search(line)]
    if any(ABOUT_UPLOAD.search(line) for line in wrong):
        return "upload"
    if not wrong and any("upload" in line.lower() for line in text):
        return "upload"
    return "export"


def phase_of(progress, out):
    """setup, xcodegen, archive, export or upload: the last phase the upload script began.

    The script never goes back to an earlier one: its second try builds again without saying
    "Building build", and what it then says is "Signing build" once more."""
    reached = 0
    for at, line in progress:
        for opening, name in OPENS:
            if line.startswith(PROGRESS + opening):
                reached = ORDER.index(name)
    if reached == 0 and any("XcodeGen" in line for at, line in progress):
        reached = 1
    return export_or_upload(out) if ORDER[reached] == "export" else ORDER[reached]


ABOUT = {
    "setup": "before anything was built: the upload script stopped at once, or a step before it failed",
    "xcodegen": "making the Xcode project with XcodeGen",
    "archive": "building the app (xcodebuild archive)",
    "export": "signing the app for distribution (xcodebuild -exportArchive; its errors do not speak of sending)",
    "upload": "sending the app to Apple (xcodebuild -exportArchive; its errors speak of the upload)",
}


def logs_in(out):
    """The logs the upload script wrote, in the order it writes them: [(name, lines)]."""
    names = ["xcodegen.log.install", "xcodegen.log", "archive-unsigned.log", "export-unsigned.log",
             "archive-development.log", "export-development.log"]
    for way in ("unsigned", "development"):
        names.append(os.path.join("export-%s.xcdistributionlogs" % way, "IDEDistribution.standard.log"))
    found = []
    for name in names:
        lines = lines_of(os.path.join(out, name))
        if lines is not None:
            found.append((name, lines))
    return found


def failing_log(phase, logs):
    """The name of the log of the step that failed, or None when that step wrote none."""
    have = dict(logs)
    if phase == "xcodegen":
        wanted = ["xcodegen.log", "xcodegen.log.install"]
    elif phase == "archive":
        wanted = ["archive-unsigned.log"]
    elif phase in ("export", "upload"):
        wanted = ["export-unsigned.log", "export-development.log", "archive-development.log"]
    else:
        wanted = []
    for name in wanted:
        # A try that Apple took is not the failing one.
        if name in have and not any("** EXPORT SUCCEEDED **" in line for line in have[name]):
            return name
    return None


def run_failed(arguments):
    notes = arguments[0]
    out = logs_folder()
    progress = read_progress(notes)
    logs = logs_in(out)
    phase = phase_of(progress, out)
    failing = failing_log(phase, logs)
    ended = any(line == ENDED for at, line in progress)
    said = said_lines(progress)

    first = ["Phase that failed: %s (%s)." % (phase, ABOUT[phase])]
    if progress and not ended:
        first.append("The upload script did not end by itself: it was stopped, by the step's time limit or by a cancelled run.")
    first += [took(progress), machine(notes)]
    first.append("Logs it left in %s: %s." % (relative(out), ", ".join(name for name, lines in logs) or "none"))
    first.append("What the upload script said, with the time since it started:" if said
                 else "The upload script said nothing: it never started, or the step before it failed. The step list says which.")
    said, left = newest(said, 1, ROOM - 60 - len("\n".join(first)))
    if left:
        first.append("(%d earlier lines are not shown)" % left)
    commands = [annotation("error", "failed in " + phase, first + said)]

    # The failing log first, so that nothing another log says can crowd its errors out.
    found, seen = [], set()
    for name, lines in sorted(logs, key=lambda log: log[0] != failing):
        wrong = errors_in(lines, plain=name.startswith("xcodegen"))
        if "xcdistributionlogs" in name:
            wrong = wrong[-10:]
        fresh = []
        for line in wrong:
            line = clean(line).strip()
            if line and line not in seen:
                seen.add(line)
                fresh.append(line)
        if fresh:
            found += ["[%s]" % name] + fresh[:40 if name == failing else 10]
    if found:
        commands += several("error", "errors", found[:46], 3)

    if failing:
        tail, left = newest([clean(line) for line in dict(logs)[failing] if line.strip()][-25:], 2)
        commands += several("error", "last lines of " + failing, tail, 2)

    for command in commands:
        say(command)
    return 0


def main():
    commands = {"preflight": run_preflight, "stamp": run_stamp, "status": run_status,
                "uploaded": run_uploaded, "failed": run_failed}
    needs = {"preflight": 0, "stamp": 1, "status": 2, "uploaded": 1, "failed": 1}
    name = sys.argv[1] if len(sys.argv) > 1 else ""
    # A log can hold any byte, and a runner's locale is not ours to choose.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if name not in commands or len(sys.argv) - 2 < needs[name]:
        sys.exit(__doc__.split("\n\n")[2])
    return commands[name](sys.argv[2:])


if __name__ == "__main__":
    sys.exit(main())
