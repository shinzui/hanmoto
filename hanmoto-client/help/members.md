ENROLL PEOPLE

A deployment serves only the people it knows as members. Enroll someone
before you grant them a role or ask them to sign in.

  hanmoto --server staging members add USER_ID
  hanmoto --server staging members add USER_ID USER_ID USER_ID

You need the enroller or administrator relation on that deployment. An
operator grants it once in En. Enrollment applies only to the server you
select. One command accepts up to 100 people.

Membership lets a person sign in and hold roles. It does not let them
create publications, open anyone's publication or enroll other people.
See hanmoto help collections to grant roles.

VERIFY AN ID FIRST

A person's Shomei ID is user_ followed by 26 characters. Hanmoto checks
only the form of an ID, not whether the account exists. Confirm the ID
with its owner before you enroll it. Agents and teams are enrolled in En.

READ THE RESULT

Each ID gets one outcome.

  enrolled        The person now has their own membership.
  already_member  They already had their own membership.
  invalid         This is not a person's Shomei ID. Nothing was written.

One invalid ID does not stop the others, but the command exits with
status 1. A person who had access only through a team is reported as
enrolled, because they now also have a membership of their own.

CHECK A PERSON

  hanmoto --server staging members check USER_ID

  access   The person can use this deployment.
  direct   They have their own membership.
  viaTeam  They belong to a team linked to this deployment.

The command exits with status 0 whenever the check succeeds, including
when access is false.

RECOVER

If members add fails or you lose its response, run the same command
again. It never enrolls a person twice.

If these two commands keep failing with authorization_unavailable while
sign-in and publishing work, the deployment's En has probably not loaded
the current schema. Ask its operator to load it.
