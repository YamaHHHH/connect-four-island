# Connect Four Island

Play Connect Four against an AI on your Mac desktop. Click the miniature board to play and fold it to keep your current match in view. The game runs offline and comes with Python and all three opponents.

## Install on a Mac

**Requires an Apple silicon (M-series) Mac running macOS 14 or later.** To check, open the Apple menu and choose **About This Mac**.

1. [Download Connect Four Island v2.7.1 for Mac](https://github.com/YamaHHHH/connect-four-island/releases/download/v2.7.1/ConnectFour-2.7.1-macOS-arm64.zip). On the [GitHub release page](https://github.com/YamaHHHH/connect-four-island/releases/latest), the same file is listed under **Assets** as `ConnectFour-2.7.1-macOS-arm64.zip`.
2. In Finder, open **Downloads** and double-click the ZIP. If your browser already unpacked it, look for **Connect Four.app**.
3. Drag **Connect Four.app** into **Applications**, then double-click it there.
4. Reveal your desktop. On first launch, the miniature board appears near the top center, just below the menu bar. Click the board to expand it, then click a column to drop your first piece.

### If macOS says “Connect Four” was not opened

Version 2.7.1 uses an ad-hoc signature and has not been notarized by Apple. If macOS says it cannot verify the app and you trust your download from this project:

1. Click **Done** in the alert.
2. Open **System Settings**, select **Privacy & Security**, and scroll down to **Security**. Look below **Allow applications from** for the message that **Connect Four** was blocked.
3. Click **Open Anyway** next to that message and confirm when prompted. This option appears after you try to open the app. [Apple’s first-launch instructions](https://support.apple.com/en-us/102445)

To verify a download, save the ZIP and `SHA256.txt` from the same release in one folder. Open Terminal in that folder and run `shasum -a 256 -c SHA256.txt`. The expected result ends in `OK`.

### Update or reinstall

Finish your match first. Quitting clears the current game. Right-click the folded board and choose **Quit Connect Four**. To update, follow the installation steps above and choose **Replace** when Finder asks. To remove the app before reinstalling, move **Connect Four.app** from **Applications** to the Trash first.

Version 2.7.1 fixes an unexpected quit when selecting **AI goes first** or applying a new search depth.

## Play

- The folded and expanded board both stay on the desktop behind browser and other app windows. Reveal the desktop to play or drag the board.
- Connect four of your pieces horizontally, vertically or diagonally to win.
- Drag the miniature board, or drag the title of the expanded board, to move the island. It remembers its position.
- Click the sliders to choose an opponent, change who goes first or set the search depth. CNN is the default, at depth 2. Depth counts individual moves by both players.
- Enter a target depth from 1 to 42 and click **Apply**. The AI searches progressively deeper for up to 30 seconds, then plays the best move from its last completed depth. Click **Play best move now** to finish early.
- Use **Undo turn** to take back a turn and **New game** to clear the board.
- Click the chevron to fold the board. Right-click the miniature board for **Open at Login**, **Reduce Motion** or **Quit Connect Four**.

## Build from source

Use an Apple silicon Mac with Apple's Command Line Tools (or Xcode) and an arm64 installation of Python 3.11. From the repository root:

```sh
python3.11 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
./desktop_app/build_native.sh
open "Connect Four.app"
```

Keep this development app in the checkout. It starts the AI worker from the adjacent virtual environment. To verify the worker and models:

```sh
.venv/bin/python -B -m unittest discover -s desktop_app -p test_native_worker.py -v
```

To build a standalone ZIP from the same checkout:

```sh
.venv/bin/python -m pip install --target desktop_app/.build-tools pyinstaller==6.22.3
./desktop_app/build_release.sh
```

The script tests the bundled worker and writes the app, ZIP and checksum to `desktop_app/releases/`.

## Source and model credits

The Swift/AppKit interface is in `desktop_app/native/ConnectFour.swift`. The Python worker in `desktop_app/inference_worker.py` runs model inference off the UI thread. `board.py` implements the game rules, and `ai_player.py` scores moves using the trained weights in `models/`.

This project's source code is available under the [MIT License](LICENSE). Third-party dependencies retain their respective licenses. The standalone app includes their notices under `Contents/Resources/ThirdPartyNotices/`.

The three included models were trained on **Connect-4**, by John Tromp (1995), UCI Machine Learning Repository, [DOI 10.24432/C59P43](https://doi.org/10.24432/C59P43). UCI distributes the [dataset](https://archive.ics.uci.edu/dataset/26/connect-4) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
