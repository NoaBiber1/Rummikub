# Rummikub Smart Assistant: System Architecture

This file describes the whole system as it works today. Two other files give the details of each side:

- [Frontend architecture](Project-Rummikub_frontend/architecture.md): the app that the player uses.
- [Backend architecture](project_rummikub_backend/architecture.md): the server that recognizes tiles and finds moves.

## 1. What the system does

Rummikub is a game with numbered, colored tiles. Players place tiles from their **rack** (their private tiles) onto the **board** (the shared table). The app helps a player choose a move. The player takes one photo of the board and one photo of the rack. The system recognizes the tiles, the player fixes any mistakes, and the system shows the moves that play the most tiles from the rack. Players can also look at past games, play challenges made from solved positions, and see a leaderboard.

Three game words used in all the files:

| Word | Meaning |
|---|---|
| Run | Three or more tiles of one color with consecutive numbers, such as red 5-6-7 |
| Group | Three or four tiles with the same number and different colors |
| First meld | A player's first move in a game. It must use only rack tiles and be worth at least 30 points |

## 2. Main components

```mermaid
flowchart TD
    Player([Player]) --> App[Flutter app]
    App -->|requests with sign-in token| Hosting[Firebase Hosting]
    Hosting --> Backend[FastAPI backend]
    App -->|sign in| Auth[Firebase Authentication]
    App -->|read history, challenges, leaderboard| DB[(Cloud Firestore)]
    Backend -->|save games and scores| DB
    Backend --> Vision[Two YOLO11 models]
    Backend --> Solver[Move solver with HiGHS]
```

| Component | What it does | Technology | Where |
|---|---|---|---|
| App | Takes photos, groups tiles into sets, lets the player correct them, shows results | Flutter (Dart) | `Project-Rummikub_frontend/lib/` |
| Hosting | Sends the web app to the browser, and passes app requests to the backend | Firebase Hosting | `Project-Rummikub_frontend/firebase.json` |
| Backend | Checks who the user is, runs recognition and solving, saves scores | Python, FastAPI, Google Cloud Run | `project_rummikub_backend/main.py` |
| Tile recognition | Finds each tile in a photo and reads its color and number | Two YOLO11 models | `project_rummikub_backend/local_pipeline.py` |
| Move solver | Finds up to 5 best moves for this turn | Integer programming with HiGHS | `project_rummikub_backend/solver.py`, `agent/` |
| Sign-in | Creates accounts and proves who the user is | Firebase Authentication | `lib/screens/auth_screen.dart`, `auth.py` |
| Database | Stores players, games, challenges and corrections | Cloud Firestore | `Project-Rummikub_frontend/firestore.rules` |

Some terms from the table:

- **FastAPI** is a Python library for building web servers.
- **Cloud Run** is a Google service that runs our server and starts more copies of it when needed.
- **Firestore** is a cloud database. It stores documents, which look like JSON objects, inside collections.
- **YOLO** is a family of AI models that find objects in images.

When we develop on our own computer, the app calls the backend directly, without Firebase Hosting.

## 3. The main flow, step by step

1. **Sign in.** The player signs in with email and password, or with Google.
2. **Take photos.** The player takes or chooses two photos: the board and the rack.
3. **Recognize.** The app sends both photos to the backend at the same time. For every tile, the backend returns its place in the photo, its color and number, and how sure the model is.
4. **Group.** The app turns the list of tiles into board sets and a rack.
5. **Correct.** The player sees the result as a table with tiles and fixes mistakes by dragging and editing. The app checks the rules after every change.
6. **Solve.** The app sends the corrected position to the backend. The backend checks it again and finds up to 5 moves.
7. **Save.** The backend saves the best move in the player's history. If it plays at least one tile, the position also becomes a community challenge.
8. **Show.** The app shows each move as numbered steps, with "Before" and "After" boards. The player chooses a move or goes back without changes.

```mermaid
sequenceDiagram
    actor P as Player
    participant A as App
    participant B as Backend
    participant D as Firestore
    P->>A: Board photo and rack photo
    par Board photo
        A->>B: POST /vision/workflow
        B-->>A: Tiles found
    and Rack photo
        A->>B: POST /vision/workflow
        B-->>A: Tiles found
    end
    A->>A: Group tiles into sets
    P->>A: Correct mistakes
    A->>A: Check the rules after each change
    P->>A: Press Solve
    A->>B: POST /solve
    B->>B: Check the position and find moves
    B->>D: Save game and challenge
    B-->>A: Up to 5 moves
    A->>D: Save the correction data
    A->>P: Steps, Before and After boards
```

The player can also skip the photos and enter the tiles by hand.

**Community challenges.** A challenge is a position that the solver has already solved. Another player tries to place more tiles than the solver did. The app sends the attempt to `POST /arena/submit`. The backend checks it, gives the score and saves it.

## 4. Key design decisions

### Firebase for sign-in and data

- **Choice:** Firebase Authentication for sign-in and Firestore as the database.
- **Why:** We already used Firebase cloud services, so this was a natural and convenient choice. It gives sign-in and a database in one service, with less server work.
- **Trade-off:** We depend on one provider, and we must follow the way Firestore works.

### Integer programming to find the move

- **Choice:** Integer programming (ILP), solved with a library called HiGHS. ILP describes a problem as whole-number unknowns, rules they must follow, and a score to make as high as possible.
- **Why:** The task is to find the best move for the current turn: the move that plays the most tiles. ILP with HiGHS fits this task best.
- **Trade-off:** We depend on an outside library for the search. The solver also looks only at this turn and does not plan future turns. This is why the code calls it "greedy".

### Two YOLO11 models

- **Choice:** One model finds the tiles. A second model reads each tile, choosing one of 53 classes (13 numbers in 4 colors, plus the joker).
- **Why:** In our team's experience, this gave better results. We do not have a measured comparison with YOLOv8 or with a single model.
- **Trade-off:** There are two models to train and keep, and each photo passes through both.

As a separate check of the current models only: all 529 tiles in 5 photos of our own tile set were read correctly, with 2 extra boxes on objects that were not tiles ([EVALUATION.md](EVALUATION.md), section 1d).

### Recognition on our own server

- **Choice:** The models run inside our backend, not in a paid outside service.
- **Why:** Cost, usage limits, speed, and more control.
- **Trade-off:** We must deploy the model files and give the server enough computing power.

### Grouping and live rule checks in the app

- **Choice:** The app groups tiles into sets and checks the rules after every edit.
- **Why:** The player gets instant feedback, and there are fewer calls to the server.
- **Trade-off:** The same rules exist twice, in Dart and in Python. Shared test cases check that both sides give the same answers (`project_rummikub_backend/tests/fixtures/`).

### Only the server writes scores

- **Choice:** The backend checks each move and saves games, challenges and scores. The database rules block the app from writing them.
- **Why:** A changed app must not be able to invent a score.
- **Trade-off:** If the backend cannot reach the database, the player still sees the moves, but the game is not saved.

### A 3-second limit, and publishing what was found

- **Choice:** A search stops after 3 seconds and returns the best moves found so far. If such a move plays at least one tile, it is still published as a challenge.
- **Why:** This is our policy: we publish the best solution the solver found, even if time ran out.
- **Trade-off:** A solution from a search that ran out of time is **not proven to be the best possible**. The answer marks it with `timed_out`, and so does the saved game. The published challenge itself has no such mark.

## 5. How the system is measured

We measure the parts with separate command-line tools:

| What is measured | Tool |
|---|---|
| Tile recognition on labeled photos | `tools/evaluate_e2e.py` |
| Correction time and number of edits, from saved corrections | `tools/correction_stats.py` |
| Solver speed and correctness | `project_rummikub_backend/bench_solve_route.py`, `project_rummikub_backend/agent/greedy/bench_rummikub_greedy.py` |

The results are in [EVALUATION.md](EVALUATION.md). For example, on 2,716 test positions the solver took 43 ms on average and 690 ms at most, on a laptop (section 2a).

## 6. How the system is deployed

The script `deploy.ps1` builds the backend with the model files and deploys it to Cloud Run. With the `-Hosting` option it also builds the web app and deploys it to Firebase Hosting, together with the database rules. The steps are in [DEPLOY.md](DEPLOY.md). To run everything on one computer, see [DEMO.md](DEMO.md).

## 7. Known limitations

| Limitation | Why it happens | Possible improvement (future work) |
|---|---|---|
| It is almost impossible to beat the solver in a challenge | When a search finishes, its move is proven to play the most tiles. A player can only win if the saved solution came from a search that ran out of time, or from an older solver | Also give points for matching the solver. The server already counts matched challenges |
| History and challenges load everything | The app downloads all the player's games, or all challenges, and only then sorts them. This gets slower as data grows | Ask Firestore for sorted data, one page at a time |
| Each server copy recognizes one photo at a time | The YOLO models are not safe to share between parallel tasks, so requests wait in line | Load more than one copy of the models, or run recognition as a separate service |
| Tested only in a browser | The layout adapts to phone screen sizes, but we have not tested the app as an installed Android or iOS app | Test on real phones |
| Recognition is weaker on other tile sets | The current models were chosen using photos of our own tile set (EVALUATION.md, sections 1d and 1e) | Train on photos of more tile sets |

## 8. Changes from the original plan

This section compares the main technical decisions with our [original plan](https://docs.google.com/document/d/117GUf5Jrc54PrFqonxYwx51ouDyDlaMeE94ZRIdYLfg/edit) (in Hebrew).

| Topic | Planned | Actual | Status |
|---|---|---|---|
| Flutter app | Mobile app | Flutter app that runs as a website. Android and iOS projects exist but are not tested | Changed |
| Screens | Sign-in, photo, correction, solution, history, leaderboard | All of them, plus challenges and account | As planned, with additions |
| Manual correction | Edit, add, remove and move tiles between sets | All of these, plus undo, splitting and joining sets, and marks on uncertain tiles | As planned, with additions |
| Several ranked moves | A ranked list | Up to 5 moves, best first | As planned |
| Game history | Saved for each player | Saved for each player | As planned |
| Global Arena (challenges) | Every solution becomes a challenge | Every solution that plays at least one tile becomes a challenge | As planned |
| Database | PostgreSQL | Cloud Firestore | Changed |
| Redis | Live leaderboard and temporary storage | Not used. The leaderboard is in Firestore | Not implemented |
| Leaderboard | Updates live; points for beating the solver | Top 10, loaded when the screen opens; points for beating the solver | Changed |
| Sign-in | Our server handles JWT tokens | Firebase creates the token, and our server checks it | Changed |
| Vision model | One YOLOv8 model | Two YOLO11 models | Changed |
| Rule-based parser | On the server; also adds missing tiles and fixes colors | In the app; splits and joins sets and fixes 6/9 mistakes. It does not add tiles or fix colors | Partial |
| Rule checks | The server checks after every edit | The app checks after every edit; the server checks again on Solve | Changed |
| Solver search | Backtracking, similar to Dancing Links, with pruning | Integer programming with HiGHS | Changed |
| NumPy and Numba in the solver | Used to speed up the search | Not used in the solver. NumPy is used only for images | Not implemented |
| Vision and solver connection | Linked in the server's memory | One server, but two separate requests | Changed |
| Async server | All requests and database calls are asynchronous | Only the vision route is asynchronous. The rest runs in threads | Partial |
| Other additions | Not in the plan | 3-second limit, first-meld rule, manual entry, Google sign-in | Added |

### What changed and why

**PostgreSQL, Redis and our own JWT became Firebase.** A JWT is a signed text that proves who the user is. We planned to manage two databases and the tokens ourselves. We already used Firebase cloud services, and Firebase gives sign-in and a database in one place. *Effect:* less server work. The leaderboard is read when the screen opens, so it does not update live.

**Backtracking became integer programming.** The original plan was a backtracking search. We dropped it early because it was not a good solution for our problem. The task is to find the best move for the current turn, the one that plays the most tiles, and integer programming solved with HiGHS fits this task best. *Effect:* the solver has no search loops of our own to speed up, so it does not need NumPy or Numba.

**One YOLOv8 model became two YOLO11 models.** In our team's experience, this gave better results. This is not a measured comparison. *Effect:* finding tiles and reading tiles are separate steps, so each model can be trained and replaced on its own.

**Grouping and live rule checks moved to the app.** We wanted instant feedback and fewer server calls. *Effect:* the rules exist in two languages, and shared tests keep them equal. The server still checks every position before solving. A server version of the grouping exists (`/vision/group`), but the app does not use it.

**The parser does less than planned.** It fixes the borders between sets and 6/9 mistakes. It does not guess missing tiles or change colors. *Effect:* the player fixes those on the correction screen.

**Vision and solver are two requests.** The player's correction happens between them, inside the app. *Effect:* the server does not need to remember the position between the two requests.

**Only one route is asynchronous.** An asynchronous route can wait for something without blocking other requests. The vision route works this way, and FastAPI runs the other routes in threads. *Effect:* the server can still handle several requests at once.

**The app runs in the browser.** The plan described a mobile app. Today we deploy the Flutter app as a website, and its layout adapts to phone screens. *Effect:* no installation is needed, but use as an installed phone app is not tested.

### Steps in between

Some parts changed more than once. In August 2026 the app sent photos directly to Roboflow, an online service for vision models. In October we added recognition in two stages, and the backend could run the models itself. At the end of October we also added a SQLite database (a small database in one file) to the backend for games, challenges and the leaderboard. At the end of November we removed both Roboflow and SQLite, and deployed the backend to the cloud. We left Roboflow because of cost, usage limits, speed and control. In December we moved the saving of scores from the app to the server.
