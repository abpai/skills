---
name: visual-pr
description: Create or update a pull request with a concise visual outline that explains the change to reviewers. Use when opening a PR, when a branch is ready for review, or when a PR description needs writing or refreshing.
disable-model-invocation: false
argument-hint: "[current task or PR]"
license: MIT
metadata:
  author: HumanLayer
  version: "1.1.1"
  upstream_skill: https://github.com/humanlayer/skills/tree/main/plugins/visual-pr/skills/visual-pr
---

# Visual PR

Create or update the pull request for the current task with a short description that a reviewer can follow without knowing the code: who it affects, what changed, and whether it was seen working.

## Workflow

1. Find or create the pull request:
   - If the user names a PR, use that one. When it is merged or its branch is not checked out here, only refresh the description: skip the commit and push below.
   - Run `gh pr view --json url,number,title,state,baseRefName,headRefName,files` on the current branch.
   - Check `git status --short --branch`. Commit task-related changes and push, so the PR diff matches the work. Create the PR if there is none. Follow the repository's git safety rules.
   - If the PR already has a body, you are replacing it. Carry over its links, screenshots and anything a person clearly wrote by hand; move the rest into the new sections or drop it.
   - Ask the user to pick a PR only when the current branch has no relevant work.

2. Gather only the context needed to explain the change:
   - Read the full PR diff (`gh pr diff`) and enough surrounding code to understand behavior and ownership.
   - Read a linked ticket or plan if one exists, and the PR's open review comments. Tell the user about an unanswered finding that looks real; do not settle it in the body.
   - Find out who uses the thing that changed and what they saw before. The opening section starts there.

3. Write the description:
   - Read `references/pr-body.md` and follow it. It holds the template, the rules for each section, an example and the views to draw.
   - Fill in Proof from runs you did in this task or can point to. If the change was never run for real and you can run it now, safely and within the task, do that first. Otherwise say it was not run.

4. Publish it:
   - Write the body to a temporary file outside the repository and run `gh pr edit {number} --body-file {path}`. The command prints the PR URL on success.

5. Report back in this shape:

   ```markdown
   PR: [#{number} — {title}]({pr_url})

   {One or two sentences on what the PR changes.}
   ```

   Mention changed files only when they help explain the result.
