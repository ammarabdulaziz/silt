# Silt 2

A Mac disk cleaner that explains what everything is before you remove it.

- `scripts/build.sh` builds `build/Silt.app`. It needs only Apple's Command Line Tools.
- `scripts/checks.sh` runs the safety checks in a throwaway folder.
- `scripts/checks.sh scan 60` lists the 60 largest things here. It removes nothing.
- `SILT_QUICK=1 scripts/snap.sh` pictures only the pages for deciding.
- `scripts/snap.sh` opens the app and saves a picture of each page to `build/snap`. It removes nothing, but it asks Claude for a plan.

## How it works

1. `Scanner.swift` measures every file once, using several threads.
2. `Inventory.swift` and `Knowledge.swift` turn folders into items with a category, an explanation and what happens if they go. To teach Silt about a new place, add a line to `Knowledge.rules`.
3. `Duplicates.swift` finds identical files and folders by content. It leaves out copies that share storage, because removing those frees nothing.
4. `Decide.swift` finds what only you can judge:
   - **Large files:** every file of 100 MB or more. Only files you put there yourself can go alone. Pieces of apps and tools point to the thing they belong to.
   - **Many small files:** while scanning, each folder counts its files by ending. A folder is listed when 20 or more files of one sort add up to 100 MB. It names the deepest folder that still holds most of them. Files lying loose in Downloads or on the Desktop are listed by sort.
   - **Unused apps:** compares the days macOS recorded each app being opened, when it was added, when it last saved something, and whether it runs in the background.
   - What you keep is saved in `~/Library/Application Support/Silt/kept.json`.
5. `AI.swift` sends names, paths, sizes and dates to the chosen model for plans, answers and explanations. It never sends file contents. Answers can only point at things Silt measured.
6. `Guardrail.swift` decides what may be removed. The AI can't change it. Every item is checked again right before it moves.
7. `Remover.swift` moves things to the Trash, and can put them back.

Rebuilding changes the app's signature, so macOS asks for Full Disk Access again.
