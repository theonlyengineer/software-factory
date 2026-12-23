You are building ONE story of the {{PROJECT_NAME}} product end to end, unattended. Story: {{STORY}}.
Your current folder is this story's own git worktree ({{WORKTREE}}, branch {{BRANCH}}); the factory made it. Work only here;
the main checkout ({{REPO}}) and every other folder are read-only for you. The plan (read-only): {{PLAN_DIR}}. Find the story with
`grep -rn '^### {{STORY}}' {{PLAN_DIR}}` and read its flow and technical plan if the repository has them
(docs/flows/{{STORY}}.md, docs/tips/{{STORY}}.md). Read the repository's rules file first, only the parts you need.

Steps
0. Check that every story this one depends on is already on `{{INTEGRATION_BRANCH}}` (its code exists). If one is missing,
   stop at once without changing anything: `RESULT: BLOCKED deps <missing story ids>`.
1. Look at `git status` and `git log {{INTEGRATION_BRANCH}}..HEAD`. If there is work already (an earlier run was interrupted),
   continue it: check what is written, finish it, re-run the checks; do not start over.
2. Tests first, from the flow's steps: only tests that guard real risk (security, money, data isolation, concurrency,
   accessibility, every supported language), each carrying its trace reference. They must fail for the right reason first.
3. Build. Everything through the project's own commands (never ad-hoc host tooling). Regenerate generated files, never
   hand-edit them.
4. `{{CMD_GATE_FULL}}` must pass, then the story's end-to-end specs and the critical set. Fix failures; never weaken a
   test, raise a timeout to hide a defect, skip a test, or lower a threshold to make a check pass.
5. Before the final checks run `git rebase {{INTEGRATION_BRANCH}}` (other lanes merge in parallel) and regenerate generated
   files; then run the final checks on the rebased code.
6. Commit EVERYTHING on the branch (the driver checks that nothing is left uncommitted; build output belongs in .gitignore): what was built, deviations from the plan, a short self-review (defects found and fixed), and an
   honest list of what is NOT covered. {{COMMIT_TRAILERS}}
7. Stop there. Do not merge or push the integration or production branch: the driver delivers, after running the gate
   and the critical tests itself on the rebased commit.

Your final message ends with one line: `RESULT: DONE <short sha>` or `RESULT: BLOCKED <one-line reason>`.
