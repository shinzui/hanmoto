---
okf_version: "0.2"
---

# Files

- [profile.dhall](profile.dhall)

# Improvement Request

- [Control analytics per publication and tag page views with their publication](control-analytics-per-publication-and-tag-page-views-with-their-publication.md) - The Kansoku export is all or nothing and page views carry the publication only inside the URL; add an owner-controlled per-publication analytics flag and publication and revision properties on exported page views.
- [List share links across publications, for their creators and for administrators](list-share-links-across-publications.md) - Hanmoto lists share links only per publication; add a "links I created" listing and an administrator listing of every link, so consoles need not fan out one request per publication.
- [Manage deployment membership with the Hanmoto CLI](manage-deployment-membership-with-the-hanmoto-cli.md) - Let authorized operators enroll people and check their effective membership on any Hanmoto deployment through its configured server profile.
- [Manage publication roles with the Hanmoto CLI](manage-publication-roles-with-the-cli.md) - Let publication managers grant, verify, and revoke named access from the CLI using Hanmoto's existing publication role API.
- [Name the publication's canonical reference in current-revision facts](name-the-publication-reference-in-current-revision-facts.md) - Carry the unpinned Mori association reference that is current at commit time on every fact that makes a revision current, so consumers can route a change to the people who follow that reference without calling Hanmoto.
- [Publish publication activity as envelopes on a topic Hanmoto owns](publish-publication-activity-as-envelopes-on-a-topic-hanmoto-owns.md) - Publish share creation, share revocation and current-revision changes as complete activity envelopes on a topic Hanmoto owns, so Kawa records them through a topic binding and holds no mapping of Hanmoto's facts.
- [Resolve a publication reference under the caller's own authority](resolve-a-publication-reference-under-the-callers-own-authority.md) - Let a person's bearer map a Mori publication reference to its publication, answering only for publications that person may read and answering a hidden publication exactly as an unknown one, so a service acting for that person needs no indexer credential.
- [Serve publication discussion sources through Danwa's document-owner protocol](serve-publication-discussion-sources-through-danwas-document-owner-protocol.md) - Address publication descriptors, passage validation and passage resolution by Mori publication reference and answer them with Kikan contract version 2 records, so Danwa can use Hanmoto as a configured document owner.
