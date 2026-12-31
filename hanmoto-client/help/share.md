SHARE WITH MEMBERS

Grant Viewer to a deployment member, then send them the original link.
See hanmoto help members if the person is not enrolled yet.

  hanmoto roles grant --publication PUB --principal PRINCIPAL --role viewer

The reader signs in with their own account. The pinned viewerUrl opens
that revision. The currentViewerUrl for a named server follows current.
See hanmoto help collections to verify or revoke access.

CREATE A GUEST LINK

Choose a pinned revision for review or --follow-current when guests
should see future revisions. If you omit both options, the link pins
the revision that is current at creation. External links require
external-sharing permission.

  hanmoto --server staging share create --external --publication PUB --revision REVISION --expires-in 86400
  hanmoto --server staging share create --external --publication PUB --follow-current

The create response returns the guest URL once. Anyone holding a
valid guest URL can redeem it. Keep it out of logs, chat transcripts
and public channels. If you supplied an --operation-key and lost the
response, repeat the same request with that key to recover the share
ID, revoke the link and issue a replacement.

REVOKE A GUEST LINK

Use the share ID from the create response. Revocation stops new
visits immediately. Previously issued content grants can remain usable
until they expire.

  hanmoto --server staging share revoke --publication PUB SHARE
