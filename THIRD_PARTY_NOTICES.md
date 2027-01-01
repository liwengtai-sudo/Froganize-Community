# Third-party notices

Froganize was created by Wengtai Li. Its code, language packs and technical
documentation are released under the [MIT License](LICENSE). Existing MIT
permissions for previously released artwork and stories remain in place.
See [Froggie and brand use](BRAND.md) for the scope of those permissions,
new creative work and use of the project's name.

The Grand Teton photograph in the website demo is by Cecil W. Stoughton,
National Park Service History Collection. The [NPS record](https://npgallery.nps.gov/AssetDetail/5979692e6b6141659672f9d811093aed)
identifies it as public domain in the United States and does not determine
its status elsewhere. It is not relicensed under the project license.

The source installation can use the following separately distributed Python
packages. They are not relicensed by Froganize:

| Component | Role | Upstream license |
| --- | --- | --- |
| [PySide6 Essentials](https://doc.qt.io/qtforpython-6/) | Optional native macOS interface | LGPL-3.0-only OR GPL-2.0-only OR GPL-3.0-only, or a commercial Qt license |
| [PyInstaller](https://pyinstaller.org/) | Optional local application packaging | GPL-2.0-or-later with the PyInstaller bootloader exception |
| [Pillow](https://python-pillow.org/) | Optional deterministic media generation | MIT-CMU |
| [pytest](https://pytest.org/) | Development tests | MIT |
| [build](https://build.pypa.io/) | Python package construction | MIT |
| [setuptools](https://setuptools.pypa.io/) | Build backend | MIT |

The Code of Conduct is adapted from Contributor Covenant 2.1 and retains its
attribution and upstream links in [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

The optional Screenshot Intelligence source is included under
`swift/ScreenshotIntelligence/` and uses Apple system frameworks only; it has no
third-party Swift package dependency. Apple frameworks and SDKs remain subject
to Apple's terms. If future Swift dependencies are added, their licenses and
notices must be reviewed here before distribution.
