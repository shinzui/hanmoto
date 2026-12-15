ASSOCIATE A PUBLICATION WITH MORI

Supply --project and --slug together when publishing or associating.
The project resolves to a canonical Mori project URI. The slug uses
lowercase letters and digits joined by single hyphens and must be
unique within that project. You need publishing rights and the
publisher relation on the project.

  hanmoto --server staging publish ./report --project mori://namespace/project --slug quarterly-report
  hanmoto --server staging associate --publication PUB --project mori://namespace/project --slug quarterly-report

The resulting moriUri provides a stable reference. A revision URI names
one revision. The publication URI follows current. Readers still need
permission on the deployment. If publishing succeeds but association
fails, use the operation key in associationFailure to retry just
the association.

  hanmoto --server staging associate --publication PUB --project mori://namespace/project --slug quarterly-report --operation-key KEY

REMOVE AN ASSOCIATION

An owner or manager can dissociate a publication or move it to another
slug. Dissociation leaves the publication and its revisions on Hanmoto.

  hanmoto --server staging dissociate --publication PUB
