# Heft

An iPhone and iPad app that shows your photo library sorted and grouped by size, date or length. It works on the library in place, including items that are only in iCloud. It uses no third-party code, has no accounts, and makes no network requests of its own.

Requires iOS 16 or later.

## Get the IPA

Apple's iOS SDK runs only on a Mac, so the IPA has to be built on one. Choose either way.

### With GitHub, no Mac needed

1. Push this folder to a GitHub repository.
2. Open the **Actions** tab and wait for **Build IPA** to finish.
3. Download **Heft-unsigned-ipa** from the run's page and unzip it.

This is free on a public repository. On a private one, Mac builds use up your included Actions minutes faster than Linux builds do.

### On a Mac

Install Xcode 16 or later, then run:

```
bash tools/build_ipa.sh
```

The IPA is written to `build/Heft-unsigned.ipa`. This needs a git clone with its full history, because the version is `1.` followed by the number of commits.

## Install it

The IPA is unsigned, and iOS runs only signed apps. Use one of these.

- **AltStore, SideStore or Sideloadly.** Open the IPA with the tool and sign in with your Apple ID. It signs the app and installs it. With a free Apple ID the app stops opening after 7 days until you refresh it.
- **Xcode.** Open `Heft.xcodeproj`, pick your team under **Signing & Capabilities**, connect the phone and press Run. Change the bundle identifier if Xcode says it is taken.

## How file sizes are read

Heft adds up every file that belongs to an item, without downloading anything from iCloud. An edited photo counts both its original and its edited version, so the total can be larger than the size that Photos shows.

On iOS 27 and later it reads `PHAssetResource.dataSize`, which is public. Earlier versions have no public API for this, so Heft falls back to the undocumented `fileSize` value. It checks that the value exists before it reads it, and tells you when sizes are unavailable. App Review could object to the fallback. Installing the app yourself is not affected.

Heft reads each size once and saves it on the device. Later launches use the saved sizes and read only new items. When an item changes, its saved size stays on screen while Heft reads it again in the background. Force-quitting during the first scan loses about 3 seconds of reading at most.

Deleted items go to Recently Deleted. They keep using space until you empty it or 30 days pass.

Sharing a Live Photo sends the still image only.

## Albums and categories

The **Albums** tab lists your albums and the ones iOS fills by itself, such as Screenshots and Selfies, with the space each one takes. You can delete several of your own albums at once. Heft asks whether to delete only the albums, which keeps their photos, or the photos in them too.

When you have empty albums, a **Delete Empty** button removes them all with one tap. iOS still asks once. No photo is ever deleted this way. iOS keeps hidden photos from apps, so an album that holds only hidden photos looks empty and goes too. Its photos stay in your Hidden album.

Shared albums are not listed. Their items are not in your library, and deleting a shared album you own takes it away from everyone.

**Group by Category** uses the labels that iOS puts on each item, such as Screenshots, Selfies, Portrait and Slo-mo. An item with several labels appears once, under the first that applies. Apps cannot read the people, pets and scenes that Photos recognizes, so Heft cannot group by those.

The **Show** menu narrows the grid to photos, videos, favorites, or a mix such as favorite videos.

The **Shared** tab shows your iCloud shared albums. It opens in **View Only**. Switch it to **Edit** to delete shared albums, or photos in them. That deletes them for everyone in the album. Albums that iOS does not let you change are dimmed.

With items selected, the **More** button adds them to your favorites or an album, or takes them out. Only the change is sent. Nothing is downloaded for it, even when the originals are in iCloud.

Drag the film reel under a video to scrub. A quick flick rolls on a little. Hold it still, and it opens until each picture is one frame. A video that was playing plays on afterwards.

Pinch or double tap to zoom in on a photo or a video. Swipe up for its facts, including where it was taken. The arrow at the top right opens Photos on the day it was taken. No link opens the item itself on iOS 18.

To pick many items or albums, hold one and move. While picking, moving sideways is enough. The grid scrolls along near an edge. Pinch to change how many fit in a row.

Tap a group's title to hide or show its items. The **Group** menu hides or shows all of them.

## Layout

| Path | What it holds |
|---|---|
| `Heft/Core` | Sorting, grouping, selection, size cache, grid positions, download state. No Apple UI code, so its tests run on Linux too. |
| `Heft/App` | The app: library access, thumbnails, grid, viewer, sharing. |
| `tools/build_ipa.sh` | Builds the unsigned IPA. |
| `tools/smoke_test.sh` | Fills a simulator with test photos and videos, runs the tests, and saves a screenshot of each step. Name tests to run only those. |
| `tools/affected_tests.py` | Names the tests that the changes since a commit can break. List new files there. |
| `tools/make_icon.py` | Draws the app icon. The build script runs it when the icon is missing. Run it yourself before opening a fresh clone in Xcode. |
| `tools/make_project.rb` | Regenerates `Heft.xcodeproj` after files are added or removed. |

Run the engine tests with `swift test`. Time the engine at 100,000 items with `swift run -c release -Xswiftc -enable-testing bench`.
