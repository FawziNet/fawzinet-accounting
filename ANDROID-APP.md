# F=K Solution Android app

- App ID: `com.fawzinet.accounting`
- Display name: `F=K Solution`
- Web assets: `www/index.html` (snapshot of the current feature branch app)
- Scottish Fold cat mascot artwork: `assets/shark-logo.svg`
- Native runtime: Capacitor 7

## Build

Run `npm install`, then `npx cap add android`, then `npx cap sync android`. Open the native project with `npx cap open android`, or build a debug APK with `cd android && ./gradlew assembleDebug`.

The GitHub Actions workflow builds a debug APK and uploads it as an artifact. This is a test APK, not a signed Play Store release.

Before release, regenerate Android launcher icons and splash screens from the shark mascot artwork, test login, collector isolation, WhatsApp handoff, printing, and payment flows on physical devices, then configure a protected release signing key outside the repository.
