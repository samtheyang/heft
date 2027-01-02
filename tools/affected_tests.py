#!/usr/bin/env python3
"""Names the tests in WalkthroughTests that the changes since a commit can break, on one line.

Run: tools/affected_tests.py COMMIT

Prints "all" when a change can reach everything, or when a file is not listed here. Prints nothing when no
change can reach the app. A new file therefore costs a full run until somebody lists it.
"""
import fnmatch
import re
import subprocess
import sys

UI_TESTS = "Tests/HeftUITests/WalkthroughTests.swift"
PROJECT = "Heft.xcodeproj/*"

# The first pattern that fits a file decides.
REACH = [
    # Nothing that runs in the simulator. The engine tests run on their own with `swift test`.
    ("*.md", ""),
    ("Tests/HeftCoreTests/*", ""),
    ("tools/build_ipa.sh", ""),
    ("tools/affected_tests.py", ""),
    (".github/workflows/ipa.yml", ""),
    # Watching a video.
    ("Heft/App/FilmReelView.swift", "test1Scrubbing"),
    ("Heft/App/ReelPictures.swift", "test1Scrubbing"),
    ("Heft/App/VideoPage.swift", "test1Scrubbing"),
    ("Heft/Core/ReelMotion.swift", "test1Scrubbing"),
    # Zooming, scrolling, photos and facts.
    ("Heft/App/GridZoom.swift", "test1Library test5Albums"),
    ("Heft/Core/ZoomMotion.swift", "test1Library test5Albums"),
    ("Heft/App/ScrubberView.swift", "test1Library"),
    ("Heft/App/PhotoPage.swift", "test1Library"),
    ("Heft/App/ZoomView.swift", "test1Library test1Scrubbing"),
    ("Heft/App/InfoViewController.swift", "test1Library"),
    ("Heft/App/FrameClock.swift", "test1Library test1Scrubbing test3SweepPicking"),
    # Everything that opens in the viewer.
    ("Heft/App/MediaPage.swift", "test1Library test1Scrubbing"),
    ("Heft/App/DownloadPill.swift", "test1Library test1Scrubbing"),
    ("Heft/App/ProgressRing.swift", "test1Library test1Scrubbing"),
    ("Heft/Core/LoadState.swift", "test1Library test1Scrubbing"),
    ("Heft/App/ViewerController.swift", "test1Library test1Scrubbing test5Albums test6Favorites test7Collecting test8SharedAlbums"),
    ("Heft/App/PhotosLink.swift", "test9OpenInPhotos"),
    # Groups.
    ("Heft/App/HiddenGroups.swift", "test2Groups"),
    ("Heft/App/SectionHeaderView.swift", "test1Library test2Groups"),
    ("Heft/App/AssetCategory.swift", "test2Groups"),
    ("Heft/Core/MediaCategory.swift", "test2Groups"),
    # Picking and deleting.
    ("Heft/App/SelectionToolbar.swift", "test4DeleteItem test5Albums test7Collecting"),
    ("Heft/Core/Selection.swift", "test3SweepPicking test4DeleteItem test5Albums"),
    ("Heft/App/SweepPicker.swift", "test3SweepPicking test5Albums"),
    ("Heft/Core/Sweep.swift", "test3SweepPicking test5Albums"),
    # Albums. Reading them once held up the sizes, so that is checked with them.
    ("Heft/App/AlbumReading.swift", "test1Library test3SizesAreRemembered test5Albums test7Collecting test8SharedAlbums"),
    ("Heft/App/AlbumPicker.swift", "test7Collecting"),
    ("Heft/App/Album*.swift", "test5Albums test8SharedAlbums"),
    ("Heft/App/TestAlbums.swift", "test5Albums test8SharedAlbums"),
    ("Heft/Core/Albums.swift", "test5Albums test7Collecting test8SharedAlbums"),
]


def git(*arguments):
    return subprocess.run(["git", *arguments], check=True, capture_output=True, text=True).stdout


def changed_ui_tests(base):
    """The tests whose own lines changed. A change outside of them, as in a helper, can reach all."""
    lines = open(UI_TESTS).read().split("\n")
    owner, current = [], None
    for number, line in enumerate(lines):
        found = re.match(r"    func (test\w+)\(", line)
        if found:
            current = found.group(1)
            # The comment above a test belongs to it.
            above = number - 1
            while above >= 0 and lines[above].startswith("    ///"):
                owner[above] = current
                above -= 1
        owner.append(current)
        if line == "    }":
            current = None
    tests = set()
    for start, count in re.findall(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", git("diff", "-U0", base, "HEAD", "--", UI_TESTS), re.M):
        # A pure removal has no lines of its own. It sits between line `start` and the next.
        first, number = int(start), int(count or 1)
        for line in range(first, first + number) if number else (first, first + 1):
            name = owner[line - 1] if 0 < line <= len(owner) else None
            if name is None and lines[line - 1 : line] != [""]:
                return {"all"}
            if name:
                tests.add(name)
    return tests


def affected(base):
    changes = [line.split("\t") for line in git("diff", "--name-status", "--no-renames", base, "HEAD").splitlines()]
    # The project lists the Swift files, so it changes with them. Its settings come from make_project.rb.
    listed = any(kind in "AD" and path.endswith(".swift") for kind, path in changes)
    tests = set()
    for _, path in changes:
        if path == UI_TESTS:
            tests |= changed_ui_tests(base)
        elif not (listed and fnmatch.fnmatch(path, PROJECT)):
            tests |= set(next((reach for pattern, reach in REACH if fnmatch.fnmatch(path, pattern)), "all").split())
    return ["all"] if "all" in tests else sorted(tests)


if __name__ == "__main__":
    # Every name in the table has to exist, or xcodebuild would run nothing and call it a success.
    known = set(re.findall(r"func (test\w+)\(", open(UI_TESTS).read()))
    unknown = {name for _, reach in REACH for name in reach.split()} - known
    if unknown:
        sys.exit(f"Not in {UI_TESTS}: {', '.join(sorted(unknown))}")
    print(*affected(sys.argv[1]))
