<h1 align="center">Moonfin</h1>
<h3 align="center">Premium Jellyfin, Emby, Plex & Silo client for mobile, tablet, desktop, TV, and web</h3>

---
<p align="center">
  <img width="1920" height="1080" alt="moonfin_1920x1080" src="https://github.com/user-attachments/assets/b1d9c7d8-f113-457d-ab5c-1600bbd0600a" />
</p>


[![License](https://img.shields.io/github/license/Moonfin-Client/Moonfin-Core.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/Moonfin-Client/Moonfin-Core)](https://github.com/Moonfin-Client/Moonfin-Core/releases)
[![Github Downloads](https://img.shields.io/github/downloads/Moonfin-Client/Moonfin-Core/total?label=Downloads)](https://github.com/Moonfin-Client/Moonfin-Core/releases) 
[![Google Play Downloads](https://playbadges.pavi2410.com/badge/downloads?id=org.moonfin.androidtv&pretty)](https://play.google.com/store/apps/details?id=org.moonfin.androidtv)
[![BuyMeACoffee](https://raw.githubusercontent.com/pachadotdev/buymeacoffee-badges/main/bmc-yellow.svg)](https://www.buymeacoffee.com/moonfin)
[![Discord](https://img.shields.io/badge/Discord-Join%20Us-5865F2?logo=discord&logoColor=white)](https://discord.gg/moonfin)

> **[← Back to main Moonfin project](https://github.com/Moonfin-Client)**

Moonfin is a media client for Jellyfin, Emby, Plex and Silo servers, built with Flutter. One shared codebase powers phones and tablets, Windows, macOS, and Linux, Android TV, Fire TV, and Apple TV, and the browser. It's made for people who want a modern, customizable experience on every screen they own.

## Where to get it

| Platform            | Download                                                                                                                                                                                                                                                                                       |
| ------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Android Mobile / TV | [![Google Play](https://img.shields.io/badge/Google%20Play-grey?logo=Google+Play\&label=)](https://play.google.com/store/apps/details?id=org.moonfin.androidtv)<br>[![F-Droid](https://img.shields.io/badge/F--Droid-1976D2?logo=fdroid\&logoColor=white)](https://fdroid.link/#https://fdroid.moonfin.io/repo?fingerprint=E92F0E888A61F60272533D023BE022A570CFA4933D57235EE48732D3742EBE96) |
| Fire TV             | [![Amazon Appstore](https://img.shields.io/badge/Amazon%20Appstore-FF9900?logo=amazon\&logoColor=white)](https://www.amazon.com/Moonfin/dp/B0H76BG3DW)                                                                                                                                         |
| iOS                 | [![App Store](https://img.shields.io/badge/App_Store-0D96F6?logo=app-store\&logoColor=white)](https://apps.apple.com/app/moonfin/id6761283970)                                                                                                                                                 |
| Linux               | [![Flathub](https://img.shields.io/badge/Flathub-000000?logo=flathub\&logoColor=white)](https://flathub.org/en/apps/io.moonfin.moonfin)<br>[![Snap Store](https://img.shields.io/badge/Snap%20Store-82BEA0?logo=snapcraft\&logoColor=white)](https://snapcraft.io/moonfin)<br>[![Arch Linux](https://img.shields.io/badge/Arch%20Linux-1793D1?logo=arch-linux\&logoColor=fff)](https://aur.archlinux.org/packages/moonfin-bin)<br>[![Linux](https://img.shields.io/badge/Linux-FCC624?logo=linux\&logoColor=black)](https://github.com/Moonfin-Client/Moonfin-Core/releases) |
| macOS               | [![App Store](https://img.shields.io/badge/App_Store-0D96F6?logo=app-store\&logoColor=white)](https://apps.apple.com/app/moonfin/id6761283970)<br>[![Homebrew](https://img.shields.io/badge/Homebrew-FBB040?logo=homebrew\&logoColor=fff)](https://formulae.brew.sh/cask/moonfin)              |
| tvOS                | [![App Store](https://img.shields.io/badge/App_Store-0D96F6?logo=app-store\&logoColor=white)](https://apps.apple.com/app/moonfin/id6761283970)                                                                                                                                                 |
| Windows | [![Microsoft Store](https://img.shields.io/badge/-grey?logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyMyAyMyI%2BPHBhdGggZmlsbD0iI2YyNTAyMiIgZD0iTTEgMWgxMHYxMEgxeiIvPjxwYXRoIGZpbGw9IiM3ZmJhMDAiIGQ9Ik0xMiAxaDEwdjEwSDEyeiIvPjxwYXRoIGZpbGw9IiMwMGE0ZWYiIGQ9Ik0xIDEyaDEwdjEwSDF6Ii8%2BPHBhdGggZmlsbD0iI2ZmYjkwMCIgZD0iTTEyIDEyaDEwdjEwSDEyeiIvPjwvc3ZnPg%3D%3D&label=Microsoft+Store)](https://apps.microsoft.com/detail/9plb327dd51d)<br>[![Release](https://img.shields.io/github/v/release/Moonfin-Client/Moonfin-Core?label=Release&logo=github&logoColor=white)](https://github.com/Moonfin-Client/Moonfin-Core/releases)<br>[![WinGet](https://img.shields.io/winget/v/Moonfin.Moonfin?label=WinGet&logo=windows&logoColor=white)](https://winstall.app/apps/Moonfin.Moonfin)<br>or `winget install Moonfin.Moonfin` |                                                                                                     |

## Supported Servers

| Server | Minimum Version | Status |
|--------|------------------|--------|
| Jellyfin | 10.8.0+ | Full support |
| Emby | 4.8.0.0+ | Full support (the admin panel needs 4.9+) |
| Plex | Plex Media Server 1.43+ | Supported. Moonbase features need the [Moonbase for Plex](https://github.com/Moonfin-Client/Plugin/blob/master/Go/README.md) companion |
| [Silo](https://github.com/Silo-Server/silo-server) | API v2 (`api_major` 2) | Supported through Silo's native API, see below |

### Silo

Moonfin talks to Silo through its native API (`/api/v2`), not its Jellyfin-compatible service. Add the server by its native address, which is port 8090 with Silo's Docker Compose setup or 8080 without Docker. If you enter the Jellyfin-compatible address on port 8096, Moonfin offers to connect to Silo directly, or you can keep it as a Jellyfin server. Silo servers on your local network also show up under Discovered Servers, except on web.

Sign-in with a password or a code, Home, libraries, search, favorites, watched state, ratings, collections, playback, skip intro and credits, trickplay, household profiles with their PINs, and downloads with offline progress sync all work.

Requests use Silo's own requests feature in place of Seerr, and Watch Parties use Silo's own watch party rooms. Settings sync, admin defaults, server messages, custom themes and MDBList and TMDB ratings need [Moonbase](https://github.com/Moonfin-Client/Plugin) for Silo, installed from Plugins > Catalog in Silo's admin pages.

Live TV and DVR, music, playlists, the server admin panel (Silo's is in its web app) aren't available on Silo, so Moonfin hides them while a Silo server is active. Books, audiobooks, 4K requests and Silo's server-side download subscriptions aren't supported yet.

If a Silo server has a newer API than your version of Moonfin, Moonfin won't connect to it and asks you to update Moonfin.

## Platform Support

| Platform | Minimum Version | Status |
|----------|------------------|--------|
| **Android** | 7.0 (API 24) | Full support |
| **Android TV / Google TV** | Android 7.0 (API 24) | Full support |
| **Fire TV** | Fire OS 6 | Full support |
| **iOS** | 18.0 | Full support |
| **Apple TV (tvOS)** | 18.0 | Full support |
| **macOS** | 15.0 (Sequoia) | Full support |
| **Windows** | 10 (x64 and ARM64) | Full support |
| **Linux** | Ubuntu 24.04, Debian 13, Fedora 39, or any distro with glibc 2.38. Older ones like Raspberry Pi OS Bookworm can use Flathub | Full support (Wayland and X11) |
| **Web** | Modern browsers (installable PWA) | Full support |

> Android TV, Fire TV, and Apple TV ship from this same codebase with a TV-tuned interface and D-pad navigation. Fire TV runs the same native backend as Android TV. Web runs as an installable PWA through the Moonbase server plugin.

## Features

- **One codebase, every screen.** Phones, tablets, desktop, Android TV, Apple TV, and web, with navigation tuned for touch, pointer, and remote.
- **Playback that just works.** Wide codec support including AV1, HEVC, Dolby Vision, Dolby Atmos, HDR10+, and audio passthrough. Dolby Vision Profile 7 direct plays on Apple and Android TV, converted in real time instead of transcoded, with most of a FEL file's enhancement layer kept on Apple devices and on Android TV boxes that can take it. Windows, and Linux on Wayland, can send HDR to the display untouched. Two subtitle tracks can show at once on every player. See [Playback and Codecs](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Playback-and-Codecs).
- **A native Apple player**, the default on iPhone, iPad, Apple TV and Mac, with Moonfin's own player one setting away.
- **A mini player on desktop** that keeps the video playing in a bar along the bottom while you browse.
- **Offline downloads** in original or smaller server-transcoded quality, with automatic folder organization, offline subtitles, automatic downloads of new episodes for the series you follow, and Smart downloads on phones and tablets that keep the next episodes of a show downloaded and clear them once watched. See [Downloads](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Downloads).
- **Ebooks and audiobooks.** Read EPUB, MOBI, AZW/AZW3, PDF, and comic archives, with your reading progress synced to the server, search inside a book, and page fitting and zoom for comics. Play M4B audiobooks with chapter navigation.
- **Multi-server unified library** that merges several servers into one browsable, searchable UI, and can fold every server's movies and shows, Plex and Silo included, into one Movies and one TV Shows library.
- **Library styles** for video, music, and book libraries, from the classic grid to a docked side panel, an immersive music hero, or a bookstore shelf.
- **A setup wizard on first run** that asks how you want the app to look, with live previews built from your own artwork, and a Settings screen that previews each change live.
- **Navigation your way**, as a sidebar, a top bar or a bottom bar, with a few styles of each.
- **Surprise Me** for when you can't decide. Answer a few quick questions and Moonfin finds something in your library.
- **Ten detail screen styles** to pick from: Classic, Modern, Spotlight, Nouveau, Minimalist, Stage, Premiere, Quick Look, Frost, and Marquee.
- **Featured media bar** with six layouts, a New Releases source that labels new movies and episodes, a sort order, and optional in-bar trailer previews.
- **Themes and a Theme Store.** A theme can change the fonts, cards, navigation, media bar and even how the details pages are laid out, as well as the colors. Preview one before you keep it, or build your own in the [theme editor](https://moonfin.io/theme-editor). There's also an OLED mode for true blacks, custom loading animations, and a screensaver on TV.
- **An integrated admin panel** for Jellyfin and Emby, covering settings, users, libraries, Live TV, logs, devices, and analytics, plus a messages window for notes from your server admin.
- **Discovery with Seerr** built into the details screen, with trending, popular, and upcoming rows and request status overlays.
- **Smart Search** that finds titles from a plain sentence, **poster labels** like 4K and HDR, and a **Calendar** of what's coming up in Sonarr and Radarr with reminders on phones and tablets, all served by the Moonbase plugin.
- **Live TV and DVR** with a program guide, rewind on channels that keep a rewind window, a quick channel changer on TV, automatic recovery when a channel stalls, and recording management that can keep your recordings apart from everyone else's.
- **Client certificates (mTLS)** for servers that require one, with a page you open on your phone to send the certificate to a TV.
- **Trickplay scrubbing** as a single thumbnail, a filmstrip, or full screen, on both Jellyfin and Emby, and a thin progress bar that stays while you watch.
- **Cinema Mode and segment skipping** for pre-rolls, intros, credits, and SponsorBlock.
- **Casting and remote control** over Google Cast, DLNA, and AirPlay. Other Jellyfin apps can steer Moonfin too.
- **Phone remote and typing** for the TV app. Scan a code once from Settings > General or the TV keyboard, and a web page on your phone becomes a remote and a keyboard for the TV whenever both are on the same Wi-Fi. No app needed on the phone.
- **Watch Parties** with chat, reactions, invite links, and voting on what to watch. The whole room moves on to the next episode together. Moonbase hosts them on Jellyfin, Emby, and Plex, Silo hosts its own, and SyncPlay is still there on Jellyfin.
- **Personal ratings** as a like, five stars with half and quarter steps, or a score out of ten, usable to sort or filter a library.
- **Kids Mode** with a Home, pages and a player made for children. Getting out takes a PIN, or a grown-up who says yes from their own device. Blocked ratings apply everywhere in the app.
- **Notifications you control**, with a page to pick what you hear about, set quiet hours and look back at old alerts, served by the Moonbase plugin.
- **Make it yours** with a profile picture you upload or pick from a set of people and animals, and twelve app icons to choose from.
- **Beyond the app**, with Android Auto, CarPlay, and Home Screen widgets on iPhone and iPad.
- **Achievement Badges** drawn natively when your Jellyfin server runs the Achievement Badges plugin, including its friends list and chat.
- **Anime markers** for filler, recap, canon, and subbed or dubbed episodes, served by the Moonbase plugin.
- **Home rows your way**, in Classic, Modern or Carousel style for every row or row by row, with IMDb, TMDB, MDBList and streaming service charts, Seerr rows, and a seasonal holiday row. See [Home Rows](https://github.com/Moonfin-Client/Plugin/wiki/Home-Rows).
- **Privacy built in.** Crash reports only go to your own server, push notifications only start when your server can send them, and logs scrub addresses and tokens. See [Where Your Data Is Stored](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Where-Your-Data-Is-Stored).
- **Ratings from MDBList and TMDB**, and in-app update checks.

The full list is on the [Features](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Features) wiki page.

## Screenshots

### TV and desktop

<p align="center">
  <img src="assets/images/tv/1-home.png" width="100%" alt="Home screen with the featured media bar" />
</p>
<p align="center">
  <img src="assets/images/tv/2-playback.png" width="49%" alt="Player with trickplay thumbnails and the subtitle menu" />
  <img src="assets/images/tv/5-livetv.png" width="49%" alt="Live TV guide, channel changer and player" />
</p>
<p align="center">
  <img src="assets/images/tv/3-details.png" width="49%" alt="The five detail screen styles" />
  <img src="assets/images/tv/4-mediabars.png" width="49%" alt="The six media bar styles" />
</p>
<p align="center">
  <img src="assets/images/tv/8-home-rows.png" width="49%" alt="Modern and Classic home rows" />
  <img src="assets/images/tv/6-navigation.png" width="49%" alt="Top and Sidebar navigation" />
</p>
<p align="center">
  <img src="assets/images/tv/7-books-games.png" width="49%" alt="Books library and retro game library" />
  <img src="assets/images/tv/9-music.png" width="49%" alt="Music player with synced lyrics" />
</p>

### Mobile

<p align="center">
  <img src="assets/images/phone/1-home.png" width="24%" alt="Phone home screen with the featured media bar" />
  <img src="assets/images/phone/2-playback.png" width="24%" alt="Phone player with trickplay and the subtitle menu" />
  <img src="assets/images/phone/3-details.png" width="24%" alt="The five detail screen styles on a phone" />
  <img src="assets/images/phone/4-mediabars.png" width="24%" alt="The six media bar styles on a phone" />
</p>
<p align="center">
  <img src="assets/images/phone/7-navigation.png" width="24%" alt="Top, Sidebar and Bottom navigation on a phone" />
  <img src="assets/images/phone/5-livetv.png" width="24%" alt="Phone Live TV guide and player" />
  <img src="assets/images/phone/6-books-games.png" width="24%" alt="Phone books and retro game libraries" />
  <img src="assets/images/phone/8-music.png" width="24%" alt="Phone music player with synced lyrics" />
</p>

## Installation

The store links above are the easy route. To install a file yourself, download it from the [Releases page](https://github.com/Moonfin-Client/Moonfin-Core/releases) and pick the one for your device:

| Platform | File |
|---|---|
| Android phones, tablets, Android TV, Google TV and Fire TV | `Moonfin_Android_v<version>.apk` |
| iOS | `Moonfin_iOS_v<version>_unsigned.ipa` (for self-signing) |
| Apple TV | `Moonfin_tvOS_v<version>_unsigned.ipa` (for self-signing) |
| Windows x64 | `Moonfin_Windows_v<version>.exe` |
| Windows ARM64 | `Moonfin_WindowsARM64_v<version>.exe` |
| macOS | `Moonfin_macOS_v<version>.dmg` |
| Linux x64 | `Moonfin_Linux_v<version>.<ext>` (AppImage, deb, rpm, snap, flatpak, tarball) |
| Linux ARM64 | `Moonfin_LinuxARM64_v<version>.<ext>` (same formats) |
| Web | Served as a PWA by the [Moonbase](https://github.com/Moonfin-Client/Plugin) server plugin, no download needed |

On Linux, the easiest route is [Flathub](https://flathub.org/en/apps/io.moonfin.moonfin) with `flatpak install flathub io.moonfin.moonfin`. It's also the way to go on Raspberry Pi OS Bookworm and other Debian 12 systems, which the release files don't run on. It's also on the [Snap Store](https://snapcraft.io/moonfin) with `sudo snap install moonfin`. On Arch Linux, install from the AUR with `yay -S moonfin-bin` (or `paru -S moonfin-bin`, `pamac build moonfin-bin`).

Click-by-click steps for every platform are on [Installation](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Installation), and [Getting Started](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Getting-Started) covers connecting to your server for the first time.

## Building

Flutter stable 3.50 or newer is the one thing every platform needs (Dart 3.14 comes with it). Each target also needs its own toolchain: Android Studio with the SDK and NDK for Android, Xcode and CocoaPods for iOS and macOS, the flutter-tvos toolchain for Apple TV, Visual Studio and vcpkg for Windows, and a handful of development packages on Linux. Every Android command also takes a `--flavor`.

```bash
git clone https://github.com/pipihhh/Moonfin-Core.git
cd Moonfin-Core
flutter pub get
```

The per-platform build commands are on [Building from Source](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Building-from-Source).

### 打包和发布安卓版(本 fork)

Windows 上的完整步骤见下面的「在 Windows 上打包」。macOS 和 Linux 在仓库根目录运行:

```bash
./release-android.sh --check   # 只检查环境、签名和版本号,不打包
./release-android.sh           # 检查通过后打包
```

脚本能在 macOS、Linux 和 Windows(Git Bash)上运行。它先做检查,把缺的东西一次列全;通过后打包,再检查打出来的 APK 签名、包名和版本号对不对,不对就删掉 APK。成功后仓库根目录会有 `Moonfin_Android_v<版本>.apk` 和同名的 `.apk.sha256`,屏幕上会打印发布命令。脚本自己不会推送代码,也不会发布。

#### 在 Windows 上打包

打包用的是同一个 `release-android.sh`。`release-android.cmd` 只负责找到 Git for Windows 自带的 bash 来运行它,不要另装 WSL。

**1. 安装工具**(路径里不要有空格和中文,尤其是 Flutter、Android SDK 和仓库目录):

- [Git for Windows](https://git-scm.com/download/win),按默认选项安装。
- [Flutter 3.50.4](https://docs.flutter.dev/release/archive),解压到 `C:\flutter`,把 `C:\flutter\bin` 加进 PATH。
- JDK 17,例如 [Temurin 17](https://adoptium.net/temurin/releases/?version=17)。装在默认位置脚本能自己找到。
- [Android Studio](https://developer.android.com/studio)。在 SDK Manager 里勾选:SDK 平台 34、35、36,build-tools 36.0.0,Command-line Tools,CMake 3.22.1,NDK 28.2.13676358(后两项要勾 Show Package Details 才能选版本)。SDK 默认装在 `%LOCALAPPDATA%\Android\Sdk`;如果 Windows 用户名带空格或中文,换到 `C:\Android\Sdk` 并设置环境变量 `ANDROID_HOME`。
- [GitHub CLI](https://cli.github.com/),只在发布时用。

装完在 PowerShell 里执行:

```powershell
flutter doctor --android-licenses   # 一路输入 y
gh auth login
```

**2. 系统设置**

- 打开开发者模式:设置里搜「开发者」。Flutter 插件要建符号链接,没开会打包失败,脚本会检查。
- 允许长路径,否则拉取依赖或编译原生代码时可能报文件名过长:`git config --global core.longpaths true`。
- 预留至少 30 GB 磁盘空间,仓库放在 NTFS 分区上。
- 内存建议 16 GB 以上(`android/gradle.properties` 给 Gradle 设了 8 GB)。
- 打包时要联网访问 GitHub、pub.dev 和 Google 的 Maven 仓库,部分原生库是编译时下载的。

**3. 拉代码**。放在短路径下,并和 pub 缓存在同一个盘(默认是 C 盘):

```powershell
mkdir C:\src
cd C:\src
git clone https://github.com/pipihhh/Moonfin-Core.git
```

**4. 放签名文件**。从现在打包用的电脑(或备份)把这两个文件复制过来,用 U 盘或加密的方式传,不要发到聊天群或提交进仓库:

- `release.keystore` 放到 `C:\src\Moonfin-Core\android\app\`
- `keystore.properties` 放到 `C:\src\Moonfin-Core\android\`

如果要用记事本新建或修改 `keystore.properties`,保存时编码选 `UTF-8`,不要选「带有 BOM 的 UTF-8」;并确认文件名没有变成 `keystore.properties.txt`(资源管理器里打开「显示文件扩展名」)。

**5. 检查和打包**。在仓库目录的 PowerShell 里:

```powershell
.\release-android.cmd --check
.\release-android.cmd
```

也可以在资源管理器里双击 `release-android.cmd` 打包,结束后窗口会停住。第一次打包要下载依赖,时间比较长。

**6. 发布**。脚本最后打印的几行命令,复制到 PowerShell 里逐行执行。

仓库里的 `build-android.ps1` 不做任何检查,缺签名文件时会打出装不上的包,发布不要用它。

#### 要准备的环境(macOS 和 Linux)

- Flutter 3.50.4(在 PATH 里,或用 `FLUTTER_BIN` 指向 `flutter` 可执行文件)
- JDK 17(`JAVA_HOME` 不是 17 时脚本会在常见安装位置找,只在打包时临时使用)
- Android SDK(`ANDROID_HOME`,或默认位置 `~/Library/Android/sdk`、`~/Android/Sdk`),其中装好:SDK 平台 34、35、36,build-tools 36.0.0,CMake 3.22.1,NDK 28.2.13676358
- `git` 和 `curl`;发布时还要登录过的 [GitHub CLI](https://cli.github.com/)(`gh`)

#### 签名文件

两个文件,都已被 `.gitignore` 忽略,不要提交:

- `android/app/release.keystore`:密钥库本身,文件名和位置固定。
- `android/keystore.properties`:每行一个 `名字=值`,值不要加引号:

```properties
storeType=PKCS12
storePassword=<密钥库密码>
keyAlias=<密钥别名>
keyPassword=<密钥密码>
```

`storeType` 按密钥库的实际类型填(`PKCS12` 或 `JKS`)。

每个版本都必须用同一个密钥签名。安卓只允许签名相同的 APK 覆盖安装,换了密钥,已经装过的设备只能卸载重装,应用里的数据会丢。密钥丢了无法找回,所以要把这两个文件另外备份到仓库之外、打包电脑之外的安全地方。

注意:直接运行 `flutter build`、`build-android.sh` 或 `build-android.ps1` 时,如果缺这两个文件,打包照样成功,但用的是调试签名,装不到已有版本上。发布用的包请用 `release-android.sh` 打。

#### 改版本号

改 `pubspec.yaml` 里的 `version:` 一行,格式是 `版本名+构建号`,例如 `3.2.0-pipihhh+30000170`。每次发布两个都要比上一次发布大:

- 构建号(`+` 后面的数字)变大,安卓才允许覆盖安装。
- 版本名变大,应用内才会提示更新。先比前面三段数字;数字相同时,在后缀后面加序号,如 `3.2.0-pipihhh` 之后是 `3.2.0-pipihhh.1`、`3.2.0-pipihhh.2`。

改完要提交,脚本不接受有未提交改动的工作区(自动生成的 `lib/l10n/app_localizations*.dart` 除外)。

#### 发布

按脚本最后打印的命令执行:先推送当前提交,再用 `gh release create` 发布。发布要满足:

- 标签就是版本名,不带 `v`,也不带 `+构建号`。
- 附件是 `.apk` 和 `.apk.sha256` 两个文件。
- 发成正式版本。草稿和预发布版本,应用内更新看不到。

#### 装机和应用内更新

- 第一次安装:把 APK 装到电视或手机上(U 盘、浏览器下载或 `adb install`),需要允许安装未知来源应用。包名是 `org.moonfin.androidtv.pipihhh`,可以和官方版 Moonfin 同时安装。
- 应用内更新读 `pipihhh/Moonfin-Core` 的最新正式版本,版本名比已安装的新才提示。已安装的版本必须是用同一个密钥签名的,新包才能装上。通过应用商店安装的版本不走应用内更新。

## Documentation

The deeper reference material lives in the [Wiki](https://github.com/Moonfin-Client/Moonfin-Core/wiki):

| Page | What it covers |
|------|----------------|
| [Features](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Features) | The full feature list, section by section |
| [Playback and Codecs](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Playback-and-Codecs) | The backend per platform, the codec table, HDR, and audio passthrough |
| [Downloads](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Downloads) | Original and transcoded downloads, quality presets, and storage paths |
| [Installation](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Installation) | App store links first, then installing a release file by hand on every platform, and how updates work |
| [Getting Started](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Getting-Started) | Connecting to your server, Quick Connect, the setup wizard, and the settings worth a look on day one |
| [User Guide](https://github.com/Moonfin-Client/Moonfin-Core/wiki/User-Guide) | The player on touch, remote and keyboard, Live TV, casting and remote control, watch parties, Seerr requests, the Calendar, notifications, downloads, subtitle downloads, themes, parental controls, and Kids Mode |
| [Common Problems](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Common-Problems) | Plain fixes for connection, login, playback, sound, subtitle, download and casting trouble |
| [Collecting Logs](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Collecting-Logs) | Capturing a diagnostic report for a bug report |
| [Custom mpv Configuration](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Custom-mpv-Configuration) | Tuning playback with your own `mpv.conf`, allowed options, and SVP on Windows |
| [Building from Source](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Building-from-Source) | Toolchain versions, step by step setup, and the build commands for every platform |
| [Development](https://github.com/Moonfin-Client/Moonfin-Core/wiki/Development) | Developer notes, contributing guidelines, and the pull request process |

## Contributing

Contributions are welcome. Check the existing issues first, discuss major feature changes before implementing them, match the existing code style, run `flutter analyze`, and test on at least one target platform. Keep pull requests focused and include context, screenshots or logs where useful.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the full guidelines and the pull request process.

## Help translate Moonfin [here](https://translate.moonfin.io/projects/moonfin/moonfin-core/)

<a href="https://translate.moonfin.io/projects/moonfin/moonfin-core/">
  <img
    src="https://translate.moonfin.io/widget/moonfin/moonfin-core/multi-auto.svg"
    alt="Moonfin Core translation status by language"
  />
</a>

## Support and Community

- **Issues**: [GitHub Issues](https://github.com/Moonfin-Client/Moonfin-Core/issues)
- **Discussions**: [GitHub Discussions](https://github.com/Moonfin-Client/Moonfin-Core/discussions)
- **Discord**: [Discord](https://discord.gg/moonfin)
- **Upstream Jellyfin**: [jellyfin.org](https://jellyfin.org)

## Credits

Moonfin is built on the work of:
- **[Jellyfin Project](https://jellyfin.org)**
- **Jellyfin client contributors**
- **Moonfin contributors**
- **[MakD](https://github.com/MakD)** - Original Jellyfin-Media-Bar concept that inspired our featured media bar
- **[MediaLyze](https://github.com/frederikemmer/MediaLyze)** The Admin analytics UI was inspired by this open-source project 

## License

Moonfin is free software. You can redistribute it and modify it under the terms
of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License or, at your option, any later version. See
[LICENSE](LICENSE) for the version 3 text.

---

<p align="center">
  <strong>Moonfin</strong> is an independent project and is not affiliated with the Jellyfin or Emby projects.<br>
  <a href="https://github.com/Moonfin-Client">← Back to main Moonfin project</a>
</p>
