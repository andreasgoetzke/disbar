---
name: adopt-pr
description: Take a contributor's PR, or an idea from another project such as NoLive, into Disbar on its own branch. Write the code from scratch, credit the author on every commit that uses their work or idea, and track it for the release. Use whenever the user wants to adopt, fold in, integrate, take over or "use the good parts of" a PR, or to borrow a feature or approach from another project.
---

# Adopt a contributor's work

Take the best ideas from someone's work, write our own version, and make sure they get the credit. Read `AGENTS.md` first, especially **GitHub replies**.

Credit matters a great deal here: the user once rewrote history after a release so a contributor would show on the commit that used their idea. Get it right the first time.

## 1. Before starting

- **Review first.** Run the `review-pr` skill on the PR, unless that was just done in this conversation. Its security step comes first: follow **Contributor code: read it before running it** in `AGENTS.md`, and never build, test or launch their branch until you have read every changed line. If they've pushed since the review, read the new commits too.
- **For a PR, note:**
  - the author's trailer, from `scripts/coauthor.sh <login>`;
  - the related issues;
  - anyone else who helped, such as testers or people who pointed to the idea. They go in the release notes.
- **For another project's idea** (NoLive, Protectionless and similar):
  - Check the license before reusing any code. Prefer writing the idea yourself over copying.
  - Read any code from the other project in full before running it, under the same rule.
  - If code is copied, keep its license notice.
  - Note the project's URL and the contributors whose work informed the change.

## 2. Branch

- Create a new branch from an up-to-date `main`, named `adopt/<pr-number>-<short-slug>` (or `adopt/<project>-<slug>`). Each adoption gets its own branch, so it can be reviewed and shipped on its own.
- If a release branch is open, also check that the work merges cleanly with it and still behaves correctly there. Report any conflicts instead of resolving them in the release branch.

## 3. Write it from scratch

- **Write our own code.** Use the PR to understand the problem, the approach and the cases it handles. Don't cherry-pick, merge or apply their commits and rework them, and don't copy their code or comments. If something should be used as is, such as a translation or an image, ask the user first. For a translation, also follow **Translations** in `AGENTS.md`.
- Keep the ideas the review found good. Solve what it found wrong. Leave out what isn't worth having.
- If another agent implements it, give it a written plan with the problem, the approach, the review's findings and these rules, and have it start from a branch without their commits.
- Follow `AGENTS.md` conventions and the `swiftui-pro` and `swift-concurrency` skills. Add tests where the change touches logic that is already tested.
- Run `scripts/test-pacing.sh` and `./build.sh`, and quote the results.

## 4. Credit

- **Every commit that uses their code or their idea** ends with the trailer from `scripts/coauthor.sh`. This applies even though you wrote the code yourself.
- **The trailer gives them the lines of code too.** GitHub's contributor stats count a commit's full additions and deletions for each co-author once it's on `main`. (`git blame` still names only the commit's author.) So:
  - keep changes unrelated to their work in separate commits without the trailer;
  - check it before handing over: `git log --format='%h %an | %s | %(trailers:key=Co-authored-by,valueonly)' main..HEAD`;
  - merge with a merge commit, so the trailers reach `main` unchanged.
- For another project's idea, name and link the project in the commit body. Add a trailer only for people whose code you used.
- **No AI or Claude attribution** anywhere.
- **Open a PR from the adopt branch into `main`.** The body covers:
  - what was adopted from whom (`Adopts #<n> by @login`);
  - what changed from their version and why;
  - the related issues;
  - the test results.

  **Don't use closing keywords** (`Fixes #`, `Closes #`). The original PR and its issues close when the release ships, with a closing comment.
- **Add the `adopted` label to the original PR** (create it if needed) and leave the PR open. The `release` skill uses the label to find PRs to close.

## 5. Test handoff

Hand over the build with `scripts/install-test-build.sh` and write a short manual checklist for this change. Keep a note of how it was tested: the release's closing comment on their PR says so.

Merging is the user's decision. Stop with:
- the PR link;
- the trailer and credit you recorded;
- the test results;
- what still needs checking by hand.

When the branch is merged or dropped, delete the `pr-<n>` ref and any worktree you created for it.
