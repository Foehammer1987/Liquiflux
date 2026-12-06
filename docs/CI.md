# Builds and CI

Liquiflux has two git homes, and each has its own workflows folder:

| | Forgejo (self-hosted) | GitHub |
| --- | --- | --- |
| Used for | Day-to-day work: branches, pull requests, test builds | Public releases, once code with working builds is pushed there |
| Workflows | `.forgejo/workflows/` | `.github/workflows/` |
| Builds | Tests, Android TV APKs, Samsung TPKs, as run artifacts | Tests, Windows installer and zip, Android TV APKs, Samsung TPKs |
| Publishes | Forgejo releases and pre-releases from `v*` tags | GitHub releases (which the in-app updater reads) and WinGet |

Forgejo only reads `.forgejo/workflows` once that folder exists, and GitHub never reads it, so
the same repository works on both without either running the other's workflows. Keep both
sets building the same way: a change to how the app is built goes into both files.

The passes to run on real devices before a release (passthrough and others) are in
[REGRESSION.md](REGRESSION.md).

## Forgejo workflows

- `build.yml`: on every pull request, push to `main`, and Run workflow. Runs the
  `console_core`, `console_ui` and app tests (also as a TV), then builds the release APKs for
  `armeabi-v7a` (32-bit TVs such as the Shield) and `arm64-v8a`, named
  `Liquiflux-<version>-run<N>-android-tv-<abi>.apk`, with a `SHA256SUMS.txt`. Download them from the
  run's page (Artifacts).
- `build.yml`'s `goldens` job runs the golden screenshots (`tools/goldens.sh`): whole screens
  drawn at phone, tablet, TV and desktop sizes from the test data and compared with the
  pictures in `app/test/golden/goldens/`. When a screen changed, the job fails and the run's
  `golden-failures` artifact has a before, after and difference picture for each. If the change
  is meant, add the label `redraw goldens` to the pull request (after the device screenshots
  are on it): `goldens.yml` redraws them in the CI image and commits them to its branch.
  Settings shows a fixed version in the pictures, so a version bump never redraws them.
- `goldens.yml`: the `redraw goldens` label, or Run workflow on a branch. Redraws the golden
  screenshots, commits them to the branch (never `main`) and lists them on the pull request.
- `build.yml` also has a `windows` job: the Windows zip and installer
  (`Liquiflux-<version>-windows-x64.zip`, `Liquiflux-<version>-Setup-x64.exe`), built on a
  Windows runner (see below).
- `build.yml`'s test job also analyzes the app and both packages with the stricter rules in
  their `analysis_options.yaml` (any finding fails), and runs `dart tools/house_rules.dart`:
  no LAN address or one-PC path may be added (the same patterns the GitHub promotion refuses,
  caught at pull-request time), and links open only through `openExternal`.
- The same job prints a code report (`tools/code_report.sh`, kept as the `code-report`
  artifact): unused files and code, parameters that never get null, and the largest and most
  tangled functions, from `dart_code_linter` (pinned in the script). It is a cleanup list and
  never fails the job.
- `tizen.yml`: on pull requests that touch the app, pushes to `main` and Run workflow. Three
  TPKs, one per Tizen version group (see `TIZEN.md`).
- A push to `main` whose exact commit already passed as a pull request (the usual case, since
  pull requests merge by fast-forward) skips the other jobs of `build.yml` and `tizen.yml`: their
  first job, `already-tested`, finds the passed run. That commit's APKs and TPKs are on its pull
  request's run.
- On a pull request, `build.yml`'s `goldens` job runs only when the pull request changes
  something a screen is drawn from: `app/lib`, `app/assets`, `app/test`, the app's pubspec,
  `packages/`, `tools/goldens.sh`, the CI image, `tools/ci/setup-flutter.sh`, the crash retry
  or `build.yml` itself. Run workflow always draws them.
- `webos.yml`: the LG TV IPK, on pull requests that touch the app and Run workflow (not on main), as an artifact. Skipped until the repository
  variable `WEBOS_NDK_LICENSE` is `accepted` (LG's NDK comes with LG's SDK licence; see
  [WEBOS.md](../WEBOS.md)). It runs in the plain `ghcr.io/catthehacker/ubuntu:act-22.04` image and
  installs LG's NDK, Node 16 with the webOS CLI and flutter-webos itself (about 10 minutes); no secrets.
  Run workflow takes `diag` (1 = the on-screen diagnostic panel) and `impeller` (0 = Skia; Impeller otherwise).
- `release.yml`: on a pushed tag `v<version>` (it must match `version:` in `app/pubspec.yaml`).
  Builds the APKs, the Windows zip and installer and the three TPKs, all signed with the real
  keys (it fails rather than ship throwaway-signed files), and publishes them with one
  `SHA256SUMS.txt` as a Forgejo release. `v1.0.15-rc1`, `-rc2`... make pre-releases (test
  builds); `v1.0.15` makes a normal release with that version's `CHANGELOG.md` section. It never
  touches GitHub, and the rc tags stay on Forgejo.
- `apple.yml`: on pull requests and pushes to `main` that touch an Apple target (`app/macos`,
  `app/ios`, `app/tvos`, `app/apple`, the two Apple TV packages, `tools/apple_sync.dart`,
  `tools/make-apple-icons.swift`) and Run workflow. Checks `dart tools/apple_sync.dart --check`,
  then debug builds for the Mac, the iPhone/iPad simulator and the Apple TV simulator, unsigned
  and not uploaded. Runs on the Mac runner (see below).
- `collection-pack.yml`: on the 1st of each month (and Run workflow) rebuilds the TV collection
  pack and opens a pull request with it on a `collection-pack/<date>` branch, instead of
  committing to `main`. On GitHub the same workflow now only runs by hand or when its builder
  changes on a branch.

The Linux jobs run on the self-hosted runner (label `docker`) inside two local images, built
once on the runner's Docker host so jobs don't install the same tools every run:

| Image | Built from | Used by | Has |
| --- | --- | --- | --- |
| `liquiflux-flutter-ci:1` | `tools/ci/flutter-image/Dockerfile` (on `ghcr.io/catthehacker/ubuntu:act-24.04`) | `build.yml` test and android, `release.yml` android | Pinned Flutter, JDK 17, Android SDK, NDK and Gradle downloads |
| `liquiflux-tizen-ci:1` | `tools/ci/tizen-image/Dockerfile` (on `ghcr.io/catthehacker/ubuntu:act-22.04`) | `tizen.yml`, `release.yml` tizen | Tizen SDK and packages for all three version groups, flutter-tizen at the pinned commit |

Build them with `docker build -t <image> <folder with the Dockerfile>`. They aren't pushed to a
registry; the runner uses the local copy. Rebuild with a new tag, and bump `image:` in the
workflow, when `FLUTTER_VERSION`, `ANDROID_CMDLINE_TOOLS`, `FLUTTER_TIZEN_COMMIT` or the Tizen
SDK change. A build needs about 15 GB free on the Docker host.

`tools/ci/setup-flutter.sh` and `tools/ci/tizen-build.sh` only install what the image lacks, so
pointing `image:` back at the catthehacker images still works (slower). Between runs the jobs
cache only the pub packages and media_kit's libmpv jars.

Artifacts use `https://code.forgejo.org/forgejo/upload-artifact`, Forgejo's build of the upload
action (GitHub's newer upload-artifact versions don't work with Forgejo).

### Secrets

Add them in Forgejo under the repository's Settings > Actions > Secrets. Without them every
build still runs, signed with a throwaway key.

| Secret | What |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | The APK signing key (`.jks`), base64-encoded |
| `ANDROID_KEYSTORE_PASSWORD` | Its store password |
| `ANDROID_KEY_ALIAS` | Its key alias |
| `ANDROID_KEY_PASSWORD` | Its key password |
| `TIZEN_AUTHOR_P12_BASE64` | Samsung author certificate, base64-encoded |
| `TIZEN_AUTHOR_PASSWORD` | Its password |
| `TIZEN_DISTRIBUTOR_P12_BASE64` | Samsung distributor certificate, base64-encoded |
| `TIZEN_DISTRIBUTOR_PASSWORD` | Its password |

`tools/export-signing-key.ps1` prints the four Android values from the key that
`tools/build-android.ps1` made in `%USERPROFILE%\.liquiflux`, so CI APKs install as updates
over PC builds. Use the same names on GitHub.

## Versions and the changelog

Pull requests don't change the version. A version bump touches `app/pubspec.yaml`,
`app/lib/app_info.dart` and `CHANGELOG.md`, so when every pull request bumped it, each merge
made every other open pull request rebase. Now:

- **A pull request** adds its changelog note as a file of its own in `changelog.d/` (see the
  README there) and leaves the version alone. Its test builds keep the last released version
  and build number; the APK names carry the run number (`Liquiflux-<version>-run<N>-...`) to
  tell them apart, and they install over each other and over that release.
- **A release** starts with one commit made by `tools/release-version.sh X.Y.Z` on `main` (or a
  short pull request): it sets the version, adds one to the build number, and moves the
  `changelog.d/` notes into a new `## X.Y.Z` section at the top of `CHANGELOG.md`. Then tag
  `vX.Y.Z-rc1`, `-rc2`... to test and `vX.Y.Z` to release, as below. The Samsung packages take
  their version from `pubspec.yaml` (`tools/build-tizen.sh`).

## Promoting to GitHub

`tools/promote-to-github.ps1` moves code from Forgejo to GitHub, once a day, run on a PC with a
clone of the Forgejo repository (its `origin`). It:

1. fetches Forgejo's `main` and picks the newest of its last 20 commits whose Forgejo checks all
   passed, including the `build` and `tizen` workflows;
2. fetches GitHub's `main` (read only). If the app version differs from GitHub's, that version
   has to be released on Forgejo first: it promotes the commit tagged `v<version>` (the final
   tag, not an rc), exactly that commit, which must be green and have that version. Without the
   tag it stops and says which tag to make. Then it stops if GitHub already has that commit,
   and if GitHub's `main` isn't an ancestor of it (it never forces);
3. stops if the last promotion was less than 24 hours ago (`-MinHours`);
4. checks the new commits: author and committer emails must be GitHub noreply addresses (or
   Claude's / the Actions bot's), and no added line may hold a LAN address, a local path, the
   PC's name or user name, or a word from `%LOCALAPPDATA%\Liquiflux\promote-blocklist.txt` (one
   per line: other machine names, private email addresses; this file stays on the PC);
5. pushes that commit to GitHub's `main`, no tags, and logs it in
   `%LOCALAPPDATA%\Liquiflux\promote.log`.

GitHub's `release.yml` then publishes a release when the app version is new: plain `v1.0.15`,
never the Forgejo rc tags.

**Then sign it (Foehammer, every release):** when a promotion pushes a new version, the script
waits for GitHub's release workflow on that commit to finish (APKs included, up to
`-SignWaitMinutes`, default 120) and then runs `tools\sign-release.ps1 X.Y.Z` itself, so stay at
the terminal for the two key passwords. `-NoSign` skips that; then (or after exit code 7) run
`powershell -ExecutionPolicy Bypass -File tools\sign-release.ps1 X.Y.Z` on the PC with the key
by hand. It checks that `SHA256SUMS.txt` lists every file of the release with GitHub's own
checksums, signs it with both keys (minisign asks for each password) and uploads
`SHA256SUMS.txt.minisig` (Ed25519) and `SHA256SUMS.txt.minisig2` (post-quantum SLH-DSA). The in-app updater installs nothing without that signature, made by a
key in `updateKeys` (`app/lib/services/updater.dart`) with the trusted comment `liquiflux vX.Y.Z`;
until it's there the update card says the release isn't signed yet. If the APK step reruns
later it rewrites `SHA256SUMS.txt` and removes the old signatures: sign again.

The keys, made once with minisign 2 (`winget install -e --id jedisct1.minisign`):
`minisign -G -E -p %USERPROFILE%\.liquiflux\minisign.pub -s %USERPROFILE%\.liquiflux\minisign.key`
(Ed25519, `.pub` line starts `RW`: what the app checks today) and
`minisign -G -p %USERPROFILE%\.liquiflux\minisign2.pub -s %USERPROFILE%\.liquiflux\minisign2.key`
(SLH-DSA, starts `U0`). Every release carries both signatures, so once Dart can verify SLH-DSA
(#221) the app switches to it and the Ed25519 key is dropped (Foehammer's call, 2026-12-06).
The private keys and their passwords stay on that PC with an offline backup, never in CI or a
repository; the `.pub` file's second line goes in `updateKeys`. To change keys, add the new
public key as a second entry in a release signed with the old key, then sign with the new one.

WinGet: after a GitHub release, Sync fork on Foehammer1987/winget-pkgs, then Actions > WinGet >
Run workflow with the version.

So a new version reaches GitHub like this: bump the version on Forgejo
(`tools/release-version.sh`), test it with
`v1.0.15-rc1`, `-rc2`... (pre-releases on Forgejo only), then tag `v1.0.15` on the commit you
want released. The next run pushes that commit, and GitHub makes its v1.0.15 release from it.
Until then, nothing after the bump goes to GitHub. Commits that don't change the version flow
every day as usual.

**From 1.1.27, before the first promotion that carries it (hard step, Foehammer):** the
Windows and Android builds download libmpv from our forks, and the LGPL wants their modified
source reachable by users. Push `forgeadmin/libmpv-android-video-build` and
`forgeadmin/libmpv-win32-video-cmake` (branch `liquiflux` and their tags) to
`github.com/foehammer1987/` under the same names, and publish the same release files there
(tags `v1.1.7-liquiflux5` and `20241021-liquiflux2`, files and SHA256SUMS unchanged). Without
them a build on GitHub fails at the libmpv download, and the source links on the
Open-Source Licenses page lead nowhere.

`-DryRun` does every check without pushing. Exit codes: 0 pushed or nothing to do, 1 setup
error, 2 not yet (including a new version without its release tag), 3 histories split, 4 scrub
check failed, 5 push failed, 6 the release tag is wrong (another version, or not on `main`), 7
pushed but not signed (the release workflow failed or was slow, or signing stopped).

A scheduled run (below) should add `-NoSign`: it can't type the key passwords, so sign by hand.

To run it daily, add a Task Scheduler task running
`powershell -ExecutionPolicy Bypass -File <clone>\tools\promote-to-github.ps1`.

Token setup: GitHub > Settings > Developer settings > Fine-grained tokens > Generate new token.
Repository access: only this repository. Permissions: Contents and Workflows, read and write.
Expiry: 90 days (renew it when the push starts failing with exit code 5). Save it as a user
environment variable `GITHUB_PROMOTE_TOKEN`. The script also needs `FORGEJO_URL` and
`FORGEJO_TOKEN` to read the Forgejo checks. Tokens are only handed to git and the API in memory,
never written to disk, remotes or the log.

## The Windows runner

Windows jobs (`runs-on: windows`) need a runner on a Windows PC: Forgejo's Docker runner only
runs Linux. Forgejo's own runner has no Windows build, so it's Gitea's runner
(`gitea-runner`, formerly `act_runner`) in host mode, registered for your Forgejo user (all of
its repositories) with the single label `windows:host`, capacity 1, started at logon by a
scheduled task ("Forgejo runner") as the PC's user. It needs Git, Node.js, Flutter, Visual
Studio's C++ tools, Inno Setup 6 (found on PATH or in its default install folders) and, for
Riptide Desktop, 64-bit Python 3.12. While the PC is off, Windows jobs wait in the queue.

Host mode has no container: a workflow runs as that user, with everything that user can reach.
Keep it to private repositories that only trusted people push to.

Without a Windows runner, `tools/build-windows.ps1` builds Windows locally.

## The Mac runner

Apple jobs (`runs-on: macos`) need a Mac. For now that's a borrowed MacBook, so the runner is
temporary: while the Mac is off, asleep or away, `apple.yml` jobs just wait in the queue, and
the workflow isn't a required check, so nothing else waits on it.

It is Forgejo's runner (`forgejo-runner` v12, built from source, since there's no official
macOS build) in host mode, named `macbook-apple`, registered for your Forgejo user with the
single label `macos:host`, capacity 1 and a 2-hour job timeout. It lives in `~/forgejo-runner`
(`config.yaml`, the `.runner` credentials file, `runner.log` and the binary, wrapped in a small
`ForgejoRunner.app` bundle, id `org.forgejo.runner`, so macOS's Local Network privacy can
identify it) and is started at logon by a launchd user agent,
`~/Library/LaunchAgents/org.forgejo.runner.plist`, which runs
`ForgejoRunner.app/Contents/MacOS/forgejo-runner daemon` and restarts it if it stops. Its
`config.yaml` puts `~/dev/flutter/bin`, `~/dev/flutter-tvos/bin` and `/opt/homebrew/bin` on
the jobs' `PATH` and sets `LANG`/`LC_ALL` to `en_US.UTF-8` for CocoaPods. It needs Xcode,
CocoaPods, Node.js (for the checkout action), Flutter and flutter-tvos (README.md, "Apple TV").
If `runner.log` says `no route to host` for the Forgejo address, macOS is blocking it from the
local network: allow Forgejo Runner under System Settings > Privacy & Security > Local Network.
A bare binary started by launchd isn't listed there, which is why it is wrapped in the bundle.

Each job's checkout lands in a new random folder, and Xcode keys its DerivedData on the
project's path, so `tools/ci/apple-build.sh` copies the checkout into one fixed folder per
target, `~/forgejo-runner/apple-build/<macos|ios|tvos>`, and builds there. Xcode's intermediate
builds, the Swift packages (AetherEngine, FFmpeg) and Pods then carry over between runs, and the
downloads stay in the Mac's shared caches (`~/.pub-cache`, `~/Library/Caches/org.swift.swiftpm`,
`~/.cocoapods`, Flutter's and flutter-tvos's `bin/cache`). Only `app/build` is deleted after each
run. To force a cold build, delete that target's folder.

Like the Windows runner, host mode runs jobs as the Mac's user with everything that user can
reach, so keep it to private repositories that only trusted people push to.

Before the Mac goes back, remove the runner:

```sh
launchctl bootout gui/$(id -u)/org.forgejo.runner
rm ~/Library/LaunchAgents/org.forgejo.runner.plist
rm -rf ~/forgejo-runner
grep -l forgejo-runner/apple-build ~/Library/Developer/Xcode/DerivedData/Runner-*/info.plist \
  | xargs -n1 dirname | xargs rm -rf     # the runner's Xcode builds
```

then delete `macbook-apple` in Forgejo under forgeadmin > Settings > Actions > Runners.

If the Mac also made TestFlight builds (`tools/ci/testflight.sh`), take the signing setup off it:

1. If you want to keep the certificates, export each one first: Keychain Access > login > My
   Certificates, right-click "Apple Distribution: …" (and "3rd Party Mac Developer Installer" /
   "Mac Installer Distribution: …") > Export, as a password-protected `.p12`. Keep it in a
   password manager. Without it, make a new certificate on the next Mac and revoke the old one
   at developer.apple.com.
2. Delete those certificates and their private keys from the login keychain (Keychain Access,
   or `security delete-identity -Z <SHA-1>` with the hash from
   `security find-identity -v -p codesigning`).
3. `rm -rf ~/.appstoreconnect` (the App Store Connect API key and `testflight.env`). Keep your
   own copy of the `.p8`: Apple lets you download it only once.
4. Sign Xcode out of the Apple account: Xcode > Settings > Accounts, select it, −.
5. Delete the team's provisioning profiles, which are downloaded again on any other Mac:
   `~/Library/Developer/Xcode/UserData/Provisioning Profiles` and
   `~/Library/MobileDevice/Provisioning Profiles`.
6. `rm -rf app/build/testflight` in each checkout (the archives are signed with the team's
   certificate).
