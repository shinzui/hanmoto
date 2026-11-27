PUT {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-create
{
  "title": "Hurl fixture"
}
HTTP 200
[Captures]
create_result: body
[Asserts]
jsonpath "$.publication" == "{{publication_id}}"

GET {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.title" == "Hurl fixture"

PUT {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-create
{
  "title": "Hurl fixture"
}
HTTP 200
[Asserts]
body == "{{create_result}}"

PATCH {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-retitle
{
  "title": "Retitled Hurl fixture"
}
HTTP 200

GET {{base_url}}/v1/publications/{{publication_id}}/current
Authorization: Bearer {{person_token}}
HTTP 404
[Asserts]
jsonpath "$.code" == "publication_unavailable"

GET {{base_url}}/v1/publications?first=1
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.pageInfo.hasNextPage" exists

GET {{base_url}}/v1/session
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.kind" == "person"
jsonpath "$.capabilities" includes "create_publication"

DELETE {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-erase
HTTP 200
