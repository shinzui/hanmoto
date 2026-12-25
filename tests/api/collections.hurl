PUT {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-create
{
  "title": "Hurl fixture"
}
HTTP 200
[Captures]
create_result: body
[Asserts]
jsonpath "$.collection" == "{{collection_id}}"

GET {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.title" == "Hurl fixture"

PUT {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-create
{
  "title": "Hurl fixture"
}
HTTP 200
[Asserts]
body == "{{create_result}}"

PATCH {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-retitle
{
  "title": "Retitled Hurl fixture"
}
HTTP 200

GET {{base_url}}/v1/collections?first=1
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.pageInfo.hasNextPage" exists

GET {{base_url}}/v1/collections?sort=title&q=Retitled%20Hurl%20fixture
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.collection" == "{{collection_id}}"

GET {{base_url}}/v1/collections/suggestions?q=Retitled%20Hurl%20fixture&relation=editable
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.suggestions[0].collection" == "{{collection_id}}"
jsonpath "$.suggestions[0].title" == "Retitled Hurl fixture"
jsonpath "$.hasMore" == false

GET {{base_url}}/v1/session
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "create_collection"

PUT {{base_url}}/v1/collections/{{collection_id}}/roles
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-non-member
{"principal":"user_00000000000000000000000000","role":"Viewer","present":true}
HTTP 403
[Asserts]
jsonpath "$.code" == "permission_denied"

GET {{base_url}}/v1/collections/{{collection_id}}/roles/owner
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.role" == "owner"

GET {{base_url}}/v1/collections/{{collection_id}}/activity
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.kind" == "renamed"

DELETE {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-delete
HTTP 200
[Captures]
delete_result: body

DELETE {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-delete
HTTP 200
[Asserts]
body == "{{delete_result}}"

GET {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
HTTP 404
[Asserts]
jsonpath "$.code" == "collection_unavailable"
