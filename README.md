# IINA for Directors

<img src="iina/iina.icon/Assets/Clapper.png" width="144" alt="IINA for Directors clapperboard">

A macOS fork of [IINA](https://github.com/iina/iina) for reviewing cuts. [Releases](https://github.com/akiyamasho/iina-for-directors/releases) · [Report an issue](https://github.com/akiyamasho/iina-for-directors/issues)

Open a local video and move the pointer to show the director timeline with the playback controls. Drag the filmstrip or coral waveform. The gold playhead and cached preview follow the pointer while mpv seeks. Release for a precise seek. Click the time readout to jump to a timestamp. Use **− / +** for scale, **Fit** for the whole clip, or **Frames** for a frame strip around the playhead. Scroll over a zoomed strip to navigate. Use IINA’s frame-step controls to inspect actual neighboring frames in variable-rate media.

Previews are generated in memory on background queues. Wide views can use nearby keyframes. Frame labels are zero-based estimates using the video track’s nominal rate (24 fps fallback). The waveform samples peaks from FFmpeg’s preferred embedded audio stream. Alternate tracks, external audio, rotation, filters and playback offsets may differ from the preview. Network streams, audio-only files, unknown durations and small windows retain the regular controls.

The app keeps the IINA.app path, bundle identifier, preferences, URL scheme and CLI. Installing replaces IINA. Keep a backup. Updates are delivered here via GitHub Releases. Release builds target Apple silicon and are ad hoc signed unless indicated otherwise.

## Build the Apple silicon app

With Xcode 27 and the macOS SDK installed, run

```sh
./other/download_libs.sh --arch arm64 --yt-dlp-src iina
xcodebuild -project iina.xcodeproj -scheme iina -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build ARCHS=arm64 CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM='' build
```

The app is in `build/Build/Products/Release/IINA.app`. The dependency script replaces deps/lib. The repository-local [report](.agents/skills/iina-for-directors-bug-report/SKILL.md) and [sweep](.agents/skills/iina-for-directors-bugfix/SKILL.md) skills target this fork. [Design and provenance](docs/design/2026-12-20/prompt.md).

## Inherited IINA features

* Based on [mpv](https://github.com/mpv-player/mpv), which provides the best decoding capacity on macOS
* Designed with modern versions of macOS (12.0+) in mind
* All the features you need for video and music: subtitles, playlists, chapters…and much, much more!
* Force Touch, picture-in-picture and advanced Touch Bar support
* Customizable user interface including multiple color schemes and on screen controller (OSC) layout positioning
* Standalone Music Mode designed for audio files
* Video thumbnails
* Online subtitle searching and intelligent local subtitle matching
* Unlimited playback history
* Convenient and interactive settings for video/audio filters
* Fully customizable keyboard, mouse, trackpad, and gesture controls
* mpv configuration files and script system for advanced users
* Command line tool and browser extensions provided
* In active development

### Building mpv manually

1. Build your own copy of mpv. You can use our [official build scripts](https://github.com/iina/deps-buildscripts) to build mpv and all other dependencies.

2. Run `other/parse_doc.rb`. This script will fetch the latest mpv documentation and generate `MPVOption.swift`, `MPVCommand.swift` and `MPVProperty.swift`. Copy them from `other/` to `iina/`, replacing the current files. This is only needed when updating libmpv. Note that if the API changes, the player source code may also need to be changed.

3. Link the *yt-dlp* dependency to deps/executable

   ```console
   mkdir -p deps/executable
   ln -s $(which yt-dlp) deps/executable/youtube-dl
   ```

4. Open `iina.xcodeproj` in the [latest public version of Xcode](https://apps.apple.com/app/xcode/id497799835). *IINA may not build if you use any other version.*

5. Remove all references to `.dylib` files from the Frameworks group in the sidebar and add all the `.dylib` files in `deps/lib` to that group by clicking  "Add Files to iina..." in the context menu.

6. Add all the imported `.dylib` files into the "Copy Dylibs" phase under "Build Phases" tab of the iina target.

7. Make sure the necessary `.dylib` files are present in the "Link Binary With Libraries" phase under "Build Phases". Xcode should have already added all dylibs under this section.

8. Build the project.

## IINA Plugins List

### Official Plugins
- **[Online Media](https://github.com/iina/plugin-online-media)** (`iina/plugin-online-media`) - Enhances online streaming and downloading.
- **[OpenSubtitles](https://github.com/iina/plugin-opensub)** (`iina/plugin-opensub`) - Search and download subtitles.
- **[User Scripts](https://github.com/iina/plugin-userscript)** (`iina/plugin-userscript`) - Run custom JavaScript snippets.

### Community Plugins

Community plugins can be browsed and installed directly from the plugin store in IINA's Settings → Plugins. The list is maintained in [`plugins.json`](plugins.json).

<img src="https://iina.io/img/blog/150-release/plugin-store.png" alt="IINA plugin store" width="600">

> 💡 **Want to list your plugin?**
>
> Open a pull request that adds an entry to [`plugins.json`](plugins.json), keeping the list sorted alphabetically by `name`:
>
> ```json
> {
>   "name": "My Plugin",
>   "url": "https://github.com/username/iina-my-plugin",
>   "desc": "A short, one-sentence description of what the plugin does.",
>   "id": "com.username.my-plugin"
> }
> ```
>
> `id` must match the `identifier` in your plugin's `Info.json`. Once merged, your plugin will show up in the in-app plugin store.
>
> Looking to build one? Check out the [plugin documentation](https://docs.iina.io/) to learn how they work.
