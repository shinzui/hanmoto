POST {{base_url}}/v1/publications/{{journey_publication}}/uploads
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-second
Content-Type: application/json
```
{
  "entryPath": "index.html",
  "files": [
    {"path": "index.html", "sha256": "{{second_digest}}", "size": {{second_size}}, "mediaType": "text/html"}
  ]
}
```
HTTP 200
[Captures]
second_upload: jsonpath "$.uploadId"

PUT {{base_url}}/v1/publications/{{journey_publication}}/uploads/{{second_upload}}/{{second_digest}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-second
Content-Type: application/octet-stream
file,tests/api/journeys/fixtures/second.html;
HTTP 200
[Asserts]
jsonpath "$.staged" == true

POST {{base_url}}/v1/publications/{{journey_publication}}/publish
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-second
{
  "uploadId": "{{second_upload}}",
  "expectedCurrent": {"revision": "{{first_revision}}"},
  "setCurrent": true
}
HTTP 200
[Asserts]
jsonpath "$.sequence" == 2

GET {{base_url}}/v1/publications/{{journey_publication}}/revisions?first=1
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.sequence" == 2

PUT {{base_url}}/v1/publications/{{journey_publication}}/labels/reviewed
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-label
{
  "revision": "{{first_revision}}"
}
HTTP 200

GET {{base_url}}/v1/publications/{{journey_publication}}/labels
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.label" == "reviewed"
jsonpath "$.edges[0].node.revision" == "{{first_revision}}"

POST {{base_url}}/v1/publications/{{journey_publication}}/shares
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-share
{
  "audience": "External"
}
HTTP 200
[Captures]
journey_share: jsonpath "$.share"
share_secret: jsonpath "$.url" split "/" nth 4
[Asserts]
jsonpath "$.url" exists

GET {{base_url}}/v1/publications/{{journey_publication}}/shares
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.share" == "{{journey_share}}"
jsonpath "$.edges[0].node.audience" == "External"
jsonpath "$.edges[0].node.expiresAt" exists
jsonpath "$.edges[0].node.url" not exists
jsonpath "$..tokenDigest" not exists
body not contains "{{share_secret}}"

PUT {{base_url}}/v1/publications/{{journey_publication}}/roles
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-collaborator
{
  "principal": "{{collaborator_subject}}",
  "role": "Editor",
  "present": true
}
HTTP 200

GET {{base_url}}/v1/publications/{{journey_publication}}/roles/editor
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.subject" == "{{collaborator_subject}}"

GET {{base_url}}/v1/publications/{{journey_publication}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "publish"
jsonpath "$.capabilities" not contains "manage"

GET {{base_url}}/v1/publications/{{journey_publication}}/activity?first=10
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "role_changed"
jsonpath "$.edges[1].node.kind" == "share_created"
jsonpath "$.edges[2].node.kind" == "label_set"
jsonpath "$.edges[3].node.kind" == "revision_published"
jsonpath "$.edges[4].node.kind" == "revision_published"

POST {{base_url}}/v1/publications/{{journey_publication}}/archive
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-archive
HTTP 200

GET {{base_url}}/v1/publications
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.publication" not contains "{{journey_publication}}"

GET {{base_url}}/v1/publications?status=archived
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.publication" == "{{journey_publication}}"

POST {{base_url}}/v1/publications/{{journey_publication}}/restore
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-restore
HTTP 200

GET {{base_url}}/v1/publications
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.publication" contains "{{journey_publication}}"

GET {{base_url}}/v1/session
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"
jsonpath "$.code" == "invalid_credentials"
