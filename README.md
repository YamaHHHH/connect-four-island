# Connect Four Island

Play Connect Four in a floating board on your Mac. The miniature board shows the current match even when folded. Click it to play against a trained CNN, linear model or logistic model. The app calculates every move on your Mac and works offline.

## Install on a Mac

The v2.7.1 standalone build is for Apple silicon (M-series) Macs running macOS 14 or later. This update fixes an unexpected quit when choosing **AI goes first** or changing the search depth.

1. Open the [latest release](https://github.com/YamaHHHH/connect-four-island/releases/latest) and download **ConnectFour-2.7.1-macOS-arm64.zip**.
2. If you're updating, finish your game and quit the old app. Unzip the download, move **Connect Four.app** to **Applications**, and open it. On first launch, look for the miniature board on the desktop below the menu bar.
3. Click the board to expand it, then click a column to drop a piece. Four in a row horizontally, vertically or diagonally wins.

The downloadable app includes Python and all three opponents. It uses an ad-hoc signature and has not been notarized by Apple. If your Mac shows a warning the first time you open it, see [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445).

To verify the download, save the ZIP and `SHA256.txt` from the same release into one folder. Open Terminal in that folder and run `shasum -a 256 -c SHA256.txt`. The expected result ends in `OK`.

## Play

- The folded and expanded board both stay on the desktop behind browser and other app windows. Reveal the desktop to play or drag the board.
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
