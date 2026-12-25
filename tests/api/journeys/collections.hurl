GET {{base_url}}/v1/session
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "create_collection"

GET {{base_url}}/v1/session
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" not contains "create_collection"

PUT {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-board
{
  "title": "Board reviews"
}
HTTP 200
[Captures]
board: body
[Asserts]
jsonpath "$.collection" == "{{collection_a}}"
jsonpath "$.changed" == true

PUT {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-board
{
  "title": "Board reviews"
}
HTTP 200
[Asserts]
body == "{{board}}"

GET {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.title" == "Board reviews"
jsonpath "$.summary.owner" == "{{owner_subject}}"
jsonpath "$.summary.publicationCount" == 0
jsonpath "$.capabilities" contains "view"
jsonpath "$.capabilities" contains "contribute"
jsonpath "$.capabilities" contains "manage"
jsonpath "$.capabilities" contains "delete"

GET {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{collaborator_token}}
HTTP 404
[Asserts]
jsonpath "$.code" == "collection_unavailable"

PUT {{base_url}}/v1/collections/{{collection_a}}/roles
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-reviewer
{
  "principal": "{{collaborator_subject}}",
  "role": "Viewer",
  "present": true
}
HTTP 200

PUT {{base_url}}/v1/collections/{{collection_a}}/roles
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-team
{
  "principal": "{{team_principal}}",
  "role": "Viewer",
  "present": true
}
HTTP 200

PUT {{base_url}}/v1/collections/{{collection_a}}/roles
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-manager
{
  "principal": "{{curator_subject}}",
  "role": "Manager",
  "present": true
}
HTTP 200

GET {{base_url}}/v1/collections/{{collection_a}}/roles/viewer
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.subject" contains "{{collaborator_subject}}"
jsonpath "$.edges[*].node.subject" contains "{{team_principal}}"
jsonpath "$.edges[*].node.subjectKind" contains "team"

GET {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "view"
jsonpath "$.capabilities" not contains "contribute"
jsonpath "$.capabilities" not contains "manage"
jsonpath "$.capabilities" not contains "delete"

GET {{base_url}}/v1/collections
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.collection" contains "{{collection_a}}"

GET {{base_url}}/v1/collections?relation=owned
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.collection" not contains "{{collection_a}}"

GET {{base_url}}/v1/collections?relation=owned
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.collection" contains "{{collection_a}}"

GET {{base_url}}/v1/collections?q=Board
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.collection" contains "{{collection_a}}"

PUT {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-pack
{
  "title": "Board pack",
  "collection": "{{collection_a}}"
}
HTTP 200

POST {{base_url}}/v1/publications/{{collection_page}}/uploads
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-pack-upload
Content-Type: application/json
```
{
  "entryPath": "index.html",
  "files": [
    {"path": "index.html", "sha256": "{{html_digest}}", "size": {{html_size}}, "mediaType": "text/html"},
    {"path": "style.css", "sha256": "{{css_digest}}", "size": {{css_size}}, "mediaType": "text/css"}
  ]
}
```
HTTP 200
[Captures]
upload: jsonpath "$.uploadId"
[Asserts]
jsonpath "$.missing" count == 0

POST {{base_url}}/v1/publications/{{collection_page}}/publish
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-pack-upload
{
  "uploadId": "{{upload}}",
  "setCurrent": true
}
HTTP 200
[Captures]
collection_revision: jsonpath "$.revision"
[Asserts]
jsonpath "$.sequence" == 1
jsonpath "$.viewerUrl" exists


GET {{base_url}}/v1/publications?collection={{collection_a}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.publication" contains "{{collection_page}}"

GET {{base_url}}/v1/publications
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.publication" contains "{{collection_page}}"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "view"
jsonpath "$.capabilities" not contains "manage"
jsonpath "$.summary.collection.collection" == "{{collection_a}}"
jsonpath "$.summary.collection.title" == "Board reviews"

POST {{base_url}}/v1/publications/{{collection_page}}/revisions/{{collection_revision}}/view-grant
Authorization: Bearer {{collaborator_token}}
Idempotency-Key: {{journey_key}}-read
HTTP 200
[Asserts]
jsonpath "$.url" exists

PATCH {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{collaborator_token}}
Idempotency-Key: {{journey_key}}-refuse
{
  "title": "Forbidden"
}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{teammate_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "view"

GET {{base_url}}/v1/publications/{{collection_page}}/collection/roles/viewer
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.subject" contains "{{collaborator_subject}}"
jsonpath "$.edges[*].node.subject" contains "{{team_principal}}"
jsonpath "$.edges[*].node.subjectKind" contains "team"

GET {{base_url}}/v1/publications/{{collection_page}}/collection/roles/viewer
Authorization: Bearer {{collaborator_token}}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/publications/{{collection_page}}/roles/viewer
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges" count == 0

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{curator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "manage"
jsonpath "$.capabilities" not contains "erase"

POST {{base_url}}/v1/publications/{{collection_page}}/archive
Authorization: Bearer {{curator_token}}
Idempotency-Key: {{journey_key}}-archive-curator
HTTP 200

GET {{base_url}}/v1/publications/{{collection_page}}/activity?kind=archived&first=1
Authorization: Bearer {{curator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "archived"
jsonpath "$.edges[0].node.administrative" == false
jsonpath "$.edges[0].node.actor" == "{{curator_subject}}"

POST {{base_url}}/v1/publications/{{collection_page}}/restore
Authorization: Bearer {{curator_token}}
Idempotency-Key: {{journey_key}}-restore-curator
HTTP 200

GET {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "manage"
jsonpath "$.capabilities" contains "delete"

POST {{base_url}}/v1/publications/{{collection_page}}/archive
Authorization: Bearer {{administrator_token}}
Idempotency-Key: {{journey_key}}-archive-administrator
HTTP 200

GET {{base_url}}/v1/publications/{{collection_page}}/activity?kind=archived&first=1
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "archived"
jsonpath "$.edges[0].node.administrative" == true

POST {{base_url}}/v1/publications/{{collection_page}}/restore
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-restore-administrator
HTTP 200

DELETE {{base_url}}/v1/publications/{{collection_page}}/collection
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-leave
HTTP 200
[Asserts]
jsonpath "$.publication" == "{{collection_page}}"
jsonpath "$.collection" == null
jsonpath "$.changed" == true

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{collaborator_token}}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/publications?collection={{collection_a}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.publication" not contains "{{collection_page}}"

GET {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.publicationCount" == 0

GET {{base_url}}/v1/publications/{{collection_page}}/activity?kind=collection_changed&first=1
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "collection_changed"
jsonpath "$.edges[0].node.previousCollection" == "{{collection_a}}"

PUT {{base_url}}/v1/publications/{{collection_page}}/collection
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-rejoin
{
  "collection": "{{collection_a}}"
}
HTTP 200
[Captures]
rejoined: body
[Asserts]
jsonpath "$.collection" == "{{collection_a}}"
jsonpath "$.changed" == true

PUT {{base_url}}/v1/publications/{{collection_page}}/collection
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-rejoin
{
  "collection": "{{collection_a}}"
}
HTTP 200
[Asserts]
body == "{{rejoined}}"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "view"

PUT {{base_url}}/v1/collections/{{collection_b}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-archive
{
  "title": "Archive"
}
HTTP 200
[Asserts]
jsonpath "$.collection" == "{{collection_b}}"

PUT {{base_url}}/v1/collections/{{collection_b}}/owner
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-hand-over
{
  "owner": "{{curator_subject}}"
}
HTTP 200

GET {{base_url}}/v1/collections/{{collection_b}}
Authorization: Bearer {{curator_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.owner" == "{{curator_subject}}"
jsonpath "$.capabilities" contains "delete"

PUT {{base_url}}/v1/collections/{{collection_b}}/roles
Authorization: Bearer {{curator_token}}
Idempotency-Key: {{journey_key}}-contributor
{
  "principal": "{{owner_subject}}",
  "role": "Editor",
  "present": true
}
HTTP 200

PUT {{base_url}}/v1/publications/{{collection_page}}/collection
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-move
{
  "collection": "{{collection_b}}"
}
HTTP 200
[Asserts]
jsonpath "$.collection" == "{{collection_b}}"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{collaborator_token}}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{teammate_token}}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.collection.collection" == "{{collection_b}}"

GET {{base_url}}/v1/collections/{{collection_a}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.publicationCount" == 0

GET {{base_url}}/v1/collections/{{collection_b}}
Authorization: Bearer {{curator_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.publicationCount" == 1

GET {{base_url}}/v1/collections/{{collection_a}}/activity?first=20
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.kind" contains "created"
jsonpath "$.edges[*].node.kind" contains "role_changed"
jsonpath "$.edges[*].node.kind" contains "publication_added"
jsonpath "$.edges[*].node.kind" contains "publication_removed"

PUT {{base_url}}/v1/publications/{{collection_page}}/roles
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-direct
{
  "principal": "{{collaborator_subject}}",
  "role": "Viewer",
  "present": true
}
HTTP 200

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.collection.collection" == "{{collection_b}}"
jsonpath "$.summary.collection.title" == null

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{curator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "manage"
jsonpath "$.capabilities" not contains "erase"

DELETE {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{curator_token}}
Idempotency-Key: {{journey_key}}-cannot-erase
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

PUT {{base_url}}/v1/publications/{{collection_page}}/owner
Authorization: Bearer {{curator_token}}
Idempotency-Key: {{journey_key}}-cannot-transfer
{
  "owner": "{{curator_subject}}"
}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

DELETE {{base_url}}/v1/collections/{{collection_b}}
Authorization: Bearer {{curator_token}}
Idempotency-Key: {{journey_key}}-release
HTTP 200
[Asserts]
jsonpath "$.changed" == true

GET {{base_url}}/v1/collections/{{collection_b}}
Authorization: Bearer {{curator_token}}
HTTP 404
[Asserts]
jsonpath "$.code" == "collection_unavailable"

GET {{base_url}}/v1/collections
Authorization: Bearer {{curator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.collection" not contains "{{collection_b}}"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.status" == "active"
jsonpath "$.summary.collection" == null

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{curator_token}}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/publications/{{collection_page}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "view"

GET {{base_url}}/v1/collections
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"
jsonpath "$.code" == "invalid_credentials"
