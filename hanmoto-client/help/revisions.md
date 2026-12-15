REVIEW AND RETRY REVISIONS

Check the revision history on the selected deployment before changing
current. You can also look up an existing label.

  hanmoto --server staging revisions --publication PUB
  hanmoto --server staging revisions --publication PUB --label LABEL

After an interrupted publish in a Git worktree, retry with the same
deployment, account, input and options. The CLI saves the original
operation in private worktree state. If current changed independently,
review the history and supply the revision you reviewed with
--expected-current. Use none when the publication has no current
revision.

PREPARE A DRAFT

Use --no-set-current to publish a draft while leaving the current
revision in place. The result contains the draft's revision ID and
pinned viewer URL. Reviewers may need history permission to open an
unlabelled draft.

  hanmoto --server staging publish ./report --publication PUB --no-set-current --expected-current OLD_REVISION

MOVE CURRENT

Promote a reviewed revision with a precondition so a concurrent change
cannot be overwritten. If a current_conflict reports actualCurrent,
review that revision before deciding whether to try again. You can
also move current back to an earlier revision.

  hanmoto --server staging current set DRAFT_REVISION --publication PUB --expected-current OLD_REVISION
