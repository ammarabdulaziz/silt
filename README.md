# Silt

A disk cleaner for Mac and Android that explains what everything is before you remove it. The Mac app can also clean an Android phone plugged into it.

## Install

- **[Download for Android](https://github.com/ammarabdulaziz/silt/releases/latest/download/Silt-android.apk)** (Android 14 or newer)
- **[Download for Mac](https://github.com/ammarabdulaziz/silt/releases/latest/download/Silt-mac.dmg)** (Apple silicon, macOS 26 or newer)

The Mac app isn't signed by Apple. If macOS refuses to open it, go to System Settings, Privacy and Security, and choose Open Anyway.

## Build

- `scripts/build.sh` builds `build/Silt.app`. It needs only Apple's Command Line Tools.
- `scripts/checks.sh` runs the safety checks in a throwaway folder.
- `scripts/checks.sh scan 60` lists the 60 largest things here. It removes nothing.
- `SILT_QUICK=1 scripts/snap.sh` pictures only the pages for deciding.
- `scripts/snap.sh` opens the app and saves a picture of each page to `build/snap`. It removes nothing, but it asks Claude for a plan.
- `scripts/checks.sh phone` lists what is on the connected phone. It removes nothing.
- `scripts/checks.sh phone-moves <serial>` checks removing and putting back on a phone, using only files it makes itself. **Adding a package name also clears every app's temporary files, clears that app's data and uninstalls it**, so use a test phone and a test app for that.
- `SILT_PHONE=<serial> scripts/snap.sh` pictures the phone pages into `build/snap-<serial>`.
- `scripts/apk.sh` builds the Android app into `build/Silt.apk`. `scripts/apk.sh test` runs its checks. `scripts/apk.sh install` also puts it on the connected phone. It needs Java 17 and the Android SDK.
- `scripts/release.sh` builds both downloads into `dist/`. The page for them is ammarabdulaziz.com/apps/silt, and the files go in a new release here. It only works with the owner's signing key. An app you build yourself is signed with your own key, so uninstall the official Android app before installing it.
- `scripts/helper.sh` rebuilds `Resources/phone.jar` from `phone/Helper.java`. It needs Java and the Android SDK, and only matters after changing that file.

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

## The look

Both apps share one look, called graphite: `Sources/Silt/Theme.swift` on the Mac and `Style.kt` on Android. Change a colour in both. The dark panel at the top has a straight bottom edge. Red means only "about to be removed". The font is Urbanist, under the licence in `Resources/fonts/OFL.txt`.

## The phone

Choose Phone at the top of the sidebar, then Scan this phone. Silt never starts a scan by itself. The phone needs USB debugging turned on and this Mac allowed, and the Mac needs `adb`.

1. `Phone.swift` talks to the phone. It sends over a small helper that runs once and deletes itself. Nothing is installed.
2. `PhoneSurvey.swift` turns the phone's files and apps into the same kind of items the Mac side uses, and holds the phone's own rules. To teach Silt about a new place on the phone, add it to `PhoneKnowledge`.
3. `PhoneRemover.swift` moves files to a hidden folder on the phone, `.Silt/trash`. They can be put back, and the space is free once they are deleted for good on the Removed page.
4. Uninstalling an app or clearing its data can't be undone, so each one has to be confirmed by itself. Apps that came with the phone are never offered.

Limits set by Android:

- Temporary files can only be cleared for all apps at once. For one app, use "App page on phone" and clear it there.
- Secure Folder and the second copies made by Dual Messenger can't be seen, and are never touched.

## The Android app

`android/` holds Silt as an app of its own, for when the Mac isn't there. It has the same lists, rules and words as the phone side of the Mac app, and never starts a scan by itself.

- `core/` is the part without a screen: `Survey.kt` and `Rules.kt` match `PhoneSurvey.swift`, `Trash.kt` matches `PhoneRemover.swift`. **A new rule for the phone belongs in both `Rules.kt` and `PhoneKnowledge`.**
- It needs "All files access". "Usage access" is optional and adds app sizes and when you last opened each app.
- Its trash is the same `.Silt/trash` folder. The list beside it survives installing the app again. Things the Mac moved there show up too, and only the Mac can put those back.
- With no API key, a question goes to the Claude app together with the list, and the answer appears there. With a key, plans and answers appear inside Silt. The key is locked with the phone's own hardware key store.

An app on the phone may do less than the Mac can over USB:

- Android asks you to confirm each uninstall.
- It can clear only the temporary files that apps keep in shared storage. For the rest, and for an app's data, Silt opens that app's page and you clear it there.

Rebuilding changes the Mac app's signature, so macOS asks for Full Disk Access again.

## License

The code is under the [MIT License](LICENSE). The Urbanist font has its own, the SIL Open Font License in `Resources/fonts/OFL.txt`.
