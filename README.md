# IINA for Directors

<img src="iina/iina.icon/Assets/Clapper.png" width="144" alt="IINA for Directors clapperboard">

A macOS fork of [IINA](https://github.com/iina/iina) for reviewing cuts. [Releases](https://github.com/akiyamasho/iina-for-directors/releases) · [Report an issue](https://github.com/akiyamasho/iina-for-directors/issues)

Opening a file from Finder or with **⌘O** replaces the current video by default. Only that file plays. A folder or multi-file drop opens the first video in the sorted selection, or the first playable file if there is no video. Use **⌥⌘O** to open a separate window.

The first video sets the initial window size. Move or resize the player as you like. By default, subsequent videos fit inside that same frame, including when switching between landscape and portrait. If you previously enabled automatic resizing, choose **Settings → Interface → Window → Do not resize** to keep the frame fixed.

To queue files, turn on **Settings → General → Playlist mode**. Adding other media from the same folder is a separate option, off by default. Turning Playlist mode off clears the queue and keeps the current file playing.

Open a local video and move the pointer to show the timeline. Drag the filmstrip or waveform to seek precisely during the drag. The player keeps only the newest waiting position while decoding. Fast drags can skip intermediate pictures to keep up.

- Press **⌘⇧W** for the previous frame or **⌘⇧E** for the next frame. Both pause playback and work in all five bundled keyboard presets.
- Hold **Shift** while dragging for one frame per four horizontal points. Start on the playhead to fine-tune the current shot. The gold number is the zero-based frame index.
- Scroll over the strip for individual steps, even in **Fit**. Use **Frames** for a strip of adjacent frames, **− / +** for zoom or click the time readout to jump.
- The regular playback slider also seeks precisely during a drag. The small timeline preview uses decoded frames cached in memory.

The background audio scan also collects presentation timestamps for the preferred embedded video stream. Until indexing finishes, or when reliable packet times are unavailable or exceed the 16 MiB index limit, controls use the nominal frame rate (24 fps fallback). Some codecs do not have a one-to-one packet/frame mapping. The waveform samples peaks from FFmpeg’s preferred embedded audio stream. Alternate tracks, external audio, rotation, filters and playback offsets may differ from the preview. Network streams, audio-only files, unknown durations and small windows retain the regular controls.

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
