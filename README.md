# TooManySelfies

A personal iPhone app for cleaning up the photo library:

- **Similar Photos**: groups near-duplicate shots (bursts, selfies from slightly different angles, someone blinking) and suggests the best one. It uses Apple's Vision framework, entirely on the device.
- **Duplicates**: finds copies of photos and videos, such as those made with Photos' **Duplicate**: taken within a second of each other, and identical. Photos are compared pixel for pixel at full resolution, once their small previews match; videos must be identical byte for byte. **Remove Duplicates** keeps one copy of each (a favorite if there is one, otherwise the newest) and puts the rest on the delete list.
  - iOS's own Utilities › Duplicates album and its Merge aren't available to apps, so the results can differ from Apple's. Copies with a different date (saved again from Messages, say), and re-saved, resized or re-encoded copies, aren't found.
  - Unlike Merge, removing doesn't carry album memberships, captions or other details over to the copy that's kept.
  - A possible copy whose original is only in iCloud waits for **Download** on Home; nothing is downloaded without asking.
- **Large Items**: steps through your biggest photos and videos, largest first.

On first launch it explains itself, shows the two settings that decide what you're asked to review, and reads your library before Home appears:

- **Review from** (default: 7 days before first launch): only photos from this date on are analyzed for similar photos and checked for duplicates; older ones aren't looked at. Moving it earlier processes the newly covered days; after a deletion, or once everything is reviewed, the app offers to look back 7 more days.
- **Minimum size** (default: 500 MB): smaller items are listed under "Below size cutoff".

Both can be changed later under **☰ › Settings**. Items past either cutoff can still be opened from the lists and decided one at a time.
- **Checkout**: everything you mark goes into a cart. You review it, then delete it in one batch. iOS confirms the deletion, and the items stay recoverable in Recently Deleted for 30 days.

## Run it on your iPhone

Requirements: a Mac with Xcode 16 or later, and an iPhone on iOS 18 or later.

1. Unzip and double-click `TooManySelfies.xcodeproj`.
2. Select the **TooManySelfies** target, then **Signing & Capabilities**. Under **Team**, pick your Apple ID. If you haven't added one, choose *Add an Account…*; a free Apple ID works.
   - If Xcode says the bundle identifier is unavailable, change `com.toomanyselfies.app.k7q3` to anything unique.
3. Plug in your iPhone and select it as the run destination at the top of the Xcode window.
4. On the phone, turn on **Settings › Privacy & Security › Developer Mode** (iOS asks you to restart).
5. Press **Run** (⌘R).
6. The first time, iOS blocks the app. Go to **Settings › General › VPN & Device Management**, tap your Apple ID, then tap **Trust**.

With a free Apple ID, the app stops opening after 7 days. Press Run in Xcode again to reinstall it. Your scan data and decisions are kept.

Similarity analysis needs a real device. The Simulator lacks parts of Vision.

## How it works

| Part | File |
|---|---|
| Library index, and "bursts" (photos taken ≤60 s apart) | `Services/LibraryIndex.swift` |
| Vision analysis: feature print, face quality, eyes, sharpness, aesthetics | `Services/PhotoAnalyzer.swift` |
| Scanning, grouping, best-shot scoring, what's kept and reviewed, deletion | `Services/AppModel.swift` |
| Finding copies: capture time, previews, then pixels or bytes | `Services/DuplicateFinder.swift` |
| Screens | `Views/` |

- Only photos in "bursts" (each taken within 60 s of the one before) are analyzed. A photo with nothing taken within a minute of it can't have a near-duplicate.
- Each photo is compared with up to 10 earlier photos in its burst. Two photos group when they **look alike** (similarity %, default 70%) **and** were **taken close together** (time between shots, default 10 s). Matches are merged transitively (union-find), so alternating angles stay in one group. Burst-mode shots always group. Change both settings under **☰ › Settings**; they regroup instantly, without rescanning.
- **Best shot** = aesthetics score + 1.5 × face quality + sharpness bonus − a penalty for closed eyes (`AppModel.score(_:_:)`).
- **iCloud:** analysis uses the small copy Photos keeps on the device even with Optimize Storage on, so most photos need no download. Photos with no usable local copy are counted on Home, with an on-demand **Download** (3 at a time, with progress and Stop).
- Includes **iCloud Shared Library** photos. These are flagged in checkout, because deleting them removes them for everyone.
- Sizes come from `PHAssetResource`'s `fileSize` value (undocumented, but widely used). When Photos reports no size (common for iCloud-only originals), the size is estimated and shown with "≈".
- Vision runs on its own dispatch queue, and every Photos request has a timeout, so a stuck request can't stall the scan.
- Scanning runs whenever the app is open; there's no pause. It stops when the app goes to the background and picks up where it left off when it returns.
- Scan results are cached in Application Support. A photo is re-analyzed if it's edited, or if an iOS update changes Vision's feature-print revision.

Lessons borrowed from [DupeRemover](https://github.com/MatRanc/DupeRemover) and [PhotoDelete](https://github.com/01MVP/PhotoDelete).

## App icon

The icon is drawn as SVG in `Design/`. There are three concepts: `icon-a-stack.svg` (in use), `icon-b-blink.svg` and `icon-c-grid.svg`.

The shared face and card drawings (with shading) live in `Design/shared-defs.svgfrag`. The more realistic colour experiments are kept in `Design/experiments/`, which has its own generator (`make_stack_realistic.py`) and renders; they are not used by the app.

To change any icon by hand, edit an SVG and render it to a 1024×1024 PNG, either by exporting from any SVG editor or with `node Design/render-icons.js Design Design` (needs Node and Playwright). Then replace `TooManySelfies/Assets.xcassets/AppIcon.appiconset/AppIcon.png`, and its copy in `AppIconImage.imageset` (the icon shown on the welcome screens). iOS icons must be opaque, with no transparency, and iOS rounds the corners itself.

## Regenerating the Xcode project

`TooManySelfies.xcodeproj` is generated by `Tools/generate_xcodeproj.rb` (needs the `xcodeproj` Ruby gem: `gem install xcodeproj`). Run it after adding or removing Swift files:

```bash
ruby Tools/generate_xcodeproj.rb .
```

## UI tests

`TooManySelfiesUITests` is a target for tests that drive the app in the simulator, tapping through iOS's own prompts. It holds the helpers for that (`Support.swift`) and no tests yet. Run it from Xcode (⌘U), or:

```bash
xcodebuild test -project TooManySelfies.xcodeproj -scheme TooManySelfies \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

`XCUIApplication.freshInstall()` launches the app with `-resetState`, a debug-only argument that clears what the app has saved, so a test starts at the introduction.
