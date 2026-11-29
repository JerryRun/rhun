# Linux and WSL release

Extract this archive and run bin/rhun with a project path for the normal Linux editor.
The Windows ZIP uses the Windows system input method.

## Chinese Pinyin input in Linux and WSL

Run bin/rhun directly. Enable Settings > Editor > Enable Chinese Pinyin input.
The engine starts immediately; the choice is saved for future launches.
The normal installer also accepts --chinese-input to enable it during installation:

    curl -fsSL https://github.com/JerryRun/rhun/releases/latest/download/install.sh | sh -s -- --chinese-input

The release statically links LibIME Pinyin. rhun reads the bundled dictionary and model when the setting is enabled.
No separate setup script, launcher, system package installation or system input method
configuration is needed. The engine is off by default. --no-chinese-input or the
Settings switch turns it off. User dictionaries and state are kept in rhun's own
configuration directory under ime/. Installed runtimes live in share/rhun/.
The Linux archive targets x86-64. See the source checkout’s tools/build-libime.sh
for build instructions and share/rhun/ime/licenses/ for the bundled sources and notices.
The installer needs curl or wget, tar/gzip and a SHA-256 utility. Both GNU wget
and BusyBox wget are supported. A graphical session (such as WSLg) and usable
Chinese font fallback are still required for normal desktop use.
Ctrl+Alt+Space toggles Chinese/English; customize it in Settings.
The built-in Iosevka is used by default, with system fallback for Chinese.
Windows fonts can be configured manually and are not redistributed.
Use rhun normally whether Chinese Pinyin input is enabled or disabled.
