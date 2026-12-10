# Projections for structural changes

Pick the view that answers a reviewer’s question. Projections is a good fit when a PR rewires GitHub Actions jobs, changes workspace dependencies, or reshapes a supported schema or API. A narrow behavior fix, copy change, or version bump usually needs only a small code block or diagram.

1. If `projections` is available, use `projections compare --help` for the installed version’s options. Select a matching file-reading built-in or an existing projection that runs without `--trust`. Compare `BASE...HEAD` using the PR’s actual base and head refs or SHAs so the result matches the PR diff. If the repo has no matching definition, try a built-in in a disposable checkout. For available extractors, see the [built-in catalog](https://github.com/githubnext/projections/blob/main/docs/builtins/README.md).
2. Inspect the result against the diff. Include it only when it shows a meaningful structural change. Use a concise Mermaid diagram or text block in **Change outline** so reviewers can read it directly on GitHub. The CLI can export a standalone interactive file with `--html`. Link an export only through a location the PR’s reviewers can access. Local viewer URLs and paths work only in the agent’s environment.
3. If the CLI or a suitable projection is unavailable, the output is noisy, or extraction fails, use the usual outline. Keep this workflow local and use the repo’s existing sharing arrangements. The PR can be published with the inline outline even when no shared artifact is available.

For example, from a disposable checkout with both PR revisions, compare changes to one workflow:

```sh
projections init ci-jobs --extractor github-actions-jobs \
  --input workflowPath=.github/workflows/ci.yml --no-skill
projections compare --no-cache -p ci-jobs "$base_sha...$head_sha"
```
