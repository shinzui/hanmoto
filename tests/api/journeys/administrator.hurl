GET {{base_url}}/v1/session
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "administer"

GET {{base_url}}/v1/session
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" not contains "administer"

GET {{base_url}}/v1/admin/publications
Authorization: Bearer {{owner_token}}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/admin/publications?first=50
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[*].node.publication" contains "{{admin_target}}"
jsonpath "$.edges[*].node.publication" contains "{{archived_target}}"
jsonpath "$.edges[?(@.node.publication == '{{admin_target}}')].node.status" contains "active"
jsonpath "$.edges[?(@.node.publication == '{{archived_target}}')].node.status" contains "archived"
jsonpath "$.edges[?(@.node.publication == '{{admin_target}}')].node.owner" contains "{{owner_subject}}"

GET {{base_url}}/v1/admin/administrators
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.subject" == "{{administrator_subject}}"
jsonpath "$.edges[0].node.kind" == "person"

GET {{base_url}}/v1/publications/{{admin_target}}
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "manage"
jsonpath "$.capabilities" contains "erase"
jsonpath "$.capabilities" not contains "publish"

POST {{base_url}}/v1/publications/{{admin_target}}/uploads
Authorization: Bearer {{administrator_token}}
Idempotency-Key: {{journey_key}}-forbidden-upload
{
  "entryPath": "index.html",
  "files": []
}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

POST {{base_url}}/v1/publications/{{admin_target}}/revisions/{{admin_revision}}/view-grant
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.url" startsWith "https://pub-"
jsonpath "$.url" contains ".publication-content.test/~g/"

PUT {{base_url}}/v1/publications/{{admin_target}}/owner
Authorization: Bearer {{administrator_token}}
Idempotency-Key: {{journey_key}}-transfer
{
  "owner": "{{collaborator_subject}}"
}
HTTP 200

GET {{base_url}}/v1/publications/{{admin_target}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" not contains "erase"

GET {{base_url}}/v1/publications/{{admin_target}}
Authorization: Bearer {{collaborator_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "erase"

DELETE {{base_url}}/v1/publications/{{admin_target}}/shares/{{admin_share}}
Authorization: Bearer {{administrator_token}}
HTTP 200

GET {{base_url}}{{admin_guest_path}}
Host: {{admin_guest_host}}
HTTP 404

GET {{base_url}}/v1/publications/{{admin_target}}/activity
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "share_revoked"
jsonpath "$.edges[0].node.administrative" == true
jsonpath "$.edges[1].node.kind" == "owner_transferred"
jsonpath "$.edges[1].node.administrative" == true
jsonpath "$.edges[2].node.kind" == "view_granted"
jsonpath "$.edges[2].node.administrative" == true
jsonpath "$.edges[?(@.node.kind == 'share_created')].node.administrative" == false
jsonpath "$.edges[?(@.node.kind == 'revision_published')].node.administrative" == false

DELETE {{base_url}}/v1/publications/{{admin_target}}
Authorization: Bearer {{administrator_token}}
Idempotency-Key: {{journey_key}}-erase
HTTP 200

GET {{base_url}}/v1/admin/publications?status=erased
Authorization: Bearer {{administrator_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.publication" == "{{admin_target}}"
jsonpath "$.edges[0].node.status" == "erased"
jsonpath "$.edges[0].node.title" == null
jsonpath "$.edges[0].node.description" == null
