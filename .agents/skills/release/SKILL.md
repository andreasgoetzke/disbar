---
name: release
description: Prepare, publish and follow up a Disbar release. Use whenever the user asks about cutting or shipping a release, what open issues or PRs a branch doesn't address yet, whether it's ready ("any reason not to release now?"), writing release notes or credits, testing the update from the previous version, or replying to and closing issues and PRs after a release.
---

# Release

Read `AGENTS.md` and `docs/releasing.md` first. `docs/releasing.md` is the source of truth for the steps and the notes format. This skill adds when to stop, the checks, and the follow-up after release.

The skill runs in three phases and **stops after phase 1**. The user tests the build, then says to merge and release. Once a release is out, its notes are on GitHub, in Sparkle and in Homebrew, and fixing a mistake means another release. So check everything before publishing, and claim nothing without the output that proves it.

## Phase 1: Prepare (stop at the end)

1. **What's in it, and what's missing.**
   - List the changes since the last tag: `git log $(git describe --tags --abbrev=0)..HEAD`.
   - Map each change to the issue or PR it addresses.
   - List every open issue and PR, including PRs labelled `adopted` and adopt branches already merged. Respect the user's comments on them, such as "close when this ships".
   - Report what this release addresses, what it partly addresses, and what it doesn't. Ask which of the missing ones belong in it.
   - For each language in the release, say whether its translation is verified and which strings are missing (see **Translations** in `AGENTS.md`).
2. **Version.** Update `CFBundleShortVersionString` in `Info.plist` and increment `CFBundleVersion`. If the release has grown beyond its name, say so and rename the `release/<version>` branch to match.
3. **Final review.** Run the `review-pr` skill on the branch: one reviewer, checked findings, fixes, then a re-review by a different reviewer.
4. **Notes.** Write `scripts/notes/<version>.md` following `docs/releasing.md`:
   - changes for users, with an issue link beside each;
   - verified fixes kept separate from experimental ones;
   - a **Thank you** section built from the issue and PR discussions and the `Co-authored-by` trailers on this release's commits, saying exactly how each person helped.

   Then run `scripts/check-notes.sh <version>` and fix everything it reports. Preview the result with `python3 scripts/notes_to_html.py scripts/notes/<version>.md`.
5. **README and screenshots.** Check it still describes the app accurately: compatibility, setup, permissions and behavior. Update it if not. If the UI changed since the last release, including its text or translations, run `./scripts/screenshots.sh` to retake the screenshots for every language's README, and look at each one (see `docs/releasing.md`). It brings windows to the front for a few seconds per language, so tell the user before you run it.
6. **Build to test.**
   - Run `scripts/test-pacing.sh` and `./build.sh`, and quote the results.
   - Hand over the build with `scripts/install-test-build.sh`, with a manual checklist for this release's changes.
   - Offer to test the update path too: download the previous release with `gh release download v<previous> --pattern '*.zip'`, unzip it, install it with `scripts/install-test-build.sh <path>/Disbar.app`, then update from inside the app once this release is published.
7. **Commit and open the PR** into `main`. The PR body links the issues, lists the test results, and uses no closing keywords. Check with `scripts/check-notes.sh <version> --pr <n>`.
8. **Go/no-go.** Say plainly whether anything argues against releasing now: failing checks, untested changes, open Critical findings, unconfirmed experimental support. Then **stop**. Merging and publishing need the user's explicit go-ahead after they've tested.

## Phase 2: Merge and publish (only after the user says to)

Follow **Publish and verify** in `docs/releasing.md`: merge the PR with a merge commit, make `main` up to date and clean, run `./scripts/release.sh`, then verify the tag, asset hashes, appcast and cask.

Report each check with its actual output. The signing, notary and Sparkle credentials are in the keychain, so don't ask for them. If notarytool says the `disbar-notary` profile is missing, the Mac is probably locked: ask the user to unlock it, then retry. If publishing stops partway, check what is already live before resuming, so you don't create duplicate releases or appcast entries.

## Phase 3: Follow up (without asking)

Write in the voice from **GitHub replies** in `AGENTS.md`, and link the release. The release notes thank everyone who helped, every time. In these comments, thank someone only if they haven't been thanked in that thread yet, so read each thread first.

- **Issues the release fixes:**
  - address the reporter by handle, and thank them and anyone else who helped if they haven't been thanked in the thread yet;
  - explain the fix in a sentence or two;
  - say how it was tested;
  - link the release and invite them to say if it's still happening;
  - close the issue.
- **Experimental fixes:** say what was tested and what wasn't, ask the reporter to try it and confirm, label the issue `awaiting confirmation`, and leave it open.
- **PRs labelled `adopted` that shipped:**
  - address the author by handle, and thank them if they haven't been thanked in the thread yet;
  - say what was used and how it changed;
  - mention the co-author credit and how it was tested;
  - link the release and close the PR.
- **Labels:** remove `fixed in branch`, and add `awaiting confirmation` where needed.
- **Report** every comment posted and every issue or PR closed, with links.
