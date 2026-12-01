# Security

## Reporting a vulnerability

Please do not open a public issue for a security problem. Report it privately through GitHub instead: on this repository, open Security › Report a vulnerability, or go straight to [the private report form](https://github.com/lucasvu1302/clarify/security/advisories/new). The report stays between you and the maintainer until a fix is out.

Say which Clarify version and macOS version you used, what an attacker could do, and how to reproduce it.

## Supported versions

Clarify is in early development. Only the latest release gets fixes.

## What Clarify does on your Mac

- It goes online only to check your apps for updates: it asks Apple's App Store lookup about the apps it finds, and reads over https the update feed an app names for itself. Those requests keep no cookie or cache. Clarify sends no analytics and has no account or sign-in.
- What it removes goes to your Trash, and only the items you ticked. Two exceptions are stated where they happen: Google Chrome's downloads history is deleted from Chrome's database once a copy of that database is in the Trash, and cutting an app down to your Mac's architecture puts the original app in the Trash.
- Steps that need root, such as removing an app's files from `/Library`, either go through its background helper, which you turn on in Settings › Permissions, or ask for an administrator's password each time. The helper serves only a copy of Clarify signed by the same team with the Hardened Runtime, used by an administrator account. The builds on GitHub Releases are signed ad hoc, so they always ask for the password.
- Full Disk Access and App Management stay off until you turn them on in System Settings › Privacy & Security, where onboarding and Settings › Permissions take you. macOS asks you before Clarify may use Automation, such as when Upkeep asks System Events for your login items.
- It keeps its settings in its preferences domain, `com.lucasvu-labs.clarify`.
- Release builds are signed ad hoc and not notarized. Check a download against `SHA256SUMS.txt`, as [README › Install](README.md#check-a-download) shows.
