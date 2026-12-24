# Localization

**Want to translate Disbar? See [Translating Disbar](../Localization/README.md).** This page is about how translations work in the code, and how to check one that someone has sent.

## How it works

Disbar uses Apple's String Catalogs. Every piece of text a user can see, in every language, is in `Localization/Localizable.xcstrings`, and `build.sh` compiles it into the app. macOS picks the language, and people can change it for Disbar alone in **System Settings › General › Language & Region › Applications**. Text that isn't translated yet shows in English.

All languages share that one file, so two branches that each add a language can conflict on every string. Both sides are wanted: keep both languages' entries, in alphabetical order, then run the report below.

When a translation counts as verified, and what to ask its contributor, is under **Translations** in [`AGENTS.md`](../AGENTS.md).

## Writing text in the code

The English text in the code is the key, so write it where it's used and run `scripts/sync-strings.sh` afterwards.

- **SwiftUI:** string literals in `Text`, `Button`, `Section` and so on are localized already. A view or property that passes text along uses `LocalizedStringResource`, not `String`.
- **AppKit** (alerts, file panels): `String(localized: "…")`.
- **Not for translation** (app names, version numbers): `Text(verbatim:)`. The questions in **Report an Issue…** also stay in English, since issues are answered in English.
- **Whole sentences only.** Don't build one from pieces: other languages order words differently. Write each variant out, as `MainStatusHeader.untrustedMessage` does.
- **Counts:** put the number in the string (`"\(count) more"`). Each language adds its plural forms in the catalog.
- **Comments:** if a string is short or has a placeholder, explain it in the catalog's `comment` for translators.

Changing English text makes a new key. Its translations stay behind under the old key, marked stale, until someone moves or removes them.

## Keeping the catalog in step

This needs full Xcode. Run `./build.sh` once first, since it downloads Sparkle.

```bash
./scripts/sync-strings.sh          # adds new strings to the catalog and marks removed ones stale
./scripts/sync-strings.sh --check  # changes nothing; fails if the catalog is out of date or a translation is broken
```

Both end with a report for each language: how many strings are confirmed, to review, unfinished or missing, and any broken ones (wrong placeholders or **bold** marks, or empty). For the report alone, which doesn't need Xcode, run `python3 scripts/strings_report.py Localization/Localizable.xcstrings`.

`scripts/release.sh` runs the check before it notarizes. Missing and unreviewed strings are reported but don't stop a release. The report has its own tests: `python3 Tests/strings_report_test.py`.

## Checking a contributor's translation

1. Check that the pull request changes only its own language in `Localization/Localizable.xcstrings`, and run `python3 scripts/strings_report.py Localization/Localizable.xcstrings`. Ask for anything that's missing or broken.
2. Strings stay `needs_review` until the contributor has confirmed them, then become `translated`. The app includes every translation in the catalog, whatever its state, even `new`.
3. Compare names that come from macOS, such as **Bypass System Protections**, with the words macOS shows in that language.
4. Run `./scripts/sync-strings.sh` and `./build.sh`. Then quit Disbar, so macOS doesn't bring the running copy forward instead, and look at every screen of the new build in the language:

   ```bash
   open "$PWD/build/Disbar.app" --args -AppleLanguages "(fr)"
   ```
5. If the language has a README, run `./scripts/screenshots.sh <language>` to update its screenshots. A new README shows `main-light.<language>.png` and `main-dark.<language>.png` from `Assets/screenshots/`, laid out like the others.
6. If you commit the translation yourself, credit the contributor with `scripts/coauthor.sh`.
