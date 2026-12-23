# whisper-ptt

Hold a key, talk, let go: your words are typed into the window you are in.
Everything runs on your own computer. Your voice and your words are not sent to the internet.

For KDE Plasma on Wayland. Made and tested on Bazzite (Plasma 6, NVIDIA card). Other systems are not tested.

- **Fast:** [whisper.cpp](https://github.com/ggml-org/whisper.cpp) stays loaded on the graphics card. A short sentence takes about 1.6 s.
- **Three languages:** English, French and Arabic, detected for each recording.
- **Clear:** one notification shows "Listening...", "Transcribing..." and "Done", with quiet sounds.
- **Clean text:** tags like `[BLANK_AUDIO]` and invented lines like "Thanks for watching!" are removed.
- **Your clipboard comes back** after the paste.
- **Safe:** recording stops after 2 minutes, and crashed parts restart by themselves.

## How it works

```
hold PgUp ─> KDE ─> whisper-ptt-keys.py ─> whisper-ptt.sh ─> pw-record ─> rec.wav (in memory)
let go    ─> KDE ─> whisper-ptt-keys.py ─> whisper-ptt.sh --release
                                               ├─ curl ─> whisper-server (127.0.0.1:8178)
                                               ├─ whisper-ptt-text.py cleans the text
                                               ├─ wl-copy, then ydotool presses Ctrl+V
                                               └─ your old clipboard comes back
```

| Service | Job |
|---|---|
| `whisper-ptt-keys` | owns the key and notices when you let go |
| `whisper-server` | keeps the model loaded |
| `ydotoold` | the virtual keyboard that presses Ctrl+V |

## Install

You need `pw-record`, `wl-clipboard`, `notify-send`, `ydotool`, `curl`, `flock`, Python 3 with PyGObject, and write access to `/dev/uinput`.

**1. Build whisper.cpp in `~/tools/whisper.cpp`.** On Bazzite, do this in a Fedora distrobox with
`git cmake gcc-c++ glslc spirv-headers-devel vulkan-headers vulkan-loader-devel`.

```bash
git clone https://github.com/ggml-org/whisper.cpp ~/tools/whisper.cpp
cd ~/tools/whisper.cpp
cmake -B build-vulkan -DGGML_VULKAN=ON -DCMAKE_BUILD_TYPE=Release
cmake --build build-vulkan -j --target whisper-server
./models/download-ggml-model.sh large-v3-turbo-q5_0
```

**2. Optional: the slower CPU fallback**, used only when the server cannot run.

```bash
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j --target whisper-cli
./models/download-ggml-model.sh base
```

**3. Install**, from the folder of this project, on the system itself and not in the distrobox. Make sure no other shortcut uses PgUp.

```bash
./install.sh
```

`./uninstall.sh` removes it again.

## Settings

- **Another key:** System Settings > Keyboard > Shortcuts > Dictation.
- **Other settings:** run `systemctl --user edit whisper-ptt-keys` and add, for example:

```ini
[Service]
Environment=WHISPER_PTT_SOUNDS=0
Environment=WHISPER_PTT_MAX=60
```

| Setting | Default | Meaning |
|---|---|---|
| `WHISPER_PTT_SOUNDS` | `1` | `0` turns the sounds off |
| `WHISPER_PTT_MAX` | `120` | longest recording, in seconds |
| `WHISPER_PTT_LOG` | `/tmp/whisper-ptt.log` | log file; your words are not written to it |
| `WHISPER_PTT_SERVER` | `http://127.0.0.1:8178` | address of whisper-server |
| `WHISPER_PTT_DIR` | `~/tools/whisper.cpp` | whisper.cpp folder for the CPU fallback |

## Good to know

- The model uses about 0.9 GB of graphics memory. `systemctl --user stop whisper-server` frees it; the next dictation starts it again.
- Many terminals paste with Ctrl+Shift+V, so the paste may not work there.
- At the time limit the text is copied but not pasted.
- If whisper gives no answer, the recording is kept in `$XDG_RUNTIME_DIR/whisper-ptt/failed.wav`.
- KDE reports a key release only to a program that registered the key itself. That is why there is a listener and not a normal custom shortcut.

## Tests

```bash
python3 -m unittest discover tests
```

## License

[MITNC-1.0](LICENSE) (MIT + NO CLAUDE). whisper.cpp and the models have their own licenses and are not included here.
