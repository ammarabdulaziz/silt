import Foundation

public enum Category: String, CaseIterable, Codable, Sendable, Identifiable {
    case projects = "Projects", video = "Movies and video", photos = "Photos and images", audio = "Music and audio"
    case documents = "Documents", installers = "Installers and zips", chats = "Chats and mail", browsers = "Browsers"
    case models = "AI models", dev = "Developer tools", apps = "Apps", appData = "App data", backups = "Backups", system = "macOS"
    public var id: String { rawValue }
    public func name(_ onPhone: Bool) -> String { self == .system && onPhone ? "Android" : rawValue }

    static func of(_ k: Kind?) -> Category {
        switch k {
        case .video: return .video
        case .image: return .photos
        case .audio: return .audio
        case .archive: return .installers
        case .model: return .models
        default: return .documents
        }
    }
}

public enum Verdict: String, Codable, Sendable {
    /// Rebuilt or downloaded again without the user doing much.
    case safe
    /// Only the user can know. Their own files, or things that take effort to get back.
    case yours
    /// Silt will not remove it.
    case keep
}

/// What Silt knows about a place on disk. `*` in a path matches one folder name.
struct Rule {
    let paths: [String]
    let title: String
    let category: Category
    let verdict: Verdict
    let what: String
    let effect: String
    var owners: [String] = []
    /// How to clear it from inside the app that owns it.
    var how: String? = nil
}

enum Knowledge {
    static let support = "Library/Application Support/"
    static let chrome = "com.google.Chrome"

    static func electronCaches(_ name: String, _ folder: String, _ id: String) -> Rule {
        Rule(paths: ["Cache", "Code Cache", "CachedData", "CachedExtensionVSIXs", "GPUCache", "Cache.noindex", "DawnGraphiteCache", "DawnWebGPUCache", "logs", "Partitions/*/Cache", "Partitions/*/Code Cache", "Partitions/*/Service Worker/CacheStorage"].map { support + folder + "/" + $0 },
             title: "\(name) temporary files", category: .appData, verdict: .safe,
             what: "Copies of pages, images and code that \(name) keeps so it opens faster.", effect: "\(name) makes them again. The first launch is slower.", owners: [id])
    }

    /// `{*}` in a title becomes the folder name that `*` matched.
    static let rules: [Rule] = [
        // Browsers
        Rule(paths: ["Library/Caches/Google/Chrome"], title: "Chrome page cache", category: .browsers, verdict: .safe,
             what: "Saved copies of web pages and images, for all your Chrome profiles.", effect: "Sites load a little slower the first time. You stay signed in.", owners: [chrome]),
        Rule(paths: [support + "Google/Chrome/*/Service Worker"], title: "Chrome offline copies of sites ({*})", category: .browsers, verdict: .yours,
             what: "Files that web apps such as YouTube or Notion store so they work offline.", effect: "You stay signed in and sites download them again. Work a web app has not synced yet could be lost.", owners: [chrome]),
        Rule(paths: [support + "Google/Chrome/OptGuideOnDeviceModel"], title: "Chrome's built-in AI model", category: .models, verdict: .yours,
             what: "Gemini Nano, a language model Chrome downloads for its own writing and summary features.", effect: "Those Chrome features stop until it downloads again. Chrome may fetch it by itself.", owners: [chrome]),
        Rule(paths: [support + "Google/Chrome"], title: "Chrome profiles", category: .browsers, verdict: .keep,
             what: "Your Chrome profiles: bookmarks, passwords, history, extensions and site logins.", effect: "You would be signed out everywhere.", owners: [chrome],
             how: "To remove a profile you no longer use, click your picture in Chrome, then the gear, then the three dots on the profile and Delete."),
        Rule(paths: [support + "Google/GoogleUpdater/crx_cache"], title: "Google update packages", category: .browsers, verdict: .safe,
             what: "Old installers kept to make the next Google update smaller.", effect: "Nothing you will notice.", owners: [chrome]),
        Rule(paths: [support + "BraveSoftware"], title: "Brave profiles", category: .browsers, verdict: .keep, what: "Your Brave bookmarks, history and logins.", effect: "You would lose them.", owners: ["com.brave.Browser"]),
        Rule(paths: [support + "Firefox"], title: "Firefox profiles", category: .browsers, verdict: .keep, what: "Your Firefox bookmarks, history and logins.", effect: "You would lose them.", owners: ["org.mozilla.firefox"]),
        Rule(paths: [support + "zen"], title: "Zen profiles", category: .browsers, verdict: .keep, what: "Your Zen bookmarks, history and logins.", effect: "You would lose them.", owners: ["app.zen-browser.zen"]),
        Rule(paths: [support + "Microsoft/EdgeUpdater"], title: "Microsoft Edge update packages", category: .browsers, verdict: .safe, what: "Downloaded installers for Edge updates.", effect: "Edge downloads what it needs again.", owners: ["com.microsoft.edgemac"]),
        Rule(paths: ["Library/Caches/ms-playwright", "Library/Caches/ms-playwright-go"], title: "Playwright test browsers", category: .dev, verdict: .safe,
             what: "Browsers that Playwright downloaded for automated tests.", effect: "Run npx playwright install before your next test run."),
        Rule(paths: [".cache/puppeteer"], title: "Puppeteer test browsers", category: .dev, verdict: .safe, what: "Copies of Chrome that Puppeteer downloaded for scripts.", effect: "Run npx puppeteer browsers install chrome to get one back."),

        // Chats and mail
        Rule(paths: ["Library/Group Containers/*.ru.keepcoder.Telegram"], title: "Telegram media and chats", category: .chats, verdict: .keep,
             what: "Photos, videos and files from your Telegram chats, plus your login. Telegram keeps the originals in its cloud.", effect: "Removing the folder would sign you out.", owners: ["ru.keepcoder.Telegram"],
             how: "In Telegram: Settings, Data and Storage, Storage Usage, Clear Cache. Everything stays in the cloud and downloads again when you open it."),
        Rule(paths: ["Library/Group Containers/group.net.whatsapp.WhatsApp.shared"], title: "WhatsApp media and chats", category: .chats, verdict: .keep,
             what: "Your WhatsApp messages with every photo and video from your groups.", effect: "Removing the folder would break WhatsApp and could lose media for good.", owners: ["net.whatsapp.WhatsApp"],
             how: "In WhatsApp: Settings, Storage and Data, Manage Storage. It lists the largest chats first and lets you delete their media."),
        Rule(paths: ["Library/Containers/net.whatsapp.WhatsApp"], title: "WhatsApp app files", category: .chats, verdict: .keep, what: "WhatsApp's own working files.", effect: "WhatsApp could stop working.", owners: ["net.whatsapp.WhatsApp"]),
        Rule(paths: ["Library/Caches/ru.keepcoder.Telegram"], title: "Telegram temporary files", category: .chats, verdict: .safe, what: "Short-lived copies Telegram makes while running.", effect: "Telegram makes them again.", owners: ["ru.keepcoder.Telegram"]),
        Rule(paths: ["Library/Containers/com.microsoft.teams2/Data/Library/Caches"], title: "Teams temporary files", category: .chats, verdict: .safe,
             what: "Pages, images and meeting files Teams has already shown you.", effect: "Teams downloads them again. The first launch is slower.", owners: ["com.microsoft.teams2"]),
        Rule(paths: ["Library/Containers/com.microsoft.teams2", "Library/Group Containers/UBF8T346G9.com.microsoft.teams"], title: "Teams account and settings", category: .chats, verdict: .keep, what: "Your Teams login and settings.", effect: "You would be signed out.", owners: ["com.microsoft.teams2"]),
        Rule(paths: ["Library/Group Containers/UBF8T346G9.Office/Outlook"], title: "Outlook mail", category: .chats, verdict: .keep, what: "Your mail, calendar and attachments, stored by Outlook.", effect: "Mail kept only on this Mac would be lost.", owners: ["com.microsoft.Outlook"],
             how: "To shrink it, archive or delete old mail with large attachments in Outlook."),
        Rule(paths: ["Library/Mail"], title: "Apple Mail", category: .chats, verdict: .keep, what: "Your mail and attachments.", effect: "Mail kept only on this Mac would be lost."),
        Rule(paths: ["Library/Messages"], title: "Messages", category: .chats, verdict: .keep, what: "Your iMessage history and attachments.", effect: "You would lose them.", how: "System Settings, General, Storage, Messages lists the large attachments."),

        // AI models
        Rule(paths: [".cache/huggingface/hub/models--*", ".cache/huggingface/hub/datasets--*"], title: "Hugging Face: {*}", category: .models, verdict: .yours, what: "An AI model or dataset a script downloaded from Hugging Face.", effect: "Scripts that use it will download it again."),
        Rule(paths: [".cache/whisper/*"], title: "Whisper model {*}", category: .models, verdict: .yours, what: "A speech-to-text model downloaded by the whisper command.", effect: "Whisper downloads it again when you ask for this size."),
        Rule(paths: [support + "MacWhisper/models"], title: "MacWhisper speech models", category: .models, verdict: .yours, what: "Speech-to-text models downloaded by MacWhisper.", effect: "Only MacWhisper uses them. It can download them again."),
        Rule(paths: [support + "superwhisper"], title: "superwhisper models and recordings", category: .models, verdict: .keep, what: "Speech models and your dictation history in superwhisper.", effect: "Dictation stops working.", owners: ["com.superduper.superwhisper"], how: "In superwhisper, open the models list and delete the ones you do not use."),
        Rule(paths: [".ollama/models"], title: "Ollama models", category: .models, verdict: .yours, what: "Language models you pulled with Ollama.", effect: "Pull them again with ollama pull."),
        Rule(paths: [support + "Claude/vm_bundles"], title: "Claude's virtual machine", category: .models, verdict: .yours, what: "A small Linux computer the Claude app uses to run code and create files safely.", effect: "Claude downloads it again when a feature needs it. Anything saved only inside it is lost.", owners: ["com.anthropic.claudefordesktop"]),

        // App data
        Rule(paths: [support + "Cursor/User/workspaceStorage", support + "Cursor/User/globalStorage"], title: "Cursor chats and project state", category: .appData, verdict: .keep, what: "Your Cursor AI chats, open tabs and settings for each project.", effect: "Your chat history in Cursor would be lost.", owners: ["com.todesktop.230313mzl4w4u92"]),
        Rule(paths: [support + "Code/User"], title: "VS Code settings and project state", category: .appData, verdict: .keep, what: "Your VS Code settings, extension data and local file history.", effect: "You would lose them.", owners: ["com.microsoft.VSCode"]),
        Rule(paths: [support + "Cursor/snapshots"], title: "Cursor undo snapshots", category: .appData, verdict: .yours, what: "Copies of your files Cursor made before AI edits, so you can go back.", effect: "You can no longer restore old checkpoints in Cursor chats.", owners: ["com.todesktop.230313mzl4w4u92"]),
        electronCaches("Cursor", "Cursor", "com.todesktop.230313mzl4w4u92"),
        electronCaches("VS Code", "Code", "com.microsoft.VSCode"),
        electronCaches("T3 Code", "t3code-v2", "com.t3tools.t3code"),
        electronCaches("OpenCode", "ai.opencode.desktop", "ai.opencode.desktop"),
        electronCaches("Claude", "Claude", "com.anthropic.claudefordesktop"),
        electronCaches("Postman", "Postman", "com.postmanlabs.mac"),
        Rule(paths: [support + "Herd"], title: "Herd's PHP versions and sites", category: .dev, verdict: .keep, what: "PHP versions, web server settings and site links for Laravel Herd.", effect: "Your local sites would stop working.", owners: ["de.beyondco.herd"], how: "In Herd: Settings, PHP. Uninstall the PHP versions you do not use."),
        Rule(paths: ["Library/Caches/*-updater", "Library/Caches/*.ShipIt"], title: "Update already installed: {*}", category: .appData, verdict: .safe, what: "The installer for an app update.", effect: "The app downloads the next update when it needs it."),

        // Developer tools
        Rule(paths: [".npm/_cacache"], title: "npm downloads", category: .dev, verdict: .safe, what: "Every package npm has downloaded, kept in case another project needs it.", effect: "npm downloads packages again. Your projects are not touched."),
        Rule(paths: [".npm/_npx/*"], title: "Tool you ran with npx: {*}", category: .dev, verdict: .safe, what: "A command started with npx, with its own packages.", effect: "It downloads again the next time you run it."),
        Rule(paths: ["Library/pnpm/store"], title: "pnpm package store", category: .dev, verdict: .yours, what: "Packages shared by all your pnpm projects.", effect: "Projects keep working. pnpm downloads packages again on the next install. You may gain less than shown, since projects can share these files."),
        Rule(paths: ["Library/Caches/pnpm", "Library/Caches/composer", "Library/Caches/pip", "Library/Caches/Homebrew", "Library/Caches/node-gyp", "Library/Caches/Yarn", "Library/Caches/CocoaPods", "Library/Caches/go-build", ".bun/install/cache", ".cache/uv"],
             title: "{last} downloads", category: .dev, verdict: .safe, what: "Packages kept in case another project needs them.", effect: "They download again when needed. Installed tools are not touched."),
        Rule(paths: [".gradle/caches"], title: "Gradle cache", category: .dev, verdict: .safe, what: "Libraries and build results from Android builds.", effect: "The next Android build is slower while it fills up again."),
        Rule(paths: [".gradle/wrapper"], title: "Gradle versions", category: .dev, verdict: .safe, what: "Gradle itself, one copy for each version your Android projects ask for.", effect: "Each project downloads its version again."),
        Rule(paths: [".m2/repository"], title: "Maven packages", category: .dev, verdict: .yours, what: "Java libraries, including any you installed by hand with mvn install.", effect: "Most download again. Ones you built yourself do not."),
        Rule(paths: ["Library/Android/sdk/system-images"], title: "Android emulator system images", category: .dev, verdict: .yours, what: "The Android versions your emulators run on.", effect: "Emulators that use them stop starting until you download them again in Android Studio's SDK Manager."),
        Rule(paths: ["Library/Android/sdk/ndk"], title: "Android NDK", category: .dev, verdict: .yours, what: "Tools for building native code, used by React Native and some Android apps.", effect: "Gradle downloads the version a project asks for on its next build."),
        Rule(paths: ["Library/Android/sdk"], title: "Android SDK", category: .dev, verdict: .keep, what: "The tools that build and run Android apps.", effect: "Android builds would stop working.", how: "Remove old platforms in Android Studio's SDK Manager."),
        Rule(paths: [".android/avd"], title: "Android emulators", category: .dev, verdict: .yours, what: "Your virtual Android phones, with the apps and data on them.", effect: "The emulators and everything on them are gone. You can create new ones."),
        Rule(paths: [".nvm/versions/node/*"], title: "Node {*}", category: .dev, verdict: .yours, what: "A Node.js version with the global packages you installed in it.", effect: "Projects and tools on this version stop until you run nvm install."),
        Rule(paths: [".nvm"], title: "nvm", category: .dev, verdict: .keep, what: "The Node version manager.", effect: "Node would stop working in your terminal."),
        Rule(paths: [".rustup", ".cargo"], title: "Rust tools", category: .dev, verdict: .keep, what: "The Rust compiler and packages.", effect: "Rust builds would stop working.", how: "Remove a version with rustup toolchain uninstall."),
        Rule(paths: ["tizen-studio"], title: "Tizen Studio", category: .dev, verdict: .yours, what: "Samsung's tools for building TV and watch apps.", effect: "You would need to install it again to build Tizen apps. Export your signing certificates first."),
        Rule(paths: [".cursor/extensions", ".vscode/extensions", ".windsurf/extensions", ".trae/extensions", ".antigravity-ide/extensions"], title: "Editor extensions ({first})", category: .dev, verdict: .keep, what: "Extensions installed in this editor.", effect: "The editor would lose them.", how: "Uninstall the ones you do not use from the editor's Extensions panel."),
        Rule(paths: [".cache/codex-runtimes"], title: "Codex runtimes", category: .dev, verdict: .yours, what: "Python and Node copies the Codex app uses to run code.", effect: "Codex downloads them again when needed.", owners: ["com.openai.codex"]),
        Rule(paths: [".lando", ".colima", ".docker"], title: "Containers ({first})", category: .dev, verdict: .keep, what: "Settings and data for your local containers.", effect: "Your containers could be lost."),
        Rule(paths: ["Library/Caches/colima"], title: "Colima virtual machine download", category: .dev, verdict: .safe, what: "The disk image Colima downloaded to set itself up.", effect: "It downloads again if you create a new Colima machine."),
        Rule(paths: ["Library/Developer/Xcode/DerivedData"], title: "Xcode build files", category: .dev, verdict: .safe, what: "Results of past Xcode builds.", effect: "The next build takes longer."),
        Rule(paths: ["Library/Developer/CoreSimulator"], title: "iPhone simulators", category: .dev, verdict: .keep, what: "Simulated iPhones and iPads.", effect: "Xcode would lose them.", how: "Run xcrun simctl delete unavailable to remove the outdated ones."),
        Rule(paths: [".codex", ".claude", ".gemini", ".grok", ".local/share/opencode", ".local/share/claude", ".cursor", ".copilot"], title: "AI agent data ({last})", category: .dev, verdict: .keep, what: "Settings, sessions and logins for one of your coding agents.", effect: "Its history and login would be lost."),
        Rule(paths: [".t3/userdata", ".t3/runtime", ".t3/tools"], title: "T3 Code {last}", category: .dev, verdict: .keep, what: "T3 Code's own files, including your threads.", effect: "T3 Code could stop working.", owners: ["com.t3tools.t3code"]),
        Rule(paths: [".ssh", ".gnupg", ".aws", ".azure", ".kube", ".config"], title: "Keys and settings ({first})", category: .dev, verdict: .keep, what: "Logins, keys and settings for command line tools.", effect: "You could lose access to servers."),

        // System
        Rule(paths: ["Library/Keychains", "Library/Preferences", "Library/Fonts", "Library/HTTPStorages", "Library/Accounts", "Library/Calendars", "Library/Photos", "Library/Biome", "Library/Metadata", "Library/Python"], title: "{last}", category: .system, verdict: .keep, what: "Files macOS and your apps need.", effect: "Things would break."),
        Rule(paths: [support + "com.apple.wallpaper"], title: "Video wallpapers", category: .system, verdict: .keep, what: "Aerial wallpapers and screen savers macOS downloaded.", effect: "The wallpaper would go blank until it downloads again.", how: "Pick a still wallpaper in System Settings, Wallpaper, and macOS clears them over time."),
        Rule(paths: ["Pictures/*.photoslibrary"], title: "Photos library", category: .photos, verdict: .keep, what: "All the photos and videos in the Photos app.", effect: "You would lose your photos.", how: "In Photos, Utilities, Duplicates merges repeated pictures."),
        Rule(paths: [".Trash"], title: "Already in the Trash", category: .system, verdict: .keep, what: "Things you have already thrown away. They still take up space.", effect: "", how: "Open the Trash, check it, and choose Empty."),
    ]

    /// Folders that a project can rebuild, and what must sit beside them for that to be true.
    static func rebuildable(_ name: String, in p: Marks) -> (title: String, what: String, effect: String)? {
        switch name {
        case "node_modules" where p.contains(.node):
            return ("Installed packages (node_modules)", "Packages listed in this project's package.json.", "Run npm install (or pnpm, yarn) before you work on it again.")
        case "vendor" where p.contains(.composer):
            return ("Installed packages (vendor)", "PHP packages listed in this project's composer.json.", "Run composer install before you work on it again.")
        case ".next", ".nuxt", ".turbo", ".parcel-cache", ".angular", ".svelte-kit":
            return p.contains(.node) ? ("Build files (\(name))", "Results of past builds.", "The next build makes them again.") : nil
        case "target" where p.contains(.cargo): return ("Rust build files", "Results of past Rust builds.", "The next build makes them again.")
        case "build" where p.contains(.gradle) || p.contains(.flutter): return ("App build files", "Results of past Android or Flutter builds.", "The next build makes them again. Copy out any APK you still need first.")
        case ".gradle" where p.contains(.gradle), ".cxx" where p.contains(.gradle), ".dart_tool" where p.contains(.flutter):
            return ("Build files (\(name))", "Results of past builds.", "The next build makes them again.")
        case ".build" where p.contains(.swift): return ("Swift build files", "Results of past Swift builds.", "The next build makes them again.")
        case "Pods" where p.contains(.pods): return ("Installed pods", "iOS libraries listed in this project's Podfile.", "Run pod install before you build it again.")
        default: return nil
        }
    }

    static func projectType(_ m: Marks) -> String {
        if m.contains(.laravel) { return "Laravel" }
        if m.contains(.wordpress) { return "WordPress" }
        if m.contains(.flutter) { return "Flutter" }
        if m.contains(.composer) { return "PHP" }
        if m.contains(.node) { return "JavaScript" }
        if m.contains(.gradle) { return "Android" }
        if m.contains(.python) { return "Python" }
        if m.contains(.xcode) || m.contains(.swift) { return "Swift" }
        if m.contains(.cargo) { return "Rust" }
        if m.contains(.go) { return "Go" }
        return "Code"
    }
}
