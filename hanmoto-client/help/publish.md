PUBLISH HTML

Choose the deployment first and check that your account can create
publications there. Publish a finished HTML file or a directory with
index.html. Bundle CSS, JavaScript, images and fonts and reference
them by relative paths so readers can open the finished report without
depending on assets outside the bundle. The CLI returns JSON with the
publication ID, revision ID and a viewer URL for the published revision.

  hanmoto --server staging publish report.html --title "Quarterly report"
  hanmoto --server staging publish ./report --title "Quarterly report"

FIND OR ADOPT A PUBLICATION

Use list on the same deployment to find a publication you can see,
including publications created in the browser. Filter by a title
substring with --query, by active or archived with --status, or by any,
owned, managed, editable or granted with --relation. Use granted to list
publications you can view through your own or your teams' roles, including
roles on a collection. The default any includes deployment administrator
access. Use the returned publication ID and review the displayed deployment
and current revision before adopting it.

  hanmoto --server staging list --query "Quarterly" --status active --relation editable
  hanmoto --server staging publish report.html --publication PUB

REMEMBER A PUBLICATION IN GIT

For a tracked workflow, accept the interactive prompt to remember the
publication. Commit hanmoto.publications.json so colleagues can publish a
new revision using their own accounts. The binding is specific to the
input path and deployment, and each deployment can have its own binding.
Outside a Git worktree, provide --publication to revise existing content.

  git add hanmoto.publications.json
  git commit -m "docs: remember the report publication"

Use hanmoto help revisions to review current, create a draft or retry
an interrupted publish.
