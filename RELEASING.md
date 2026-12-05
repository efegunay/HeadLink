# Releasing HeadLink

Releases need a paid Apple Developer account. Users then install the Mac app from a signed,
notarized `.pkg` (GitHub Releases) and the iPhone app from a public TestFlight link, with no Xcode.

## One-time setup

### Mac signing certificates

1. Xcode › Settings › **Accounts**, select your team, **Manage Certificates…**
2. Click **+** › **Developer ID Application**, then **+** › **Developer ID Installer**.

`scripts/make-pkg.sh` finds both in your keychain automatically.

### Notarization credentials

1. At [account.apple.com](https://account.apple.com) › Sign-In and Security › **App-Specific
   Passwords**, create one named `headlink-notary`.
2. Store it for `notarytool` (your team ID is shown at developer.apple.com › Account › Membership):

   ```sh
   xcrun notarytool store-credentials headlink-notary --apple-id <your Apple ID email> --team-id <TEAM_ID>
   ```

   Paste the app-specific password when asked.

### App Store Connect (iPhone app)

1. In `iOS/HeadLinkPhone.xcodeproj`, set your team and the bundle identifier you will publish under.
2. Build to your phone once from Xcode, so Xcode registers that bundle identifier for your team.
3. [App Store Connect](https://appstoreconnect.apple.com) › Apps › **+ › New App**: platform iOS,
   name **HeadLink** (or e.g. *HeadLink Head Tracker* if the name is taken), your bundle identifier,
   SKU `headlink-phone`.
4. TestFlight › **Test Information**: a short description, a feedback email, and the privacy policy
   URL (the GitHub link to [PRIVACY.md](PRIVACY.md)). Under Beta App Review information, add a note
   for the reviewer: *"Companion to the HeadLink Mac app. Without a Mac, tap Start and open
   Advanced to see live head angles from the TrueDepth camera."*
5. TestFlight › **External Testing › +**: create a group named `Public` and turn on **Public Link**.
   Put that link at the top of the GitHub release notes and in README.md; make-pkg.sh uses it by default
   (current link: https://testflight.apple.com/join/4wA8VDY5, override with `HEADLINK_TESTFLIGHT_URL`).

## Each release

```sh
# Mac: build, sign, notarize -> build/release/HeadLink-<version>.pkg
scripts/make-pkg.sh 1.0.0   # installer shows the TestFlight link (https://testflight.apple.com/join/4wA8VDY5)

# iPhone: archive and upload to App Store Connect
scripts/ios-release.sh 1.0.0
```

1. Create a GitHub release `v1.0.0`, attach `HeadLink-1.0.0.pkg`, and put the TestFlight link in
   the notes.
2. When the iPhone build has finished processing, add it to the `Public` TestFlight group. The first
   build of each version waits for Beta App Review (usually under a day).

TestFlight builds expire after 90 days, so upload a new one at least that often.

Local test package without notarization: `HEADLINK_SKIP_NOTARIZE=1 scripts/make-pkg.sh 0.0.1`.
