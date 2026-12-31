SHARE ONE PUBLICATION

Run these commands as an owner or manager. Send the original viewer
link after checking the grant. Revoke the assignment when review ends.

  hanmoto roles grant --publication PUB --principal PRINCIPAL --role viewer
  hanmoto roles list --publication PUB --role viewer
  hanmoto roles revoke --publication PUB --principal PRINCIPAL --role viewer

Use the recipient’s Shomei ID. Ask them to read owner from hanmoto list
--relation owned, or ask the operator who enrolled them. Use user_… for
a person, agent:user_… for an agent and team:NAME for a team. Verify
subject and role in the listing. Omit --role to see all direct holders.

If a grant fails, check hanmoto list --relation managed or the manage
capability in publication details. Ask an operator to check whether the
recipient belongs to this deployment and to enroll them if not. See
hanmoto help members.

SHARE A COLLECTION

  hanmoto collection create --title "Board reviews"
  hanmoto collection roles grant COLLECTION --principal PRINCIPAL --role editor
  hanmoto collection roles list COLLECTION
  hanmoto collection show COLLECTION

Use the returned col_… identifier for COLLECTION. For a repeatable create,
supply both --collection and --operation-key. Check capabilities with show.

PUBLISH AND MOVE

  hanmoto publish report.html --title "Q1" --collection COLLECTION
  hanmoto list --collection COLLECTION

Use --collection only when creating a new publication. Editors, managers
and owners of the collection can publish into it. An agent gets Editor on
the new publication and its accountable person owns it. Retry a pending
worktree publish with the original account, input and options.

  hanmoto collection add COLLECTION --publication PUB
  hanmoto collection remove --publication PUB
  hanmoto roles list --publication PUB --inherited

Adding or removing requires manage on the publication. Adding also needs
Editor, Manager or Owner on the destination. Adding to another collection
moves the publication in one step. Each publication belongs to at most one.

Collection viewers, commenters, editors and managers gain the corresponding
access on each publication. Collection owners gain management. Publication
ownership, transfer and erasure stay separate. Direct assignments survive
removal and deletion. Deleting a collection releases every publication.
New requests use the remaining permissions. Issued content grants can
continue until expiry.
