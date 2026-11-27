GET {{base_url}}/v1/admin/publications
HTTP 401
[Asserts]
jsonpath "$.code" == "invalid_credentials"

GET {{base_url}}/v1/admin/publications?first=20
Authorization: Bearer {{admin_token}}
HTTP 200
[Asserts]
jsonpath "$.pageInfo" exists
jsonpath "$.edges[*].node.publication" includes "{{publication}}"

GET {{base_url}}/v1/admin/administrators?first=1
Authorization: Bearer {{admin_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "person"

GET {{base_url}}/v1/publications/{{publication}}/current
Authorization: Bearer {{admin_token}}
HTTP 200
[Captures]
admin_test_revision: jsonpath "$.revision"

POST {{base_url}}/v1/publications/{{publication}}/revisions/{{admin_test_revision}}/view-grant
Authorization: Bearer {{admin_token}}
HTTP 200

POST {{base_url}}/v1/publications/{{publication}}/archive
Authorization: Bearer {{admin_token}}
Idempotency-Key: administration-recipe-archive
HTTP 200

GET {{base_url}}/v1/publications/{{publication}}/activity?kind=archived&kind=view_granted
Authorization: Bearer {{admin_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "archived"
jsonpath "$.edges[0].node.administrative" == true
jsonpath "$.edges[1].node.kind" == "view_granted"
jsonpath "$.edges[1].node.administrative" == true

POST {{base_url}}/v1/publications/{{publication}}/restore
Authorization: Bearer {{admin_token}}
Idempotency-Key: administration-recipe-restore
HTTP 200
