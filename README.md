# Froganize

A small desktop companion that puts loose files into a monthly timeline. Preview what will move, tidy up, and undo the last batch. No Froganize account, subscription, or hosted gateway is needed.

Created by [Wengtai Li](https://github.com/liwengtai-sudo). Meet [Froggie](https://www.froganize.com/#frog-story), the little frog with a folder-shaped wand.

[Feedback and issues](https://github.com/liwengtai-sudo/Froganize-Community/issues) · [Code license](LICENSE) · [Froggie and brand use](BRAND.md)

## Try it with a sample file

Install Python 3.11 or later. From the root of this source checkout on macOS:

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install .
dropnest init "$HOME/FroganizeDemo"
```

Put a **copy** of a file inside `~/FroganizeDemo/Inbox`. Run:

```sh
dropnest preview "$HOME/FroganizeDemo"
dropnest sort "$HOME/FroganizeDemo"
dropnest status "$HOME/FroganizeDemo"
dropnest undo "$HOME/FroganizeDemo"
```

The CLI works on direct children of the workspace Inbox. It does not reorganize your actual Desktop when you run these commands. Keep backups of important files.

## Desktop interface

The community app uses English for its organizer, calendar, undo history and optional screenshot naming controls. You do not need to change your system language. Existing file and folder names are preserved, and the screenshot detector still recognizes localized macOS screenshot filenames. Permission prompts displayed by the operating system may use your system language.

Install `python -m pip install '.[gui]'` in the same environment. On macOS, run `python -m dropnest.macos_app` for the local organizer. On Windows, activate the virtual environment with `.venv\Scripts\activate`, then try `python -m dropnest.windows_app --demo` for the experimental local organizer. Windows does not include the screenshot agent.

## Optional screenshot naming (macOS)

Use the unified macOS app for this feature. On macOS 15 or later with Swift 5.9+ and the Xcode command line tools, from the repository root:

```sh
python -m pip install '.[packaging]'
./scripts/build_unified_macos_prototype.sh
open dist/unified/Froganize.app
```

In Screenshot Intelligence, choose a folder, a supported vision provider (or a compatible HTTPS endpoint), and a vision model. Save **your own provider's API key** in Keychain. Review the upload consent before enabling the watcher. Start with a new folder and a synthetic screenshot. Matching images are sent directly to the provider you selected; ordinary organization does not need a key. Your provider's pricing and data policies apply. Disable the watcher to stop automatic naming. Do not put credentials in Git, bug reports, or screenshots.

## Develop

```sh
python -m pip install -e '.[dev,gui]'
python -m pytest
swift run --package-path swift/ScreenshotIntelligence ScreenshotRenamerSelfTest
```

`src/dropnest/` contains the organizer, GUI and file-operation helper; `swift/ScreenshotIntelligence/` contains the optional agent. `website/` is the static English site. The distribution here is source code, not an Apple-notarized installer. See [third-party notices](THIRD_PARTY_NOTICES.md) and the [MIT license](LICENSE).
