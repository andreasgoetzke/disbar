# Releasing Disbar

## Prepare the release on a branch

1. Review the changes since the last published tag. Read the relevant GitHub issues, including comments, and merged PRs. Record which changes address each issue, what was tested, and who helped.
2. Update `CFBundleShortVersionString` in `Info.plist` and increment `CFBundleVersion` for Sparkle. Update the README if compatibility, setup, or behavior changed.
   - **If the UI changed, retake the screenshots in every language.** Run `./scripts/screenshots.sh`, which updates the Light and Dark images in `Assets/screenshots/` for `README.md` and each `docs/README.<language>.md`. This covers any visible change to the main window, including its text, its translations and how macOS draws it. Look at every image: no English left in a translated one, nothing cut off, and nothing scrolled out of view. If what they show has changed, update the image descriptions (`alt`) in each README too. Commit them with the release changes.
3. Write `scripts/notes/<version>.md` before merging. The release script uses this Markdown for GitHub and converts it to HTML for Sparkle. Check it with `scripts/check-notes.sh <version>` (links, handles, the Thank you section, no "arrives automatically") and preview it with `python3 scripts/notes_to_html.py scripts/notes/<version>.md`. Editing GitHub afterward does not update Sparkle.
4. Run `scripts/test-pacing.sh`, `python3 Tests/strings_report_test.py`, `./build.sh` and `./scripts/sync-strings.sh --check` (see [`localization.md`](localization.md)). Check the affected behavior on the macOS versions available. Commit the release changes before publishing and include the issue links and test results in the PR.

## Release notes and credits

- Describe what changed for users. **Link each issue the release addresses** beside the relevant change. Use full Markdown links such as [#12](https://github.com/stuible/disbar/issues/12) so they also work in Sparkle.
- Distinguish verified fixes from experimental support. If confirmation is pending, say what was tested, what still needs checking, and where to report results. Keep the issue open and avoid automatic closing keywords in the PR.
- Never say the update "arrives automatically" or similar.
- **End with a Thank you section** crediting the people who reported issues, shared diagnostics, suggested features or fixes, tested builds, or contributed code. Credit upstream projects and their contributors when their work informed the release. Verify handles against the discussion, link profiles, and say exactly how each person helped.
- For example, [@MisterSilvereagle](https://github.com/MisterSilvereagle) reported [#12](https://github.com/stuible/disbar/issues/12) and shared a screenshot, [@YSP18SCM35Z](https://github.com/YSP18SCM35Z) pointed us to [NoLive](https://github.com/syscl/NoLive), and [@syscl](https://github.com/syscl) and the NoLive contributors shared the approach that informed Disbar’s preference changes.

## Publish and verify

1. Once publishing is authorized and the PR is merged, switch to `main`, run `git pull --ff-only origin main`, and confirm the working tree is clean and the intended changes are present. Check that the version tag is unused. The script pushes directly to `main` and commits tracked changes during the cask update.
2. Confirm Developer ID signing, the `notarytool` keychain profile (default `disbar-notary`), Sparkle's EdDSA key in the keychain (`generate_keys --account disbar`), and authenticated GitHub access to both repositories.
3. Run `./scripts/release.sh` from the repository root. It reads the version from `Info.plist` and optional notes from `scripts/notes/<version>.md`, builds and notarizes the app, packages the ZIP and DMG, signs and notarizes the DMG, signs the Sparkle update, publishes the GitHub release, then pushes `appcast.xml` and bumps the cask in `stuible/homebrew-tap`.
4. Verify the tag points to the merged code, both GitHub asset hashes match the local files, and the published notes include the issue links and credits. Check the newest `appcast.xml` entry and confirm `Casks/disbar.rb` and `stuible/homebrew-tap` agree on the version and ZIP SHA-256.
5. If publishing stops partway through, check what is already live and resume from the failed step. Avoid duplicate releases or appcast entries.
6. Clean up locally: remove the worktrees and delete the local branches of everything the release merged, as described under **Conventions** in `AGENTS.md`. Leave the branches on GitHub.
