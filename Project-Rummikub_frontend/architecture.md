# Frontend Architecture

This file describes only the app. For the whole system, see the [global architecture](../architecture.md). For the server, see the [backend architecture](../project_rummikub_backend/architecture.md).

## 1. What the app does

The app is the part the player sees. It takes photos, shows the recognized tiles, lets the player fix them, and shows the suggested moves. It is written in **Flutter**, a framework that builds user interfaces in the Dart language.

We deploy it as a website and have tested it only in a browser. The layout adapts to phone screen sizes. Android and iOS project folders exist, but we have not tested the app as an installed phone app.

## 2. Folder structure

All the code is in `lib/`:

| Folder | What is inside |
|---|---|
| `main.dart` | Starts Firebase and the app, and chooses the first screen |
| `screens/` | One file for each full screen |
| `widgets/` | Smaller visual parts, such as a tile, the rack and the table |
| `providers/` | `game_provider.dart`, which holds the current game |
| `services/` | Communication with the backend and Firebase, and photo preparation |
| `logic/` | Game rules and scoring, with no user interface |
| `models/` | Data types, such as `Tile`, `TileSet` and `GameState` |
| `config/` | Server addresses and recognition settings |
| `utils/` | The messages shown to the player when something goes wrong |

A **widget** is a building block of the screen in Flutter. Tests are in `test/`.

## 3. Screens and navigation

`AuthGate` in `main.dart` watches the sign-in state. A signed-out user sees the sign-in screen. A signed-in user sees the Play screen.

```mermaid
flowchart TD
    Gate{Signed in?} -->|no| SignIn[Sign-in]
    Gate -->|yes| Play[Play: two photos]
    Play --> Correct[Correction]
    Correct --> Results[Results]
    Play --> Challenges[Community challenges]
    Challenges --> Correct
    Play --> History[History]
    History --> Results
    Play --> Board[Leaderboard]
    Play --> Account[Account]
```

| Screen | Purpose | File in `lib/screens/` |
|---|---|---|
| Sign-in | Email and password, or Google | `auth_screen.dart` |
| Play | Take or choose the two photos. A side menu opens the other screens and manual entry | `capture_screen.dart` |
| Correction | Fix the tiles, then press Solve. Also used to play a challenge | `correction_screen.dart` |
| Results | Up to 5 moves, with steps and Before and After boards. Also shows a challenge result or an old game | `results_screen.dart` |
| Community challenges | List of positions to try | `community_challenge_screen.dart` |
| History | The player's 20 latest games | `history_screen.dart` |
| Leaderboard | Top 10 players and the player's own place | `leaderboard_screen.dart` |
| Account | Change the display name, sign out | `account_screen.dart` |

## 4. State management

**State** is the data that the screens show and that changes while the app runs. We use the `provider` package. One object, `GameProvider`, holds the current game, and screens redraw when it changes.

It holds:

- the board and the rack;
- the result of the last recognition, to compare with the corrected version;
- up to 50 earlier positions, for the Undo button;
- where each set lies on the table;
- the "First meld" option;
- how long the correction took and which edits were made.

This state is kept only in memory. If the browser page is reloaded, the current position is lost. Saved games are not affected.

## 5. Main components

### From photo to sets

1. `services/vision_image.dart` prepares each photo. It turns the photo upright and makes it smaller if needed: at most 3200 pixels on the long side for the board and 1920 for the rack. A photo that is already fine is sent unchanged.
2. `services/vision_service.dart` sends both photos to the backend at the same time.
3. `services/vision_parser.dart` turns the returned tiles into a game position.

The parser works with simple geometry and game rules, not with AI:

- **Board:** tiles whose centers are close together are linked into one set. This works at any angle.
- **Rack:** the photo is straightened by calculation, and the tiles are divided between the two shelves of the rack.
- **Split and join:** a line that is not legal but can be cut into legal sets is cut. Pieces that are legal only together are joined.
- **6 and 9:** these look alike when turned around. If changing exactly one of them makes the set legal, the parser changes it and marks it as uncertain.

The parser does not add missing tiles and does not change colors. A tile that the model marks as "Unknown" is left out, and the player adds it by hand.

### Correction

The correction screen looks like a real table. The player can:

- drag tiles between sets, the rack and the table;
- add a new tile from the tile stack, or drop a tile there to remove it;
- change the color or number of a tile with its pencil button;
- split a set, join two sets, sort the rack and undo.

On touch screens, a drag starts with a short press and hold, so the page can still scroll. Tiles with a recognition confidence below 0.6 are outlined, and the player can review them one by one.

The main files are `widgets/free_board.dart` (the table), `widgets/table_set.dart` (one set), `widgets/rack_widget.dart` (the rack) and `widgets/tile_deck.dart` (the tile stack).

### Rule checks

`logic/set_validator.dart` checks the rules on the player's device after every change. An illegal set gets a red outline. So do tiles that appear too often, because a real game has only two copies of each tile and two jokers. If a problem remains when the player presses Solve, the app explains it and does not send the position.

The backend has the same rules in Python. Both sides run the same test cases, so they stay equal.

### Results

The results screen lists the moves, best first. For the chosen move it shows the tiles to place, numbered steps, and the "After" and "Before" boards. Looking at a move changes nothing. The board changes only when the player chooses to play a move.

If there is no move, the app tells the player to draw a tile. If the search ran out of time without finding a move, the app says that instead, because a move may still exist.

## 6. Communication with the backend

| When | Request | Code |
|---|---|---|
| The player presses Recognize | `POST /vision/workflow`, once for each photo | `services/vision_service.dart` |
| The player presses Solve | `POST /solve` | `services/api_service.dart` |
| The player submits a challenge | `POST /arena/submit` | `services/api_service.dart` |

Every request carries the player's Firebase sign-in token in its header (`services/auth_token.dart`). The formats of the requests and answers are in the [backend file](../project_rummikub_backend/architecture.md).

The address depends on where the app runs (`config/solver_config.dart`). The deployed website calls its own address, and Firebase Hosting passes the request to the backend. During development the app calls port 8000 on the same computer. Another address can be set with `--dart-define=SOLVER_URL=...`.

## 7. Communication with Firebase

The app also talks to Firestore directly, through `services/firebase_service.dart`:

- **Reads:** history, challenges, the leaderboard and the player's profile.
- **Writes:** the player's display name, and correction data.

After a solve that started from photos, the app saves the recognized tiles, the corrected tiles, the box of each detected tile, the number of edits and the correction time. No user name or ID is saved with it. The tool `tools/correction_stats.py` uses this data to measure recognition and correction.

The app cannot write games, challenges or scores. The database rules in `firestore.rules` allow only the server to do that.

## 8. Error handling

The player always sees a short message in plain words. Technical details go only to the developer log. All of this goes through `utils/user_messages.dart`.

| Problem | What the app does |
|---|---|
| Recognition fails for a temporary reason, such as a busy server or a lost connection | Tries up to 3 times, waits a little longer each time, then shows a message |
| Recognition takes more than 60 seconds, or solving more than 30 | That attempt stops. A recognition attempt is repeated as above; solving shows a message |
| No tiles were found | Stays on the Play screen and keeps both photos |
| The sign-in has expired (error 401) | Asks the player to sign in again |
| The server refuses the position (error 400) | Shows the reason, if it is written in plain words |
| The game could not be saved | Shows the moves anyway and says the game was not saved |
| A list could not load | Shows a message with a Retry button |

## 9. Run and test

From `Project-Rummikub_frontend/`:

```bash
flutter pub get
flutter run -d chrome
flutter analyze
flutter test
```

The backend must also be running. The script `run_demo.ps1` in the main folder starts both.
