---
name: review-pr
description: Review a Disbar pull request or branch, with one independent reviewer, checked findings, and fixes. Use whenever the user asks what you think of a PR, whether a contributor's fix is real or good, to review a branch before merging or releasing ("one more code review", "have Neon/Astra/Opus review this", "are any of these changes risky?"), or to check that a refactor didn't introduce bugs, even if they don't say "review".
---

# Review a PR or branch

Find the problems that matter, prove each one, and fix them (your own work) or recommend what to do (contributor work). Read `AGENTS.md` first.

The user decides based on this review whether to merge or release, so a wrong "looks good" costs more than a slow review. Every finding needs evidence, and every finding you drop needs a reason. The user regularly asks why something was skipped.

## 1. Target

- **A PR number or link:** `gh pr view <n> --comments`, `gh pr diff <n>`. A PR not opened by @stuible is a contributor PR.
- **No target:** the current branch against `main`, uncommitted changes included.
- **Contributor code:** fetch it with `git fetch origin pull/<n>/head:pr-<n>` and review it in a worktree. Never push to their branch.
- **The user's own comments on the PR or its issues are decisions.** "Wait until the release" or "this is superseded" stands unless the user changes it now.

## 2. Read it yourself first

- **Security comes first for contributor PRs.** Follow **Contributor code: read it before running it** in `AGENTS.md`: read every changed line before any build, test or launch, including by the reviewer in step 3. `build.sh` signs with the Developer ID certificate and `scripts/release.sh` holds the notary and Sparkle keys, so if those or the other files listed there changed, show the user the diff and wait.
- **Contributor PRs:**
  - Is the problem real, and is this a good way to solve it? Check the claim the way `triage-issues` checks an issue.
  - Is there a simpler or more native way?
  - Add a short line on the author: account age, and past PRs and issues here and on GitHub (`gh api users/<login>`, `gh search prs --author <login>`). This sets how carefully to review, not whether the change is correct.
- **Risk comes from what a file touches, not from how big the diff is.** The sensitive areas, where Disbar has regressed before, are:
  - the menu bar pacing and restart rules (`Sources/MenuBarIcon/`);
  - the Control Center allowlist and universalaccess writes;
  - the Live Activity hidden-clients list;
  - onboarding gating;
  - file access and bookmarks;
  - quitting and relaunching.
  A small change in one of those gets a deeper look than a large UI change.
- **Regressions:** for every removed or rewritten condition, check `git log -S '<line>'` and `git blame` to see why it was there. Say whether the change brings back a bug that was fixed before.
- **Blast radius:** for changed functions in the sensitive areas, find the callers (`grep -rn`) and check each one still gets what it expects.
- **Missing tests:** note changed logic that `Tests/MenuBarPacing.swift` doesn't cover.
- **What a reviewer without context would miss:**
  - changes outside the stated purpose: deleted doc comments, reformatting, rewritten English text;
  - breaks with `AGENTS.md` structure;
  - whether it's Apple's current recommended way (use the `swiftui-pro` and `swift-concurrency` skills).

## 3. One independent reviewer

Delegate to **one** reviewer: Neon (medium), Astra (low) or Opus (medium). Any of them works. If the one you pick is unavailable or fails, use another. In T3 Code use `delegate_task` (check `orchestrator_capabilities` first); elsewhere use whatever subagent tool exists.

Send it the brief in [reviewer-brief.md](reviewer-brief.md), filled in with the target, the purpose and your notes from step 2. For unpushed work, paste the patch.

## 4. Check the findings yourself

The reviewer is a second opinion, not an authority. For each finding:
- Check it against the actual code. Does the failure scenario really happen? Does the fix break something else, or go against something the user already decided?
- Ask whether the suggestion fixes a problem anyone has. Don't add features nobody uses because a reviewer called it "doing it properly".
- Mark it **fix** or **skip**. Give a one-line reason for every skip.
- Go through the reviewer's **Set aside** list too. Promote anything that deserves to be a finding.
- If a finding is unclear, settle it before fixing anything. Findings are often related, and fixing half of them on a guess goes wrong.

Also check the reviewer's own claims. If it says the tests passed, see its output or run them yourself.

## 5. Then

**The user's own branch:**
1. Fix in order: Critical, then simple fixes, then larger ones. Run `scripts/test-pacing.sh` after each logic change.
2. Re-review the fixes with a **different reviewer from the first**, giving it the brief, the earlier findings and the fixes. Repeat until nothing new comes up.
3. Run `scripts/test-pacing.sh` and `./build.sh` fresh, and quote the results. Never say "should pass".
4. Hand over the build with `scripts/install-test-build.sh` and add a short manual checklist of what changed. For changes involving missing permissions, also offer a separate test copy, as described in `AGENTS.md`.
5. Don't commit unless asked.

**A contributor's PR:** give a verdict.
- **Adopt** (use the `adopt-pr` skill): the idea is right, but it needs work you'd rather do yourself, or it overlaps work in progress.
- **Ask for changes:** self-contained work the contributor can reasonably finish, such as a localization or a docs PR. Draft a review comment in the voice from **GitHub replies**: open with what's good, using the Strengths, then list each requested change and why. Show it to the user before posting. For a translation, also follow **Translations** in `AGENTS.md`.
- **Merge as is:** rare. It still needs a test build on this Mac.
- **Decline:** draft a kind explanation.

## Report

- the verdict;
- strengths;
- the checked findings, each with severity, evidence, and fix or skip with the reason;
- regressions and blast radius, if anything turned up;
- code without tests;
- the test and build output;
- for contributor PRs, the security result: the SHA you read in full, what you found, and what you ran;
- for contributor PRs, the author line and the reply to post.
